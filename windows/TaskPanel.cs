using System;
using System.Collections.Generic;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Windows.Forms;

namespace SwiftTick {
    partial class MainForm {
        static readonly string[] TrayTitles = { "今天", "收集箱", "近 7 天", "全部", "已完成" };
        static readonly string[] TrayViews = { "today", "inbox", "upcoming", "all", "completed" };
        static readonly Color LateColor = Color.FromArgb(255,132,126), SoonColor = Color.FromArgb(255,198,103);
        readonly Todo[][] trayTasks = new Todo[5][];
        int view, offset, due, overdue, open, done;
        bool trayReadError;
        string expanded, nextDeadline;
        const int PageSize = 5;

        // A tray repaint never locks or reads the store. A click rechecks the
        // record's version under the same mutex used by the app and MCP.
        void CacheTray(Store s) {
            var all = s.Query().ToArray();
            trayTasks[3] = all;
            trayTasks[0] = all.Where(t => t.Due < DateTime.Today.AddDays(1)).ToArray();
            trayTasks[1] = all.Where(t => s.Effective(t) == "inbox").ToArray();
            trayTasks[2] = all.Where(t => t.Due < DateTime.Today.AddDays(7)).ToArray();
            trayTasks[4] = s.Query("completed").ToArray();
            open = all.Length;
            overdue = trayTasks[0].Count(t => t.Late);
            due = trayTasks[0].Length - overdue;
            done = trayTasks[4].Count(t => t.completedAt != null && Record.Local(t.completedAt).Date == DateTime.Today);
            var upcoming = all.Where(t => !t.Late && !t.isAllDay && t.dueDate != null).OrderBy(t => t.Due).FirstOrDefault();
            nextDeadline = upcoming == null ? null : When(upcoming);
            if (offset >= trayTasks[view].Length) offset = Math.Max(0, (trayTasks[view].Length-1) / PageSize * PageSize);
            if (expanded != null && !trayTasks[view].Any(t => t.id == expanded)) expanded = null;
            trayReadError = false;
        }

        static string When(Todo t) {
            if (t.dueDate == null) return "";
            DateTime d = t.Due;
            string day = d.Date == DateTime.Today ? "今天" : d.Date == DateTime.Today.AddDays(1) ? "明天" : d.ToString("M/d");
            return day + (t.isAllDay ? "" : " " + d.ToString("HH:mm"));
        }

        void SetView(int selected) { view = selected; expanded = null; offset = 0; }

        void Mutate(Todo shown, Action<Todo> edit) {
            if (!Enabled || trayReadError) return;
            try {
                using (var s = new Store()) {
                    var current = s.Get(shown.id);
                    if (current.updatedAt != shown.updatedAt) throw new IOException("任务已更改，请刷新后重试。");
                    if (edit == null) s.Complete(current,current.status == "completed");
                    else { edit(current); s.Save(current); }
                }
            } finally { Reload(); }
        }
        void AddTrayTask() {
            if (!Enabled) return;
            using (var dialog = new CaptureTask(view == 0,text => CreateFromText(text,view == 0,null)))
                dialog.ShowDialog();
        }
        void EditFromTray(Todo t) {
            if (!Enabled) return;
            using (var dialog = new Editor(t,lists)) dialog.ShowDialog();
            Reload();
        }

        // The hover view deliberately exposes neither task contents nor
        // directory names. The three coloured arcs partition open tasks.
        int SummaryCard(TrayPanel p,int y) {
            int w = p.Width - 32;
            p.Box(16,y,w,106,12,TrayPanel.Surface);
            int[] counts = { overdue, due, open-due-overdue };
            string[] labels = { "已逾期", "今天剩余", "其他待办" };
            Color[] colors = { LateColor, TrayPanel.Accent, Color.FromArgb(155,146,238) };
            float angle = -90;
            using (var pen = new Pen(TrayPanel.Line,6)) p.G.DrawEllipse(pen,34,y+19,68,68);
            for (int i=0; i<3; ++i) {
                if (counts[i] > 0) {
                    float arc = counts[i]*360f/open;
                    using (var pen = new Pen(colors[i],6))
                        p.G.DrawArc(pen,34,y+19,68,68,angle,arc > 359.99f ? 360 : Math.Max(0.5f,arc-3));
                    angle += arc;
                }
                int line = y + 14 + i*26;
                p.Box(123,line+9,7,7,4,colors[i]);
                p.Text(labels[i],139,line,89,24,12,TrayPanel.Muted);
                p.Text(counts[i].ToString(),p.Width-101,line,67,24,14,TrayPanel.Ink,true,2);
            }
            p.Text(open.ToString(),37,y+28,62,29,open >= 1000 ? 16 : 21,TrayPanel.Ink,true,1);
            p.Text("待办",37,y+57,62,19,11,TrayPanel.Muted,false,1);
            return y+115;
        }

        void PaintTray(TrayPanel p) {
            bool issues = trayReadError || warning.Length != 0;
            int y = ToolPanel.Header(p,issues ? "需检查" : DateTime.Now.ToString("M 月 d 日"),issues ? SoonColor : TrayPanel.Accent);
            y = SummaryCard(p,y);
            if (p.Preview) {
                p.Text("今天完成 " + done + " 项",18,y,118,22,12,TrayPanel.Green,true);
                string right = nextDeadline != null ? "下个截止  " + nextDeadline : "近 7 天  " + trayTasks[2].Length + " 项";
                p.Text(right,124,y,p.Width-142,22,12,TrayPanel.Muted,false,2);
                ToolPanel.Footer(p,y+23);
                return;
            }
            if (issues) {
                p.Text(trayReadError ? "无法刷新任务，请检查数据文件夹" : "部分记录未加载，请在主窗口查看详情",
                    18,y,325,23,12,SoonColor);
                y += 28;
            }
            bool add = p.Hit("快速添加",16,y,332,34,() => Guard(AddTrayTask));
            p.Box(16,y,332,34,8,add ? TrayPanel.Hover : Color.FromArgb(43,60,78));
            p.Symbol("\uE710",27,y+9,16,TrayPanel.Accent);
            p.Text("快速添加",52,y,84,34,13,TrayPanel.Accent,true);
            p.Text("今天完成 " + done + " 项",148,y,188,34,12,TrayPanel.Muted,false,2);
            y += 43;
            p.Box(16,y,332,32,8,TrayPanel.Surface);
            for (int i=0;i<5;++i) {
                int index=i, x=18+66*i;
                bool hot=p.Hit(TrayTitles[i],x,y+2,64,28,() => SetView(index),false);
                if (i==view || hot) p.Box(x,y+2,64,28,7,i==view ? TrayPanel.Hover : TrayPanel.Line);
                p.Text(TrayTitles[i],x,y+2,64,28,12,i==view ? TrayPanel.Accent : TrayPanel.Muted,i==view,1);
            }
            y += 39;
            var items = trayTasks[view];
            if (items.Length == 0) {
                p.Symbol("\uE73E",172,y+10,20,TrayPanel.Green);
                p.Text(view==0 ? "今天没有到期的待办" : "这个视图还没有任务",16,y+35,332,24,13,TrayPanel.Muted,false,1);
                y += 76;
            }
            foreach (var t in items.Skip(offset).Take(PageSize)) y = TaskRow(p,t,y);
            if (items.Length > PageSize) {
                p.Text(String.Format("{0}–{1} / {2}", offset+1,Math.Min(items.Length,offset+PageSize),items.Length),
                    19,y,150,26,12,TrayPanel.Muted);
                p.Button("上一页",212,y,65,26,offset == 0 ? null : (Action)(() => { offset -= PageSize; expanded=null; }),false);
                p.Button("下一页",283,y,65,26,offset+PageSize >= items.Length ? null : (Action)(() => { offset += PageSize; expanded=null; }),false);
                y += 34;
            }
            p.Button("刷新",16,y,76,30,() => Guard(Reload),false);
            p.Button("数据文件夹",99,y,120,30,() => Guard(OpenFolder));
            p.Button("MCP 设置",226,y,122,30,() => Guard(() => { ToolBridge.Show(); ShowConfig(); }));
            ToolPanel.Footer(p,y+42);
        }

        int TaskRow(TrayPanel p,Todo t,int y) {
            bool completed = t.status=="completed", selected = t.id == expanded;
            bool circle = p.Hit((completed ? "重新打开 " : "完成 ") + t.title,16,y,35,50,
                () => Guard(() => Mutate(t,null)),false);
            bool row = p.Hit("详情 " + t.title,51,y,297,50,() => expanded = selected ? null : t.id,false);
            if (row || selected) p.Box(16,y,332,49,9,row ? TrayPanel.Hover : TrayPanel.Surface);
            Color color = t.priority == 3 ? LateColor : t.priority == 2 ? SoonColor : t.priority == 1 ? TrayPanel.Accent : TrayPanel.Muted;
            using (var pen = new Pen(circle ? TrayPanel.Ink : completed ? TrayPanel.Green : color,1.8f))
                p.G.DrawEllipse(pen,26,y+16,16,16);
            if (completed) p.Symbol("\uE73E",28,y+18,12,TrayPanel.Green);
            var metadata = new List<string>();
            if (t.isPinned) metadata.Add("置顶");
            if (t.dueDate != null) metadata.Add(When(t));
            if (t.recurrence != null) metadata.Add(Frequencies[Array.IndexOf(Repeat.Names,t.recurrence.frequency)+1]);
            if (t.subtasks.Count>0) metadata.Add("子任务 " + t.subtasks.Count(x=>x.isCompleted) + "/" + t.subtasks.Count);
            var list = lists.Find(f=>f.id==t.listId);
            metadata.Add(list == null ? "收集箱" : list.name);
            p.Text(t.title,53,y+4,259,22,13,completed ? TrayPanel.Muted : TrayPanel.Ink,true);
            p.Text(String.Join("  ·  ",metadata),53,y+26,259,18,11,t.Late ? LateColor : TrayPanel.Muted);
            p.Symbol(selected ? "\uE70E" : "\uE70D",322,y+17,15,TrayPanel.Muted);
            y += 51;
            if (!selected) return y;
            foreach (var step in t.subtasks.Take(6)) {
                bool hot = p.Hit("切换子任务 " + step.title,40,y,303,27,() => Guard(() => Mutate(t,x => {
                    var current = x.subtasks.Single(v=>v.id==step.id); current.isCompleted = !current.isCompleted;
                })),false);
                if (hot) p.Box(40,y,303,27,6,TrayPanel.Hover);
                p.Symbol(step.isCompleted ? "\uE73A" : "\uE739",46,y+6,15,step.isCompleted ? TrayPanel.Green : TrayPanel.Muted);
                p.Text(step.title,72,y,260,27,12,step.isCompleted ? TrayPanel.Muted : TrayPanel.Ink);
                y += 28;
            }
            p.Button("今天",22,y+3,57,26,() => Guard(() => Mutate(t,x=>SetDay(x,0))),false);
            p.Button("明天",85,y+3,57,26,() => Guard(() => Mutate(t,x=>SetDay(x,1))),false);
            p.Button(t.isPinned ? "取消置顶" : "置顶",148,y+3,84,26,() => Guard(() => Mutate(t,x=>x.isPinned = !x.isPinned)),false);
            p.Button("编辑任务",238,y+3,105,26,() => Guard(() => EditFromTray(t)));
            return y+39;
        }

        static void SetDay(Todo t,int days) {
            var time = t.isAllDay || t.dueDate == null ? TimeSpan.Zero : t.Due.TimeOfDay;
            t.dueDate = Record.Stamp(DateTime.Today.AddDays(days).Add(time));
            if (t.recurrence != null) t.recurrence.anchorDay = t.recurrence.anchorMonth = null;
        }

        void CheckTrayActions() {
            if (!ToolBridge.Smoke) throw new InvalidOperationException();
            var task = trayTasks[0].Single();
            Mutate(task,null);
            if (open != 0 || done != 1) throw new InvalidDataException("完成任务失败");
            Mutate(trayTasks[4].Single(),null);
            Mutate(trayTasks[0].Single(),x => SetDay(x,1));
            if (due+overdue != 0 || open != 1 || trayTasks[2].Length != 1) throw new InvalidDataException("日期更新失败");
            CreateFromText("今天 整理旅行清单 #生活",true,null);
            CreateFromText("昨天的会议记录 @公司",true,null);
            CreateFromText("买牛奶",false,null);
        }
    }
}
