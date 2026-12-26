using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;

sealed class AgentWindow : Form
{
    static readonly Color Background = Color.FromArgb(10, 15, 23);
    static readonly Color Surface = Color.FromArgb(17, 25, 38);
    static readonly Color Border = Color.FromArgb(40, 57, 74);
    static readonly Color Ink = Color.FromArgb(234, 242, 249);
    static readonly Color Muted = Color.FromArgb(152, 172, 196);
    static readonly Color Accent = Color.FromArgb(108, 245, 209);
    static readonly string Local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
    static readonly string Data = Path.Combine(Local, "AtelierAgent");
    readonly ComboBox mode;
    readonly RichTextBox transcript, activity;
    readonly TextBox input;
    readonly Label status, projectName, diskMode, inferenceSummary;
    readonly MetricCard cpu, memory, gpu, vram, contextMetric;
    readonly Button godotOpen, godotTest, unrealCheck, leaveFolder;
    readonly MobileAccess mobile = new MobileAccess();
    readonly OpenCodeBridge openCode = new OpenCodeBridge(Path.Combine(Data,"opencode-sessions.json"));
    readonly MobileProjects mobileProjects = new MobileProjects(Path.Combine(Data, "mobile-projects.txt"));
    readonly LiveContext liveContext = new LiveContext(8080);
    LiveContext.Reading lastContext = new LiveContext.Reading();
    readonly Machine machine = new Machine();
    readonly Button send, cancel, choose, reset;
    readonly CheckBox thinking, useOpenCode;
    readonly Button allowShared, denyShared;
    MobileAgentRun sharedTask;
    readonly FlowLayoutPanel contextBadges;
    readonly Button imageButton, planButton;
    readonly ComboBox projectBudget;
    string imageData, imageName, lastBadges;
    readonly System.Windows.Forms.Timer timer = new System.Windows.Forms.Timer { Interval = 7000 };
    readonly System.Windows.Forms.Timer samples = new System.Windows.Forms.Timer { Interval = 2000 };
    CancellationTokenSource operation;
    string workspace;
    readonly System.Collections.Generic.List<string> referenceFolders = new System.Collections.Generic.List<string>();
    bool allowWeb = true;
    string reviewWorkspace;
    ChangeReview lastReview;
    string model, modelLabel;
    bool probing, sampling, projectAction, contextPolling, lowMemory;

    AgentWindow()
    {
        DocumentInput.Missing += OfferReader;
        Text = "Atelier Agent";
        BackColor = Background;
        ForeColor = Ink;
        Font = new Font("Segoe UI", 10);
        StartPosition = FormStartPosition.CenterScreen;
        AutoScaleMode = AutoScaleMode.Dpi;
        ClientSize = new Size(1320, 860);
        MinimumSize = new Size(960, 690);
        Directory.CreateDirectory(Data);

        var root = Grid(2, 4, Background);
        root.Padding = new Padding(18, 10, 18, 16);
        root.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 193));
        root.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        root.RowStyles.Add(new RowStyle(SizeType.Absolute, 65));
        root.RowStyles.Add(new RowStyle(SizeType.Absolute, 132));
        root.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
        root.RowStyles.Add(new RowStyle(SizeType.Absolute, 210));
        Controls.Add(root);

        var header = Grid(3, 1, Background);
        header.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 192));
        header.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 53));
        header.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 47));
        header.Controls.Add(MakeLabel("◇  Atelier", 24, Accent, true), 0, 0);
        projectName = MakeLabel("Aucun dossier projet", 11, Muted);
        header.Controls.Add(projectName, 1, 0);
        status = MakeLabel("Vérification du modèle…", 10, Muted);
        status.TextAlign = ContentAlignment.MiddleRight;
        header.Controls.Add(status, 2, 0);
        root.Controls.Add(header, 0, 0);
        root.SetColumnSpan(header, 2);

        var live = Grid(5, 1, Background);
        live.Margin = new Padding(0, 0, 0, 9);
        for (int i = 0; i < 4; i++) live.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 19));
        live.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 24));
        cpu = new MetricCard("CPU", Accent);
        memory = new MetricCard("RAM", Color.FromArgb(150, 189, 255));
        gpu = new MetricCard("GPU", Accent);
        vram = new MetricCard("VRAM", Color.FromArgb(193, 163, 255));
        contextMetric = new MetricCard("CONTEXTE LLM · TOKENS", Color.FromArgb(249, 203, 132), false);
        contextMetric.Margin = new Padding(0);
        live.Controls.Add(cpu, 0, 0);
        live.Controls.Add(memory, 1, 0);
        live.Controls.Add(gpu, 2, 0);
        live.Controls.Add(vram, 3, 0);
        live.Controls.Add(contextMetric, 4, 0);
        root.Controls.Add(live, 0, 1);
        root.SetColumnSpan(live, 2);

        var sidebar = new FlowLayoutPanel {
            Dock = DockStyle.Fill, Padding = new Padding(10, 6, 10, 7), Margin = new Padding(0, 0, 11, 0),
            BackColor = Surface, FlowDirection = FlowDirection.TopDown, WrapContents = false, AutoScroll = true
        };
        choose = MakeButton("Ouvrir un dossier", delegate { PickProject(); });
        reset = MakeButton("Nouveau chat", delegate { NewChat(); });
        var history = MakeButton("Centre Atelier", delegate { OpenCenter(); });
        var server = MakeButton("IA locale", delegate { OpenServer(); });
        var modelList = MakeButton("Modèles", delegate { ShowModels(); });
        var bench = MakeButton("Banc d’essai", delegate { ShowModels(true); });
        leaveFolder = MakeButton("Sans dossier", delegate { if (operation == null && !projectAction) SetWorkspace(null); });
        godotOpen = MakeButton("Éditeur Godot", delegate { OpenProject(false); });
        godotTest = MakeButton("Tester Godot", async delegate { await ProjectCommand(true); });
        unrealCheck = MakeButton("Diagnostic Unreal", async delegate { await CheckUnreal(); });
        AddNavigation(sidebar, "ESPACE DE TRAVAIL", MakeButton("＋  Créer un projet", delegate { CreateProject(); }, true), choose, leaveFolder, reset, history, MakeButton("Accès iPhone", delegate { mobile.Show(this); }));
        AddNavigation(sidebar, "OUTILS PROJET",
            godotOpen,
            MakeButton("VS Code", delegate { OpenProject(true); }),
            MakeButton("Lancer projet", async delegate { await LaunchProject(); }),
            MakeButton("Git", async delegate { await ProjectCommand(false); }),
            godotTest, unrealCheck,
            MakeButton("Modifications", delegate { OpenReview(); }), MakeButton("Accès", delegate { OpenAccess(); }));
        AddNavigation(sidebar, "MODÈLES LOCAUX", server, modelList, bench, MakeButton("Comparer sur projet",delegate {
            if(operation!=null || projectAction || !Directory.Exists(workspace)){Log("Ouvre un projet et attends que l’agent soit disponible.");return;}
            using(var duel=new ProjectDuel(workspace,ConfirmCommand))duel.ShowDialog(this);
        }), MakeButton("Contexte", async delegate { await ConfigureContext(false); }));
        diskMode = MakeLabel("Stockage —", 9, Muted);
        diskMode.Dock = DockStyle.None;
        diskMode.Size = new Size(148, 29);
        sidebar.Controls.Add(diskMode);
        root.Controls.Add(sidebar, 0, 2);
        root.SetRowSpan(sidebar, 2);
        inferenceSummary = MakeLabel("Inférence —", 9, Accent);
        inferenceSummary.TextAlign = ContentAlignment.TopRight;
        inferenceSummary.Padding = new Padding(0, 5, 0, 0);

        var content = Grid(2, 1, Background);
        content.Margin = new Padding(0, 0, 0, 10);
        content.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        content.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 270));
        transcript = AddPane(content, 0, "Conversation", Ink);
        activity = AddPane(content, 1, "Activité", Muted);
        root.Controls.Add(content, 1, 2);

        var compose = Grid(2, 4, Surface);
        compose.Padding = new Padding(12, 8, 12, 4);
        compose.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 123));
        compose.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        compose.RowStyles.Add(new RowStyle(SizeType.Absolute, 65));
        compose.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
        compose.RowStyles.Add(new RowStyle(SizeType.Absolute, 34));
        compose.RowStyles.Add(new RowStyle(SizeType.Absolute, 53));
        input = new TextBox { Dock = DockStyle.Fill, Multiline = true, ScrollBars = ScrollBars.Vertical, Font = Font, BackColor = Background, ForeColor = Ink, BorderStyle = BorderStyle.FixedSingle };
        input.AccessibleName = "Message";
        compose.Controls.Add(input, 0, 0);
        compose.SetColumnSpan(input, 2);
        mode = new ComboBox { Dock = DockStyle.Fill, BackColor = Background, ForeColor = Ink, FlatStyle = FlatStyle.Flat, DropDownStyle = ComboBoxStyle.DropDownList, DrawMode = DrawMode.OwnerDrawFixed, ItemHeight = 22, AccessibleName = "Mode d’agent" };
        mode.Items.AddRange(new object[] { AgentEngine.AutoMode, "Assistant général", "Discussion", "Agent", "Projet", "Recherche", AgentEngine.AuditMode });
        mode.SelectedIndex = 0;
        mode.DrawItem += delegate(object sender, DrawItemEventArgs args) {
            bool focused = (args.State & DrawItemState.Selected) != 0;
            using (var fill = new SolidBrush(focused ? Border : Background))
                args.Graphics.FillRectangle(fill, args.Bounds);
            if (args.Index >= 0)
                TextRenderer.DrawText(args.Graphics, mode.Items[args.Index].ToString(), Font,
                    Rectangle.Inflate(args.Bounds, -4, 0), Ink,
                    TextFormatFlags.Left | TextFormatFlags.VerticalCenter);
        };
        compose.Controls.Add(mode, 0, 1);
        var controls = Flow();
        controls.FlowDirection = FlowDirection.RightToLeft;
        send = MakeButton("Envoyer", async delegate { await Send(); }, true);
        cancel = MakeButton("Arrêter", delegate { if (operation != null) operation.Cancel(); });
        cancel.Enabled = false;
        thinking = new CheckBox { Text = "Thinking", ForeColor = Muted, AutoSize = true, Margin = new Padding(4, 6, 9, 0) };
        planButton = MakeButton("Plan seul", async delegate { await Send(true); });
        imageButton = MakeButton("▣ Image", delegate { AttachImage(); });
        projectBudget = new ComboBox { DropDownStyle = ComboBoxStyle.DropDownList, Width = 104, Margin = new Padding(3, 6, 4, 0), FlatStyle = FlatStyle.Flat,
            BackColor = Background, ForeColor = Ink, AccessibleName = "Budget de contexte par phase projet" };
        projectBudget.Items.AddRange(new object[] { "12k / phase", "24k / phase", "48k / phase" });
        projectBudget.SelectedIndex = 1;
        controls.Controls.AddRange(new Control[] {
            send, cancel, thinking, MakeButton("Joindre fichier", delegate { AttachText(); }), imageButton, planButton, projectBudget
        });
        var telemetry = Grid(2, 1, Surface);
        telemetry.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
        telemetry.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        telemetry.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 119));
        contextBadges = Flow();
        contextBadges.WrapContents = true;
        contextBadges.AutoScroll = true;
        contextBadges.AccessibleName = "Sources transmises au modèle";
        telemetry.Controls.Add(contextBadges, 0, 0);
        telemetry.Controls.Add(inferenceSummary, 1, 0);
        var routing = Flow();
        useOpenCode = new CheckBox { Text = "Envoyer à OpenCode", ForeColor = Ink, AutoSize = true, Margin = new Padding(3, 7, 9, 0) };
        useOpenCode.CheckedChanged += delegate { UpdateModeControls(); };
        routing.Controls.Add(useOpenCode);
        routing.Controls.Add(MakeButton("Ouvrir OpenCode", delegate {
            try { Process.Start(OpenCodeBridge.SessionUrl(OpenCodeBridge.Origin, openCode.Current(workspace))); }
            catch (Exception error) { Log(error.Message); }
        }));
        allowShared = MakeButton("Autoriser", delegate { if (sharedTask != null) sharedTask.ReplyCurrent(true); });
        denyShared = MakeButton("Refuser", delegate { if (sharedTask != null) sharedTask.ReplyCurrent(false); });
        routing.Controls.Add(allowShared);
        routing.Controls.Add(denyShared);
        compose.Controls.Add(routing, 0, 2);
        compose.SetColumnSpan(routing, 2);
        compose.Controls.Add(telemetry, 0, 3);
        compose.SetColumnSpan(telemetry, 2);
        ShowContextBadges("Contexte de l’inférence");
        mode.SelectedIndexChanged += delegate { UpdateModeControls(); };
        UpdateModeControls();
        compose.Controls.Add(controls, 1, 1);
        input.KeyDown += async delegate(object sender, KeyEventArgs args) {
            if (!args.Control || args.KeyCode != Keys.Enter) return;
            args.SuppressKeyPress = true;
            await Send();
        };
        root.Controls.Add(compose, 1, 3);
        mobile.SelectProject = SelectMobileProject;
        mobile.StartAgent = StartMobileAgent;
        mobile.ResetConversation = ResetMobileConversation;
        mobile.ApplyAgent = ApplyMobileAgent;
        LoadWorkspace();
        timer.Tick += async delegate { await Probe(); };
        samples.Tick += async delegate { UpdateModeControls(); await Task.WhenAll(SampleMachine(), SampleContext()); };
        Shown += async delegate { try { mobile.Start(); } catch (Exception e) { Log("Suivi mobile · " + e.Message); } timer.Start(); samples.Start(); input.Focus(); await Task.WhenAll(Probe(), SampleMachine(), SampleContext()); };
        FormClosing += delegate(object sender, FormClosingEventArgs args) {
            if (operation == null) return;
            operation.Cancel();
            args.Cancel = true;
            Log("Arrêt demandé. Ferme la fenêtre après la fin de l’arrêt.");
        };
        FormClosed += delegate { mobile.Dispose(); timer.Stop(); samples.Stop(); liveContext.Dispose(); ClearInspection(); };
    }

    static TableLayoutPanel Grid(int columns, int rows, Color color)
    {
        return new TableLayoutPanel { Dock = DockStyle.Fill, Margin = new Padding(0), ColumnCount = columns, RowCount = rows, BackColor = color };
    }

    static FlowLayoutPanel Flow()
    {
        return new FlowLayoutPanel { Dock = DockStyle.Fill, Margin = new Padding(0), WrapContents = false };
    }

    static Label MakeLabel(string text, int size, Color color, bool bold = false)
    {
        return new Label { Dock = DockStyle.Fill, Text = text, ForeColor = color, Font = new Font("Segoe UI", size, bold ? FontStyle.Bold : FontStyle.Regular), TextAlign = ContentAlignment.MiddleLeft, AutoEllipsis = true };
    }

    static void AddNavigation(FlowLayoutPanel sidebar, string title, params Button[] buttons)
    {
        var label = MakeLabel(title, 8, Muted, true);
        label.Dock = DockStyle.None;
        label.Size = new Size(145, 25);
        label.Margin = new Padding(4, 7, 0, 0);
        sidebar.Controls.Add(label);
        foreach (var button in buttons) {
            button.AutoSize = false;
            button.Size = new Size(150, 29);
            button.TextAlign = ContentAlignment.MiddleLeft;
            button.FlatAppearance.BorderSize = 0;
            button.Margin = new Padding(0, 0, 0, 2);
            sidebar.Controls.Add(button);
        }
    }

    readonly System.Collections.Generic.List<System.Collections.Generic.KeyValuePair<string,string>> inspected =
        new System.Collections.Generic.List<System.Collections.Generic.KeyValuePair<string,string>>();
    readonly string inspectFolder=Path.Combine(Path.GetTempPath(),"Atelier-Contexte-"+Guid.NewGuid().ToString("N"));
    void ClearInspection()
    {
        foreach(var pair in inspected) {
            try {File.Delete(pair.Value);} catch(IOException) {} catch(UnauthorizedAccessException) {}
        }
        inspected.Clear();
        try {if(Directory.Exists(inspectFolder))Directory.Delete(inspectFolder,false);} catch(IOException) {} catch(UnauthorizedAccessException) {}
    }
    void InspectContext(string source)
    {
        if (inspected.Count==0) return;
        using(var form=new Form {Text="Contexte transmis · dernier échange",Size=new Size(860,560),StartPosition=FormStartPosition.CenterParent}) {
            var list=new ComboBox {Dock=DockStyle.Top,DropDownStyle=ComboBoxStyle.DropDownList};
            var box=new RichTextBox {Dock=DockStyle.Fill,ReadOnly=true,WordWrap=true};
            var calls=inspected.ToArray();
            list.Items.AddRange(calls.Select(p=>(object)p.Key).ToArray());
            list.SelectedIndexChanged+=delegate {
                try {box.Text=File.ReadAllText(calls[list.SelectedIndex].Value);}
                catch(IOException e){box.Text=e.Message;}
                string[] markers = source.Contains("Web") ? new[]{"web_read","web_search"} :
                    source.Contains("Dépôt") ? new[]{"read_file","search_text","godot_map","list_directory","reference_read"} :
                    source.Contains("Terminal") ? new[]{"run_command"} : source.Contains("Godot") ? new[]{"godot_info"} :
                    source.Contains("PC") ? new[]{"pc_status"} : new string[0];
                foreach(string marker in markers) {
                    int offset=box.Text.LastIndexOf(marker,StringComparison.Ordinal);
                    if(offset>=0){box.Select(offset,marker.Length);box.ScrollToCaret();break;}
                }
            };
            list.SelectedIndex=calls.Length-1;
            form.Controls.Add(box);form.Controls.Add(list);ReportReader.Attach(form,box);form.ShowDialog(this);
        }
    }
    void ShowContextBadges(string text)
    {
        if (contextBadges.AccessibleDescription == text) return;
        contextBadges.AccessibleDescription = text;
        contextBadges.SuspendLayout();
        try {
            while (contextBadges.Controls.Count > 0) contextBadges.Controls[0].Dispose();
            string[] items = text.Split(new[] { "  ·  " }, StringSplitOptions.None);
            foreach (string item in items) {
                var badge = new Label {
                    AutoSize = true, Text = item, UseMnemonic = false,
                    Font = contextBadges.Font,
                    BackColor = Color.FromArgb(26, 43, 55), ForeColor = Accent,
                    Padding = new Padding(7, 3, 7, 3), Margin = new Padding(0, 2, 5, 0)
                };
                badge.Cursor=Cursors.Hand;
                badge.Click+=delegate {InspectContext(badge.Text);};
                contextBadges.Controls.Add(badge);
            }
        } finally { contextBadges.ResumeLayout(); }
    }

    static Button MakeButton(string text, EventHandler action, bool primary = false)
    {
        var button = new Button { Text = text, AutoSize = true, Height = 29, FlatStyle = FlatStyle.Flat, BackColor = primary ? Accent : Surface, ForeColor = primary ? Background : Ink, Padding = new Padding(6, 0, 6, 0), Margin = new Padding(3, 1, 3, 0), Cursor = Cursors.Hand };
        button.FlatAppearance.BorderColor = primary ? Accent : Border;
        button.FlatAppearance.MouseOverBackColor = primary ? Color.FromArgb(156, 250, 229) : Color.FromArgb(30, 49, 65);
        button.Click += action;
        return button;
    }

    RichTextBox AddPane(TableLayoutPanel parent, int column, string caption, Color color)
    {
        var panel = Grid(1, 2, Surface);
        panel.Margin = new Padding(column == 0 ? 0 : 6, 0, column == 0 ? 6 : 0, 0);
        panel.Padding = new Padding(14, 3, 14, 12);
        panel.RowStyles.Add(new RowStyle(SizeType.Absolute, 42));
        panel.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
        var title = Grid(2, 1, Surface);
        title.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        title.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
        title.Controls.Add(MakeLabel(caption, 12, Ink, true), 0, 0);
        if (column == 0) {
            var toggle = MakeButton("Masquer l’activité", delegate(object sender, EventArgs args) {
                bool open = parent.ColumnStyles[1].Width > 0;
                parent.ColumnStyles[1].Width = open ? 0 : 270;
                var activityPane = parent.GetControlFromPosition(1, 0);
                if (activityPane != null) activityPane.Visible = !open;
                ((Button)sender).Text = open ? "Afficher l’activité" : "Masquer l’activité";
            });
            toggle.Anchor = AnchorStyles.Right;
            title.Controls.Add(toggle, 1, 0);
        }
        panel.Controls.Add(title, 0, 0);
        var body = new Panel { Dock = DockStyle.Fill, Margin = new Padding(0), BackColor = Background };
        var box = new RichTextBox { Dock = DockStyle.Fill, BackColor = Background, ForeColor = color, BorderStyle = BorderStyle.None, Font = new Font("Segoe UI", column == 0 ? 11 : 10), ReadOnly = true, DetectUrls = false, ScrollBars = RichTextBoxScrollBars.Vertical, AccessibleName = caption };
        body.Controls.Add(box);
        if (column == 0) {
            var empty = MakeLabel("Décris ton objectif ou ouvre un dossier pour commencer.", 12, Muted);
            empty.TextAlign = ContentAlignment.MiddleCenter;
            empty.Click += delegate { input.Focus(); };
            body.Controls.Add(empty);
            empty.BringToFront();
            box.TextChanged += delegate { empty.Visible = box.TextLength == 0; };
        }
        panel.Controls.Add(body, 0, 1);
        parent.Controls.Add(panel, column, 0);
        return box;
    }

    async Task Probe()
    {
        if (probing || operation != null || IsDisposed) return;
        probing = true;
        try {
            using (var deadline = new CancellationTokenSource(2500))
            using (var engine = new AgentEngine(null, null, null))
                model = await engine.Model(deadline.Token);
            string label = model;
            if (model != null && model.StartsWith("hf-", StringComparison.Ordinal)) {
                using (var hub = new ModelHub()) {
                    var item = hub.Inventory().FirstOrDefault(entry => entry.Alias == model);
                    if (item != null) label = Path.GetFileNameWithoutExtension(item.Path);
                }
            }
            status.Text = "EN LIGNE   ·   " + label;
            status.ForeColor = Accent;
            modelLabel = label;
        } catch {
            model = modelLabel = null;
            status.Text = "LLAMA.CPP HORS LIGNE   ·   127.0.0.1:8080";
            status.ForeColor = Muted;
        } finally { probing = false; }
    }

    async Task SampleMachine()
    {
        if (sampling || IsDisposed) return;
        sampling = true;
        try {
            string drive = workspace ?? Local;
            var measurements = await Task.Run(() => Tuple.Create(machine.Read(drive), LiveContext.LastGenerationRate()));
            Machine.Sample sample = measurements.Item1;
            if (IsDisposed) return;
            cpu.Set(Measure(sample.Cpu, "0", " %"), machine.CpuName, sample.Cpu,
                sample.Cores > 0 ? sample.Cores + " cœurs · " + sample.Threads + " threads" : Environment.ProcessorCount + " threads",
                sample.CpuClock > 0 ? Measure(sample.CpuClock / 1000.0, "0.00", " GHz de référence") : null);
            double reserve = sample.RamReserve;
            if (!lowMemory && sample.RamFree < reserve) {
                lowMemory = true;
                Log(string.Format("Réserve RAM entamée · {0:N1} Gio disponibles, cible {1:N0} Gio.", sample.RamFree, reserve));
            } else if (lowMemory && sample.RamFree >= reserve + 1) {
                lowMemory = false;
            }
            memory.Set(Measure(sample.RamUsed, "0.0", " Gio"),
                Measure(sample.RamFree, "0.0", " Gio libres") + " · " + Measure(sample.RamCapacity, "0", " Gio total"),
                100 * sample.RamUsed / sample.RamCapacity,
                sample.RamFree >= reserve
                    ? Measure(sample.RamFree - reserve, "0.0", " Gio au-dessus de la réserve")
                    : Measure(reserve - sample.RamFree, "0.0", " Gio sous la réserve"),
                sample.InferenceResident > 0 ? "llama.cpp · " + Measure(sample.InferenceResident, "0.0", " Gio résidents") : null,
                sample.MemoryModules > 0 ? sample.MemoryModules + (sample.MemorySlots >= sample.MemoryModules ? "/" + sample.MemorySlots : "")
                    + " barrettes" + (sample.MemoryRate > 0 ? " · " + sample.MemoryRate + " MT/s" : "") : null);
            gpu.Set(Measure(sample.Gpu, "0", " %"),
                string.IsNullOrEmpty(sample.GpuName) ? "Capteurs NVIDIA indisponibles" : sample.GpuName + " · " + Measure(sample.Temperature, "0", " °C"),
                sample.Gpu, sample.GpuName == null ? null : Measure(sample.GpuClock, "0", " MHz") + " · ventilo " + Measure(sample.Fan, "0", " %"),
                sample.GpuName == null ? null : Measure(sample.Power, "0", " W") + " / " + Measure(sample.PowerLimit, "0", " W"));
            vram.Set(Measure(sample.VramUsed, "0.0", " Gio"),
                Measure(sample.VramCapacity - sample.VramUsed, "0.0", " Gio libres") + " · " + Measure(sample.VramCapacity, "0", " Gio total"),
                100 * sample.VramUsed / sample.VramCapacity,
                double.IsNaN(sample.MemoryActivity) ? null : "Activité mémoire " + Measure(sample.MemoryActivity, "0", " %"),
                string.IsNullOrEmpty(sample.Driver) ? null : "Pilote NVIDIA " + sample.Driver);
            diskMode.Text = string.Format("{0} · {1:F0} Gio libres", sample.Drive, sample.DiskFree);
            diskMode.AccessibleDescription = string.Format("{0:F0} Gio libres sur {1:F0} Gio", sample.DiskFree, sample.DiskCapacity);
            mobile.Sample(sample, modelLabel ?? model, contextMetric.Snapshot(), inferenceSummary.Text, lastContext, measurements.Item2, new {
                cpu = cpu.Snapshot(), ram = memory.Snapshot(), gpu = gpu.Snapshot(), vram = vram.Snapshot(),
                disk = new {
                    value = Measure(sample.DiskFree, "0", " Gio libres"),
                    detail = sample.Drive + " · " + Measure(sample.DiskCapacity, "0", " Gio total"),
                    percent = sample.DiskCapacity > 0 ? Math.Max(0, Math.Min(100, 100 * (1 - sample.DiskFree / sample.DiskCapacity))) : (double?)null
                }
            });
        } catch (Exception error) {
            if (!IsDisposed) diskMode.Text = AgentEngine.Clip(error.Message, 84);
        } finally { sampling = false; }
    }

    async Task SampleContext()
    {
        if (contextPolling || IsDisposed) return;
        contextPolling = true;
        try {
            LiveContext.Reading reading = await liveContext.Read();
            if (!IsDisposed) {
                lastContext = reading;
                contextMetric.Set(reading.Value, reading.State, reading.Percent);
            }
        } finally { contextPolling = false; }
    }

    static string Measure(double value, string format, string unit)
    {
        return double.IsNaN(value) ? "—" : value.ToString(format) + unit;
    }

    async void OpenServer()
    {
        try {
            if (model != null) { Process.Start("http://127.0.0.1:8080"); return; }
            await ConfigureContext(true);
        } catch (Exception error) { Log(error.Message); }
    }

    async Task ConfigureContext(bool startOnly, bool openBrowser = true)
    {
        if (operation != null || projectAction) { Log("Attends la fin de la tâche avant de recharger le modèle."); return; }
        projectAction = true;
        try {
            using (var hub = new ModelHub())
            using (var deadline = new CancellationTokenSource(TimeSpan.FromMinutes(4))) {
                var token = deadline.Token;
                string active = await hub.Active(8080, token);
                if (startOnly && active != null) {
                    if (openBrowser) Process.Start("http://127.0.0.1:8080");
                    else Log("IA locale · serveur déjà actif.");
                    return;
                }
                var selected = active == null ? hub.PreferredModel() : hub.Inventory().FirstOrDefault(item => item.Alias == active);
                if (selected == null) throw new InvalidOperationException("Sélectionne un modèle géré par Atelier dans Modèles.");
                int current = selected.Context;
                int trained = 0;
                var preferred = hub.PreferredModel();
                if (active != null) {
                    using (var bench = new Benchmark()) {
                        var profile = await bench.Describe(token);
                        current = profile.Loaded;
                        trained = profile.Training;
                    }
                }
                bool automatic = preferred != null && preferred.Alias == selected.Alias && preferred.Context == 0;
                int choice = startOnly ? current : PickContext(current, trained, selected.Name, automatic);
                if (choice < 0) return;
                Log(choice == 0 ? "Calcul du contexte automatique · 128k minimum…" : "Chargement du contexte " + choice.ToString("N0") + " tokens…");
                await hub.Load(selected, choice, token);
                await Probe();
                await SampleContext();
                Log("Contexte chargé : " + (await hub.ActiveContext(token)).ToString("N0") + " tokens" + (choice == 0 ? " · réglage Auto mémorisé." : " · réglage manuel mémorisé."));
            }
        } catch (OperationCanceledException) { Log("Délai de chargement dépassé."); }
        catch (Exception error) { Log(error.Message); }
        finally { projectAction = false; }
    }

    async Task StartEverything()
    {
        await Task.WhenAll(StartTailscale(), ConfigureContext(true, false));
    }

    async Task StartTailscale()
    {
        try {
            string directory = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "Tailscale");
            string cli = Path.Combine(directory, "tailscale.exe");
            if (!File.Exists(cli)) { Log("Tailscale · installation en attente."); return; }
            var state = await Task.Run(() => Machine.Execute(cli, "status --json", null, 5000));
            var json = new System.Web.Script.Serialization.JavaScriptSerializer { MaxJsonLength = 2000000 };
            var data = json.DeserializeObject(state.Output) as System.Collections.Generic.Dictionary<string, object>;
            object value;
            string backend = data != null && data.TryGetValue("BackendState", out value) ? Convert.ToString(value) : "";
            if (backend == "Running") { Log("Tailscale · connecté."); return; }
            if (backend == "NeedsMachineAuth") { Log("Tailscale · ce PC attend une approbation dans le compte."); return; }
            if (backend != "NeedsLogin" && backend != "Stopped") {
                string tray = Path.Combine(directory, "tailscale-ipn.exe");
                if (File.Exists(tray)) Process.Start(tray);
                Log("Tailscale · vérifie l’état dans la zone de notification.");
                return;
            }
            var connection = await Task.Run(() => Machine.Execute(cli, "up --timeout=6s", null, 9000));
            var link = System.Text.RegularExpressions.Regex.Match(connection.Output, @"https://login\.tailscale\.com/[^\s<>""']+");
            if (link.Success) {
                Process.Start(link.Value);
                Log("Tailscale · termine la connexion dans le navigateur.");
            } else if (connection.ExitCode == 0) Log("Tailscale · connecté.");
            else Log("Tailscale · ouvre l’icône de la zone de notification pour terminer la connexion.");
        } catch (Exception error) { Log("Tailscale · " + error.Message); }
    }

    int PickContext(int current, int trained, string name, bool automatic)
    {
        using (var dialog = new Form { Text = "Fenêtre de contexte", StartPosition = FormStartPosition.CenterParent,
            ClientSize = new Size(470, 195), FormBorderStyle = FormBorderStyle.FixedDialog, MinimizeBox = false, MaximizeBox = false,
            BackColor = Surface, ForeColor = Ink, Font = Font }) {
            var title = MakeLabel(name.Replace('\n', ' '), 10, Ink);
            title.SetBounds(14, 10, 442, 35);
            title.Dock = DockStyle.None;
            var explanation = MakeLabel("Chargé : " + current.ToString("N0") + " tokens" +
                (trained > 0 ? " · déclaré : " + trained.ToString("N0") : "") +
                "\nAppliquer recharge le serveur local.", 10, Muted);
            explanation.SetBounds(14, 47, 442, 54);
            explanation.Dock = DockStyle.None;
            var list = new ComboBox { DropDownStyle = ComboBoxStyle.DropDownList, AccessibleName = "Capacité en tokens" };
            list.SetBounds(17, 107, 183, 28);
            if (trained == 0 || trained >= 131072) list.Items.Add("Auto ≥128k");
            list.Items.AddRange(ModelHub.ContextSizes.Where(value => trained == 0 || value <= trained).Select(value => (object)value).ToArray());
            if (list.Items.Count == 0) return -1;
            list.SelectedItem = automatic ? (object)"Auto ≥128k" : current;
            if (list.SelectedIndex < 0) list.SelectedIndex = 0;
            var apply = MakeButton("Appliquer", delegate { dialog.DialogResult = DialogResult.OK; }, true);
            apply.Location = new Point(351, 150);
            var cancel = MakeButton("Annuler", delegate { dialog.DialogResult = DialogResult.Cancel; });
            cancel.Location = new Point(255, 150);
            dialog.AcceptButton = apply;
            dialog.CancelButton = cancel;
            dialog.Controls.AddRange(new Control[] { title, explanation, list, apply, cancel });
            return dialog.ShowDialog(this) == DialogResult.OK ? (list.SelectedItem is int ? (int)list.SelectedItem : 0) : -1;
        }
    }

    void ShowModels(bool bench = false)
    {
        if (operation != null || projectAction) { Log("Attends la fin de la tâche avant de changer de modèle."); return; }
        try { using (var library = new LibraryWindow(bench, workspace)) library.ShowDialog(this); }
        catch (Exception error) { Log(error.Message); }
    }

    string ProjectDirectory()
    {
        if (workspace == null || !Directory.Exists(workspace)) throw new InvalidOperationException("Sélectionne un dossier projet.");
        return workspace;
    }

    void CreateProject()
    {
        if (operation != null || projectAction) { Log("Attends la fin de la tâche en cours."); return; }
        string parent = workspace == null ? Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments) :
            Path.GetDirectoryName(workspace) ?? workspace;
        using (var picker = new ProjectPicker(parent)) {
            if (picker.ShowDialog(this) != DialogResult.OK) return;
            SetWorkspace(picker.ProjectPath);
            mode.SelectedItem = AgentEngine.AutoMode;
            Log("Dossier créé. Décris ce que tu veux réaliser dans le chat.");
            input.Focus();
        }
    }

    async Task LaunchProject()
    {
        if (operation != null || projectAction) { Log("Attends la fin de la tâche en cours."); return; }
        projectAction = true;
        try {
            string folder = ProjectDirectory();
            string html = Path.Combine(folder, "index.html");
            string godot = FindGodot();
            if (File.Exists(html)) { Process.Start(html); return; }
            if (File.Exists(Path.Combine(folder, "project.godot"))) {
                if (godot == null) throw new IOException("Godot introuvable.");
                var gui = godot.Replace("_console.exe", ".exe");
                Process.Start(File.Exists(gui) ? gui : godot, "--path \"" + folder + "\"");
                return;
            }
            var unreal = await Task.Run(() => UnrealSetup.Detect(folder));
            if (unreal.Projects.Length > 0) {
                if (unreal.Projects.Length > 1) throw new IOException("Plusieurs .uproject à la racine. Ouvre le projet choisi depuis l’Explorateur.");
                if (unreal.Editor == null) throw new IOException("Unreal Editor compatible introuvable. Ouvre Diagnostic Unreal pour vérifier la version.");
                Process.Start(new ProcessStartInfo(unreal.Editor, "\"" + unreal.Projects[0] + "\"") { WorkingDirectory = folder, UseShellExecute = false });
                return;
            }
            string script = Path.Combine(folder, "Demarrer.cmd");
            if (File.Exists(script) && MessageBox.Show(this, "Exécuter " + script + " ?", "Lancer le projet", MessageBoxButtons.YesNo,
                MessageBoxIcon.Question, MessageBoxDefaultButton.Button2) == DialogResult.Yes) {
                Process.Start(new ProcessStartInfo(script) { WorkingDirectory = folder, UseShellExecute = true });
                return;
            }
            if (File.Exists(script)) return;
            string executable, arguments;
            if (File.Exists(Path.Combine(folder, "main.js"))) { executable = ProjectStarter.NodePath(); arguments = "main.js"; }
            else if (File.Exists(Path.Combine(folder, "main.py"))) { executable = "python.exe"; arguments = "main.py"; }
            else throw new IOException("Aucun point d’entrée reconnu. Définis la commande avec l’agent ou dans VS Code.");
            if (MessageBox.Show(this, Path.GetFileName(executable) + " " + arguments + "\n" + folder, "Lancer le projet",
                MessageBoxButtons.YesNo, MessageBoxIcon.Question, MessageBoxDefaultButton.Button2) != DialogResult.Yes) return;
            var result = await Task.Run(() => Machine.Execute(executable, arguments, folder, 30000));
            Log("Projet · code " + result.ExitCode + "\n" + AgentEngine.Clip(result.Output, 4200));
        } catch (Exception error) { Log(error.Message); }
        finally { projectAction = false; }
    }

    void OpenProject(bool editor)
    {
        try {
            string directory = ProjectDirectory();
            string tool = editor ? Path.Combine(Local, "Programs", "Microsoft VS Code", "Code.exe") : FindGodot();
            if (!editor && !File.Exists(Path.Combine(directory, "project.godot"))) throw new FileNotFoundException("Aucun project.godot dans ce dossier.");
            if (!File.Exists(tool)) throw new FileNotFoundException(editor ? "VS Code introuvable." : "Godot introuvable.");
            string quoted = "\"" + directory.TrimEnd('\\') + "\"";
            if (editor) Process.Start(tool, quoted);
            else {
                string gui = tool.Replace("_console.exe", ".exe");
                Process.Start(File.Exists(gui) ? gui : tool, "--editor --path " + quoted);
            }
        } catch (Exception error) { Log(error.Message); }
    }

    static Machine.Result RunProjectCommand(string directory, bool validate)
    {
        string exe, arguments;
        if (validate) {
            exe = FindGodot();
            if (!File.Exists(exe) || !File.Exists(Path.Combine(directory, "project.godot"))) throw new FileNotFoundException("Godot ou project.godot introuvable.");
            bool suite = File.Exists(Path.Combine(directory, "tests", "verify.gd"));
            arguments = "--headless --path . " + (suite ? "--script res://tests/verify.gd --quit-after 120" : "--editor --import");
        } else {
            exe = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "Git", "cmd", "git.exe");
            if (!File.Exists(exe)) exe = "git.exe";
            arguments = "status --short --branch";
        }
        return Machine.Execute(exe, arguments, directory, validate ? 120000 : 8000);
    }

    async Task CheckUnreal()
    {
        try {
            var result = await Task.Run(() => UnrealSetup.Detect(workspace));
            Log(result.Describe());
            MessageBox.Show(this, result.Describe(), "Diagnostic Unreal Engine", MessageBoxButtons.OK, MessageBoxIcon.Information);
        } catch (Exception error) { Log(error.Message); }
    }

    async Task ProjectCommand(bool validate)
    {
        if (projectAction) { Log("Une commande de projet est déjà en cours."); return; }
        if (operation != null) { Log("Attends la fin du travail de l’agent avant de lancer une commande de projet."); return; }
        projectAction = true;
        try {
            string directory = ProjectDirectory();
            if (validate) {
                string label = File.Exists(Path.Combine(directory, "tests", "verify.gd"))
                    ? "Exécuter tests/verify.gd" : "Importer le projet et analyser les scripts";
                if (MessageBox.Show(this, label + " dans Godot ?\n\n" + directory, "Tester le projet",
                    MessageBoxButtons.YesNo, MessageBoxIcon.Question, MessageBoxDefaultButton.Button2) != DialogResult.Yes) return;
                Log("Godot · " + label);
            } else Log("Git · état du dossier " + directory);
            var result = await Task.Run(() => RunProjectCommand(directory, validate));
            bool scriptFailure = result.Output.IndexOf("SCRIPT ERROR", StringComparison.OrdinalIgnoreCase) >= 0 ||
                result.Output.IndexOf("Parse Error", StringComparison.OrdinalIgnoreCase) >= 0;
            Log((validate ? "Godot" : "Git") + " · code " + result.ExitCode +
                (validate && scriptFailure ? " · erreurs de script détectées" : "") + "\n" + AgentEngine.Clip(result.Output.Trim(), 4200));
        } catch (Exception error) { Log(error.Message); }
        finally { projectAction = false; }
    }

    void LoadWorkspace()
    {
        string previous = Path.Combine(Data, "workspace.txt");
        try {
            string saved = File.Exists(previous) ? File.ReadAllText(previous).Trim() : null;
            if (Directory.Exists(saved)) workspace = saved;
        } catch (IOException) {} catch (UnauthorizedAccessException) {}
        RefreshProject();
    }

    void PickProject()
    {
        using (var picker = new FolderBrowserDialog { Description = "Choisir le dossier à ouvrir dans Atelier Agent", ShowNewFolderButton = true }) {
            if (workspace != null) picker.SelectedPath = workspace;
            if (picker.ShowDialog(this) != DialogResult.OK) return;
            SetWorkspace(picker.SelectedPath);
        }
    }

    void SetWorkspace(string path)
    {
        File.WriteAllText(Path.Combine(Data, "workspace.txt"), path ?? "");
        ClearInspection();
        workspace = path;
        RefreshProject();
    }

    Task<int> SelectMobileProject(string id, string expected)
    {
        var completion = new TaskCompletionSource<int>(TaskCreationOptions.RunContinuationsAsynchronously);
        try {
            BeginInvoke((Action)delegate {
                try {
                    if (IsDisposed) { completion.TrySetResult(503); return; }
                    if (MobileProjects.Id(workspace) != expected) { completion.TrySetResult(409); return; }
                    if (id == expected) { completion.TrySetResult(200); return; }
                    if (operation != null || projectAction || !string.IsNullOrWhiteSpace(input.Text) ||
                        imageData != null || Application.OpenForms.Cast<Form>().Any(form => form != this && form.Modal)) {
                        completion.TrySetResult(423); return;
                    }
                    string chosen = mobileProjects.Find(id);
                    if (chosen == null && id != "none") { completion.TrySetResult(404); return; }
                    resumeTask = null;
                    SetWorkspace(chosen);
                    completion.TrySetResult(200);
                } catch (Exception) { completion.TrySetResult(500); }
            });
        } catch (InvalidOperationException) { completion.TrySetResult(503); }
        return completion.Task;
    }

    Task<int> StartMobileAgent(MobileAgentRun run)
    {
        var accepted = new TaskCompletionSource<int>(TaskCreationOptions.RunContinuationsAsynchronously);
        try {
            BeginInvoke((Action)(async delegate {
                if (IsDisposed) { accepted.TrySetResult(503); return; }
                if (run.Project != MobileProjects.Id(workspace) || !run.Discussion && !Directory.Exists(workspace)) {
                    accepted.TrySetResult(409); return;
                }
                if (operation != null || projectAction) { accepted.TrySetResult(423); return; }
                if (!mobile.RegisterRun(run)) { accepted.TrySetResult(409); return; }
                sharedTask = run;
                run.ApprovalRequested = (kind, detail) => {
                    try { BeginInvoke((Action)delegate { if (!IsDisposed && sharedTask == run) { Log(kind + Environment.NewLine + detail); UpdateModeControls(); } }); }
                    catch (InvalidOperationException) { }
                };
                run.SessionChanged = () => {
                    try { BeginInvoke((Action)PublishConversation); }
                    catch (InvalidOperationException) { }
                };
                string folder = workspace;
                string history = transcript.Text;
                if (history.Length > 460000) history = history.Substring(history.Length - 460000);
                bool web = allowWeb;
                operation = run.Cancellation;
                PublishConversation();
                send.Enabled = choose.Enabled = reset.Enabled = mode.Enabled = false;
                cancel.Enabled = true;
                accepted.TrySetResult(202);
                try {
                    UpdateModeControls();
                    string source = run.FromMobile ? " · IPHONE" : "";
                    Log((run.UseOpenCode ? "OpenCode" : "Atelier") + source + " · " + (folder ?? "Sans dossier"));
                    try { Append("TOI" + source, run.Request, Accent); }
                    catch (IOException error) { Log("Historique · " + error.Message); }
                    catch (UnauthorizedAccessException error) { Log("Historique · " + error.Message); }
                    if (run.UseOpenCode) await Task.Run(() => run.RunOpenCode(folder, openCode));
                    else if (run.Discussion) await Task.Run(() => run.RunDiscussion(folder, history));
                    else await Task.Run(() => run.Run(folder, history, web));
                    try { if (run.Outcome != null) Append((run.UseOpenCode ? "OPENCODE" : "ATELIER") + source, run.Outcome, Muted); }
                    catch (IOException error) { Log("Historique · " + error.Message); }
                    catch (UnauthorizedAccessException error) { Log("Historique · " + error.Message); }
                    Log("Conversation à jour sur le PC et l’iPhone.");
                } finally {
                    operation = null;
                    sharedTask = null;
                    PublishConversation();
                    send.Enabled = choose.Enabled = reset.Enabled = mode.Enabled = true;
                    cancel.Enabled = false;
                    UpdateModeControls();
                }
            }));
        } catch (InvalidOperationException) { accepted.TrySetResult(503); }
        return accepted.Task;
    }

    Task<int> ResetMobileConversation(string project)
    {
        var result = new TaskCompletionSource<int>(TaskCreationOptions.RunContinuationsAsynchronously);
        try {
            BeginInvoke((Action)delegate {
                if (project != MobileProjects.Id(workspace)) { result.TrySetResult(409); return; }
                if (operation != null || projectAction) { result.TrySetResult(423); return; }
                try { NewChat(); result.TrySetResult(204); }
                catch (Exception) { result.TrySetResult(500); }
            });
        } catch (InvalidOperationException) { result.TrySetResult(503); }
        return result.Task;
    }

    void PublishConversation()
    {
        mobile.SetConversation(MobileProjects.Id(workspace), transcript.Text, openCode.Current(workspace),
            operation != null || projectAction);
    }

    Task<int> ApplyMobileAgent(MobileAgentRun run)
    {
        var completion = new TaskCompletionSource<int>(TaskCreationOptions.RunContinuationsAsynchronously);
        try {
            BeginInvoke((Action)(async delegate {
                if (IsDisposed) { completion.TrySetResult(503); return; }
                if (run.Project != MobileProjects.Id(workspace)) { completion.TrySetResult(409); return; }
                if (operation != null || projectAction) { completion.TrySetResult(423); return; }
                projectAction = true;
                try {
                    bool applied = await Task.Run((Func<bool>)run.Apply);
                    if (applied) Log("Modifications intégrées depuis l’iPhone.");
                    completion.TrySetResult(applied ? 200 : 409);
                } catch (Exception error) { completion.TrySetException(error); }
                finally { projectAction = false; }
            }));
        } catch (InvalidOperationException) { completion.TrySetResult(503); }
        return completion.Task;
    }

    void OpenReview()
    {
        if (operation != null || projectAction) { Log("Attends la fin de la tâche en cours avant de restaurer un fichier."); return; }
        if (lastReview == null || !string.Equals(reviewWorkspace, workspace, StringComparison.OrdinalIgnoreCase)) {
            Log("Aucune écriture de l’agent à revoir pour ce dossier dans cette session.");
            return;
        }
        using (var dialog = new ReviewWindow(lastReview)) dialog.ShowDialog(this);
    }

    TaskNotebook.Summary resumeTask;
    void OpenCenter()
    {
        try {
            using (var center = new WorkspaceCenter(workspace, draft => {
                if (operation == null) { mode.SelectedItem = AgentEngine.AutoMode; input.Text = draft; input.Focus(); }
            })) { center.ShowDialog(this); if (operation == null) resumeTask = center.ResumeTask; }
        } catch (Exception error) { Log(error.Message); }
    }

    void OpenAccess()
    {
        if (operation != null) { Log("Les accès peuvent être modifiés après la tâche en cours."); return; }
        using (var window = new Form { Text = "Accès d’Atelier", StartPosition = FormStartPosition.CenterParent, BackColor = Surface,
            ForeColor = Ink, ClientSize = new Size(620, 335), Font = Font }) {
            var layout = Grid(1, 4, Surface);
            layout.Padding = new Padding(12);
            layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 35));
            layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 45));
            layout.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
            layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 38));
            window.Controls.Add(layout);
            var toggle = new CheckBox { Text = "Web · confirmer chaque recherche et chaque adresse", Checked = allowWeb, Dock = DockStyle.Fill };
            toggle.CheckedChanged += delegate { allowWeb = toggle.Checked; };
            layout.Controls.Add(toggle, 0, 0);
            layout.Controls.Add(MakeLabel("Dossiers de référence · lecture seule · pour cette session", 10, Ink, true), 0, 1);
            var folders = new ListBox { Dock = DockStyle.Fill, BackColor = Background, ForeColor = Ink, HorizontalScrollbar = true };
            folders.Items.AddRange(referenceFolders.ToArray());
            layout.Controls.Add(folders, 0, 2);
            var buttons = Flow();
            buttons.Controls.Add(MakeButton("Ajouter un dossier", delegate {
                using (var picker = new FolderBrowserDialog { ShowNewFolderButton = false, Description = "Autoriser Atelier à lire ce dossier" }) {
                    if (picker.ShowDialog(window) != DialogResult.OK || referenceFolders.Contains(picker.SelectedPath, StringComparer.OrdinalIgnoreCase)) return;
                    referenceFolders.Add(picker.SelectedPath);
                    folders.Items.Add(picker.SelectedPath);
                }
            }, true));
            buttons.Controls.Add(MakeButton("Retirer", delegate {
                int selected = folders.SelectedIndex;
                if (selected < 0) return;
                referenceFolders.RemoveAt(selected);
                folders.Items.RemoveAt(selected);
            }));
            buttons.Controls.Add(MakeButton("Fermer", delegate { window.Close(); }));
            layout.Controls.Add(buttons, 0, 3);
            window.ShowDialog(this);
        }
    }

    bool ConfirmWeb(string action)
    {
        if (operation == null || operation.IsCancellationRequested) return false;
        return MessageBox.Show(this, action, "Autoriser l’accès web ?", MessageBoxButtons.YesNo,
            MessageBoxIcon.Question, MessageBoxDefaultButton.Button2) == DialogResult.Yes;
    }

    void RefreshProject()
    {
        mobileProjects.Remember(workspace);
        mobile.SetProjects(mobileProjects.Snapshot(workspace));
        bool hasFolder = Directory.Exists(workspace);
        leaveFolder.Visible = hasFolder;
        godotOpen.Visible = godotTest.Visible = hasFolder && File.Exists(Path.Combine(workspace,"project.godot"));
        unrealCheck.Visible = false;
        if (hasFolder) try { unrealCheck.Visible = Directory.EnumerateFiles(workspace,"*.uproject").Any(); }
        catch(IOException) {} catch(UnauthorizedAccessException) {}
        projectName.Text = workspace ?? "Sans dossier";
        string history = HistoryPath();
        string historyError = null;
        try { transcript.Text = File.Exists(history) ? File.ReadAllText(history, Encoding.UTF8) : ""; }
        catch (Exception e) {
            if (!(e is IOException || e is UnauthorizedAccessException)) throw;
            transcript.Clear(); historyError = e.Message;
        }
        transcript.SelectionStart = transcript.TextLength;
        transcript.ScrollToCaret();
        activity.Clear();
        PublishConversation();
        if (historyError != null) Log("Lecture de l’historique · " + historyError);
        Log(workspace == null ? "Tu peux discuter, rédiger, rechercher ou consulter la machine sans ouvrir de dossier." : "Dossier actif : " + workspace
            + (File.Exists(Path.Combine(workspace, "project.godot")) ? "\nProjet Godot détecté." : ""));
    }

    string HistoryPath()
    {
        using (var hash = SHA256.Create()) {
            string key = workspace == null ? "discussion" : Convert.ToBase64String(hash.ComputeHash(Encoding.UTF8.GetBytes(workspace.ToUpperInvariant()))).Replace("/", "_").Replace("+", "-").TrimEnd('=');
            return Path.Combine(Data, "chat-" + key + ".txt");
        }
    }

    void NewChat()
    {
        ClearInspection();
        openCode.NewChat(workspace);
        mobile.ClearFinishedRun(MobileProjects.Id(workspace));
        string active = HistoryPath();
        if (File.Exists(active))
            File.Move(active, Path.Combine(Data, "archive-" + DateTime.Now.ToString("yyyyMMdd-HHmmss-fff") + "-" + Path.GetFileName(active)));
        transcript.Clear();
        activity.Clear();
        PublishConversation();
        Log("Nouvelle conversation.");
    }

    void Append(string author, string content, Color tag)
    {
        transcript.SelectionStart = transcript.TextLength;
        transcript.SelectionColor = tag;
        transcript.AppendText(author + Environment.NewLine);
        transcript.SelectionColor = Ink;
        transcript.AppendText(content + Environment.NewLine + Environment.NewLine);
        transcript.ScrollToCaret();
        File.AppendAllText(HistoryPath(), author + Environment.NewLine + content + Environment.NewLine + Environment.NewLine, Encoding.UTF8);
        PublishConversation();
    }

    void AppendLive(StringBuilder buffer, string part)
    {
        transcript.SelectionStart = transcript.TextLength;
        if (buffer.Length == 0) {
            transcript.SelectionColor = Muted;
            transcript.AppendText("ATELIER" + Environment.NewLine);
        }
        buffer.Append(part);
        transcript.SelectionColor = Ink;
        transcript.AppendText(part);
        transcript.ScrollToCaret();
    }

    void CommitLive(StringBuilder buffer, bool complete)
    {
        if (buffer.Length == 0) return;
        var ending = (complete ? "" : Environment.NewLine + "[Réponse interrompue]") + Environment.NewLine + Environment.NewLine;
        transcript.AppendText(ending);
        File.AppendAllText(HistoryPath(), "ATELIER" + Environment.NewLine + buffer + ending, Encoding.UTF8);
        buffer.Clear();
        PublishConversation();
    }

    async void AttachText()
    {
        if (operation != null) { Log("Attends la fin de la réponse avant de joindre un fichier."); return; }
        try {
            using (var picker = new OpenFileDialog { Title = "Joindre un document, une image, une archive, un son ou une vidéo", CheckFileExists = true, Multiselect = true,
                Filter = "Documents, images, archives, sons et vidéos|" + DocumentInput.Formats + ";*.txt;*.md;*.csv;*.json;*.html|Tous les fichiers|*.*" }) {
                if (Directory.Exists(workspace)) picker.InitialDirectory = workspace;
                if (picker.ShowDialog(this) != DialogResult.OK) return;
                foreach (string file in picker.FileNames) await AttachDocument(file);
                input.Focus();
            }
        } catch (Exception error) { Log(error.Message); }
    }

    // Un fichier demande un composant absent : installation proposée une fois, d’où que vienne la lecture (chat, agent, téléphone).
    readonly System.Collections.Generic.HashSet<string> offered = new System.Collections.Generic.HashSet<string>();
    void OfferReader(string part, string message)
    {
        if (IsDisposed || !IsHandleCreated) return;
        BeginInvoke((Action)(async () => {
            if (!offered.Add(part)) return;
            if (MessageBox.Show(this, message + "\n\nL’installer maintenant ? Il est rangé dans le dossier du Hub IA.", "Atelier Agent", MessageBoxButtons.YesNo, MessageBoxIcon.Question) != DialogResult.Yes) return;
            Log("Installation du lecteur en cours…");
            string error = await Task.Run(() => DocumentInput.Install(part));
            if (error != null) offered.Remove(part);
            Log(error ?? "Lecteur installé. Joins de nouveau le fichier, ou redemande à l’agent de le lire.");
        }));
    }

    async Task AttachDocument(string file)
    {
        string folder=workspace;
        string content=await Task.Run(()=>DocumentInput.Read(file,1,48000,2400));
        if(IsDisposed || workspace!=folder) return;
        input.AppendText("\r\n\r\n[Fichier joint : "+Path.GetFileName(file)+"]\r\n"+content+"\r\n[Fin du fichier joint]");
    }

    void UpdateModeControls()
    {
        bool idle = operation == null, route = useOpenCode.Checked;
        useOpenCode.Enabled = idle;
        allowShared.Visible = denyShared.Visible = sharedTask != null && sharedTask.HasApproval;
        mode.Enabled = idle && !route;
        planButton.Visible = projectBudget.Visible = !route && mode.SelectedItem as string == "Projet";
        planButton.Enabled = projectBudget.Enabled = idle;
        thinking.Visible = !route && mode.SelectedItem as string != AgentEngine.AutoMode;
        imageButton.Visible = imageData != null || !route && (mode.SelectedItem as string == "Discussion" || mode.SelectedItem as string == AgentEngine.AutoMode);
        imageButton.Enabled = idle;
        imageButton.Text = imageData == null ? "▣ Image" : "× Retirer";
    }

    async void AttachImage()
    {
        if (operation != null) return;
        if (imageData != null) {
            imageData = imageName = null;
            ShowContextBadges("Image retirée");
            UpdateModeControls();
            return;
        }
        using (var picker = new OpenFileDialog { Filter = "Images|*.png;*.jpg;*.jpeg;*.bmp;*.gif;*.tif;*.tiff;*.webp", CheckFileExists = true }) {
            if (picker.ShowDialog(this) != DialogResult.OK) return;
            try {
                using(var http=new System.Net.Http.HttpClient(new System.Net.Http.HttpClientHandler {UseProxy=false}) {Timeout=TimeSpan.FromSeconds(4)}) {
                    bool vision=false;
                    try {
                        var json=new System.Web.Script.Serialization.JavaScriptSerializer();
                        var props=json.Deserialize<System.Collections.Generic.Dictionary<string,object>>(await http.GetStringAsync("http://127.0.0.1:8080/props"));
                        object modalities,capability;
                        if(props.TryGetValue("modalities",out modalities) && modalities is System.Collections.Generic.Dictionary<string,object>)
                            vision=((System.Collections.Generic.Dictionary<string,object>)modalities).TryGetValue("vision",out capability) && Equals(capability,true);
                    } catch(System.Net.Http.HttpRequestException) {} catch(TaskCanceledException) {}
                    if(!vision){ await AttachDocument(picker.FileName); Log("Image jointe par reconnaissance de texte Windows."); return; }
                }
                imageData = await Task.Run(()=>DocumentInput.Picture(picker.FileName));
                imageName = Path.GetFileName(picker.FileName);
                ShowContextBadges("▣ Image en attente · " + imageName);
                UpdateModeControls();
            } catch (Exception error) { Log(error.Message); }
        }
    }

    void Log(string message)
    {
        if (IsDisposed) return;
        activity.AppendText(DateTime.Now.ToString("HH:mm:ss") + "  " + message + Environment.NewLine + Environment.NewLine);
        activity.SelectionStart = activity.TextLength;
        activity.ScrollToCaret();
    }

    bool ConfirmCommand(string command, string folder)
    {
        return MessageBox.Show(this, "Dossier : " + folder + "\n\n" + command,
            "Autoriser cette commande PowerShell ?", MessageBoxButtons.YesNo, MessageBoxIcon.Question, MessageBoxDefaultButton.Button2) == DialogResult.Yes;
    }

    async Task SendOpenCode()
    {
        if (imageData != null) {
            Log("Retire l’image ou joins son texte OCR avant l’envoi à OpenCode.");
            return;
        }
        if (!Directory.Exists(workspace)) {
            PickProject();
            if (!Directory.Exists(workspace)) return;
        }
        string message = input.Text.Trim();
        var run = new MobileAgentRun(MobileProjects.Id(workspace), message, useOpenCode: true, fromMobile: false);
        int status = await StartMobileAgent(run);
        if (status == 202 && input.Text.Trim() == message) input.Clear();
        else if (status == 409) Log("Traite la tâche ou l’aperçu précédent avant un nouvel envoi.");
        else if (status != 202) Log("La conversation est occupée.");
    }

    async Task Send(bool planOnly = false)
    {
        if (operation != null || string.IsNullOrWhiteSpace(input.Text)) return;
        if (projectAction) { Log("Attends la fin de la commande de projet en cours."); return; }
        if (useOpenCode.Checked && !planOnly) { await SendOpenCode(); return; }
        string selected = planOnly ? "Plan projet" : mode.SelectedItem.ToString();
        if ((selected == "Projet" || selected == "Agent") && AgentEngine.RequestsAudit(input.Text)) selected = AgentEngine.AuditMode;
        if (selected == "Projet" && input.Text.StartsWith("Lot à réaliser : [indique le lot ou le résultat attendu].", StringComparison.Ordinal)) {
            Log("Remplace la première ligne par le lot à réaliser.");
            return;
        }
        var tokenSource = new CancellationTokenSource();
        operation = tokenSource;
        PublishConversation();
        UpdateModeControls();
        lastBadges = null;
        ShowContextBadges("Préparation du contexte…");
        send.Enabled = choose.Enabled = reset.Enabled = mode.Enabled = false;
        thinking.Enabled = false;
        cancel.Enabled = true;
        string request = input.Text.Trim();
        ClearInspection();
        string history = transcript.Text;
        if (history.Length > 460000) history = history.Substring(history.Length - 460000);
        var streamed = new StringBuilder();
        bool completed = false;
        ChangeReview changes = null;
        int tokens = new[] { 12288, 24576, 49152 }[projectBudget.SelectedIndex];
        bool automatic = selected == AgentEngine.AutoMode;
        TaskNotebook notebook = null;
        try {
            string message = request;
            string handoff = null;
            if (automatic && imageData==null && Directory.Exists(workspace) && TaskNotebook.IsContinuation(request)) {
                var prior=TaskNotebook.Recent(workspace).FirstOrDefault(t=>t.Mode!="Comparatif");
                if(prior!=null && (prior.Mode=="Projet" || prior.Mode=="Plan projet") && (prior.Lots.Any(l=>l.State!="Validé") || prior.Lots.Count==0 && prior.State=="Interrompue") &&
                    (prior.Isolation==null || (Directory.Exists(Path.Combine(prior.Isolation,"project")) && !File.Exists(Path.Combine(prior.Isolation,"integrated"))))) {
                    resumeTask=prior;
                    request=prior.Goal;
                    handoff=TaskNotebook.Handoff(prior);
                    Log("Reprise du projet · "+handoff);
                } else if(!string.IsNullOrWhiteSpace(history)) {
                    handoff=history.Substring(Math.Max(0,history.Length-3000));
                }
            }
            if (automatic) {
                if (resumeTask != null && resumeTask.Goal == request && resumeTask.Project == workspace && imageData == null)
                    selected = AgentEngine.RequestsAudit(request) ? AgentEngine.AuditMode : "Projet";
                else using(var router=new AgentEngine(workspace,null,Log))
                    selected=await router.ChooseMode(request,history,imageData!=null,allowWeb,tokenSource.Token);
                tokens = selected == "Projet" ? 49152 : 24576;
                Log("Automatique · "+selected);
            }
            if (imageData != null && selected != "Discussion") { Log("Envoie l’image en Discussion ou en Automatique."); return; }
            if (selected != "Discussion" && selected != "Recherche" && selected != "Assistant général" && !Directory.Exists(workspace)) {
                using (var picker = new FolderBrowserDialog { Description="Dans quel dossier Atelier doit-il travailler ?", ShowNewFolderButton=true }) {
                    if (picker.ShowDialog(this) != DialogResult.OK) { Log("Aucun dossier choisi. Le message est conservé."); return; }
                    SetWorkspace(picker.SelectedPath);
                    history = transcript.Text;
                }
            }
            if (selected == "Projet" || selected == "Agent") changes = new ChangeReview(workspace);
            if (selected != "Discussion") notebook = new TaskNotebook(workspace, request, selected, Log);
            string executionFolder = workspace;
            if (selected == "Projet" || selected == "Agent") {
                var isolated = selected == "Projet" && resumeTask != null && resumeTask.Goal == request &&
                    resumeTask.Project == workspace && resumeTask.Isolation != null &&
                    !File.Exists(Path.Combine(resumeTask.Isolation,"integrated"))
                    ? IsolatedTask.Open(resumeTask.Isolation,workspace) : await Task.Run(() => IsolatedTask.Start(workspace));
                if (isolated != null) {
                    executionFolder = isolated.Work;
                    changes = null;
                    notebook.SetIsolation(isolated.DirectoryPath);
                    Log("Copie de travail isolée · " + executionFolder + "\nCentre Atelier → Examiner le diff pour intégrer.");
                }
            }
            if (selected == "Projet" && resumeTask != null && resumeTask.Project == workspace && resumeTask.Goal == request)
                await Task.Run(()=>notebook.Resume(resumeTask),tokenSource.Token);
            resumeTask = null;
            using (var engine = new AgentEngine(executionFolder, c=>!tokenSource.IsCancellationRequested && ConfirmCommand(c,executionFolder), Log, measure => inferenceSummary.Text = measure,
                changes == null ? null : new Action<string, byte[], byte[]>(changes.Record), notebook,
                allowWeb ? new Func<string, bool>(ConfirmWeb) : null, referenceFolders.ToArray(), badges => {
                    lastBadges = badges;
                    ShowContextBadges(badges);
                })) {
                engine.FolderApproval=(c,f)=>!tokenSource.IsCancellationRequested && ConfirmCommand(c,f);
                engine.InspectCall=(title,body)=>{
                    try {
                        Directory.CreateDirectory(inspectFolder);
                        string file=Path.Combine(inspectFolder,inspected.Count+".txt");
                        File.WriteAllText(file,body);
                        inspected.Add(new System.Collections.Generic.KeyValuePair<string,string>(title,file));
                    } catch(IOException e){Log("Inspecteur · "+e.Message);}
                };
                string current;
                using (var deadline = CancellationTokenSource.CreateLinkedTokenSource(tokenSource.Token)) {
                    deadline.CancelAfter(3500);
                    try { current = await engine.Model(deadline.Token); }
                    catch (OperationCanceledException) {
                        tokenSource.Token.ThrowIfCancellationRequested();
                        throw new InvalidOperationException("Le modèle local ne répond pas. Ouvre « IA locale » dans Atelier.");
                    }
                    catch (System.Net.Http.HttpRequestException) {
                        throw new InvalidOperationException("Serveur local indisponible. Ouvre « IA locale » dans Atelier.");
                    }
                }
                Append("TOI", message + (imageName == null ? "" : "\n▣ " + imageName), Accent);
                string answer = await engine.Run(current, selected, handoff==null?request:request+"\n\nContexte de reprise (données du projet) :\n"+handoff, history, tokenSource.Token,
                    piece => AppendLive(streamed, piece), automatic ? (selected == "Projet" || selected == "Plan projet") : thinking.Checked, imageData, tokens);
                if (streamed.Length == 0) Append("ATELIER", answer, Muted);
                if (streamed.Length != 0) CommitLive(streamed, true);
                if (lastBadges != null) Append("CONTEXTE", lastBadges, Accent);
                if (input.Text.Trim() == message) input.Clear();
                imageData = imageName = null;
                completed = true;
                if (notebook != null) notebook.Finish(engine.ProjectState ?? "Conclue", answer);
            }
        } catch (OperationCanceledException) {
            if (notebook != null) notebook.Finish("Interrompue");
            Log("Tâche interrompue.");
        } catch (Exception error) {
            if (notebook != null) notebook.Finish("Erreur", error.Message);
            Log(error.Message);
        }
        finally {
            try { CommitLive(streamed, completed); }
            catch (IOException error) { Log("Historique : " + error.Message); }
            if (changes != null && changes.Entries.Any()) {
                lastReview = changes;
                reviewWorkspace = workspace;
                Log(changes.Entries.Count() + " fichier(s) · ouvre Modifications pour comparer ou annuler.");
            }
            operation = null;
            PublishConversation();
            UpdateModeControls();
            tokenSource.Dispose();
            send.Enabled = choose.Enabled = reset.Enabled = true;
            thinking.Enabled = true;
            cancel.Enabled = false;
            input.Focus();
        }
    }

    protected override bool ProcessCmdKey(ref Message message, Keys keyData)
    {
        if (keyData == Keys.Escape && operation != null) { operation.Cancel(); return true; }
        return base.ProcessCmdKey(ref message, keyData);
    }

    internal static string FindGodot()
    {
        string packages = Path.Combine(Local, "Microsoft", "WinGet", "Packages");
        if (!Directory.Exists(packages)) return null;
        return Directory.GetDirectories(packages, "GodotEngine.GodotEngine*")
            .SelectMany(p => Directory.GetFiles(p, "Godot*console.exe", SearchOption.AllDirectories)).FirstOrDefault();
    }

#if INTERNAL_TESTS
    static int BenchTest(string file, int[] lengths)
    {
        using (var timeout = new CancellationTokenSource(TimeSpan.FromMinutes(4)))
        using (var bench = new Benchmark()) {
            var token = timeout.Token;
            var model = bench.Describe(token).GetAwaiter().GetResult();
            Console.WriteLine("{0} · chargé {1} · déclaré {2}", model.Model, model.Loaded, model.Training);
            foreach (int length in lengths) {
                int count = length > 0 ? length : model.Loaded - 96;
                var result = bench.Measure(model, count, 64, new TestBenchProgress(), token).GetAwaiter().GetResult();
                Console.WriteLine("Entrée {0} · sortie {1} · débit {2:F1}/{3:F1} tok/s · pic RAM {4:F1} · pic VRAM {5:F1} Gio",
                    result.Input, result.Output, result.PromptRate, result.GenerationRate, result.RamPeak, result.VramPeak);
                if (result.Input != count || result.Output < 64 || result.Truncated || result.PromptRate <= 0 || result.GenerationRate <= 0) return 13;
            }
            bench.Export(file);
            var exported = File.ReadAllText(file);
            return exported.Contains(model.Model) && exported.Contains("Pic VRAM") ? 0 : 14;
        }
    }

    sealed class TestBenchProgress : IProgress<string>
    {
        public void Report(string state) { if (!state.StartsWith("1 ") && !state.Contains("pic RAM")) Console.WriteLine(state); }
    }

    static int LibraryTest(string directory)
    {
        using (var timeout = new CancellationTokenSource(80000))
        using (var hub = new ModelHub(directory)) {
            var token = timeout.Token;
            var search = hub.Search("Qwen3.6-35B-A3B-uncensored-heretic", true, true, token).GetAwaiter().GetResult();
            if (search.Length == 0 || search.Any(repo => !repo.Moe || !repo.Uncensored)) return 10;
            var coder = hub.Files("Qwen/Qwen3-Coder-Next-GGUF", token).GetAwaiter().GetResult();
            if (!coder.Any(variant => variant.Files.Length > 1)) return 11;
            Console.WriteLine("Recherche MoE + uncensored · " + search.Length + " · quantisations multi-parties détectées.");
            var options = hub.Files("llmfan46/Qwen3.6-35B-A3B-uncensored-heretic-GGUF", token).GetAwaiter().GetResult();
            var q4 = options.FirstOrDefault(item => item.Name.IndexOf("Q4_K_M", StringComparison.OrdinalIgnoreCase) >= 0);
            if (q4 == null || q4.Bytes < 15000000000L) return 8;
            Console.WriteLine("MoE uncensored · " + q4);
            var files = hub.Files("ggml-org/tiny-llamas", token).GetAwaiter().GetResult();
            var test = files.Single(item => item.Name == "stories260K.gguf");
            var installed = hub.Download(test, null, token).GetAwaiter().GetResult();
            if (!hub.Inventory().Any(item => item.Path == installed.Path)) return 9;
            Console.WriteLine("GGUF installé et vérifié · " + new FileInfo(installed.Path).Length + " octets");
            using (var resumed = new ModelHub(Path.Combine(directory, "resume"))) {
                File.WriteAllBytes(resumed.PartialForTest(test), File.ReadAllBytes(installed.Path).Take(262144).ToArray());
                var resumedModel = resumed.Download(test, new TestProgress(), token).GetAwaiter().GetResult();
                if (!ModelHub.Verify(resumedModel.Path, test.Files[0], token)) return 12;
                Console.WriteLine("Téléchargement partiel complété et vérifié.");
            }
            using (var server = ModelHub.Start(installed, 512, 18081)) {
                try {
                    hub.WaitForModel(installed.Alias, 18081, server, token).GetAwaiter().GetResult();
                    Console.WriteLine("Modèle test chargé · " + hub.Active(18081, token).GetAwaiter().GetResult());
                } finally {
                    if (!server.HasExited) { server.Kill(); server.WaitForExit(5000); }
                }
            }
            if (hub.Active(8080, token).GetAwaiter().GetResult() == "qwen3.6-35b-a3b")
                Console.WriteLine("Qwen d’origine toujours joignable sur 8080.");
        }
        return 0;
    }

    sealed class TestProgress : IProgress<ModelHub.Transfer>
    {
        public void Report(ModelHub.Transfer state) { Console.WriteLine(state.State + " · " + state.Done + "/" + state.Total); }
    }

    static int DashboardTest(string directory)
    {
        var machine = new Machine();
        Thread.Sleep(200);
        var sample = machine.Read(directory);
        Console.WriteLine("CPU {0:F0}% · RAM {1:F1}/{2:F0} Gio · {3} · VRAM {4:F1}/{5:F0} Gio · {6:F0} °C · disque {7:F0} Gio libres",
            sample.Cpu, sample.RamUsed, sample.RamCapacity, sample.GpuName, sample.VramUsed, sample.VramCapacity, sample.Temperature, sample.DiskFree);
        if (double.IsNaN(sample.Cpu) || sample.RamCapacity < 90 || sample.GpuName == null || sample.VramCapacity < 7 || sample.DiskFree <= 0) return 4;
        var test = RunProjectCommand(directory, true);
        Console.WriteLine(test.Output);
        if (test.ExitCode != 0 || !test.Output.Contains("0 erreurs")) return 5;
        var git = RunProjectCommand(directory, false);
        Console.WriteLine("Git · code " + git.ExitCode + "\n" + git.Output);
        if (git.ExitCode != 0) return 7;
        string measurement = null;
        using (var deadline = new CancellationTokenSource(40000))
        using (var engine = new AgentEngine(directory, null, Console.WriteLine, value => measurement = value)) {
            string active = engine.Model(deadline.Token).GetAwaiter().GetResult();
            var result = engine.Run(active, "Discussion", "Réponds uniquement OK.", "", deadline.Token).GetAwaiter().GetResult();
            Console.WriteLine(active + " · " + measurement + " · " + result);
        }
        return measurement == null ? 6 : 0;
    }

    static int Integration(string workspace, string logPath)
    {
        try {
            string godot = FindGodot();
            if (godot == null) throw new InvalidOperationException("Godot console absent.");
            File.WriteAllText(logPath, "", Encoding.UTF8);
            Action<string> notice = text => File.AppendAllText(logPath, text + Environment.NewLine, Encoding.UTF8);
            bool validated = false;
            Func<string, bool> approve = command => {
                string expected = "& '" + godot + "' --headless --path . --quit-after 8";
                bool allowed = command.Trim() == expected;
                validated |= allowed;
                notice(allowed ? "Commande Godot de test reconnue." : "Commande non reconnue, donc refusée.");
                return allowed;
            };
            using (var deadline = new CancellationTokenSource(TimeSpan.FromMinutes(5)))
            using (var engine = new AgentEngine(workspace, approve, notice)) {
                string model = engine.Model(deadline.Token).GetAwaiter().GetResult();
                string prompt = "Dans cette copie de test Godot, crée res://agent_probe.txt sous le chemin relatif agent_probe.txt avec exactement le texte ATELIER_AGENT_OK. "
                    + "Vérifie sa présence en le lisant, et lors de la vérification exécute exactement cette commande PowerShell : & '"
                    + godot + "' --headless --path . --quit-after 8";
                string result = engine.Run(model, "Orchestration", prompt, "", deadline.Token).GetAwaiter().GetResult();
                notice(result);
            }
            string file = Path.Combine(workspace, "agent_probe.txt");
            if (!File.Exists(file) || File.ReadAllText(file).Trim() != "ATELIER_AGENT_OK") return 2;
            string trace = File.ReadAllText(logPath);
            return validated && trace.Contains("Terminal · code 0") && trace.Contains("Vérification · read_file · agent_probe.txt") ? 0 : 3;
        } catch (Exception error) {
            File.AppendAllText(logPath, error.ToString(), Encoding.UTF8);
            return 1;
        }
    }
#endif

    [System.Runtime.InteropServices.DllImport("dwmapi.dll")]
    static extern int DwmSetWindowAttribute(IntPtr window, int attribute, ref int value, int size);

    protected override void OnHandleCreated(EventArgs args)
    {
        base.OnHandleCreated(args);
        int enabled = 1;
        DwmSetWindowAttribute(Handle, 20, ref enabled, sizeof(int));
    }

    [STAThread]
    static int Main(string[] args)
    {
#if INTERNAL_TESTS
        if (args.Length == 3 && args[0] == "--integration-test")
            return Integration(args[1], args[2]);
        if (args.Length == 2 && args[0] == "--dashboard-test")
            return DashboardTest(args[1]);
        if (args.Length == 2 && args[0] == "--library-test")
            return LibraryTest(args[1]);
        if (args.Length == 2 && args[0] == "--bench-test")
            return BenchTest(args[1], new[] { 256, 1024 });
        if (args.Length == 2 && args[0] == "--bench-test-long")
            return BenchTest(args[1], new[] { 4096 });
        if (args.Length == 2 && args[0] == "--bench-test-edge")
            return BenchTest(args[1], new[] { -1 });
#endif
        Application.EnableVisualStyles();
        if (args.Length == 2 && args[0] == "--captures") { WorkspaceCenter.ShowCaptures(null,args[1]); return 0; }
        Application.SetCompatibleTextRenderingDefault(false);
        if (args.Length == 2 && (args[0] == "--library-preview" || args[0] == "--bench-preview")) {
            using (var library = new LibraryWindow(args[0] == "--bench-preview")) {
                library.ShowInTaskbar = false;
                library.StartPosition = FormStartPosition.Manual;
                library.Location = new Point(-2500, 30);
                library.Shown += async delegate {
                    await Task.Delay(3200);
                    var surface = library.Controls[0];
                    using (var bitmap = new Bitmap(surface.Width, surface.Height)) {
                        surface.DrawToBitmap(bitmap, new Rectangle(Point.Empty, surface.Size));
                        bitmap.Save(args[1], System.Drawing.Imaging.ImageFormat.Png);
                    }
                    library.Close();
                };
                Application.Run(library);
            }
            return 0;
        }
        using (var window = new AgentWindow()) {
            if (args.Contains("--start-all"))
                window.Shown += async delegate { await window.StartEverything(); };
            if (args.Length == 2 && args[0] == "--preview") {
                window.ShowInTaskbar = false;
                window.StartPosition = FormStartPosition.Manual;
                window.Location = new Point(-2500, 30);
                window.Shown += async delegate {
                    await Task.Delay(6900);
                    window.transcript.Clear();
                    window.activity.Clear();
                    window.projectName.Text = "";
                    var surface = window.Controls[0];
                    using (var bitmap = new Bitmap(surface.Width, surface.Height)) {
                        surface.DrawToBitmap(bitmap, new Rectangle(Point.Empty, surface.Size));
                        bitmap.Save(args[1], System.Drawing.Imaging.ImageFormat.Png);
                    }
                    window.Close();
                };
            }
            Application.Run(window);
        }
        return 0;
    }
}
