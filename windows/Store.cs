using System;
using System.IO;
using System.Linq;
using System.Collections.Generic;
using System.Text;
using System.Security.Cryptography;
using System.Text.RegularExpressions;
using System.Threading;
using System.Web.Script.Serialization;
using Obj = System.Collections.Generic.Dictionary<string, object>;

namespace SwiftTick {
    static class Json {
        public static JavaScriptSerializer Serializer {
            get { return new JavaScriptSerializer { MaxJsonLength = 32 * 1024 * 1024 }; }
        }
        public static string Write(object data) { return Serializer.Serialize(data); }
        public static T Read<T>(string text) { return Serializer.Deserialize<T>(text); }
        public static Obj Object(Record r) {
            var obj = Read<Obj>(Write(r));
            foreach (var k in obj.Keys.ToArray()) if (obj[k] == null) obj.Remove(k);
            return obj;
        }
    }

    // One cross-process lock covers each local read/modify/write sequence, including MCP.
    sealed class Store : IDisposable {
        public static string Root {
            get {
                var path = Environment.GetEnvironmentVariable("SWIFTTICK_DATA_DIR");
                return Path.GetFullPath(String.IsNullOrWhiteSpace(path) ?
                    Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "SwiftTick", "Data") : path);
            }
        }
        public readonly List<Folder> Lists = new List<Folder> { new Folder { id = "inbox", name = "收集箱", icon = "tray",
            createdAt = "1970-01-01T00:00:00.000Z", updatedAt = "1970-01-01T00:00:00.000Z" } };
        public readonly List<Todo> Tasks = new List<Todo>();
        public readonly List<string> Warnings = new List<string>();
        readonly Dictionary<string,string> originals = new Dictionary<string,string>(StringComparer.OrdinalIgnoreCase);
        readonly Mutex gate = new Mutex(false, @"Local\SwiftTick.RecordAccess");
        readonly string taskDir = Path.Combine(Root, "tasks"), listDir = Path.Combine(Root, "lists");

        public Store() {
            try { if (!gate.WaitOne(12000)) throw new TimeoutException("任务库忙，请稍后重试"); }
            catch (AbandonedMutexException) { }
            try {
                Load(listDir, Lists, "name color icon");
                Load(taskDir, Tasks, "title notes listId status priority isAllDay tags subtasks isPinned");
            } catch { Dispose(); throw; }
        }
        public void Dispose() { gate.ReleaseMutex(); gate.Dispose(); }

        static void ValidateId(string id) {
            if (id == null || !Regex.IsMatch(id, @"^[A-Za-z0-9_-]{1,100}\z") ||
                Regex.IsMatch(id, @"^(?:CON|AUX|PRN|NUL|COM\d|LPT\d)$", RegexOptions.IgnoreCase))
                throw new InvalidDataException("无效的 ID");
        }
        void Load<T>(string path, List<T> records, string required) where T : Record {
            Directory.CreateDirectory(path);
            foreach (var file in Directory.GetFiles(path, "*.json")) {
                try {
                    string text = File.ReadAllText(file, new UTF8Encoding(false, true));
                    var obj = Json.Read<Obj>(text);
                    if (("id sortOrder createdAt updatedAt " + required).Split(' ').Any(k => !obj.ContainsKey(k) || obj[k] == null))
                        throw new InvalidDataException("记录缺少必要字段");
                    var r = Json.Serializer.ConvertToType<T>(obj);
                    ValidateId(r.id);
                    if (r.id != Path.GetFileNameWithoutExtension(file) || (r is Folder && r.id == "inbox"))
                        throw new InvalidDataException("文件名与 ID 不匹配");
                    Record.Local(r.createdAt); Record.Local(r.updatedAt);
                    if (r.deletedAt != null) { Record.Local(r.deletedAt); continue; }
                    if (r is Todo) ((Todo)(Record)r).Validate();
                    records.Add(r);
                    originals.Add(file, text);
                } catch (Exception ex) { Warnings.Add(Path.GetFileName(file) + " · " + ex.Message); }
            }
        }

        void Write(Record r, bool create) {
            ValidateId(r.id);
            var path = Path.Combine(r is Todo ? taskDir : listDir, r.id + ".json");
            string tmp = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
            var obj = Json.Object(r);
            if (!create) {
                if (!originals.ContainsKey(path) || File.ReadAllText(path) != originals[path])
                    throw new IOException("记录已更改，请刷新后重试。");
                // Keep extension fields written by other clients.
                var old = Json.Read<Obj>(originals[path]);
                foreach (var entry in old)
                    if (r.GetType().GetField(entry.Key) == null) obj[entry.Key] = entry.Value;
            }
            string text = Json.Write(obj);
            try {
                using (var s = new FileStream(tmp, FileMode.CreateNew, FileAccess.Write)) {
                    var bytes = Encoding.UTF8.GetBytes(text);
                    s.Write(bytes, 0, bytes.Length);
                    s.Flush(true);
                }
                if (create) File.Move(tmp, path);
                else File.Replace(tmp, path, null);
                originals[path] = text;
            } finally { if (File.Exists(tmp)) File.Delete(tmp); }
        }

        public Folder AddList(string name, string color = "#5B72F2", string icon = "list.bullet") {
            name = name.Trim();
            if (name.Length == 0 || name.Length > 120 || FindList(name) != null ||
                !Regex.IsMatch(color, @"^#[0-9a-fA-F]{6}\z")) throw new ArgumentException("请检查清单名称、是否重名及颜色");
            var list = new Folder { name = name, color = color, icon = icon, sortOrder = Lists.Count };
            Write(list, true); Lists.Add(list);
            return list;
        }
        public Folder FindList(string name) {
            if (String.Equals(name, "inbox", StringComparison.OrdinalIgnoreCase)) return Lists[0];
            return Lists.FirstOrDefault(x => String.Equals(x.name, name, StringComparison.OrdinalIgnoreCase));
        }
        public string Effective(Todo task) { return Lists.Any(x => x.id == task.listId) ? task.listId : "inbox"; }
        public Todo Get(string id) {
            var t = Tasks.Find(x => x.id == id);
            if (t == null) throw new ArgumentException("任务不存在或已删除");
            return t;
        }
        public void Save(Todo t, bool create = false) {
            t.Validate();
            t.listId = Effective(t);
            t.Touch();
            Write(t, create);
            if (create) Tasks.Add(t);
        }
        public void Delete(Todo t) {
            t.Touch(); t.deletedAt = t.updatedAt; Write(t, false);
            Tasks.Remove(t);
        }
        static string HistoryId(Todo t) {
            using (var hash = SHA256.Create()) {
                var bytes = hash.ComputeHash(Encoding.UTF8.GetBytes(t.id + ":" + (t.dueDate ?? "undated")));
                // Parse the raw digest in network order, matching Swift UUID(uuid:).
                return Guid.ParseExact(BitConverter.ToString(bytes, 0, 16).Replace("-", ""), "N").ToString().ToUpperInvariant();
            }
        }
        public void Complete(Todo task, bool reopen) {
            task.Validate();
            if (reopen) {
                task.status = "open"; task.completedAt = null;
            } else if (task.status == "open") {
                task.completedAt = Record.Stamp(DateTime.Now);
                if (task.recurrence == null) task.status = "completed";
                else {
                    var history = Json.Read<Todo>(Json.Write(task));
                    history.id = HistoryId(task); history.isPinned = false;
                    history.recurrence = null; history.status = "completed";
                    var next = task.recurrence.Next(task.dueDate == null ? DateTime.Now : task.Due,
                        task.isAllDay ? DateTime.Today : DateTime.Now);
                    if (!File.Exists(Path.Combine(taskDir, history.id + ".json"))) Save(history, true);
                    task.dueDate = Record.Stamp(next);
                    foreach (var step in task.subtasks) step.isCompleted = false;
                }
            }
            Save(task);
        }
        public IEnumerable<Todo> Query(string view = "all", string folder = null, string tag = null,
                                      int? priority = null, string query = "", bool completed = false, int sort = 0) {
            var items = Tasks.Where(t => view == "completed" ? t.status == "completed" : completed || t.status == "open");
            if (view == "today") items = items.Where(t => t.Due < DateTime.Today.AddDays(1));
            if (view == "upcoming") items = items.Where(t => t.Due < DateTime.Today.AddDays(7));
            if (view == "overdue") items = items.Where(t => t.Late);
            if (view == "inbox") items = items.Where(t => Effective(t) == "inbox");
            if (folder != null) items = items.Where(t => Effective(t) == folder);
            if (tag != null) items = items.Where(t => t.tags.Contains(tag, StringComparer.OrdinalIgnoreCase));
            if (priority != null) items = items.Where(t => t.priority == priority);
            if (!String.IsNullOrWhiteSpace(query))
                items = items.Where(t => new[] { t.title, t.notes }.Concat(t.tags).Concat(t.subtasks.Select(s => s.title))
                    .Any(x => x.IndexOf(query.Trim(), StringComparison.CurrentCultureIgnoreCase) >= 0));
            var sorted = items.OrderByDescending(t => view == "completed" ? t.completedAt : "")
                .ThenByDescending(t => t.isPinned);
            if (sort == 0) sorted = sorted.ThenByDescending(t => t.Late);
            if (sort == 0 || sort == 2) sorted = sorted.ThenByDescending(t => t.priority);
            if (sort == 0 || sort == 1) sorted = sorted.ThenBy(t => t.Due);
            if (sort == 3) sorted = sorted.ThenByDescending(t => t.createdAt);
            return sorted.ThenBy(t => t.sortOrder).ThenBy(t => t.createdAt).ThenBy(t => t.id);
        }
        public object Status() {
            return new { directory = Root, storage_path = Root, is_icloud = false, open_count = Query().Count(),
                today_badge_count = Query("today").Count(), warnings = Warnings,
                status = Warnings.Count == 0 ? "local_files_ready" : "needs_attention" };
        }
    }
}
