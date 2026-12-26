using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text.RegularExpressions;
using System.Web.Script.Serialization;

namespace SwiftTick {
    public class Record {
        public string id = Guid.NewGuid().ToString().ToUpperInvariant();
        public string createdAt = Stamp(DateTime.Now), updatedAt = Stamp(DateTime.Now), deletedAt;
        public double sortOrder;
        public static string Stamp(DateTime d) {
            return d.ToUniversalTime().ToString("yyyy-MM-dd'T'HH:mm:ss.fff'Z'", CultureInfo.InvariantCulture);
        }
        public static DateTime Local(string s) {
            return DateTimeOffset.Parse(s, CultureInfo.InvariantCulture, DateTimeStyles.None).LocalDateTime;
        }
        public void Touch() {
            DateTime old = Local(updatedAt), now = DateTime.Now;
            updatedAt = Stamp(now > old.AddMilliseconds(1) ? now : old.AddMilliseconds(1));
        }
    }

    public class Folder : Record {
        public string name, color = "#5B72F2", icon = "list.bullet";
        public override string ToString() { return name; }
    }

    public class Step {
        public string id = Guid.NewGuid().ToString().ToUpperInvariant(), title;
        public bool isCompleted;
        public int sortOrder;
        public override string ToString() { return title; }
    }

    public class Repeat {
        public static readonly string[] Names = { "daily", "weekdays", "weekly", "monthly", "yearly" };
        public string frequency;
        public int interval = 1;
        public int? anchorDay, anchorMonth;
        public void Validate() {
            if (!Names.Contains(frequency) || interval < 1 || interval > 1000 ||
                anchorDay < 1 || anchorDay > 31 || anchorMonth < 1 || anchorMonth > 12)
                throw new ArgumentException("无效的重复规则");
        }
        public static bool Weekend(DateTime date) {
            return date.DayOfWeek == DayOfWeek.Sunday || date.DayOfWeek == DayOfWeek.Saturday;
        }
        public DateTime Next(DateTime date, DateTime threshold) {
            Validate();
            if (frequency == "monthly" || frequency == "yearly") {
                anchorDay = anchorDay ?? date.Day;
                anchorMonth = anchorMonth ?? date.Month;
            }
            do {
                switch (frequency) {
                    case "daily": date = date.AddDays(interval); break;
                    case "weekly": date = date.AddDays(7 * interval); break;
                    case "weekdays":
                        for (int i = 0; i < interval; ++i)
                            do { date = date.AddDays(1); } while (Weekend(date));
                        break;
                    default:
                        var first = date.AddDays(1 - date.Day);
                        var next = frequency == "monthly" ? first.AddMonths(interval)
                            : first.AddYears(interval).AddMonths(anchorMonth.Value - date.Month);
                        date = next.AddDays(Math.Min(anchorDay.Value, DateTime.DaysInMonth(next.Year, next.Month)) - 1);
                        break;
                }
            } while (date <= threshold);
            return date;
        }
    }

    public class Todo : Record {
        public string title, notes = "", listId = "inbox", status = "open", dueDate, completedAt;
        public int priority;
        public bool isAllDay = true, isPinned;
        public Repeat recurrence;
        public List<string> tags = new List<string>();
        public List<Step> subtasks = new List<Step>();
        [ScriptIgnore] public DateTime Due { get { return dueDate == null ? DateTime.MaxValue : Local(dueDate); } }
        [ScriptIgnore] public bool Late { get { return status == "open" && Due < (isAllDay ? DateTime.Today : DateTime.Now); } }
        public void Validate() {
            title = (title ?? "").Trim();
            if (title.Length == 0 || title.Length > 10000 || priority < 0 || priority > 3 ||
                (status != "open" && status != "completed") || notes == null || String.IsNullOrEmpty(listId))
                throw new ArgumentException("请检查任务标题、优先级及状态");
            if (recurrence != null) recurrence.Validate();
            if (dueDate != null) Local(dueDate);
            if (completedAt != null) Local(completedAt);
            if (subtasks.Any(x => String.IsNullOrWhiteSpace(x.title) || String.IsNullOrEmpty(x.id)) ||
                subtasks.Select(x => x.id).Distinct().Count() != subtasks.Count)
                throw new ArgumentException("子任务标题不能为空，ID 不可重复");
            tags = tags.Select(x => x.Trim().Trim('#')).Where(x => x.Length > 0).Distinct(StringComparer.OrdinalIgnoreCase).ToList();
        }
    }

    static class QuickAdd {
        const string DayPattern = @"(?<![\d-])(?:\d{4}-)?\d{2}-\d{2}(?![\d-])|下?(?:周|星期)[一二三四五六日天]|今天|今日|明天|明日|后天|\b(?:today|tomorrow)\b";
        static DateTime Day(string day) {
            var today = DateTime.Today;
            switch(day.ToLowerInvariant()) {
                case "today": case "今天": case "今日": return today;
                case "tomorrow": case "明天": case "明日": return today.AddDays(1);
                case "后天": return today.AddDays(2);
            }
            if (Regex.IsMatch(day, @"^下?(?:周|星期)[一二三四五六日天]$")) {
                int offset = "一二三四五六日天".IndexOf(day.Last()) % 7 - ((int)today.DayOfWeek + 6) % 7;
                return today.AddDays(day.StartsWith("下") ? 7 + offset : (offset + 7) % 7);
            }
            DateTime d = DateTime.ParseExact(day, day.Length == 5 ? "MM-dd" : "yyyy-MM-dd", CultureInfo.InvariantCulture);
            return day.Length == 5 && d < today ? d.AddYears(1) : d;
        }
        static TimeSpan Clock(string time) {
            return DateTime.ParseExact(time, "H:mm", CultureInfo.InvariantCulture).TimeOfDay;
        }
        public static void SetDate(Todo t, string value) {
            if (Regex.IsMatch(value, @"^\d{4}-\d\d-\d\dT.+(?:Z|[+-]\d\d:\d\d)$")) {
                t.dueDate = Record.Stamp(Record.Local(value));
                t.isAllDay = false;
                return;
            }
            var parts = Regex.Split(value.Trim(), @"\s+");
            if (parts.Length > 2) throw new FormatException("无效的截止时间");
            t.isAllDay = parts.Length == 1;
            t.dueDate = Record.Stamp(Day(parts[0]).Add(t.isAllDay ? TimeSpan.Zero : Clock(parts[1])));
        }

        public static Todo Parse(string input, out string listName) {
            var t = new Todo();
            string folder = null, text = input;
            DateTime? day = null;
            TimeSpan? time = null;
            Action<string, Action<string>> take = (pattern, apply) => {
                var m = Regex.Match(text, pattern, RegexOptions.IgnoreCase);
                if (!m.Success) return;
                try { apply(m.Value); } catch (FormatException) { return; }
                text = text.Remove(m.Index, m.Length).Insert(m.Index, " ");
            };
            text = Regex.Replace(text, @"[#＃]([\p{L}\p{N}_-]+)", m => { t.tags.Add(m.Groups[1].Value); return " "; });
            take(@"(?<![\w.])[@＠][^\s#@!，,。;；]+", x => folder = x.Substring(1));
            take(@"(?:![高中低123]|!{1,3})(?=$|[\s#@，,。;；])", x =>
                t.priority = x == "!高" || x == "!3" || x == "!!!" ? 3 : x == "!中" || x == "!2" || x == "!!" ? 2 : 1);
            take(@"每周[一二三四五六日天]|每个工作日|每工作日|工作日|每天|每日|每周|每月|每年|\b(?:every weekday|every day|daily|weekly|monthly|yearly)\b", x => {
                if (x.Length == 3 && x.StartsWith("每周")) { day = Day(x.Substring(1)); x = "每周"; }
                var f = x.ToLowerInvariant();
                t.recurrence = new Repeat { frequency = f.EndsWith("工作日") || f == "every weekday" ? "weekdays" :
                    f == "每周" || f == "weekly" ? "weekly" : f == "每月" || f == "monthly" ? "monthly" :
                    f == "每年" || f == "yearly" ? "yearly" : "daily" };
            });
            take(DayPattern, x => day = Day(x));
            take(@"(?<![\d:])\d{1,2}:\d\d(?![\d:])", x => time = Clock(x));
            if (day == null && t.recurrence != null) {
                day = DateTime.Today;
                while (t.recurrence.frequency == "weekdays" && Repeat.Weekend(day.Value)) day = day.Value.AddDays(1);
            }
            if (day != null || time != null) t.dueDate = Record.Stamp((day ?? DateTime.Today).Add(time ?? TimeSpan.Zero));
            t.isAllDay = time == null;
            listName = folder;
            t.title = Regex.Replace(text, @"\s+", " ").Trim();
            if (t.title.Length == 0) t.title = input.Trim();
            t.Validate();
            return t;
        }
    }
}
