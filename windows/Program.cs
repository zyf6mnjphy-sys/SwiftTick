using System;
using System.IO;
using System.Linq;
using Obj = System.Collections.Generic.Dictionary<string, object>;

namespace SwiftTick {
    static class Program {
        [STAThread] static int Main(string[] args) {
            try {
                if (args.Contains("--self-test")) { SelfTest(); return 0; }
                if (args.Contains("--mcp") || args.Contains("--status")) return Mcp.Run(args.Contains("--status"));
                if (args.Contains("--show-main")) args = new[] { "--show" };
                return ToolBridge.Run(args, () => new MainForm());
            } catch (Exception e) { Console.Error.WriteLine(e); return 1; }
        }

        static void Assert(bool ok, string step) { if (!ok) throw new Exception(step); }
        static void SelfTest() {
            string root = Path.Combine(Path.GetTempPath(), "SwiftTick-test-" + Guid.NewGuid().ToString("N"));
            Environment.SetEnvironmentVariable("SWIFTTICK_DATA_DIR", root);
            Directory.CreateDirectory(root);
            try {
                var response = Mcp.Handle(@"{""jsonrpc"":""2.0"",""id"":1,""method"":""tools/list""}");
                Assert(response.Contains("create_task") && response.Contains("list_lists"), "MCP schema");
                var task = (Obj)Mcp.Call("create_task", new Obj {
                    {"title","明天 18:00 提交周报 !高 #工作 @公司"}, {"recurrence","weekly"}, {"subtasks",new[] {"校对","发出"}}
                });
                string id = (string)task["id"];
                Assert((string)task["title"] == "提交周报" && (int)task["priority"] == 3 && !(bool)task["isAllDay"], "Quick add");
                Mcp.Call("update_task", new Obj { {"id",id}, {"toggle_subtask_title","校对"} });
                using (var s = new Store()) {
                    var t = s.Query("upcoming", s.FindList("公司").id, "工作").Single();
                    Assert(t.subtasks.First().isCompleted && t.Due == DateTime.Today.AddDays(1).AddHours(18), "Persistence");
                }
                Mcp.Call("complete_task", new Obj { {"id",id} });
                using (var s = new Store()) {
                    var t = s.Get(id);
                    Assert(s.Query("completed").Single().recurrence == null && t.Due == DateTime.Today.AddDays(8).AddHours(18)
                        && t.subtasks.All(x => !x.isCompleted), "Recurrence");
                }
                var rule = new Repeat { frequency = "monthly" };
                var feb = rule.Next(new DateTime(2024,1,31),DateTime.MinValue);
                Assert(feb.Day == 29 && rule.Next(feb,DateTime.MinValue).Day == 31, "Leap year");
                Mcp.Call("delete_task", new Obj { {"id",id} });
                string bad = Path.Combine(root,"tasks","invalid.json");
                File.WriteAllText(bad,"no");
                using (var s = new Store()) {
                    Assert(!s.Query().Any() && s.Warnings.Count == 1 && File.ReadAllText(bad) == "no" &&
                        File.ReadAllText(Path.Combine(root,"tasks",id+".json")).Contains("deletedAt"), "Tombstone");
                }
            } finally { Directory.Delete(root,true); }
        }
    }
}
