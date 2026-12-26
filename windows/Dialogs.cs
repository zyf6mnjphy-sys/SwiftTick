using System;
using System.Collections.Generic;
using System.Drawing;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Windows.Forms;

namespace SwiftTick {
    sealed class CaptureTask : Window {
        internal CaptureTask(bool today,Action<string> save) : base("快速添加",490,212) {
            Brand(Root,20,19,"快速添加");
            LabelAt(Root,today ? "未指定日期时设为今天" : "默认放入收集箱",257,22,209,29,12,false,Desk.Muted).TextAlign=ContentAlignment.MiddleRight;
            var input=Field(Root,"待办内容",20,72,450,"",TL,40);
            var hint=LabelAt(Root,MainForm.ParseHint(""),22,117,445,27,12,false,Desk.Accent);
            input.TextChanged+=delegate { hint.Text=MainForm.ParseHint(input.Text); };
            CancelAt(284,158);
            AcceptButton=Btn(Root,"添加",380,158,90,()=> {
                if (String.IsNullOrWhiteSpace(input.Text)) { input.Focus(); return; }
                save(input.Text);
                DialogResult=DialogResult.OK;
            },true);
            Shown+=delegate { input.Focus(); };
            Desk.Apply(this);
        }
    }

    sealed class Preferences : Window {
        internal Preferences(string warning,Action reveal,Action reload) : base("SwiftTick 设置",574,554) {
            Brand(Root,22,18,"设置与 MCP");
            var storage=Card(Root,20,71,534,175);
            LabelAt(storage,"任务数据",17,10,170,32,16,true);
            LabelAt(storage,warning.Length==0 ? "●  已加载" : "●  部分记录需检查",235,14,280,25,12,false,
                warning.Length==0 ? Desk.Green : Color.Orange).TextAlign=ContentAlignment.MiddleRight;
            Field(storage,"本地任务目录",17,50,500,Store.Root,TL,34,false,true);
            LabelAt(storage,"每 5 秒检查本地文件变化。跨设备同步由你选择的同步客户端管理。",17,86,506,30,12,false,Desk.Muted);
            Btn(storage,"打开数据文件夹",17,123,142,reveal);
            Btn(storage,"立即刷新",170,123,105,()=>{ reload(); Close(); });
            if (warning.Length!=0) Btn(storage,"查看警告",387,123,130,()=>MessageBox.Show(this,warning,"SwiftTick"));
            var app=Card(Root,20,260,534,226);
            LabelAt(app,"连接 AI 助手",17,10,183,32,16,true);
            LabelAt(app,"MCP    /    stdio    /    8 个工具",266,12,249,28,12,false,Desk.Accent).TextAlign=ContentAlignment.MiddleRight;
            var config="{\r\n  \"mcpServers\": {\r\n    \"swifttick\": {\r\n      \"command\": "+Json.Write(Application.ExecutablePath)+
                ",\r\n      \"args\": [\"--mcp\"]\r\n    }\r\n  }\r\n}";
            Field(app,"MCP JSON 配置",17,49,500,config,TL,120,true,true);
            var notice=LabelAt(app,"使用同一任务库，仅连接可信客户端。",17,177,308,32,12,false,Desk.Muted);
            Btn(app,"复制 JSON 配置",356,177,160,()=> {
                Clipboard.SetText(config);
                notice.Text="配置已复制到剪贴板"; notice.ForeColor=Desk.Green;
            },true);
            CancelAt(468,502,"关闭"); ActiveControl=(Control)CancelButton;
            Desk.Apply(this);
        }
    }

    sealed class NewList : Window {
        readonly string[] palette={"#5B72F2","#3795DF","#3BA78A","#E7AA3E","#EE7B54","#E16683","#A175D2","#7D8793"};
        public NewList() : base("新建清单",424,257) {
            Brand(Root,22,18,"新建清单");
            var name=Field(Root,"清单名称",22,69,380);
            LabelAt(Root,"清单颜色",22,109,270,24,12,false,Desk.Muted);
            var chosen=ColorTranslator.FromHtml(palette[0]);
            var swatches=new List<Button>();
            Action<Color> select=value=> {
                chosen=value;
                foreach (var b in swatches) b.Text=b.BackColor.ToArgb()==value.ToArgb() ? "✓" : "";
            };
            for (int i=0;i<palette.Length;i++) {
                var shade=ColorTranslator.FromHtml(palette[i]);
                var b=Btn(Root,"",22+i*37,138,31,()=>select(shade),false,TL,31);
                b.BackColor=shade; b.AccessibleName=palette[i]; swatches.Add(b);
            }
            var custom=Btn(Root,"自定义",322,138,80,()=> {
                using (var d=new ColorDialog { Color=chosen, FullOpen=true }) if (d.ShowDialog(this)==DialogResult.OK) select(d.Color);
            },false,TL,31);
            custom.Click+=delegate { custom.BackColor=chosen; custom.ForeColor=chosen.GetBrightness()>.62f ? Color.Black : Color.White; };
            CancelAt(215,201);
            AcceptButton=Btn(Root,"新建",311,201,91,()=> {
                using (var s=new Store()) s.AddList(name.Text,"#"+(chosen.ToArgb()&0xffffff).ToString("X6"));
                DialogResult=DialogResult.OK;
            },true);
            Desk.Apply(this);
            for (int i=0;i<swatches.Count;i++) swatches[i].BackColor=ColorTranslator.FromHtml(palette[i]);
            select(chosen); Shown+=delegate { name.Focus(); };
        }
    }

    sealed class CalendarPopup : Window {
        internal DateTime Chosen { get; private set; }
        public CalendarPopup(DateTime initial) : base("选择日期",330,381) {
            var month=initial.Date.AddDays(1-initial.Day);
            var caption=LabelAt(Root,"",75,17,180,34,16,true);
            caption.TextAlign=ContentAlignment.MiddleCenter;
            var dates=new DeskButton[42];
            Action update=()=> {
                caption.Text=month.ToString("yyyy 年 M 月");
                int first=((int)month.DayOfWeek+6)%7;
                for (int i=0;i<42;++i) {
                    var button=dates[i];
                    int day=i-first+1;
                    button.Visible=day>0 && day<=DateTime.DaysInMonth(month.Year,month.Month);
                    button.Text=day.ToString();
                    button.BackColor=initial.Year==month.Year && initial.Month==month.Month && initial.Day==day ? Desk.Blue : Desk.Card;
                }
            };
            Btn(Root,"‹",16,17,49,()=>{ month=month.AddMonths(-1); update(); }).AccessibleName="上个月";
            Btn(Root,"›",265,17,49,()=>{ month=month.AddMonths(1); update(); }).AccessibleName="下个月";
            for (int i=0;i<7;i++) LabelAt(Root,"一二三四五六日"[i].ToString(),17+i*43,59,38,28,12,false,Desk.Muted).TextAlign=ContentAlignment.MiddleCenter;
            for (int i=0;i<42;i++) {
                int index=i;
                dates[i]=Btn(Root,"",17+i%7*43,91+i/7*39,38,()=> {
                    Chosen=month.AddDays(Int32.Parse(dates[index].Text)-1); DialogResult=DialogResult.OK;
                });
            }
            update();
            CancelAt(227,329);
            Btn(Root,"今天",17,329,88,()=>{ Chosen=DateTime.Today; DialogResult=DialogResult.OK; });
            Desk.Apply(this);
        }
    }

    sealed class Editor : Window {
        public Editor(Todo original,List<Folder> folders) : base("编辑任务",686,630) {
            var t=Json.Read<Todo>(Json.Write(original));
            Brand(Root,22,16,"编辑任务");
            var pinned=Toggle(Root,"置顶",t.isPinned,564,18,99);
            var title=Field(Root,"任务标题",22,65,642,t.title,TL,40);
            var plan=Card(Root,22,120,642,212);
            LabelAt(plan,"清单",15,10,76,30,12,false,Desk.Muted);
            var folder=Choice(plan,"清单",78,13,213);
            folder.Items.AddRange(folders.ToArray());
            folder.SelectedIndex=Math.Max(0,folders.FindIndex(x=>x.id==t.listId));
            LabelAt(plan,"优先级",331,10,80,30,12,false,Desk.Muted);
            var priority=Choice(plan,"优先级",423,13,202,"无优先级","低","中","高"); priority.SelectedIndex=t.priority;
            LabelAt(plan,"截止",15,56,60,30,12,false,Desk.Muted);
            var date=Field(plan,"日期 yyyy-MM-dd",78,53,124,t.dueDate==null ? "" : t.Due.ToString("yyyy-MM-dd"));
            var clock=Field(plan,"时间 HH:mm",211,53,80,t.dueDate==null ? "09:00" : t.Due.ToString("HH:mm"));
            var allDay=Toggle(plan,"全天",t.isAllDay,329,54,94);
            Action setTime=()=>{ clock.Enabled=!allDay.Checked; };
            allDay.CheckedChanged+=delegate { setTime(); }; setTime();
            Btn(plan,"日历",426,53,90,()=> {
                DateTime current;
                if (!DateTime.TryParse(date.Text,out current)) current=DateTime.Today;
                using (var calendar=new CalendarPopup(current)) if (calendar.ShowDialog(this)==DialogResult.OK) date.Text=calendar.Chosen.ToString("yyyy-MM-dd");
            });
            Btn(plan,"无日期",525,53,99,()=>date.Clear());
            LabelAt(plan,"重复",15,107,65,30,12,false,Desk.Muted);
            var repeat=Choice(plan,"重复",78,108,213,"不重复","每天","工作日","每周","每月","每年");
            LabelAt(plan,"间隔",331,107,74,30,12,false,Desk.Muted);
            var interval=Field(plan,"间隔 1 至 1000",423,104,89,t.recurrence==null ? "1" : t.recurrence.interval.ToString());
            var unit=LabelAt(plan,"",526,107,95,28,12,false,Desk.Muted);
            Action frequency=()=>{ interval.Enabled=repeat.SelectedIndex!=0; unit.Text=new[]{"","天","工作日","周","月","年"}[repeat.SelectedIndex]; };
            repeat.SelectedIndexChanged+=delegate { frequency(); };
            if (t.recurrence!=null) repeat.SelectedIndex=Array.IndexOf(Repeat.Names,t.recurrence.frequency)+1;
            frequency();
            LabelAt(plan,"标签",15,158,60,30,12,false,Desk.Muted);
            var tags=Field(plan,"标签",78,155,435,String.Join(", ",t.tags));
            LabelAt(plan,"用逗号分隔",525,156,100,32,12,false,Desk.Muted);
            LabelAt(Root,"备注",22,344,307,27,14,true);
            LabelAt(Root,"子任务",353,344,90,27,14,true);
            LabelAt(Root,"单击勾选，双击右侧文字重命名",439,344,227,27,11,false,Desk.Muted);
            var notes=Field(Root,"备注",22,378,311,t.notes.Replace("\r\n","\n").Replace("\n","\r\n"),TL,174,true);
            var items=t.subtasks;
            var steps=List(Root,"子任务",352,378,312,124,30,TL,(p,i,w,selected)=> {
                var step=items[i];
                p.Symbol(step.isCompleted ? "\uE73A" : "\uE739",5,6,18,step.isCompleted ? Desk.Green : Desk.Muted);
                p.Text(step.title,31,0,w-37,28,13,step.isCompleted ? Desk.Muted : Desk.Ink);
            });
            steps.Items.AddRange(items.ToArray());
            var add=Field(Root,"新子任务",352,518,164);
            Step editing=null;
            Action append=()=> {
                if (String.IsNullOrWhiteSpace(add.Text)) return;
                if (editing==null) {
                    var item=new Step { title=add.Text.Trim() };
                    items.Add(item); steps.Items.Add(item);
                } else { editing.title=add.Text.Trim(); editing=null; steps.Invalidate(); }
                add.Clear();
            };
            Action toggle=()=> {
                if (steps.SelectedIndex<0) return;
                var step=items[steps.SelectedIndex]; step.isCompleted=!step.isCompleted; steps.Invalidate();
            };
            steps.MouseClick+=(s,e)=>{ if (e.Button==MouseButtons.Left && e.X<=U(30) && steps.IndexFromPoint(e.Location)>=0) toggle(); };
            steps.MouseDoubleClick+=(s,e)=> {
                if (e.X<=U(30) || steps.IndexFromPoint(e.Location)<0) return;
                editing=(Step)steps.SelectedItem; add.Text=editing.title; add.Focus(); add.SelectAll();
            };
            steps.KeyDown+=(s,e)=> { if (e.KeyCode==Keys.Space) { e.SuppressKeyPress=true; toggle(); } };
            add.KeyDown+=(s,e)=> { if (e.KeyCode==Keys.Enter) { e.SuppressKeyPress=true; append(); } };
            Btn(Root,"确定",524,518,65,append);
            Btn(Root,"移除",597,518,67,()=> {
                if (steps.SelectedIndex<0) return;
                if (editing==steps.SelectedItem) { editing=null; add.Clear(); }
                int i=steps.SelectedIndex;
                steps.Items.RemoveAt(i); items.RemoveAt(i);
            });
            LabelAt(Root,"上次更新  "+Record.Local(t.updatedAt).ToString("yyyy-MM-dd HH:mm"),22,574,310,31,12,false,Desk.Muted);
            CancelAt(472,574);
            Btn(Root,"保存",568,574,96,()=> {
                append();
                t.title=title.Text; t.notes=notes.Text.Replace("\r\n","\n");
                t.priority=priority.SelectedIndex; t.listId=((Folder)folder.SelectedItem).id; t.isPinned=pinned.Checked;
                t.isAllDay=allDay.Checked;
                DateTime d;
                if (String.IsNullOrWhiteSpace(date.Text)) t.dueDate=null;
                else if (DateTime.TryParseExact(date.Text.Trim()+(t.isAllDay ? "" : " "+clock.Text.Trim()),
                    t.isAllDay ? "yyyy-MM-dd" : "yyyy-MM-dd H:mm",CultureInfo.InvariantCulture,DateTimeStyles.None,out d)) {
                    if (original.dueDate==null || original.isAllDay!=t.isAllDay || original.Due.ToString("yyyy-MM-dd HH:mm")!=d.ToString("yyyy-MM-dd HH:mm"))
                        t.dueDate=Record.Stamp(d);
                    else t.dueDate=original.dueDate;
                } else throw new ArgumentException("日期格式为 yyyy-MM-dd，时间格式为 HH:mm。");
                t.tags=tags.Text.Split(',', '，').ToList();
                if (repeat.SelectedIndex==0) t.recurrence=null;
                else {
                    string f=Repeat.Names[repeat.SelectedIndex-1];
                    if (t.recurrence==null || t.recurrence.frequency!=f || t.dueDate!=original.dueDate)
                        t.recurrence=new Repeat { frequency=f };
                    if (!Int32.TryParse(interval.Text,out t.recurrence.interval)) throw new ArgumentException("间隔应为 1 到 1000 的整数。");
                }
                for (int i=0;i<items.Count;i++) items[i].sortOrder=i;
                using (var s = new Store()) {
                    if (s.Get(t.id).updatedAt != original.updatedAt) throw new IOException("任务已被修改，请取消编辑并刷新。");
                    s.Save(t);
                }
                DialogResult = DialogResult.OK;
            }, true);
            Shown+=delegate { title.Focus(); };
            Desk.Apply(this);
        }
    }


}
