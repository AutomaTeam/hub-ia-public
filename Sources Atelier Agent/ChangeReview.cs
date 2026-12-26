using System;
using System.Collections.Generic;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Text;
using System.Windows.Forms;

sealed class ChangeReview
{
    readonly string root;
    readonly Dictionary<string, Entry> entries = new Dictionary<string, Entry>(StringComparer.OrdinalIgnoreCase);
    public ChangeReview(string folder) { root = Path.GetFullPath(folder).TrimEnd('\\') + "\\"; }
    public IEnumerable<Entry> Entries { get { return entries.Values.OrderBy(item => item.Name); } }

    public sealed class Entry
    {
        public string Name, Path;
        public byte[] Before, After;
        public bool Conflict, Restored;
        public override string ToString()
        {
            return (Restored ? "Restauré" : Conflict ? "Conflit" : Before == null ? "Créé" : "Modifié") + " · " + Name;
        }
    }

    public void Record(string path, byte[] before, byte[] after)
    {
        if (!path.StartsWith(root, StringComparison.OrdinalIgnoreCase)) return;
        Entry entry;
        if (entries.TryGetValue(path, out entry)) {
            entry.Conflict |= before == null || !entry.After.SequenceEqual(before);
            entry.After = after;
        } else entries[path] = new Entry { Path = path, Name = path.Substring(root.Length), Before = before, After = after };
    }

    public void Restore(Entry entry)
    {
        if (entry.Restored || entry.Conflict || !entries.ContainsKey(entry.Path)) throw new IOException("Restauration indisponible pour ce fichier.");
        EnsureUnchanged(entry);
        if (entry.Before == null) File.Delete(entry.Path);
        else {
            var temp = Path.Combine(Path.GetDirectoryName(entry.Path), ".atelier-restore-" + Guid.NewGuid().ToString("N") + ".tmp");
            try {
                File.WriteAllBytes(temp, entry.Before);
                EnsureUnchanged(entry);
                File.Replace(temp, entry.Path, null);
            } finally { if (File.Exists(temp)) File.Delete(temp); }
        }
        entry.Restored = true;
    }

    void EnsureUnchanged(Entry entry)
    {
        string parent = root.TrimEnd('\\');
        if (parent.EndsWith(":")) parent += "\\";
        foreach (var segment in entry.Name.Split('\\')) {
            parent = Path.Combine(parent, segment);
            if ((File.GetAttributes(parent) & FileAttributes.ReparsePoint) != 0)
                throw new IOException("Restauration bloquée : le chemin contient un lien.");
        }
        var info = new FileInfo(entry.Path);
        if (!info.Exists || info.Length != entry.After.Length || !File.ReadAllBytes(entry.Path).SequenceEqual(entry.After))
            throw new IOException("Le fichier a changé depuis la tâche. Tes modifications sont conservées.");
    }

    internal static string Display(byte[] data)
    {
        if (data == null) return "(fichier absent)";
        int start = data.Length >= 3 && data[0] == 239 && data[1] == 187 && data[2] == 191 ? 3 : 0;
        return Encoding.UTF8.GetString(data, start, data.Length - start);
    }
}

sealed class ReviewWindow : Form
{
    static readonly Color Dark = Color.FromArgb(13, 17, 24), Surface = Color.FromArgb(23, 30, 42);
    static readonly Color Ink = Color.FromArgb(232, 241, 249), Accent = Color.FromArgb(95, 246, 214);
    readonly ListBox files;
    readonly RichTextBox before, after;
    readonly Button restore;
    readonly Label state;
    readonly ChangeReview data;

    public ReviewWindow(ChangeReview review)
    {
        data = review;
        Text = "Revue des modifications";
        StartPosition = FormStartPosition.CenterParent;
        ClientSize = new Size(1060, 620);
        MinimumSize = new Size(750, 490);
        BackColor = Dark;
        ForeColor = Ink;
        Font = new Font("Segoe UI", 10);
        var layout = new TableLayoutPanel { Dock = DockStyle.Fill, Padding = new Padding(12), ColumnCount = 3, RowCount = 4 };
        layout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 25));
        layout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 37.5f));
        layout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 37.5f));
        layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 42));
        layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 29));
        layout.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
        layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 39));
        Controls.Add(layout);
        var title = Caption("Modifications de la dernière tâche", 18, Accent);
        layout.Controls.Add(title, 0, 0);
        layout.SetColumnSpan(title, 3);
        layout.Controls.Add(Caption("Fichiers", 10, Ink), 0, 1);
        layout.Controls.Add(Caption("Avant", 10, Ink), 1, 1);
        layout.Controls.Add(Caption("Après", 10, Ink), 2, 1);
        files = new ListBox { Dock = DockStyle.Fill, BackColor = Surface, ForeColor = Ink, HorizontalScrollbar = true, BorderStyle = BorderStyle.None };
        before = Editor();
        after = Editor();
        layout.Controls.Add(files, 0, 2);
        layout.Controls.Add(before, 1, 2);
        layout.Controls.Add(after, 2, 2);
        state = Caption("Écritures d’Atelier capturées pendant la tâche.", 9, Ink);
        layout.Controls.Add(state, 0, 3);
        layout.SetColumnSpan(state, 2);
        restore = new Button { Text = "Annuler pour ce fichier", Dock = DockStyle.Right, AutoSize = true, BackColor = Accent, ForeColor = Dark, FlatStyle = FlatStyle.Flat };
        restore.Click += delegate { RestoreCurrent(); };
        layout.Controls.Add(restore, 2, 3);
        files.SelectedIndexChanged += delegate { RefreshFile(); };
        files.Items.AddRange(review.Entries.ToArray());
        if (files.Items.Count > 0) files.SelectedIndex = 0;
        RefreshFile();
    }

    static RichTextBox Editor()
    {
        return new RichTextBox { Dock = DockStyle.Fill, ReadOnly = true, WordWrap = false, Font = new Font("Consolas", 10),
            BackColor = Surface, ForeColor = Ink, BorderStyle = BorderStyle.None, DetectUrls = false };
    }

    static Label Caption(string text, int size, Color color)
    {
        return new Label { Text = text, Dock = DockStyle.Fill, ForeColor = color, Font = new Font("Segoe UI", size),
            TextAlign = ContentAlignment.MiddleLeft, AutoEllipsis = true };
    }

    void RefreshFile()
    {
        var item = files.SelectedItem as ChangeReview.Entry;
        restore.Enabled = item != null && !item.Restored && !item.Conflict;
        if (item == null) return;
        var left = ChangeReview.Display(item.Before);
        var right = ChangeReview.Display(item.After);
        before.Text = left;
        after.Text = right;
        if (item.Before != null) {
            // Highlight the span between the common prefix and suffix.
            int start = 0, tail = 0;
            int common = Math.Min(before.TextLength, after.TextLength);
            left = before.Text;
            right = after.Text;
            while (start < common && left[start] == right[start]) start++;
            while (tail < common - start && left[left.Length - tail - 1] == right[right.Length - tail - 1]) tail++;
            Highlight(before, start, left.Length - start - tail, Color.FromArgb(99, 54, 64));
            Highlight(after, start, right.Length - start - tail, Color.FromArgb(30, 90, 75));
        }
    }

    static void Highlight(RichTextBox box, int start, int length, Color color)
    {
        box.Select(start, length);
        box.SelectionBackColor = color;
        box.Select(start, 0);
        box.ScrollToCaret();
    }

    void RestoreCurrent()
    {
        var item = files.SelectedItem as ChangeReview.Entry;
        if (item == null) return;
        string action = item.Before == null ? "Supprimer le fichier créé par la tâche ?" : "Restaurer la version d’avant cette tâche ?";
        if (MessageBox.Show(this, action + "\n\n" + item.Name, Text, MessageBoxButtons.YesNo,
            MessageBoxIcon.Question, MessageBoxDefaultButton.Button2) != DialogResult.Yes) return;
        try {
            data.Restore(item);
            int index = files.SelectedIndex;
            files.Items[index] = item;
            files.SelectedIndex = index;
            state.Text = "Modification annulée · " + item.Name;
            RefreshFile();
        } catch (Exception error) { state.Text = error.Message; }
    }
}
