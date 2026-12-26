using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;

sealed class LibraryWindow : Form
{
    static readonly Color Dark = Color.FromArgb(13, 17, 24);
    static readonly Color Surface = Color.FromArgb(23, 30, 42);
    static readonly Color Ink = Color.FromArgb(232, 241, 249);
    static readonly Color Accent = Color.FromArgb(95, 246, 214);
    static readonly Color Muted = Color.FromArgb(158, 174, 193);
    readonly ModelHub hub = new ModelHub();
    readonly TextBox query;
    readonly CheckBox moe, uncensored;
    readonly ListBox repos, variants, installed;
    readonly Label details, state;
    readonly ProgressBar progress;
    readonly Button search, fetch, download, load, cancel, page, open;
    readonly ComboBox context;
    readonly BenchmarkPanel bench;
    readonly CampaignPanel campaigns;
    CancellationTokenSource operation;
    string active;
    int activeContext;

    public LibraryWindow(bool openBench = false, string workspace = null)
    {
        Text = "Atelier Agent · Bibliothèque de modèles";
        ForeColor = Ink;
        BackColor = Dark;
        Font = new Font("Segoe UI", 10);
        StartPosition = FormStartPosition.CenterParent;
        ClientSize = new Size(1030, 630);
        MinimumSize = new Size(820, 580);
        var tabs = new TabControl { Dock = DockStyle.Fill, DrawMode = TabDrawMode.OwnerDrawFixed, ItemSize = new Size(145, 32), SizeMode = TabSizeMode.Fixed };
        var catalog = new TabPage("Bibliothèque") { BackColor = Dark };
        var lab = new TabPage("Banc d’essai") { BackColor = Dark };
        var runs = new TabPage("Campagnes") { BackColor = Dark };
        tabs.TabPages.Add(catalog);
        tabs.TabPages.Add(lab);
        tabs.TabPages.Add(runs);
        tabs.DrawItem += delegate(object sender, DrawItemEventArgs args) {
            var rectangle = tabs.GetTabRect(args.Index);
            bool selection = tabs.SelectedIndex == args.Index;
            using (var fill = new SolidBrush(selection ? Surface : Dark)) args.Graphics.FillRectangle(fill, rectangle);
            TextRenderer.DrawText(args.Graphics, tabs.TabPages[args.Index].Text, Font, rectangle, selection ? Accent : Muted,
                TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter);
        };
        Controls.Add(tabs);
        bench = new BenchmarkPanel();
        lab.Controls.Add(bench);
        campaigns = new CampaignPanel(workspace);
        runs.Controls.Add(campaigns);
        if (openBench) tabs.SelectedIndex = 1;
        var root = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 1, RowCount = 7, Padding = new Padding(18, 12, 18, 15) };
        root.RowStyles.Add(new RowStyle(SizeType.Absolute, 46));
        root.RowStyles.Add(new RowStyle(SizeType.Absolute, 41));
        root.RowStyles.Add(new RowStyle(SizeType.Percent, 56));
        root.RowStyles.Add(new RowStyle(SizeType.Absolute, 52));
        root.RowStyles.Add(new RowStyle(SizeType.Percent, 44));
        root.RowStyles.Add(new RowStyle(SizeType.Absolute, 43));
        root.RowStyles.Add(new RowStyle(SizeType.Absolute, 39));
        catalog.Controls.Add(root);
        root.Controls.Add(Label("Bibliothèque Hugging Face", 21, Accent), 0, 0);

        var filters = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 4, RowCount = 1 };
        filters.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        filters.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 90));
        filters.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 128));
        filters.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 110));
        query = new TextBox { Dock = DockStyle.Fill, BackColor = Surface, ForeColor = Ink, AccessibleName = "Recherche ou dépôt Hugging Face", Margin = new Padding(0, 5, 8, 0) };
        moe = new CheckBox { Text = "MoE", Dock = DockStyle.Fill, ForeColor = Ink, Checked = true };
        uncensored = new CheckBox { Text = "Uncensored", Dock = DockStyle.Fill, ForeColor = Ink };
        search = Button("Rechercher", async delegate { await Search(); }, true);
        filters.Controls.Add(query, 0, 0);
        filters.Controls.Add(moe, 1, 0);
        filters.Controls.Add(uncensored, 2, 0);
        filters.Controls.Add(search, 3, 0);
        root.Controls.Add(filters, 0, 1);

        var results = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 2, RowCount = 1, Margin = new Padding(0) };
        results.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 52));
        results.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 48));
        repos = List("Dépôts Hugging Face");
        variants = List("Variantes et quantisations");
        results.Controls.Add(Pane("Dépôts · double-clique pour afficher les fichiers", repos), 0, 0);
        results.Controls.Add(Pane("Fichiers GGUF · taille totale", variants), 1, 0);
        root.Controls.Add(results, 0, 2);

        var install = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 4, RowCount = 1 };
        install.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        install.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 119));
        install.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 86));
        install.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 151));
        details = Label("Sélectionne un dépôt et une variante.", 9, Muted);
        fetch = Button("Voir les fichiers", async delegate { await Files(); });
        page = Button("Fiche", delegate { OpenPage(); });
        download = Button("Télécharger", async delegate { await Download(); }, true);
        install.Controls.Add(details, 0, 0);
        install.Controls.Add(fetch, 1, 0);
        install.Controls.Add(page, 2, 0);
        install.Controls.Add(download, 3, 0);
        root.Controls.Add(install, 0, 3);

        installed = List("Modèles installés");
        root.Controls.Add(Pane("Installés sur ce PC · sélectionne le modèle à charger", installed), 0, 4);

        var runtime = new FlowLayoutPanel { Dock = DockStyle.Fill, WrapContents = false, Margin = new Padding(0) };
        runtime.Controls.Add(new Label { Text = "Contexte", ForeColor = Muted, TextAlign = ContentAlignment.MiddleLeft, Width = 72, Height = 32 });
        context = new ComboBox { DropDownStyle = ComboBoxStyle.DropDownList, Width = 84, Margin = new Padding(0, 5, 8, 0), AccessibleName = "Contexte en tokens" };
        context.Items.Add("Auto ≥128k");
        context.Items.AddRange(ModelHub.ContextSizes.Cast<object>().ToArray());
        context.SelectedIndex = 0;
        load = Button("Charger dans Atelier", async delegate { await LoadSelected(); }, true);
        open = Button("Dossier local", delegate {
            Directory.CreateDirectory(hub.LibraryDirectory());
            Process.Start(hub.LibraryDirectory());
        });
        cancel = Button("Interrompre", delegate { if (operation != null) operation.Cancel(); });
        runtime.Controls.AddRange(new Control[] { context, load, open, cancel });
        root.Controls.Add(runtime, 0, 5);

        var bottom = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 1, RowCount = 2, Margin = new Padding(0) };
        bottom.RowStyles.Add(new RowStyle(SizeType.Absolute, 24));
        bottom.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
        state = Label(string.Format("RAM disponible · {0:N1} Gio  |  Réserve visée pour les projets · {1:N0} Gio", Machine.AvailableRam, Machine.WorkspaceReserve()), 9, Muted);
        progress = new ProgressBar { Dock = DockStyle.Fill, Maximum = 1000, Margin = new Padding(0, 2, 0, 0) };
        bottom.Controls.Add(state, 0, 0);
        bottom.Controls.Add(progress, 0, 1);
        root.Controls.Add(bottom, 0, 6);

        repos.DoubleClick += async delegate { if (operation == null) await Files(); };
        repos.SelectedIndexChanged += delegate { if (operation == null) { variants.Items.Clear(); RefreshControls(); } };
        variants.SelectedIndexChanged += delegate { RefreshControls(); };
        installed.SelectedIndexChanged += delegate { RefreshControls(); };
        context.SelectedIndexChanged += delegate { RefreshControls(); };
        query.KeyDown += async delegate(object sender, KeyEventArgs args) {
            if (args.KeyCode != Keys.Enter || operation != null) return;
            args.SuppressKeyPress = true;
            await Search();
        };
        repos.Items.AddRange(ModelHub.Favorites.Select(id => (object)ModelHub.Describe(id)).ToArray());
        repos.SelectedIndex = 0;
        Shown += async delegate {
            if (tabs.SelectedIndex == 1) await bench.Activate();
            else await OpenCatalog();
        };
        tabs.Selecting += delegate(object sender, TabControlCancelEventArgs args) {
            if (operation != null || bench.Busy || campaigns.Busy) args.Cancel = true;
        };
        tabs.SelectedIndexChanged += async delegate {
            if (!Visible) return;
            if (tabs.SelectedIndex == 1) await bench.Activate();
            else if (tabs.SelectedIndex == 2) campaigns.Activate();
            else await OpenCatalog();
        };
        FormClosing += delegate(object sender, FormClosingEventArgs args) {
            if (bench.Busy) { bench.RequestCancel(); args.Cancel = true; return; }
            if (campaigns.Busy) { campaigns.Cancel(); args.Cancel = true; return; }
            if (operation == null) return;
            operation.Cancel();
            args.Cancel = true;
        };
        FormClosed += delegate { hub.Dispose(); };
        RefreshInventory();
    }

    async Task OpenCatalog()
    {
            await Execute(async token => {
                active = await hub.Active(8080, token);
                activeContext = active == null ? 0 : await hub.ActiveContext(token);
                var preferred = hub.PreferredModel();
                if (preferred != null && preferred.Alias == active && preferred.Context == 0) context.SelectedIndex = 0;
                else if (context.Items.Contains(activeContext)) context.SelectedItem = activeContext;
                RefreshInventory();
                state.Text = active == null ? "Serveur local arrêté · sélectionne un modèle installé." : "Actif · " + active;
            });
            if (!IsDisposed && repos.SelectedItem != null && variants.Items.Count == 0) await Files();
    }

    static Label Label(string title, int size, Color color)
    {
        return new Label { Text = title, Font = new Font("Segoe UI", size), ForeColor = color, Dock = DockStyle.Fill, TextAlign = ContentAlignment.MiddleLeft, AutoEllipsis = true, Margin = new Padding(0) };
    }

    static Button Button(string title, EventHandler click, bool accent = false)
    {
        var button = new Button { Text = title, AutoSize = true, Height = 30, Margin = new Padding(2, 3, 5, 3), FlatStyle = FlatStyle.Flat,
            BackColor = accent ? Accent : Surface, ForeColor = accent ? Dark : Ink };
        button.FlatAppearance.BorderColor = Color.FromArgb(54, 70, 91);
        button.Click += click;
        return button;
    }

    static ListBox List(string name)
    {
        return new ListBox { Dock = DockStyle.Fill, BackColor = Dark, ForeColor = Ink, BorderStyle = BorderStyle.None,
            HorizontalScrollbar = true, IntegralHeight = false, AccessibleName = name };
    }

    static Control Pane(string title, Control body)
    {
        var panel = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 1, RowCount = 2, BackColor = Surface, Padding = new Padding(8), Margin = new Padding(0, 0, 6, 0) };
        panel.RowStyles.Add(new RowStyle(SizeType.Absolute, 28));
        panel.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
        panel.Controls.Add(Label(title, 10, Ink), 0, 0);
        panel.Controls.Add(body, 0, 1);
        return panel;
    }

    async Task Execute(Func<CancellationToken, Task> work)
    {
        if (operation != null) return;
        var source = new CancellationTokenSource();
        operation = source;
        RefreshControls();
        try { await work(source.Token); }
        catch (OperationCanceledException) { state.Text = source.IsCancellationRequested ? "Opération interrompue · téléchargement partiel conservé." : "Délai réseau dépassé."; }
        catch (Exception error) { state.Text = error.Message; }
        finally {
            operation = null;
            source.Dispose();
            RefreshControls();
        }
    }

    Task Search()
    {
        return Execute(async token => {
            state.Text = "Recherche Hugging Face…";
            var rows = await hub.Search(query.Text, moe.Checked, uncensored.Checked, token);
            repos.Items.Clear();
            variants.Items.Clear();
            repos.Items.AddRange(rows);
            if (rows.Length > 0) repos.SelectedIndex = 0;
            state.Text = rows.Length + " dépôt(s). Les étiquettes MoE / uncensored viennent des noms et balises Hugging Face.";
        });
    }

    Task Files()
    {
        var repository = repos.SelectedItem as ModelHub.Repository;
        if (repository == null) return Task.FromResult(false);
        return Execute(async token => {
            state.Text = "Lecture des fichiers et empreintes…";
            variants.Items.Clear();
            var files = await hub.Files(repository.Id, token);
            variants.Items.AddRange(files);
            if (files.Length > 0) variants.SelectedIndex = 0;
            state.Text = files.Length == 0 ? "Aucune variante GGUF publique complète avec SHA-256." : files.Length + " variante(s) vérifiable(s).";
        });
    }

    Task Download()
    {
        var variant = variants.SelectedItem as ModelHub.Variant;
        if (variant == null) return Task.FromResult(false);
        long need = hub.Required(variant);
        string notice = variant.Repo + "\n" + variant.Name + "\n\nTaille totale : " + ModelHub.Gigabytes(variant.Bytes)
            + "\nÀ télécharger : " + ModelHub.Gigabytes(need) + "\nDisque libre : " + ModelHub.Gigabytes(hub.FreeBytes())
            + "\n\n" + Fit(variant.Bytes) + "\n\nTélécharger et installer cette variante ?";
        if (MessageBox.Show(this, notice, "Autoriser le téléchargement", MessageBoxButtons.YesNo,
            MessageBoxIcon.Question, MessageBoxDefaultButton.Button2) != DialogResult.Yes) return Task.FromResult(false);
        return Execute(async token => {
            progress.Value = 0;
            state.Text = "Connexion à Hugging Face…";
            var meter = new Progress<ModelHub.Transfer>(transfer => {
                progress.Value = (int)Math.Min(1000, transfer.Done * 1000.0 / transfer.Total);
                state.Text = transfer.State + "  " + ModelHub.Gigabytes(transfer.Done) + " / " + ModelHub.Gigabytes(transfer.Total);
            });
            var model = await hub.Download(variant, meter, token);
            RefreshInventory(model.Alias);
            state.Text = "Installé · " + variant.Name + " · SHA-256 vérifié.";
        });
    }

    Task LoadSelected()
    {
        var model = installed.SelectedItem as ModelHub.Installed;
        if (model == null) return Task.FromResult(false);
        int tokens = context.SelectedItem is int ? (int)context.SelectedItem : 0;
        if (MessageBox.Show(this, model.Name + "\n" + (tokens == 0 ? "Contexte automatique · 128k minimum." : tokens + " tokens de contexte.") + "\n"
            + (model.Bytes > 0 ? Fit(model.Bytes) + "\n\n" : "\n")
            + string.Format("Réserve RAM visée · {0:N0} Gio. Le moteur ajuste le placement GPU et compresse le cache de contexte en Q8.\n\n", Machine.WorkspaceReserve())
            + "Le serveur local sera redémarré avec ce modèle. Les clients connectés peuvent être interrompus.",
            "Charger ce modèle", MessageBoxButtons.YesNo, MessageBoxIcon.Question, MessageBoxDefaultButton.Button2) != DialogResult.Yes) return Task.FromResult(false);
        return Execute(async token => {
            state.Text = "Chargement dans llama.cpp…";
            try {
                await hub.Load(model, tokens, token);
                active = model.Alias;
                activeContext = await hub.ActiveContext(token);
                state.Text = "Actif · " + model.Alias + " · " + activeContext.ToString("N0") + " tokens chargés";
            } finally { RefreshInventory(model.Alias); }
        });
    }

    void OpenPage()
    {
        var repository = repos.SelectedItem as ModelHub.Repository;
        if (repository != null)
            Process.Start("https://huggingface.co/" + string.Join("/", repository.Id.Split('/').Select(Uri.EscapeDataString)));
    }

    void RefreshInventory(string selection = null)
    {
        installed.Items.Clear();
        foreach (var item in hub.Inventory()) {
            item.Name = item.Name.Replace("\n", " · ");
            if (item.Bytes > 0) item.Name += " · " + ModelHub.Gigabytes(item.Bytes);
            if (item.Alias == active) item.Name = "ACTIF  ·  " + item.Name;
            int index = installed.Items.Add(item);
            if (item.Alias == (selection ?? active)) installed.SelectedIndex = index;
        }
        if (installed.SelectedIndex < 0 && installed.Items.Count > 0) installed.SelectedIndex = 0;
        RefreshControls();
    }

    void RefreshControls()
    {
        if (cancel == null) return;
        bool idle = operation == null;
        var variant = variants.SelectedItem as ModelHub.Variant;
        var current = installed.SelectedItem as ModelHub.Installed;
        search.Enabled = query.Enabled = moe.Enabled = uncensored.Enabled = idle;
        repos.Enabled = variants.Enabled = installed.Enabled = context.Enabled = idle;
        fetch.Enabled = page.Enabled = idle && repos.SelectedItem != null;
        download.Enabled = idle && variant != null;
        load.Enabled = idle && current != null;
        cancel.Enabled = !idle;
        details.Text = variant == null ? "Nom du modèle ou identifiant auteur/dépôt. Q4_K_M en premier." : Fit(variant.Bytes);
    }

    static string Fit(long size)
    {
        return string.Format("Poids du modèle · {0:N1} Gio. Le budget machine sera vérifié au chargement.", size / 1073741824.0);
    }
}
