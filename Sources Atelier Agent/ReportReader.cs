using System;
using System.Drawing;
using System.IO;
using System.Text;
using System.Windows.Forms;
using System.Collections.Generic;

static class ReportReader
{
    public static void Show(IWin32Window owner, string title, string content)
    {
        using (var form = new Form { Text = title, Size = new Size(940,620), StartPosition = FormStartPosition.CenterParent }) {
            var box = new RichTextBox { Dock = DockStyle.Fill, ReadOnly = true, DetectUrls = false, Text = content };
            form.Controls.Add(box);
            Attach(form,box);
            form.ShowDialog(owner);
        }
    }

    public static void Attach(Form form, RichTextBox box)
    {
        var bar = new FlowLayoutPanel { Dock = DockStyle.Bottom, AutoSize = true, Padding = new Padding(4) };
        var query = new TextBox { Width = 155, AccessibleName = "Texte à rechercher" };
        var exact = new CheckBox { Text = "Casse", AutoSize = true };
        var wrap = new CheckBox { Text = "Retour ligne", AutoSize = true, Checked = box.WordWrap };
        var count = new Label { AutoSize = true, Padding = new Padding(3,6,3,0) };
        var positions = new List<int>();
        int current = -1;
        Action select = delegate {
            if (current >= 0) {
                box.Select(positions[current], query.Text.Length);
                box.ScrollToCaret();
            }
            count.Text = query.TextLength == 0 ? "" : (current+1) + " / " + positions.Count;
        };
        Action refresh = delegate {
            positions.Clear();
            string value = query.Text, body = box.Text;
            for (int pos = 0; value.Length > 0 && pos < body.Length;) {
                pos = body.IndexOf(value,pos,exact.Checked ? StringComparison.Ordinal : StringComparison.OrdinalIgnoreCase);
                if (pos < 0) break;
                positions.Add(pos);
                pos += value.Length;
            }
            current = positions.Count == 0 ? -1 : 0;
            select();
        };
        Action<int> move = direction => {
            if (positions.Count == 0) return;
            current = (current + direction + positions.Count) % positions.Count;
            select();
        };
        Action<string,Action> button = (label,action) => {
            var item = new Button { Text = label, AutoSize = true, AutoSizeMode = AutoSizeMode.GrowAndShrink };
            item.Click += delegate { try { action(); } catch(Exception e) { MessageBox.Show(form,e.Message); } };
            bar.Controls.Add(item);
        };
        bar.Controls.Add(query);
        button("Précédent",()=>move(-1));
        button("Suivant",()=>move(1));
        bar.Controls.Add(exact);
        bar.Controls.Add(count);
        button("Copier",()=> { string value = box.SelectionLength > 0 ? box.SelectedText : box.Text; if(value.Length>0) Clipboard.SetText(value); });
        button("Exporter…",()=> {
            using(var dialog = new SaveFileDialog { Filter = "Texte UTF-8|*.txt", FileName = "rapport-atelier.txt" })
                if(dialog.ShowDialog(form) == DialogResult.OK) File.WriteAllText(dialog.FileName,box.Text,new UTF8Encoding(true));
        });
        bar.Controls.Add(wrap);
        button("A−",()=>box.ZoomFactor=Math.Max(.5f,box.ZoomFactor-.25f));
        button("A+",()=>box.ZoomFactor=Math.Min(4f,box.ZoomFactor+.25f));
        wrap.CheckedChanged += delegate { box.WordWrap=wrap.Checked; };
        query.TextChanged += delegate {refresh();};
        exact.CheckedChanged += delegate {refresh();};
        box.TextChanged += delegate {refresh();};
        box.HideSelection=false;
        form.KeyPreview=true;
        form.KeyDown += delegate(object sender,KeyEventArgs e) {
            if(e.Control && e.KeyCode==Keys.F) {query.Focus();query.SelectAll();}
            else if(e.KeyCode==Keys.F3 || (query.Focused && e.KeyCode==Keys.Enter)) move(e.Shift?-1:1);
            else return;
            e.SuppressKeyPress=true;
        };
        form.Controls.Add(bar);
        bar.BringToFront();
    }
}
