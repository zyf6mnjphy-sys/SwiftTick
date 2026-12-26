using System;
using System.Collections;
using System.Collections.Generic;
using System.Linq;
using System.IO;
using System.Text;
using Obj = System.Collections.Generic.Dictionary<string, object>;

namespace SwiftTick {
    static class Mcp {
        static readonly string[] Views = { "today", "upcoming", "inbox", "all", "overdue", "completed" };
        static readonly Dictionary<string,string> Fields = new Dictionary<string,string> {
            {"list_tasks","view list_id list_name tag priority query include_completed limit"},
            {"get_task","id"},
            {"create_task","title notes priority due_date is_all_day recurrence tags subtasks is_pinned parse_natural_language list_id list_name"},
            {"update_task","id title notes priority due_date clear_due_date is_all_day recurrence clear_recurrence tags is_pinned status add_subtasks toggle_subtask_id toggle_subtask_title remove_subtask_id list_id list_name"},
            {"complete_task","id reopen"}, {"delete_task","id"}, {"list_lists",""}, {"create_list","name color icon"}
        };
        static readonly string[] Flags = "include_completed is_all_day is_pinned parse_natural_language clear_due_date clear_recurrence reopen".Split(' ');
        static object Schema(string key) {
            if (Flags.Contains(key)) return new { type = "boolean" };
            switch (key) {
                case "tags": return new { type = "array", items = new { type = "string" } };
                case "view": return new { type = "string", @enum = Views };
                case "status": return new { type = "string", @enum = new[] { "completed", "open" } };
                case "priority": return new { type = "integer", minimum = 0, maximum = 3 };
                case "limit": return new { type = "integer", minimum = 1, maximum = 10000 };
                case "due_date": return new { type = "string", description = "today, tomorrow, YYYY-MM-DD [HH:mm] or ISO-8601" };
                case "recurrence":
                    var f = new { type = "string", @enum = Repeat.Names };
                    return new { oneOf = new object[] { f, new { type = "object", required = new[] { "frequency" },
                        properties = new { frequency = f, interval = new { type = "integer", minimum = 1, maximum = 1000 } },
                        additionalProperties = false } } };
                case "subtasks": case "add_subtasks":
                    return new { type = "array", items = new { oneOf = new object[] { new { type = "string" },
                        new { type = "object", required = new[] { "title" }, properties = new {
                            title = new { type = "string" }, is_completed = new { type = "boolean" } }, additionalProperties = false } } } };
                default: return new { type = "string" };
            }
        }
        static string[] Keys(string name) { return Fields[name].Split(new[] {' '}, StringSplitOptions.RemoveEmptyEntries); }
        static object Tool(string name) {
            string desc = name.Replace('_', ' ');
            if (name == "delete_task") desc += " permanently by writing a tombstone";
            if (name == "complete_task") desc += " or reopen it. Recurring tasks advance and add a history record.";
            if (name == "create_task") desc += " with Chinese/English quick add enabled by default";
            return new { name, description = desc,
                inputSchema = new { type = "object", properties = Keys(name).ToDictionary(k => k, Schema),
                    required = name.StartsWith("list_") ? new string[0] : new[] { Keys(name)[0] }, additionalProperties = false },
                annotations = new { readOnlyHint = name.StartsWith("list_") || name == "get_task",
                    destructiveHint = name == "delete_task", openWorldHint = false } };
        }
        static string Str(this Obj a, string key, string fallback = null) {
            return a.ContainsKey(key) ? (string)a[key] : fallback;
        }
        static bool Flag(this Obj a, string key, bool fallback = false) {
            return a.ContainsKey(key) ? (bool)a[key] : fallback;
        }
        static string ListId(Store s, Obj a, bool create, string parsed) {
            string id = a.Str("list_id"), name = a.Str("list_name", id == null ? parsed : null);
            if (id == null && name == null) return null;
            var found = id == null ? s.FindList(name) : s.Lists.FirstOrDefault(x => x.id == id);
            if (found == null && create && id == null) return s.AddList(name).id;
            if (found == null || (id != null && name != null && s.FindList(name) != found))
                throw new ArgumentException("请检查清单名称与 ID");
            return found.id;
        }
        static void Validate(string name, Obj a) {
            var allowed = Keys(name);
            foreach (var kv in a) {
                string k = kv.Key; object v = kv.Value;
                if (!allowed.Contains(k) || v == null) throw new ArgumentException("无效参数 " + k);
                if (Flags.Contains(k) ? !(v is bool) : k == "priority" || k == "limit" ? !(v is int) :
                    k == "tags" || k == "subtasks" || k == "add_subtasks" ? !(v is IList) :
                    k == "recurrence" ? !(v is string || v is Obj) : !(v is string))
                    throw new ArgumentException("类型错误 " + k);
            }
            if (!name.StartsWith("list_") && String.IsNullOrWhiteSpace(a.Str(allowed[0])))
                throw new ArgumentException("需要 " + allowed[0]);
            if (a.ContainsKey("priority") && ((int)a["priority"] < 0 || (int)a["priority"] > 3)) throw new ArgumentException("priority");
            if ((a.Flag("clear_recurrence") && a.ContainsKey("recurrence")) || (a.Flag("clear_due_date") && a.ContainsKey("due_date")) ||
                (a.ContainsKey("toggle_subtask_id") && a.ContainsKey("toggle_subtask_title")))
                throw new ArgumentException("参数冲突");
        }
        public static object Call(string name, Obj a) {
            Validate(name, a);
            using (var s = new Store()) {
                if (name == "list_lists") {
                    var all = s.Lists.Select(l => {
                        var obj = Json.Object(l);
                        obj["open_count"] = s.Query("all", l.id).Count();
                        obj["completed_count"] = s.Query("completed", l.id).Count();
                        return obj;
                    }).ToList();
                    return new { lists = all, tags = s.Tasks.SelectMany(x => x.tags).Distinct().OrderBy(x => x).ToList(), sync = s.Status() };
                }
                if (name == "create_list") return Json.Object(s.AddList(a.Str("name"), a.Str("color","#5B72F2"), a.Str("icon","list.bullet")));
                int? priority = a.ContainsKey("priority") ? (int?)a["priority"] : null;
                if (name == "list_tasks") {
                    string view = a.Str("view", "all");
                    int limit = a.ContainsKey("limit") ? (int)a["limit"] : 10000;
                    if (!Views.Contains(view) || limit < 1 || limit > 10000) throw new ArgumentException("请检查 view 和 limit");
                    var tasks = s.Query(view, ListId(s, a, false, null), a.Str("tag"), priority, a.Str("query"), a.Flag("include_completed")).ToList();
                    return new { tasks = tasks.Take(limit).Select(Json.Object).ToArray(), count = Math.Min(limit, tasks.Count), total = tasks.Count, sync = s.Status() };
                }
                bool create = name == "create_task";
                string parsed = null;
                var t = create ? (a.Flag("parse_natural_language", true) ? QuickAdd.Parse(a.Str("title"), out parsed) : new Todo { title = a.Str("title") })
                    : s.Get(a.Str("id"));
                if (name == "get_task") return Json.Object(t);
                if (name == "delete_task") { s.Delete(t); return new { id = t.id, deleted = true, deleted_at = t.deletedAt }; }
                if (name == "complete_task") { s.Complete(t, a.Flag("reopen")); return Json.Object(t); }
                if (!create) t.title = a.Str("title", t.title);
                t.notes = a.Str("notes", t.notes);
                t.isPinned = a.Flag("is_pinned", t.isPinned);
                t.priority = priority ?? t.priority;
                if (a.Flag("clear_due_date")) t.dueDate = null;
                if (a.ContainsKey("due_date")) QuickAdd.SetDate(t, a.Str("due_date"));
                t.isAllDay = a.Flag("is_all_day", t.isAllDay);
                if (a.Flag("clear_recurrence")) t.recurrence = null;
                if (a.ContainsKey("recurrence")) {
                    var obj = a["recurrence"] as Obj;
                    if (obj != null && obj.Keys.Except(new[] { "frequency", "interval" }).Any()) throw new ArgumentException("recurrence");
                    t.recurrence = new Repeat { frequency = obj == null ? a.Str("recurrence") : obj.Str("frequency"),
                        interval = obj != null && obj.ContainsKey("interval") ? (int)obj["interval"] : 1 };
                }
                if (a.ContainsKey("tags")) t.tags = ((IList)a["tags"]).Cast<string>().ToList();
                var steps = create ? "subtasks" : "add_subtasks";
                if (a.ContainsKey(steps)) foreach (object value in (IList)a[steps]) {
                    var step = value as Obj;
                    if (step != null && step.Keys.Except(new[] { "title", "is_completed" }).Any()) throw new ArgumentException(steps);
                    t.subtasks.Add(new Step { title = step == null ? (string)value : step.Str("title"), isCompleted = step != null && step.Flag("is_completed"),
                        sortOrder = t.subtasks.Count == 0 ? 0 : t.subtasks.Max(x => x.sortOrder) + 1 });
                }
                if (a.ContainsKey("toggle_subtask_id") || a.ContainsKey("toggle_subtask_title")) {
                    var step = t.subtasks.Single(x => a.ContainsKey("toggle_subtask_id") ? x.id == a.Str("toggle_subtask_id") :
                        String.Equals(x.title, a.Str("toggle_subtask_title"), StringComparison.OrdinalIgnoreCase));
                    step.isCompleted = !step.isCompleted;
                }
                if (a.ContainsKey("remove_subtask_id") && t.subtasks.RemoveAll(x => x.id == a.Str("remove_subtask_id")) == 0)
                    throw new ArgumentException("未找到子任务");
                t.Validate();
                t.listId = ListId(s, a, create, parsed) ?? t.listId;
                if (!a.ContainsKey("status")) s.Save(t, create);
                else if (a.Str("status") == "completed" || a.Str("status") == "open") s.Complete(t, a.Str("status") == "open");
                else throw new ArgumentException("status");
                return Json.Object(t);
            }
        }

        static object Error(object id, int code, string message) {
            return new { jsonrpc = "2.0", id, error = new { code, message } };
        }
        static object Respond(object input) {
            var r = input as Obj;
            if (r == null || !Object.Equals(r.ContainsKey("jsonrpc") ? r["jsonrpc"] : null, "2.0") ||
                !r.ContainsKey("method") || !(r["method"] is string)) return Error(null, -32600, "Invalid request");
            if (!r.ContainsKey("id")) return null;
            object id = r["id"], result;
            if (id != null && !(id is string || id is int || id is long || id is decimal || id is double))
                return Error(null, -32600, "Invalid ID");
            var p = r.ContainsKey("params") ? r["params"] as Obj : new Obj();
            if (p == null) return Error(id, -32602, "Invalid params");
            switch (r.Str("method")) {
                case "initialize":
                    result = new { protocolVersion = p.Str("protocolVersion") == "2025-03-26" ? "2025-03-26" : "2024-11-05",
                        capabilities = new { tools = new { listChanged = false } }, serverInfo = new { name = "swifttick", version = "1.0.0" } };
                    break;
                case "ping": result = new Obj(); break;
                case "tools/list": result = new { tools = Fields.Keys.Select(Tool).ToArray() }; break;
                case "tools/call":
                    string name = p.Str("name");
                    var a = p.ContainsKey("arguments") ? p["arguments"] as Obj : new Obj();
                    if (name == null || !Fields.ContainsKey(name) || a == null) return Error(id, -32602, "Invalid tool or arguments");
                    bool failed = false; string text;
                    try { text = Json.Write(Call(name, a)); }
                    catch (Exception ex) { failed = true; text = ex.Message; }
                    result = new { content = new[] { new { type = "text", text } }, isError = failed };
                    break;
                default: return Error(id, -32601, "Method not found");
            }
            return new { jsonrpc = "2.0", id, result };
        }
        public static string Handle(string line) {
            try {
                object raw = Json.Serializer.DeserializeObject(line);
                var batch = raw as object[];
                if (batch != null && batch.Length > 0) {
                    var answers = batch.Select(Respond).Where(x => x != null).ToArray();
                    return answers.Length == 0 ? null : Json.Write(answers);
                }
                var answer = Respond(raw);
                return answer == null ? null : Json.Write(answer);
            } catch (Exception) { return Json.Write(Error(null, -32700, "Parse error")); }
        }
        public static int Run(bool status) {
            var utf = new UTF8Encoding(false);
            using (var output = new StreamWriter(Console.OpenStandardOutput(), utf) { AutoFlush = true }) {
                if (status) { using (var s = new Store()) output.WriteLine(Json.Write(s.Status())); return 0; }
                using (var input = new StreamReader(Console.OpenStandardInput(), utf)) {
                    string line;
                    while ((line = input.ReadLine()) != null) {
                        if (String.IsNullOrWhiteSpace(line)) continue;
                        var response = Handle(line);
                        if (response != null) output.WriteLine(response);
                    }
                }
            }
            return 0;
        }
    }
}
