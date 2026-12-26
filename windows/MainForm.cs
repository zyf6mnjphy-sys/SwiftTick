using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Windows.Forms;

namespace SwiftTick {
    partial class MainForm : Window {
        static readonly string[] Views={ "all","today","upcoming","overdue","inbox","completed" };
        static readonly string[] Icons={ "\uE8FD","\uE787","\uE8F5","\uE823","\uE896","\uE73E" };
        static readonly string[] Frequencies={ "不重复","每天","工作日","每周","每月","每年" };
        static readonly string[] Priorities={ "无优先级","低优先级","中优先级","高优先级" };
        readonly TextBox quick,search,notes;
        readonly Label summary,hint,heading,count,title,metadata,subheading,stamp,calendar;
        readonly ComboBox sort,tags;
        readonly ListBox rows,nav,steps;
        readonly DeskButton complete,pin;
        readonly Control nothing,overview,inspector,meter;
        readonly Timer timer=new Timer { Interval=5000 };
        List<Folder> lists=new List<Folder>();
        readonly List<int> counts=new List<int>();
        string status="准备就绪", warning="", signature;
        bool loading;

        public MainForm() : base("SwiftTick",1060,650,940,586) {
            var sidebar=Card(Root,14,14,190,622,Down);
            Brand(sidebar,16,16,"SwiftTick");
            LabelAt(sidebar,"智能视图",17,63,90,24,12,true,Desk.Muted);
            Btn(sidebar,"＋ 清单",101,60,74,()=> {
                using (var f=new NewList()) if (f.ShowDialog(this)==DialogResult.OK) Reload();
            },false,TL,29);
            nav=List(sidebar,"智能视图和清单",8,99,174,418,39,Down,DrawNav);
            nav.SelectedIndexChanged+=delegate { RefreshItems(); };
            summary=LabelAt(sidebar,"",16,527,159,30,12,false,Desk.Green,BL);
            summary.Cursor=Cursors.Hand;
            summary.Click+=delegate { Guard(ShowConfig); };
            Btn(sidebar,"设置与 MCP",13,568,164,ShowConfig,false,BL,38);

            heading=LabelAt(Root,"所有待办",229,19,354,38,23,true,null,Across);
            count=LabelAt(Root,"",586,24,120,31,13,false,Desk.Muted,TR);
            count.TextAlign=ContentAlignment.MiddleRight;
            calendar=LabelAt(Root,"",230,61,352,25,12,false,Desk.Muted,Across);
            Btn(Root,"刷新",628,55,78,Reload,false,TR,31);
            LabelAt(Root,"搜索",230,99,42,34,13,false,Desk.Muted);
            search=Field(Root,"搜索待办",274,99,194,"",Across);
            tags=Choice(Root,"按标签筛选",480,103,105,"全部标签"); tags.Anchor=TR;
            sort=Choice(Root,"排序",597,103,109,"智能排序","截止时间","优先级","最近创建"); sort.Anchor=TR;
            search.TextChanged+=delegate { RefreshItems(); };
            tags.SelectedIndexChanged+=delegate { RefreshItems(); };
            sort.SelectedIndexChanged+=delegate { RefreshItems(); };
            quick=Field(Root,"快速添加待办",229,149,377,"",Across,40);
            Btn(Root,"＋ 添加",616,149,90,Add,true,TR,40);
            hint=LabelAt(Root,"明天 18:00 提交周报 !高 #工作 @公司",231,194,473,25,12,false,Desk.Muted,Across);
            quick.TextChanged+=delegate { hint.Text=ParseHint(quick.Text); };
            rows=List(Root,"待办列表",220,230,496,368,64,Stretch,DrawTask);
            rows.FormattingEnabled=true;
            rows.Format+=(s,e)=> { var task=e.ListItem as Todo; if (task!=null) e.Value=task.title; };
            rows.SelectedIndexChanged+=delegate { if (!loading) ShowDetail(); };
            rows.DoubleClick+=delegate { if (rows.PointToClient(Cursor.Position).X>U(40)) Guard(Edit); };
            rows.MouseClick+=(s,e)=> {
                if (e.Button!=MouseButtons.Left || e.X>U(40)) return;
                int index=rows.IndexFromPoint(e.Location);
                if (index<0 || index!=rows.SelectedIndex) return;
                var task=Selected;
                Guard(()=>Mutate(task,null));
            };
            rows.KeyDown+=(s,e)=> {
                if (e.KeyCode==Keys.Enter) { e.SuppressKeyPress=true; Guard(Edit); }
                if (e.KeyCode==Keys.Space) { e.SuppressKeyPress=true; Guard(Complete); }
                if (e.KeyCode==Keys.Delete) { e.SuppressKeyPress=true; Guard(Remove); }
            };
            nothing=Art(Root,220,230,496,368,Stretch,(p,w,h)=> {
                int x=w/2,y=Math.Max(38,h/2-34);
                bool filter=search.TextLength!=0 || tags.SelectedIndex>0;
                p.Box(x-36,y-36,72,72,36,Color.FromArgb(29,78,154,143));
                using (var pen=new Pen(Desk.Green,3)) {
                    pen.StartCap=pen.EndCap=System.Drawing.Drawing2D.LineCap.Round;
                    p.G.DrawLines(pen,new[]{new Point(x-14,y),new Point(x-4,y+11),new Point(x+15,y-11)});
                }
                p.Text(filter ? "没有匹配的待办" : "一切井然有序",0,y+48,w,28,16,Desk.Ink,true,1);
                p.Text(filter ? "换个关键词或清除标签筛选。" : "按 Ctrl + N 写下下一件事。",0,y+78,w,23,13,Desk.Muted,false,1);
            });
            LabelAt(Root,"Ctrl + N  添加   ·   Ctrl + F  搜索   ·   空格  完成",230,605,470,28,12,false,Desk.Muted,BottomRow);

            var right=Card(Root,728,14,318,622,TR|BR);
            overview=Art(right,12,16,294,590,Down,DrawOverview);
            inspector=Add(right,new Panel(),12,13,294,594,Down);
            complete=Btn(inspector,"完成待办",5,0,105,Complete,true);
            pin=Btn(inspector,"置顶",121,0,87,()=>Mutate(Selected,t=>t.isPinned=!t.isPinned));
            Btn(inspector,"删除",217,0,72,Remove).ForeColor=LateColor;
            title=LabelAt(inspector,"",7,47,281,55,19,true);
            metadata=LabelAt(inspector,"",7,101,278,27,12,false,Desk.Muted);
            var schedule=Card(inspector,5,142,284,94);
            schedule.BackColor=Desk.Field;
            stamp=LabelAt(schedule,"",13,6,261,31,13,true,Desk.Accent);
            Btn(schedule,"今天",10,47,78,()=>Mutate(Selected,t=>SetDay(t,0)));
            Btn(schedule,"明天",98,47,78,()=>Mutate(Selected,t=>SetDay(t,1)));
            Btn(schedule,"无日期",186,47,88,()=>Mutate(Selected,t=>t.dueDate=null));
            subheading=LabelAt(inspector,"",7,245,268,28,13,true);
            meter=Art(inspector,7,277,278,8,TL,(p,w,h)=> {
                var t=Selected;
                if (t!=null && t.subtasks.Count>0) ToolPanel.Meter(p,0,0,w,(double)t.subtasks.Count(x=>x.isCompleted)/t.subtasks.Count,Desk.Green);
            });
            steps=List(inspector,"子任务，点击切换完成状态",3,291,286,99,32,TL,(p,i,w,chosen)=> {
                var step=(Step)steps.Items[i];
                p.Symbol(step.isCompleted ? "\uE73A" : "\uE739",5,7,18,step.isCompleted ? Desk.Green : Desk.Muted);
                p.Text(step.title,32,0,w-37,31,13,step.isCompleted ? Desk.Muted : Desk.Ink);
            });
            steps.MouseClick+=(s,e)=> { if (e.Button==MouseButtons.Left && steps.IndexFromPoint(e.Location)>=0) Guard(ToggleStep); };
            steps.KeyDown+=(s,e)=> { if (e.KeyCode==Keys.Space) { e.SuppressKeyPress=true; Guard(ToggleStep); } };
            LabelAt(inspector,"备注",7,394,275,25,13,true);
            notes=Field(inspector,"备注",5,424,284,"",Down,121,true,true);
            Btn(inspector,"编辑任务",5,558,284,Edit,false,BL,36);
            quick.KeyDown += (s,e) => { if (e.KeyCode == Keys.Enter) { e.SuppressKeyPress = true; Guard(Add); } };
            KeyPreview = true;
            KeyDown += (s,e) => {
                if (e.Control && e.KeyCode == Keys.N) { e.SuppressKeyPress = true; quick.Focus(); }
                if (e.Control && e.KeyCode == Keys.F) { e.SuppressKeyPress = true; search.Focus(); }
                if (e.KeyCode == Keys.F5) Guard(Reload);
            };
            ToolBridge.PaintTray = PaintTray;
            ToolBridge.Status = () => status;
            ToolBridge.Action = cmd => { if (cmd == "add") FocusAdd(); else if (cmd == "refresh") Guard(Reload); };
            timer.Tick += delegate {
                if (!Enabled) return;
                try { if (Signature() != signature) Reload(); }
                catch (Exception e) { summary.ForeColor=LateColor; summary.Text = "读取失败 · " + e.Message; signature = null; trayReadError = true; }
            };
            FormClosed += delegate { timer.Dispose(); };
            if (ToolBridge.Smoke) {
                Environment.SetEnvironmentVariable("SWIFTTICK_DATA_DIR", Path.Combine(ToolBridge.DataDir,"Data"));
                quick.Text = "今天 18:00 提交周报 !高 #工作 @公司"; Add();
                if (rows.Items.Count != 1) throw new InvalidDataException("任务加载失败");
                CheckTrayActions();
            }
            Reload(); Desk.Apply(this); timer.Start();
            Shown+=delegate { quick.Focus(); };
        }
        static Color Tone(Todo t) {
            return t.status=="completed" ? Desk.Green : t.Late || t.priority==3 ? LateColor :
                t.priority==2 ? SoonColor : t.priority==1 ? Desk.Accent : Desk.Muted;
        }
        void DrawNav(TrayPanel p,int index,int w,bool selected) {
            var f=nav.Items[index] as Folder;
            if (f==null) p.Symbol(Icons[index],8,9,20,index==3 ? LateColor : index==1 ? SoonColor : Desk.Accent);
            else {
                Color color=Desk.Accent;
                if (f.color!=null && System.Text.RegularExpressions.Regex.IsMatch(f.color,"^#[a-fA-F0-9]{6}$"))
                    color=ColorTranslator.FromHtml(f.color);
                p.Box(13,14,10,10,5,color);
            }
            p.Text(nav.Items[index].ToString(),37,0,w-82,37,13,Desk.Ink,selected);
            if (index<counts.Count) p.Text(counts[index].ToString(),w-45,0,34,37,12,selected ? Desk.Accent : Desk.Muted,false,2);
        }
        void DrawTask(TrayPanel p,int index,int w,bool selected) {
            var t=(Todo)rows.Items[index];
            bool finished=t.status=="completed";
            using (var pen=new Pen(Tone(t),1.7f)) p.G.DrawEllipse(pen,13,20,19,19);
            if (finished) p.Symbol("\uE73E",15,22,15,Desk.Green);
            if (t.isPinned) p.Symbol("\uE718",w-34,12,20,Desk.Accent);
            p.Text(t.title,46,6,w-84,25,14,finished ? Desk.Muted : Desk.Ink,true);
            var info=new List<string>();
            var f=lists.Find(x=>x.id==t.listId);
            info.Add(f==null ? "收集箱" : f.name);
            if (t.recurrence!=null) info.Add(Frequencies[Array.IndexOf(Repeat.Names,t.recurrence.frequency)+1]);
            if (t.subtasks.Any()) info.Add(t.subtasks.Count(x=>x.isCompleted)+"/"+t.subtasks.Count);
            info.AddRange(t.tags.Select(x=>"#"+x));
            p.Text(String.Join("  ·  ",info),46,31,w-170,23,12,Desk.Muted);
            p.Text(When(t),w-122,31,108,23,12,t.Late ? LateColor : Desk.Accent,false,2);
            if (!selected) p.Rule(45,62,w-57);
        }
        void DrawOverview(TrayPanel p,int w,int h) {
            p.Text("待办概览",12,0,w-24,33,16,Desk.Ink,true);
            int[] n={overdue,due,open-overdue-due};
            Color[] color={LateColor,Desk.Accent,Color.FromArgb(155,146,238)};
            string[] labels={"已逾期","今天剩余","其他待办"};
            int cx=w/2;
            using (var pen=new Pen(Desk.Rim,12)) p.G.DrawEllipse(pen,cx-72,67,144,144);
            float start=-90;
            for (int i=0;i<3;i++) {
                if (n[i]>0) {
                    float arc=360f*n[i]/open;
                    using (var pen=new Pen(color[i],12)) p.G.DrawArc(pen,cx-72,67,144,144,start,n[i]==open ? 360 : Math.Max(0.5f,arc-3));
                    start+=arc;
                }
                int y=245+i*37;
                p.Box(22,y+12,9,9,5,color[i]);
                p.Text(labels[i],43,y,160,32,14,Desk.Muted);
                p.Text(n[i].ToString(),w-87,y,62,32,16,Desk.Ink,true,2);
            }
            p.Text(open.ToString(),0,101,w,45,33,Desk.Ink,true,1);
            p.Text("待办",0,147,w,22,13,Desk.Muted,false,1);
            p.Rule(18,368,w-36);
            p.Text("今天已完成 "+done+" 项",0,386,w,26,14,Desk.Green,true,1);
            p.Text(nextDeadline==null ? "选择待办，查看详情与子任务" : "下个截止时间  "+nextDeadline,0,420,w,23,12,Desk.Muted,false,1);
        }
        internal static string ParseHint(string value) {
            if (String.IsNullOrWhiteSpace(value)) return "例如  明天 18:00 提交周报 !高 #工作 @公司";
            try {
                string name;
                var t=QuickAdd.Parse(value,out name);
                var parts=new List<string>();
                if (t.dueDate!=null) parts.Add(When(t));
                if (t.priority>0) parts.Add(Priorities[t.priority]);
                if (t.recurrence!=null) parts.Add(Frequencies[Array.IndexOf(Repeat.Names,t.recurrence.frequency)+1]);
                if (name!=null) parts.Add("@"+name);
                parts.AddRange(t.tags.Select(x=>"#"+x));
                return parts.Count==0 ? "按回车添加任务" : String.Join("  ·  ",parts);
            } catch (ArgumentException ex) { return ex.Message; }
        }
        void ShowConfig() {
            using (var f=new Preferences(warning,OpenFolder,Reload)) f.ShowDialog(this);
        }
        Todo Selected { get { return rows.SelectedItem as Todo; } }
        void ShowDetail() {
            var t=Selected;
            inspector.Visible=t!=null; overview.Visible=t==null;
            overview.Invalidate();
            if (t==null) return;
            title.Text=t.title;
            metadata.Text=Priorities[t.priority]+(t.tags.Count==0 ? "" : "  ·  "+String.Join("  ",t.tags.Select(x=>"#"+x)));
            metadata.ForeColor=Tone(t);
            stamp.Text=(t.dueDate==null ? "未设截止日期" : When(t))+(t.recurrence==null ? "" : "   ·   "+Frequencies[Array.IndexOf(Repeat.Names,t.recurrence.frequency)+1]);
            stamp.ForeColor=t.Late ? LateColor : Desk.Accent;
            complete.Text=t.status=="completed" ? "重新打开" : "完成待办";
            pin.Text=t.isPinned ? "取消置顶" : "置顶";
            subheading.Text=t.subtasks.Count==0 ? "暂无子任务" : "子任务     "+t.subtasks.Count(x=>x.isCompleted)+" / "+t.subtasks.Count;
            meter.Invalidate();
            steps.Items.Clear(); steps.Items.AddRange(t.subtasks.ToArray());
            notes.Text=t.notes.Length==0 ? "暂无备注" : t.notes.Replace("\r\n","\n").Replace("\n","\r\n");
        }
        void Complete() { if (Selected!=null) Mutate(Selected,null); }
        void ToggleStep() {
            var step=steps.SelectedItem as Step;
            if (step==null || Selected==null) return;
            Mutate(Selected,t=> {
                var current=t.subtasks.Single(x=>x.id==step.id);
                current.isCompleted=!current.isCompleted;
            });
            for (int i=0;i<steps.Items.Count;i++) if (((Step)steps.Items[i]).id==step.id) steps.SelectedIndex=i;
        }
        void Remove() {
            var task=Selected;
            if (task==null || MessageBox.Show(this,"永久删除此任务？\r\n"+task.title,"SwiftTick",
                MessageBoxButtons.YesNo,MessageBoxIcon.Warning,MessageBoxDefaultButton.Button2)!=DialogResult.Yes) return;
            using (var s=new Store()) {
                var current=s.Get(task.id);
                if (current.updatedAt!=task.updatedAt) throw new IOException("任务已更改，请刷新。");
                s.Delete(current);
            }
            Reload();
        }
        void FocusAdd() { ToolBridge.Show(); quick.Focus(); }
        void OpenFolder() { Process.Start("explorer.exe","\"" + Store.Root + "\""); }
        void Add() {
            if (String.IsNullOrWhiteSpace(quick.Text)) return;
            CreateFromText(quick.Text, nav.SelectedIndex == 1, nav.SelectedItem as Folder);
            quick.Clear();
        }
        void CreateFromText(string text, bool today, Folder folder) {
            string name;
            var t = QuickAdd.Parse(text,out name);
            using (var s = new Store()) {
                if (name != null) t.listId = (s.FindList(name) ?? s.AddList(name)).id;
                else if (folder != null) t.listId = folder.id;
                if (today && t.dueDate == null) t.dueDate = Record.Stamp(DateTime.Today);
                s.Save(t,true);
            }
            Reload();
            hint.Text = "已添加到 " + lists.Find(x => x.id == t.listId).name + "  ·  " + t.title;
        }
        void Edit() {
            if (Selected == null) return;
            using (var f = new Editor(Selected, lists)) f.ShowDialog(this);
            Reload();
        }
        string Signature() {
            return DateTime.Now.ToString("yyyyMMddHHmm") + String.Join(";",new[]{"tasks","lists"}.SelectMany(x =>
                new DirectoryInfo(Path.Combine(Store.Root,x)).GetFiles("*.json")).Select(f => f.Name + f.LastWriteTimeUtc.Ticks));
        }
        void RefreshItems() { if (!loading) Guard(Reload); }
        void Reload() {
            loading = true;
            try {
                using (var s = new Store()) {
                    string selected = Selected == null ? "" : Selected.id;
                    int index = Math.Max(0,nav.SelectedIndex);
                    var folder = nav.SelectedItem as Folder;
                    var tag = tags.SelectedIndex <= 0 ? null : tags.Text;
                    lists = s.Lists.OrderBy(x => x.id == "inbox" ? -1 : x.sortOrder).ToList();
                    nav.BeginUpdate(); tags.BeginUpdate(); rows.BeginUpdate();
                    try {
                        CacheTray(s);
                        nav.Items.Clear(); counts.Clear();
                        nav.Items.AddRange(new[] { "所有待办","今天","最近 7 天","已过期","收集箱","已完成" });
                        counts.AddRange(new[]{open,due+overdue,trayTasks[2].Length,overdue,trayTasks[1].Length,trayTasks[4].Length});
                        var totals=trayTasks[3].ToLookup(x=>x.listId);
                        foreach (var f in lists.Where(x=>x.id!="inbox")) {
                            nav.Items.Add(f); counts.Add(totals[f.id].Count());
                        }
                        if (folder!=null) index=nav.Items.IndexOf(lists.Find(x=>x.id==folder.id) ?? lists[0]);
                        nav.SelectedIndex=index<0 ? 0 : index;
                        tags.Items.Clear(); tags.Items.Add("全部标签");
                        tags.Items.AddRange(s.Tasks.SelectMany(x=>x.tags).Distinct().OrderBy(x=>x).ToArray());
                        tags.SelectedIndex=tag!=null && tags.Items.Contains(tag) ? tags.Items.IndexOf(tag) : 0;
                        rows.Items.Clear();
                        folder=nav.SelectedItem as Folder;
                        foreach (var t in s.Query(folder==null ? Views[nav.SelectedIndex] : "all",folder==null ? null : folder.id,
                            tags.SelectedIndex==0 ? null : tag,null,search.Text,false,sort.SelectedIndex)) {
                            rows.Items.Add(t);
                            if (t.id==selected) rows.SelectedItem=t;
                        }
                        rows.Visible=rows.Items.Count!=0; nothing.Visible=rows.Items.Count==0;
                        nothing.Invalidate();
                        heading.Text=nav.SelectedItem.ToString(); count.Text=rows.Items.Count+" 项";
                        calendar.Text=DateTime.Today.ToString("M 月 d 日   dddd",System.Globalization.CultureInfo.GetCultureInfo("zh-CN"))+
                            "   ·   今天完成 "+done+" 项";
                        status=String.Format("今天及逾期 {0} · 待办 {1}",due+overdue,open);
                        warning=String.Join("\r\n",s.Warnings);
                        summary.ForeColor=warning.Length==0 ? Desk.Green : SoonColor;
                        summary.Text=warning.Length==0 ? "●  本地数据已加载" : "●  部分记录需检查";
                        signature=Signature();
                        ShowDetail();
                    } finally { rows.EndUpdate(); nav.EndUpdate(); tags.EndUpdate(); }
                }
            } finally { loading=false; }
        }
    }
}
