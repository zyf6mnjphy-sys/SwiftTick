using System;
using System.Drawing;
using System.Windows.Forms;

namespace SwiftTick {
    // All geometry and custom drawings share one 96-DPI coordinate system.
    // On small displays a scrollable surface keeps every action reachable.
    class Window : Form {
        protected const AnchorStyles TL=AnchorStyles.Top|AnchorStyles.Left, TR=AnchorStyles.Top|AnchorStyles.Right,
            BL=AnchorStyles.Bottom|AnchorStyles.Left, BR=AnchorStyles.Bottom|AnchorStyles.Right,
            Across=TL|TR, Down=TL|BL, Stretch=TL|BR, BottomRow=BL|BR;
        protected readonly Panel Root;
        protected readonly float ScaleFactor;
        protected int U(int n) { return (int)Math.Round(n*ScaleFactor); }
        protected Window(string title,int width,int height,int minWidth=0,int minHeight=0) {
            using (var g=Graphics.FromHwnd(IntPtr.Zero)) ScaleFactor=g.DpiX/96f;
            Text=title;
            StartPosition=minWidth==0 ? FormStartPosition.CenterParent : FormStartPosition.CenterScreen;
            BackColor=Desk.Bg; ForeColor=Desk.Ink; Font=Desk.Font(U(13));
            AutoScaleMode=AutoScaleMode.None;
            if (minWidth==0) {
                FormBorderStyle=FormBorderStyle.FixedDialog; MaximizeBox=MinimizeBox=false;
                ShowInTaskbar=false;
            }
            var viewport=new Panel { Dock=DockStyle.Fill };
            Controls.Add(viewport);
            ClientSize=new Size(U(width),U(height));
            Root=new Panel { Size=new Size(U(width),U(height)) }; viewport.Controls.Add(Root);
            var extent=new Size(U(minWidth==0 ? width : minWidth),U(minHeight==0 ? height : minHeight));
            if (minWidth!=0) MinimumSize=SizeFromClientSize(new Size(Math.Min(U(minWidth),Screen.PrimaryScreen.WorkingArea.Width-48),
                Math.Min(U(minHeight),Screen.PrimaryScreen.WorkingArea.Height-88)));
            var available=Screen.PrimaryScreen.WorkingArea;
            Shown+=delegate {
                bool fitting=false;
                Action fit=() => {
                    if (fitting || WindowState==FormWindowState.Minimized) return;
                    fitting=true;
                    bool scroll=ClientSize.Width<extent.Width || ClientSize.Height<extent.Height;
                    viewport.AutoScroll=scroll;
                    viewport.AutoScrollMinSize=scroll ? extent : Size.Empty;
                    Root.Size=new Size(Math.Max(extent.Width,viewport.ClientSize.Width),Math.Max(extent.Height,viewport.ClientSize.Height));
                    fitting=false;
                };
                viewport.Resize+=delegate { fit(); };
                fit();
            };
            // Defer first fit until anchors on child controls have been initialized.
            Load+=delegate {
                if (Size.Width<=available.Width && Size.Height<=available.Height) return;
                Size=new Size(Math.Min(Width,available.Width-16),Math.Min(Height,available.Height-16));
                CenterToScreen();
            };
        }
        protected void Guard(Action action) {
            try { action(); } catch (Exception ex) {
                if (ToolBridge.Smoke) throw;
                MessageBox.Show(this,ex.Message,"SwiftTick",MessageBoxButtons.OK,MessageBoxIcon.Warning);
            }
        }
        protected T Add<T>(Control parent,T child,int x,int y,int w,int h,AnchorStyles flags=TL) where T:Control {
            child.SetBounds(U(x),U(y),U(w),U(h));
            parent.Controls.Add(child);
            child.Anchor=flags;
            return child;
        }
        protected DeskCard Card(Control parent,int x,int y,int w,int h,AnchorStyles flags=TL) {
            return Add(parent,new DeskCard { BackColor=Desk.Card },x,y,w,h,flags);
        }
        protected Label LabelAt(Control parent,string text,int x,int y,int w,int h=26,int size=13,bool bold=false,
                                Color? color=null,AnchorStyles flags=TL) {
            return Add(parent,new Label { Text=text, ForeColor=color ?? Desk.Ink, Font=Desk.Font(U(size),bold),
                AutoEllipsis=true, TextAlign=ContentAlignment.MiddleLeft, UseMnemonic=false },x,y,w,h,flags);
        }
        protected DeskButton Btn(Control parent,string label,int x,int y,int w,Action action,bool primary=false,
                                 AnchorStyles flags=TL,int h=34) {
            var b=Add(parent,new DeskButton { Text=label, Primary=primary, Font=Desk.Font(U(13),primary),
                BackColor=primary ? Desk.Blue : parent.BackColor==Desk.Card ? Desk.Rim : Desk.Card, ForeColor=Desk.Ink },x,y,w,h,flags);
            b.Click+=delegate { Guard(action); };
            return b;
        }
        protected void CancelAt(int x,int y,string text="取消") {
            var cancel=Btn(Root,text,x,y,86,Close);
            cancel.DialogResult=DialogResult.Cancel; CancelButton=cancel;
        }
        protected TextBox Field(Control parent,string accessible,int x,int y,int w,string value="",AnchorStyles flags=TL,
                                int h=34,bool multi=false,bool readOnly=false) {
            var frame=Card(parent,x,y,w,h,flags);
            frame.BackColor=Desk.Field; frame.Radius=8;
            var input=new TextBox { Text=value, AccessibleName=accessible, BackColor=Desk.Field, ForeColor=Desk.Ink,
                BorderStyle=BorderStyle.None, Multiline=multi, AcceptsReturn=multi, ReadOnly=readOnly,
                ScrollBars=multi ? ScrollBars.Vertical : ScrollBars.None, Font=Desk.Font(U(13)) };
            Add(frame,input,10,multi ? 7 : (h-19)/2,w-20,h-14,multi ? Stretch : Across);
            frame.Click+=delegate { input.Focus(); };
            if (!readOnly) {
                frame.Paint+=(s,e)=> {
                    if (!input.Focused) return;
                    using (var shape=TrayPanel.Round(1,1,frame.Width-3,frame.Height-3,U(7)))
                    using (var pen=new Pen(Desk.Accent)) {
                        e.Graphics.SmoothingMode=System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
                        e.Graphics.DrawPath(pen,shape);
                    }
                };
                input.GotFocus+=delegate { frame.Invalidate(); };
                input.LostFocus+=delegate { frame.Invalidate(); };
            }
            return input;
        }
        protected DeskSwitch Toggle(Control parent,string name,bool on,int x,int y,int width) {
            return Add(parent,new DeskSwitch { Text=name, Checked=on, Font=Desk.Font(U(13)), AutoSize=false },x,y,width,32);
        }
        protected ComboBox Choice(Control parent,string accessible,int x,int y,int w,params string[] items) {
            var c=Add(parent,new DeskCombo { AccessibleName=accessible, DropDownStyle=ComboBoxStyle.DropDownList,
                FlatStyle=FlatStyle.Flat, BackColor=Desk.Field, ForeColor=Desk.Ink },x,y,w,30);
            c.Items.AddRange(items); if (items.Length>0) c.SelectedIndex=0;
            return c;
        }
        protected ListBox List(Control parent,string accessible,int x,int y,int w,int h,int rowHeight,AnchorStyles flags,
                               Action<TrayPanel,int,int,bool> draw) {
            var list=Add(parent,new ListBox { AccessibleName=accessible, BackColor=parent.BackColor, ForeColor=Desk.Ink,
                BorderStyle=BorderStyle.None, IntegralHeight=false, DrawMode=DrawMode.OwnerDrawFixed,
                ItemHeight=U(rowHeight), SelectionMode=SelectionMode.One },x,y,w,h,flags);
            list.DrawItem+=(s,e) => {
                if (e.Index<0 || e.Index>=list.Items.Count) return;
                var state=e.Graphics.Save();
                e.Graphics.TranslateTransform(e.Bounds.Left,e.Bounds.Top);
                e.Graphics.ScaleTransform(ScaleFactor,ScaleFactor);
                var p=new TrayPanel(e.Graphics,false,null,Point.Empty,-1);
                int width=(int)(e.Bounds.Width/ScaleFactor);
                p.Box(0,0,width+1,rowHeight+1,0,list.BackColor);
                bool selected=(e.State&DrawItemState.Selected)!=0;
                if (selected) p.Box(0,1,width-1,rowHeight-3,9,Color.FromArgb(47,65,88));
                draw(p,e.Index,width,selected);
                e.Graphics.Restore(state);
            };
            list.Resize+=delegate { list.Invalidate(); };
            return list;
        }
        protected Control Art(Control parent,int x,int y,int w,int h,AnchorStyles flags,Action<TrayPanel,int,int> paint) {
            var panel=Add(parent,new Illustration(),x,y,w,h,flags);
            panel.Paint+=(s,e) => {
                e.Graphics.ScaleTransform(ScaleFactor,ScaleFactor);
                paint(new TrayPanel(e.Graphics,false,null,Point.Empty,-1),(int)(panel.Width/ScaleFactor),(int)(panel.Height/ScaleFactor));
            };
            return panel;
        }
        sealed class Illustration:Panel {
            public Illustration() { DoubleBuffered=true; ResizeRedraw=true; }
        }
        protected void Brand(Control parent,int x,int y,string text) {
            Art(parent,x,y,35,35,TL,(p,w,h)=>Desk.Logo(p.G,0,0,34));
            LabelAt(parent,text,x+45,y-1,139,36,19,true);
        }
    }
}
