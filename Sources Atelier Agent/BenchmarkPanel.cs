using System;
using System.Collections.Generic;
using System.Drawing;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;

sealed class BenchmarkPanel : UserControl
{
    static readonly Color Dark = Color.FromArgb(13, 17, 24);
    static readonly Color Surface = Color.FromArgb(23, 30, 42);
    static readonly Color Ink = Color.FromArgb(232, 241, 249);
    static readonly Color Accent = Color.FromArgb(95, 246, 214);
    static readonly Color Muted = Color.FromArgb(158, 174, 193);
    readonly Benchmark bench = new Benchmark();
    readonly LiveContext live = new LiveContext(8080);
    readonly System.Windows.Forms.Timer contextTimer = new System.Windows.Forms.Timer { Interval = 2000 };
    readonly Machine machine = new Machine();
    readonly Label model, context, hardware, status, details, liveState;
    readonly ComboBox size;
    readonly Button run, refresh, stop, export;
    readonly DataGridView results;
    CancellationTokenSource session;
    Benchmark.Profile active;
    Machine.Sample sample;
    bool initialized, contextPolling;

    internal bool Busy { get { return session != null; } }

    public BenchmarkPanel()
    {
        Dock = DockStyle.Fill;
        BackColor = Dark;
        Font = new Font("Segoe UI", 10);
        var layout = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 1, RowCount = 9, Padding = new Padding(14, 9, 14, 10) };
        foreach (int height in new[] { 45, 30, 28, 28, 25, 42 }) layout.RowStyles.Add(new RowStyle(SizeType.Absolute, height));
        layout.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
        layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 76));
        layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 29));
        Controls.Add(layout);
        layout.Controls.Add(Label("Banc d’essai LLM", 22, Accent), 0, 0);
        model = Label("Modèle actif —", 11, Ink);
        context = Label("Contexte —", 10, Accent);
        hardware = Label("Configuration —", 9, Muted);
        layout.Controls.Add(model, 0, 1);
        layout.Controls.Add(context, 0, 2);
        layout.Controls.Add(hardware, 0, 3);
        liveState = Label("Occupation instantanée · —", 9, Accent);
        layout.Controls.Add(liveState, 0, 4);

        var controls = new FlowLayoutPanel { Dock = DockStyle.Fill, WrapContents = false, Margin = new Padding(0) };
        size = new ComboBox { Width = 165, Margin = new Padding(0, 6, 8, 0), DropDownStyle = ComboBoxStyle.DropDownList, BackColor = Surface, ForeColor = Ink, AccessibleName = "Taille de l’essai en tokens" };
        size.Items.AddRange(new object[] {
            new Preset("Rapide · 256", 256), new Preset("Prototype · 1 024", 1024), new Preset("Projet · 4 096", 4096),
            new Preset("Projet · 8 192", 8192), new Preset("Près de la limite", -1)
        });
        size.SelectedIndex = 0;
        run = Button("Mesurer", async delegate { await RunTest(); }, true);
        refresh = Button("Actualiser", async delegate { await RefreshInfo(); });
        stop = Button("Arrêter", delegate { RequestCancel(); });
        export = Button("Exporter CSV", delegate { Export(); });
        controls.Controls.AddRange(new Control[] { size, run, refresh, stop, export });
        layout.Controls.Add(controls, 0, 5);

        results = new DataGridView {
            Dock = DockStyle.Fill, ReadOnly = true, AllowUserToAddRows = false, AllowUserToDeleteRows = false,
            RowHeadersVisible = false, MultiSelect = false, SelectionMode = DataGridViewSelectionMode.FullRowSelect,
            BackgroundColor = Surface, BorderStyle = BorderStyle.None, GridColor = Color.FromArgb(44, 56, 73),
            EnableHeadersVisualStyles = false, AutoSizeColumnsMode = DataGridViewAutoSizeColumnsMode.Fill,
            RowTemplate = { Height = 28 }, Margin = new Padding(0)
        };
        results.ColumnHeadersDefaultCellStyle.BackColor = Surface;
        results.ColumnHeadersDefaultCellStyle.ForeColor = Muted;
        results.ColumnHeadersDefaultCellStyle.SelectionBackColor = Surface;
        results.DefaultCellStyle.BackColor = Dark;
        results.DefaultCellStyle.ForeColor = Ink;
        results.DefaultCellStyle.SelectionBackColor = Color.FromArgb(40, 62, 76);
        results.DefaultCellStyle.SelectionForeColor = Ink;
        results.Font = new Font("Segoe UI", 9);
        foreach (string name in new[] { "Date", "Modèle", "Entrée / sortie", "Entrée t/s", "Sortie t/s", "Durée", "Pic RAM / VRAM" })
            results.Columns.Add(name, name);
        results.Columns[0].FillWeight = 75;
        results.Columns[1].FillWeight = 150;
        results.Columns[3].FillWeight = 72;
        results.Columns[4].FillWeight = 72;
        results.Columns[5].FillWeight = 60;
        layout.Controls.Add(results, 0, 6);
        details = Label("Sélectionne une mesure pour consulter sa configuration.", 9, Muted);
        layout.Controls.Add(details, 0, 7);
        status = Label("Corpus GDScript fixe · cache de prompt désactivé · pics échantillonnés", 9, Accent);
        layout.Controls.Add(status, 0, 8);
        contextTimer.Tick += async delegate { await UpdateLive(); };
        results.SelectionChanged += delegate { ShowResult(); };
        UpdateButtons();
    }

    static Label Label(string name, int points, Color color)
    {
        return new Label { Dock = DockStyle.Fill, Text = name, ForeColor = color, Font = new Font("Segoe UI", points),
            TextAlign = ContentAlignment.MiddleLeft, AutoEllipsis = true, Margin = new Padding(0) };
    }

    static Button Button(string name, EventHandler handler, bool accent = false)
    {
        var button = new Button { Text = name, AutoSize = true, Height = 31, FlatStyle = FlatStyle.Flat,
            BackColor = accent ? Accent : Surface, ForeColor = accent ? Dark : Ink, Margin = new Padding(0, 3, 7, 0) };
        button.FlatAppearance.BorderColor = Color.FromArgb(53, 69, 88);
        button.Click += handler;
        return button;
    }

    sealed class Preset
    {
        public string Name;
        public int Tokens;
        public Preset(string name, int tokens) { Name = name; Tokens = tokens; }
        public override string ToString() { return Name; }
    }

    internal async Task Activate()
    {
        if (Busy || IsDisposed) return;
        if (!initialized) { initialized = true; ReloadHistory(); }
        contextTimer.Start();
        await Task.WhenAll(RefreshInfo(), UpdateLive());
    }

    async Task UpdateLive()
    {
        if (contextPolling || !Visible || IsDisposed) return;
        contextPolling = true;
        try {
            var state = await live.Read();
            if (!IsDisposed) liveState.Text = "Occupation instantanée · " + state.Value + " tokens · " + state.State;
        } finally { contextPolling = false; }
    }

    internal void RequestCancel()
    {
        if (session == null) return;
        status.Text = "Arrêt demandé…";
        session.Cancel();
    }

    async Task Perform(Func<CancellationToken, Task> action)
    {
        if (Busy) return;
        var source = new CancellationTokenSource();
        session = source;
        UpdateButtons();
        try { await action(source.Token); }
        catch (OperationCanceledException) { status.Text = source.IsCancellationRequested ? "Essai interrompu." : "Délai dépassé."; }
        catch (Exception error) { status.Text = AgentEngine.Clip(error.Message, 325); }
        finally { session = null; source.Dispose(); UpdateButtons(); }
    }

    Task RefreshInfo()
    {
        return Perform(async token => {
            active = null;
            model.Text = "Lecture du modèle local…";
            context.Text = "Contexte —";
            sample = await Task.Run(() => machine.Read(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData)), token);
            hardware.Text = string.Format("{0}  ·  {1:F0} Gio RAM, {2:F1} Gio libres  ·  {3}  ·  VRAM {4} / {5}",
                machine.CpuName, sample.RamCapacity, sample.RamCapacity - sample.RamUsed, sample.GpuName ?? "GPU non mesuré", Readout(sample.VramUsed), Readout(sample.VramCapacity));
            try {
                active = await bench.Describe(token);
                model.Text = (active.File ?? active.Model) + (string.IsNullOrEmpty(active.Quant) ? "" : "  ·  " + active.Quant);
                UpdateContext();
                status.Text = "Corpus GDScript fixe · 64 tokens de sortie visés · cache désactivé.";
            } catch (Exception) {
                model.Text = "Modèle local indisponible";
                throw;
            }
        });
    }

    Task RunTest()
    {
        if (active == null) return Task.FromResult(false);
        var preset = (Preset)size.SelectedItem;
        int requested = preset.Tokens < 0 ? active.Loaded - 96 : preset.Tokens;
        if (requested + 96 > active.Loaded || requested < 64) {
            status.Text = "Ce test dépasse le contexte actuellement chargé. Choisis un essai plus court ou relance le modèle avec un contexte supérieur.";
            return Task.FromResult(false);
        }
        if (requested >= 4096 && MessageBox.Show(this,
            requested.ToString("N0") + " tokens d’entrée seront traités sans cache. L’essai peut durer plusieurs minutes.",
            "Tester le contexte", MessageBoxButtons.YesNo, MessageBoxIcon.Question, MessageBoxDefaultButton.Button2) != DialogResult.Yes)
            return Task.FromResult(false);
        return Perform(async token => {
            var profile = await bench.Describe(token);
            if (profile.Model != active.Model || profile.Loaded != active.Loaded) {
                active = profile;
                UpdateContext();
                throw new InvalidOperationException("Le serveur a changé de profil. Sélectionne la taille de test à nouveau.");
            }
            var result = await bench.Measure(profile, requested, 64, new Progress<string>(message => status.Text = message), token);
            ReloadHistory();
            UpdateContext();
            status.Text = string.Format("{0:N0} tokens traités · {1:F1} tok/s en génération · {2:F1} s{3}",
                result.Input, result.GenerationRate, result.Seconds, result.Truncated || result.Input < result.Requested ? " · contexte incomplet" : "");
        });
    }

    void UpdateContext()
    {
        if (active == null) return;
        var comparable = bench.History().Where(item => item.Model == active.Model && item.Loaded == active.Loaded &&
            item.Cpu == machine.CpuName && item.Gpu == (sample == null ? null : sample.GpuName) &&
            item.Driver == (sample == null ? null : sample.Driver) &&
            sample != null && Math.Abs(item.Ram - sample.RamCapacity) < 0.5 && item.Vram == Optional(sample.VramCapacity) &&
            item.Input >= item.Requested && !item.Truncated);
        int largest = comparable.Select(item => item.Input).DefaultIfEmpty(0).Max();
        context.Text = "Chargé  " + Tokens(active.Loaded) + "    ·    Déclaré par le modèle  " + Tokens(active.Training)
            + "    ·    Plus longue entrée vérifiée sur ce profil  " + Tokens(largest);
    }

    void ReloadHistory()
    {
        results.Rows.Clear();
        foreach (var item in bench.History()) {
            DateTimeOffset when;
            string date = DateTimeOffset.TryParse(item.At, out when) ? when.LocalDateTime.ToString("dd/MM HH:mm") : item.At;
            int row = results.Rows.Add(date, item.File ?? item.Model, item.Input.ToString("N0") + " / " + item.Output,
                item.PromptRate.ToString("F1"), item.GenerationRate.ToString("F1"), item.Seconds.ToString("F1") + " s",
                item.RamPeak.ToString("F1") + " / " + (item.VramPeak.HasValue ? item.VramPeak.Value.ToString("F1") : "—") + " Gio");
            results.Rows[row].Tag = item;
        }
        if (results.Rows.Count > 0) {
            results.CurrentCell = results.Rows[0].Cells[0];
            ShowResult();
        }
    }

    void ShowResult()
    {
        var item = results.CurrentRow == null ? null : results.CurrentRow.Tag as Benchmark.Run;
        if (item == null) return;
        details.Text = string.Format(
            "{0} · {1:F0} Gio RAM · {2} · {3} de VRAM · pilote {4}\nPréremplissage {5:F1} s · contexte chargé {6} · entrée demandée {7} · {8}\nMarge minimale observée : RAM {9:F1} Gio · VRAM {10} · pic GPU {11}",
            item.Cpu, item.Ram, item.Gpu ?? "GPU non mesuré", item.Vram.HasValue ? Readout(item.Vram.Value) : "—", item.Driver ?? "—",
            item.PrefillSeconds, Tokens(item.Loaded), Tokens(item.Requested), item.Truncated || item.Input < item.Requested ? "test incomplet" : "entrée complète",
            Math.Max(0, item.Ram - item.RamPeak), item.Vram.HasValue && item.VramPeak.HasValue ? Readout(Math.Max(0, item.Vram.Value - item.VramPeak.Value)) : "—",
            item.GpuTempPeak.HasValue ? item.GpuTempPeak.Value.ToString("F0") + " °C" : "—");
    }

    void UpdateButtons()
    {
        run.Enabled = !Busy && active != null && active.Loaded > 0;
        refresh.Enabled = size.Enabled = !Busy;
        export.Enabled = !Busy && results.Rows.Count > 0;
        stop.Enabled = Busy;
    }

    void Export()
    {
        try {
            using (var dialog = new SaveFileDialog { FileName = "Atelier-Agent-banc-essai.csv", Filter = "CSV (*.csv)|*.csv", AddExtension = true }) {
                if (dialog.ShowDialog(this) != DialogResult.OK) return;
                bench.Export(dialog.FileName);
                status.Text = "Mesures exportées.";
            }
        } catch (Exception error) { status.Text = error.Message; }
    }

    static string Tokens(int count) { return count > 0 ? count.ToString("N0") + " tokens" : "—"; }
    static string Readout(double value) { return double.IsNaN(value) ? "—" : value.ToString("F1") + " Gio"; }
    static double? Optional(double value) { return double.IsNaN(value) ? (double?)null : value; }

    protected override void Dispose(bool disposing)
    {
        if (disposing) { contextTimer.Stop(); contextTimer.Dispose(); RequestCancel(); live.Dispose(); bench.Dispose(); }
        base.Dispose(disposing);
    }
}
