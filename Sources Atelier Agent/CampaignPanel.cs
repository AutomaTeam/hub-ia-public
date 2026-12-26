using System;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;

sealed class CampaignPanel : UserControl
{
    static readonly Color Dark = Color.FromArgb(13, 17, 24);
    static readonly Color Surface = Color.FromArgb(23, 30, 42);
    static readonly Color Ink = Color.FromArgb(232, 241, 249);
    static readonly Color Accent = Color.FromArgb(95, 246, 214);
    readonly ModelHub hub = new ModelHub();
    readonly Campaign campaign = new Campaign();
    readonly TextBox query;
    readonly CheckBox moe, uncensored, projector, pausePrimary;
    readonly CheckedListBox repos, tests;
    readonly ListBox versions, queue;
    readonly ComboBox context;
    readonly Label status, contextState;
    readonly LiveContext live = new LiveContext(Campaign.BenchmarkPort);
    readonly System.Windows.Forms.Timer contextTimer = new System.Windows.Forms.Timer { Interval = 2000 };
    readonly DataGridView results;
    readonly TextBox detail;
    readonly Button[] controls;
    readonly Button stop;
    string project;
    CancellationTokenSource operation;
    bool initialized, contextPolling;

    public bool Busy { get { return operation != null; } }
    public void Cancel() { if (operation != null) operation.Cancel(); }

    public CampaignPanel(string workspace)
    {
        project = workspace;
        Dock = DockStyle.Fill;
        BackColor = Dark;
        ForeColor = Ink;
        Font = new Font("Segoe UI", 9);
        var root = Grid(1, 8);
        root.Padding = new Padding(12, 8, 12, 10);
        root.RowStyles.Add(new RowStyle(SizeType.Absolute, 39));
        root.RowStyles.Add(new RowStyle(SizeType.Absolute, 38));
        root.RowStyles.Add(new RowStyle(SizeType.Percent, 53));
        root.RowStyles.Add(new RowStyle(SizeType.Absolute, 40));
        root.RowStyles.Add(new RowStyle(SizeType.Percent, 47));
        root.RowStyles.Add(new RowStyle(SizeType.Absolute, 74));
        root.RowStyles.Add(new RowStyle(SizeType.Absolute, 26));
        root.RowStyles.Add(new RowStyle(SizeType.Absolute, 23));
        Controls.Add(root);
        root.Controls.Add(Label("Campagnes multi-modèles", 20, Accent), 0, 0);

        var filters = Grid(4, 1);
        filters.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        filters.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 79));
        filters.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 116));
        filters.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 95));
        query = new TextBox { Dock = DockStyle.Fill, BackColor = Surface, ForeColor = Ink, Margin = new Padding(0, 4, 8, 2), AccessibleName = "Recherche Hugging Face" };
        moe = new CheckBox { Text = "MoE", Dock = DockStyle.Fill, Checked = true };
        uncensored = new CheckBox { Text = "Uncensored", Dock = DockStyle.Fill };
        var search = Button("Rechercher", async delegate { await Search(); }, true);
        filters.Controls.Add(query, 0, 0);
        filters.Controls.Add(moe, 1, 0);
        filters.Controls.Add(uncensored, 2, 0);
        filters.Controls.Add(search, 3, 0);
        root.Controls.Add(filters, 0, 1);

        var selection = Grid(4, 1);
        foreach (float ratio in new[] { 34f, 26f, 24f, 16f }) selection.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, ratio));
        repos = Style(new CheckedListBox { CheckOnClick = true });
        versions = Style(new ListBox());
        queue = Style(new ListBox());
        tests = Style(new CheckedListBox { CheckOnClick = true });
        foreach (string test in Campaign.Tests) tests.Items.Add(test, test == "Débit" || test == "MCP Godot" || test == "GDScript");
        selection.Controls.Add(Pane("Dépôts Hugging Face", repos), 0, 0);
        selection.Controls.Add(Pane("Quantifications", versions), 1, 0);
        selection.Controls.Add(Pane("File d’attente", queue), 2, 0);
        selection.Controls.Add(Pane("Épreuves", tests), 3, 0);
        root.Controls.Add(selection, 0, 2);

        var actions = new FlowLayoutPanel { Dock = DockStyle.Fill, WrapContents = false, AutoScroll = true, Margin = new Padding(0) };
        var fetch = Button("Voir GGUF", async delegate { await ReadVersions(); });
        var add = Button("+ GGUF", delegate { AddVersion(); });
        var batch = Button("+ Dépôts cochés", async delegate { await AddChecked(); });
        var remove = Button("Retirer", delegate { if (queue.SelectedIndex >= 0) queue.Items.RemoveAt(queue.SelectedIndex); });
        projector = new CheckBox { Text = "mmproj", AutoSize = true, Margin = new Padding(0, 8, 7, 0) };
        context = new ComboBox { DropDownStyle = ComboBoxStyle.DropDownList, Width = 68, Margin = new Padding(0, 4, 6, 0), AccessibleName = "Contexte en tokens" };
        context.Items.AddRange(new object[] { 4096, 8192, 16384, 32768, 65536, 131072, 262144 });
        context.SelectedItem = 131072;
        pausePrimary = new CheckBox { Text = "GPU exclusif", AutoSize = true, Margin = new Padding(0, 8, 7, 0) };
        var folder = Button("Projet MCP", delegate { ChooseProject(); });
        var launch = Button("Lancer", async delegate { await Launch(); }, true);
        stop = Button("Arrêter", delegate { Cancel(); });
        var export = Button("CSV", delegate { Export(); });
        actions.Controls.AddRange(new Control[] { fetch, add, batch, remove, projector, context, pausePrimary, folder, launch, stop, export });
        root.Controls.Add(actions, 0, 3);
        controls = new[] { search, fetch, add, batch, remove, folder, launch, export };

        results = new DataGridView {
            Dock = DockStyle.Fill, ReadOnly = true, AllowUserToAddRows = false, AllowUserToDeleteRows = false, RowHeadersVisible = false,
            MultiSelect = false, SelectionMode = DataGridViewSelectionMode.FullRowSelect, BackgroundColor = Surface,
            BorderStyle = BorderStyle.None, GridColor = Color.FromArgb(44, 56, 73), EnableHeadersVisualStyles = false,
            AutoSizeColumnsMode = DataGridViewAutoSizeColumnsMode.Fill, Margin = new Padding(0, 0, 0, 4)
        };
        results.DefaultCellStyle.BackColor = Dark;
        results.DefaultCellStyle.ForeColor = Ink;
        results.DefaultCellStyle.SelectionBackColor = Color.FromArgb(41, 61, 76);
        results.ColumnHeadersDefaultCellStyle.BackColor = Surface;
        results.ColumnHeadersDefaultCellStyle.ForeColor = Ink;
        results.ColumnHeadersDefaultCellStyle.SelectionBackColor = Surface;
        foreach (string name in new[] { "Date", "Modèle GGUF", "Épreuve", "Résultat", "Contexte", "Sortie tok/s", "Durée" }) results.Columns.Add(name, name);
        results.Columns[1].FillWeight = 220;
        root.Controls.Add(results, 0, 4);
        detail = new TextBox { Dock = DockStyle.Fill, Multiline = true, ReadOnly = true, BackColor = Surface, ForeColor = Ink, BorderStyle = BorderStyle.None, ScrollBars = ScrollBars.Vertical, Margin = new Padding(0, 3, 0, 0) };
        root.Controls.Add(detail, 0, 5);
        status = Label("Coche des dépôts ou choisis un GGUF. Les filtres utilisent les noms et balises Hugging Face.", 9, Accent);
        root.Controls.Add(status, 0, 6);
        contextState = Label("Contexte campagne · en attente", 9, Accent);
        root.Controls.Add(contextState, 0, 7);
        contextTimer.Tick += async delegate { await UpdateContext(); };
        results.SelectionChanged += delegate { Detail(); };
        repos.SelectedIndexChanged += delegate { if (!Busy) versions.Items.Clear(); };
        query.KeyDown += async delegate(object sender, KeyEventArgs args) {
            if (args.KeyCode != Keys.Enter || Busy) return;
            args.SuppressKeyPress = true;
            await Search();
        };
        SetControls();
    }

    public void Activate()
    {
        if (initialized) return;
        initialized = true;
        repos.Items.AddRange(ModelHub.Favorites.Select(id => (object)ModelHub.Describe(id)).ToArray());
        foreach (var item in campaign.History()) Row(item, false);
        if (results.Rows.Count > 0) { results.CurrentCell = results.Rows[0].Cells[0]; Detail(); }
    }

    async Task Execute(Func<CancellationToken, Task> work)
    {
        if (Busy) return;
        var state = new CancellationTokenSource();
        operation = state;
        SetControls();
        try { await work(state.Token); }
        catch (OperationCanceledException) { status.Text = "Interrompu · résultats et fichiers partiels conservés."; }
        catch (Exception error) { status.Text = AgentEngine.Clip(error.Message, 350); }
        finally { operation = null; state.Dispose(); SetControls(); }
    }

    Task Search()
    {
        return Execute(async token => {
            status.Text = "Recherche Hugging Face…";
            var found = await hub.Search(query.Text, moe.Checked, uncensored.Checked, token);
            repos.Items.Clear();
            versions.Items.Clear();
            repos.Items.AddRange(found);
            status.Text = found.Length + " dépôt(s). La file d’attente est conservée.";
        });
    }

    Task ReadVersions()
    {
        var selected = repos.SelectedItem as ModelHub.Repository;
        if (selected == null) { status.Text = "Sélectionne un dépôt."; return Task.FromResult(false); }
        return Execute(async token => {
            status.Text = "Lecture des GGUF de " + selected.Id;
            var found = await hub.Files(selected.Id, token);
            versions.Items.Clear();
            versions.Items.AddRange(found);
            if (found.Length > 0) versions.SelectedIndex = 0;
            status.Text = found.Length + " variante(s) · " + (found.Length > 0 ? found[0].Projectors.Length : 0) + " projecteur(s) vision.";
        });
    }

    Task AddChecked()
    {
        var selected = repos.CheckedItems.Cast<ModelHub.Repository>().ToArray();
        if (selected.Length == 0) { status.Text = "Coche au moins un dépôt."; return Task.FromResult(false); }
        return Execute(async token => {
            int skipped = 0;
            foreach (var repo in selected) {
                token.ThrowIfCancellationRequested();
                status.Text = "Choix du GGUF pour " + repo.Id;
                try {
                    var variant = (await hub.Files(repo.Id, token)).FirstOrDefault();
                    if (variant == null) skipped++;
                    else Add(variant);
                } catch (OperationCanceledException) { token.ThrowIfCancellationRequested(); skipped++; }
                catch (Exception) { skipped++; }
            }
            status.Text = queue.Items.Count + " modèle(s) en file · Q4_K_M privilégié · " + skipped + " dépôt(s) sans variante accessible.";
        });
    }

    void AddVersion()
    {
        var value = versions.SelectedItem as ModelHub.Variant;
        if (value == null) { status.Text = "Sélectionne un GGUF."; return; }
        Add(value);
        status.Text = queue.Items.Count + " modèle(s) en file.";
    }

    void Add(ModelHub.Variant variant)
    {
        if (projector.Checked && variant.Projectors.Length > 0) {
            var chosen = variant.Projectors.OrderByDescending(file => Path.GetFileName(file.Path).IndexOf("f16", StringComparison.OrdinalIgnoreCase) >= 0)
                .ThenBy(file => file.Bytes).First();
            variant = variant.WithProjector(chosen);
        }
        if (!queue.Items.Cast<ModelHub.Variant>().Any(other => other.Repo == variant.Repo && other.Revision == variant.Revision &&
            other.Name == variant.Name && (other.Projector == null ? null : other.Projector.Sha) == (variant.Projector == null ? null : variant.Projector.Sha)))
            queue.Items.Add(variant);
    }

    void ChooseProject()
    {
        using (var picker = new FolderBrowserDialog { Description = "Projet Godot utilisé en lecture par le test MCP", ShowNewFolderButton = false }) {
            if (Directory.Exists(project)) picker.SelectedPath = project;
            if (picker.ShowDialog(this) != DialogResult.OK) return;
            if (!File.Exists(Path.Combine(picker.SelectedPath, "project.godot"))) { status.Text = "Ce dossier ne contient pas de project.godot."; return; }
            project = picker.SelectedPath;
            status.Text = "Projet MCP : " + project;
        }
    }

    async Task Launch()
    {
        try {
            var selected = queue.Items.Cast<ModelHub.Variant>().ToArray();
            if (selected.Length == 0) { status.Text = "Ajoute au moins un GGUF à la file."; return; }
            var cases = tests.CheckedItems.Cast<string>().ToArray();
            int window = (int)context.SelectedItem;
            long need = selected.Sum(item => hub.Required(item));
            long free = hub.FreeBytes();
            if (need > free) { status.Text = "Espace disque insuffisant pour la file."; return; }
            string listing = string.Join("\n", selected.Take(8).Select(item => item.Name + " · " + ModelHub.Gigabytes(item.Bytes)
                + (item.Projector == null ? "" : " · " + Path.GetFileName(item.Projector.Path))));
            string lines = (selected.Length > 8 ? "\n… et " + (selected.Length - 8) + " autre(s)." : "");
            string warning = pausePrimary.Checked
                ? "\n\nLe serveur principal sera arrêté si inactif, puis redémarré à la fin."
                : "\n\nLes tests utilisent un serveur isolé. Le serveur principal peut partager la RAM et la VRAM.";
            string message = selected.Length + " variante(s) · téléchargement estimé " + ModelHub.Gigabytes(need) + " · disque libre " + ModelHub.Gigabytes(free) +
                "\n\n" + listing + lines + "\n\n" + window.ToString("N0") + " tokens · " + (cases.Length == 0 ? "installation seule" : string.Join(", ", cases)) + warning;
            if (MessageBox.Show(this, message, "Autoriser la campagne", MessageBoxButtons.YesNo, MessageBoxIcon.Question, MessageBoxDefaultButton.Button2) != DialogResult.Yes) return;
            await Execute(async token => {
                contextTimer.Start();
                try {
                    await campaign.Run(hub, selected, cases, window, project, value => status.Text = value, item => Row(item, true), token, pausePrimary.Checked);
                    status.Text = "Campagne terminée. Les résultats et les erreurs sont dans l’historique.";
                } finally {
                    contextTimer.Stop();
                    contextState.Text = "Contexte campagne · en attente";
                }
            });
        } catch (Exception error) { status.Text = error.Message; }
    }

    async Task UpdateContext()
    {
        if (contextPolling || !contextTimer.Enabled || IsDisposed) return;
        contextPolling = true;
        try {
            var state = await live.Read();
            if (contextTimer.Enabled && !IsDisposed)
                contextState.Text = "Contexte campagne · " + state.Value + " tokens · " + state.State;
        } finally { contextPolling = false; }
    }

    void Row(Campaign.Result item, bool top)
    {
        DateTimeOffset when;
        string date = DateTimeOffset.TryParse(item.Date, out when) ? when.LocalDateTime.ToString("dd/MM HH:mm") : item.Date;
        object[] values = { date, item.Variant, item.Test, item.Outcome, item.Context.ToString("N0"),
            item.Rate.HasValue ? item.Rate.Value.ToString("F1") : "—", item.Seconds.HasValue ? item.Seconds.Value.ToString("F1") + " s" : "—" };
        if (top) {
            results.Rows.Insert(0, values);
            results.Rows[0].Tag = item;
            results.CurrentCell = results.Rows[0].Cells[0];
            Detail();
        } else {
            int index = results.Rows.Add(values);
            results.Rows[index].Tag = item;
        }
    }

    void Detail()
    {
        var item = results.CurrentRow == null ? null : results.CurrentRow.Tag as Campaign.Result;
        if (item == null) return;
        detail.Text = item.Repo + " · " + item.Batch + "\r\n" + (item.Cpu ?? "") + " · " + (item.Gpu ?? "") + "\r\n" +
            (item.Notes ?? "") + (string.IsNullOrEmpty(item.Answer) ? "" : "\r\n\r\n" + item.Answer);
    }

    void Export()
    {
        try {
            using (var picker = new SaveFileDialog { FileName = "Atelier-Campagnes.csv", Filter = "CSV (*.csv)|*.csv" }) {
                if (picker.ShowDialog(this) != DialogResult.OK) return;
                campaign.Export(picker.FileName);
                status.Text = "Historique CSV exporté.";
            }
        } catch (Exception error) { status.Text = error.Message; }
    }

    void SetControls()
    {
        foreach (var button in controls) button.Enabled = !Busy;
        repos.Enabled = versions.Enabled = queue.Enabled = tests.Enabled = query.Enabled = moe.Enabled =
            uncensored.Enabled = projector.Enabled = context.Enabled = pausePrimary.Enabled = !Busy;
        stop.Enabled = Busy;
    }

    static TableLayoutPanel Grid(int columns, int rows)
    {
        return new TableLayoutPanel { ColumnCount = columns, RowCount = rows, Dock = DockStyle.Fill, Margin = new Padding(0), BackColor = Dark };
    }

    static T Style<T>(T box) where T : ListBox
    {
        box.Dock = DockStyle.Fill; box.BackColor = Dark; box.ForeColor = Ink; box.BorderStyle = BorderStyle.None; box.HorizontalScrollbar = true; box.IntegralHeight = false;
        return box;
    }

    static Label Label(string text, int size, Color color)
    {
        return new Label { Text = text, Dock = DockStyle.Fill, Margin = new Padding(0), Font = new Font("Segoe UI", size), ForeColor = color,
            AutoEllipsis = true, TextAlign = ContentAlignment.MiddleLeft };
    }

    static Control Pane(string text, Control child)
    {
        var pane = Grid(1, 2);
        pane.BackColor = Surface;
        pane.Margin = new Padding(0, 0, 5, 0);
        pane.Padding = new Padding(5);
        pane.RowStyles.Add(new RowStyle(SizeType.Absolute, 22));
        pane.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
        pane.Controls.Add(Label(text, 9, Ink), 0, 0);
        pane.Controls.Add(child, 0, 1);
        return pane;
    }

    static Button Button(string text, EventHandler action, bool accent = false)
    {
        var button = new Button { Text = text, AutoSize = true, Height = 29, FlatStyle = FlatStyle.Flat,
            BackColor = accent ? Accent : Surface, ForeColor = accent ? Dark : Ink, Margin = new Padding(0, 3, 5, 0) };
        button.FlatAppearance.BorderColor = Color.FromArgb(52, 67, 86);
        button.Click += action;
        return button;
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing) { contextTimer.Stop(); contextTimer.Dispose(); Cancel(); live.Dispose(); hub.Dispose(); campaign.Dispose(); }
        base.Dispose(disposing);
    }
}
