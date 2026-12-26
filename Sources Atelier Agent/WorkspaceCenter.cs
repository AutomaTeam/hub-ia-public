using System;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Text;
using System.Windows.Forms;

sealed class WorkspaceCenter : Form
{
    internal static void ShowCaptures(IWin32Window owner, string directory)
    {
        using (var viewer = new Form { Text = "Atelier · Validation visuelle", Width = 1120, Height = 545,
                BackColor = Dark, ForeColor = Ink, StartPosition = FormStartPosition.CenterScreen })
        using (var layout = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 2, RowCount = 2, Padding = new Padding(12) }) {
            viewer.Controls.Add(layout);
            layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 36));
            layout.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
            for (int i = 0; i < 2; i++) {
                layout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 50));
                string path = Path.Combine(directory, i == 0 ? "avant.png" : "apres.png");
                layout.Controls.Add(new Label { Text = i == 0 ? "Avant" : "Après", Dock = DockStyle.Fill,
                    TextAlign = ContentAlignment.MiddleCenter }, i, 0);
                try {
                    using (var file = File.OpenRead(path))
                    using (var source = Image.FromStream(file)) {
                        var bitmap = new Bitmap(source);
                        var picture = new PictureBox { Dock = DockStyle.Fill, Image = bitmap, SizeMode = PictureBoxSizeMode.Zoom };
                        picture.Disposed += delegate { bitmap.Dispose(); };
                        layout.Controls.Add(picture, i, 1);
                    }
                } catch (Exception e) {
                    layout.Controls.Add(new Label { Text = "Capture indisponible · " + e.Message, Dock = DockStyle.Fill }, i, 1);
                }
            }
            viewer.ShowDialog(owner);
        }
    }
    static readonly Color Dark = Color.FromArgb(13, 17, 24), Panel = Color.FromArgb(23, 30, 42), Ink = Color.FromArgb(232, 241, 249);
    readonly ListBox tasks;
    readonly TextBox report;
    readonly TextBox filter = new TextBox { Width=175, AccessibleName="Chercher un objectif, projet ou modèle" };
    readonly ComboBox state = new ComboBox { Width=135, DropDownStyle=ComboBoxStyle.DropDownList };
    readonly Label tally = new Label {AutoSize=true, Padding=new Padding(0,5,0,0)};
    TaskNotebook.Summary[] recent = new TaskNotebook.Summary[0];
    public TaskNotebook.Summary ResumeTask;

    public WorkspaceCenter(string project, Action<string> reuse)
    {
        Text = "Centre Atelier";
        StartPosition = FormStartPosition.CenterParent;
        ClientSize = new Size(1000, 600);
        MinimumSize = new Size(780, 450);
        BackColor = Dark;
        ForeColor = Ink;
        Font = new Font("Segoe UI", 10);
        var tabs = new TabControl { Dock = DockStyle.Fill };
        var journal = new TabPage("Journal des tâches") { BackColor = Dark };
        var capabilities = new TabPage("Outils détectés") { BackColor = Dark };
        tabs.TabPages.AddRange(new[] { journal, capabilities });
        var comparison = new TabPage("Comparaison des lots");
        var metrics = new DataGridView { Dock = DockStyle.Fill, ReadOnly = true, AllowUserToAddRows = false,
            AllowUserToOrderColumns=true, AllowUserToDeleteRows=false, RowHeadersVisible=false, SelectionMode=DataGridViewSelectionMode.FullRowSelect, AutoSizeColumnsMode = DataGridViewAutoSizeColumnsMode.DisplayedCells, BackgroundColor = Dark };
        foreach (string title in new[] { "Objectif", "Lot", "Modèle", "Budget", "État", "Tokens", "Secondes", "Fichiers", "Test prévu", "Référence validée", "Premier passage", "Gameplay" })
            metrics.Columns[metrics.Columns.Add(title,title)].SortMode=DataGridViewColumnSortMode.Automatic;
        var seen = new System.Collections.Generic.HashSet<string>();
        foreach (var run in TaskNotebook.Recent(project))
            foreach (var lot in run.Lots ?? new System.Collections.Generic.List<TaskNotebook.Lot>())
                if (lot.Attempt != null && seen.Add(lot.Attempt))
                    metrics.Rows.Add(run.Goal, lot.Title, lot.Model, lot.Budget, lot.State, lot.Tokens, Math.Round(lot.Seconds,1), lot.Files==null?0:lot.Files.Count, lot.Test, lot.ReferencePassed?"Oui":"—", lot.FirstPass?"Oui":"—", lot.TestLog);
        metrics.CellDoubleClick+=delegate(object sender,DataGridViewCellEventArgs e) {
            if(e.RowIndex<0)return;
            var row=metrics.Rows[e.RowIndex];
            ReportReader.Show(this,"Détail du lot",string.Join(Environment.NewLine+Environment.NewLine,metrics.Columns.Cast<DataGridViewColumn>().Select(c=>c.HeaderText+" · "+row.Cells[c.Index].Value)));
        };
        comparison.Controls.Add(metrics);
        tabs.TabPages.Add(comparison);
        if (project != null && File.Exists(Path.Combine(project,"project.godot"))) {
            var map = new TabPage("Carte Godot");
            var query = new TextBox { Dock = DockStyle.Top, AccessibleName = "Fichier, signal ou UID" };
            var search = new Button { Dock = DockStyle.Top, Text = "Chercher un fichier, un signal ou un UID" };
            var matches = Readout();
            map.Controls.Add(matches);
            map.Controls.Add(search);
            map.Controls.Add(query);
            tabs.TabPages.Add(map);
            var options=new FlowLayoutPanel {Dock=DockStyle.Top,AutoSize=true};
            var kind=new ComboBox {DropDownStyle=ComboBoxStyle.DropDownList};
            kind.Items.AddRange(new object[]{"Tout","Scripts","Scènes","Ressources","UID","Configuration"});kind.SelectedIndex=0;
            var exact=new CheckBox{Text="Respecter la casse",AutoSize=true};
            var limit=new NumericUpDown{Minimum=10,Maximum=500,Value=40,Increment=10,Width=60};
            var cancel=new Button{Text="Annuler",Enabled=false};
            var read=new Button{Text="Lire / exporter",AutoSize=true};
            options.Controls.AddRange(new Control[]{kind,exact,new Label{Text="Limite",AutoSize=true},limit,cancel,read});
            map.Controls.Add(options);options.BringToFront();
            System.Threading.CancellationTokenSource stop=null;
            FormClosing+=delegate{if(stop!=null)stop.Cancel();};
            cancel.Click+=delegate{if(stop!=null)stop.Cancel();};
            read.Click+=delegate{ReportReader.Show(this,"Résultats Godot",matches.Text);};
            query.KeyDown+=delegate(object sender,KeyEventArgs e){if(e.KeyCode==Keys.Enter){e.SuppressKeyPress=true;search.PerformClick();}};
            search.Click += async delegate {
                if(stop!=null)return;
                string term=query.Text, ext=new[]{"",".gd",".tscn",".tres",".uid",".godot"}[kind.SelectedIndex];
                int max=(int)limit.Value;bool sensitive=exact.Checked;
                stop=new System.Threading.CancellationTokenSource();
                search.Enabled=false;cancel.Enabled=true;
                try {
                    var result=await System.Threading.Tasks.Task.Run(()=>GodotMap.Query(project,term,stop.Token,ext,sensitive,max));
                    if(!IsDisposed)matches.Text=result.Replace("\n","\r\n");
                } catch(OperationCanceledException){if(!IsDisposed)matches.Text="Recherche annulée.";}
                catch(Exception e){if(!IsDisposed)matches.Text=e.Message;}
                finally {stop.Dispose();stop=null;if(!IsDisposed){search.Enabled=true;cancel.Enabled=false;}}
            };
        }
        Controls.Add(tabs);

        var layout = new TableLayoutPanel { Dock = DockStyle.Fill, Padding = new Padding(12), ColumnCount = 2, RowCount = 2 };
        layout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 34));
        layout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 66));
        layout.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
        layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 38));
        journal.Controls.Add(layout);
        tasks = new ListBox { Dock = DockStyle.Fill, BackColor = Panel, ForeColor = Ink, BorderStyle = BorderStyle.None, HorizontalScrollbar = true };
        report = Readout();
        var taskPanel=new Panel {Dock=DockStyle.Fill};
        var filters=new FlowLayoutPanel {Dock=DockStyle.Top,AutoSize=true};
        var reload=new Button {Text="Actualiser",AutoSize=true};
        filters.Controls.AddRange(new Control[]{filter,state,reload,tally});
        taskPanel.Controls.Add(tasks);taskPanel.Controls.Add(filters);
        layout.Controls.Add(taskPanel, 0, 0);
        layout.Controls.Add(report, 1, 0);
        var buttons = new FlowLayoutPanel { Dock = DockStyle.Fill, WrapContents = false };
        var all = new CheckBox { Text = "Tous les projets", AutoSize = true, Checked = project == null, ForeColor = Ink };
        reload.Click+=delegate{LoadTasks(all.Checked?null:project);};
        filter.TextChanged+=delegate{FilterTasks();};
        state.SelectedIndexChanged+=delegate{FilterTasks();};
        all.CheckedChanged += delegate { LoadTasks(all.Checked ? null : project); };
        var carry = new Button { Text = "Préparer une reprise", AutoSize = true };
        carry.Click += delegate {
            var item = tasks.SelectedItem as TaskNotebook.Summary;
            if (item == null) return;
            if (!string.Equals(item.Project, project, StringComparison.OrdinalIgnoreCase)) {
                MessageBox.Show(this, "Ouvre le dossier de cette tâche avant de préparer la reprise.", Text);
                return;
            }
            var last = item.Steps.Skip(Math.Max(0, item.Steps.Count - 8)).Select(FormatStep);
            if (item.Lots != null && item.Lots.Count > 0) {
                ResumeTask = item;
                reuse(item.Goal);
                Close();
                return;
            }
            reuse("Lot à réaliser : [indique le lot ou le résultat attendu].\nVérifie l’état actuel des fichiers. Limite les changements au lot choisi.\n\nObjectif :\n" + item.Goal +
                (string.IsNullOrWhiteSpace(item.Plan) ? "" : "\n\nPlan enregistré :\n" + item.Plan) + "\n\nÉtat : " +
                item.State + (string.IsNullOrWhiteSpace(item.Review) ? "" : "\n\nDernière revue · " + item.ReviewState + "\n" + AgentEngine.Clip(item.Review, 4200))
                + "\n\nActions récentes\n" + AgentEngine.Clip(string.Join("\n", last), 2700));
            Close();
        };
        var inspect=new Button{Text="Lire le rapport",AutoSize=true};
        inspect.Click+=delegate{if(tasks.SelectedItem!=null)ReportReader.Show(this,"Rapport de tâche",report.Text);};
        buttons.AutoScroll=true;
        buttons.Controls.Add(inspect);
        buttons.Controls.Add(all);
        buttons.Controls.Add(carry);
        var diff = new Button { Text = "Examiner le diff", AutoSize = true };
        diff.Click += delegate {
            var item = tasks.SelectedItem as TaskNotebook.Summary;
            if (item == null || item.Isolation == null) { MessageBox.Show(this,"Sélectionne une tâche Git isolée."); return; }
            try { IsolatedTask.Open(item.Isolation,item.Project).Review(this); }
            catch(Exception e) { MessageBox.Show(this,e.Message); }
        };
        buttons.Controls.Add(diff);
        var pictures = new Button {Text="Captures",AutoSize=true};
        pictures.Click += delegate {
            var item = tasks.SelectedItem as TaskNotebook.Summary;
            var lot = item == null || item.Lots == null ? null : item.Lots.LastOrDefault(l => Directory.Exists(l.Captures));
            if (lot != null) ShowCaptures(this,lot.Captures);
            else MessageBox.Show(this,"Aucune capture enregistrée pour cette tâche.");
        };
        buttons.Controls.Add(pictures);
        var chats = new Button { Text = "Dossier des chats", AutoSize = true };
        chats.Click += delegate {
            try { System.Diagnostics.Process.Start(Path.GetDirectoryName(TaskNotebook.DirectoryPath)); }
            catch (Exception failure) { MessageBox.Show(this, failure.Message, Text); }
        };
        buttons.Controls.Add(chats);
        layout.Controls.Add(buttons, 0, 1);
        layout.SetColumnSpan(buttons, 2);
        tasks.SelectedIndexChanged += delegate {
            var item = tasks.SelectedItem as TaskNotebook.Summary;
            if (item == null) return;
            report.Text = item.Project + "\r\n" + item.Mode + " · " + item.State + " · " + item.Updated + "\r\n\r\n" +
                item.Goal + (item.Lots == null ? "" : "\r\n" + string.Join("\r\n",item.Lots.Select(l =>
                    l + "\r\n" + l.Model + " · " + l.Tokens + " tokens · " + l.Seconds.ToString("F1") + " s\r\n" + string.Join(", ",(l.Files??new System.Collections.Generic.Dictionary<string,string>()).Keys) + "\r\n" + l.TestLog))) +
                (string.IsNullOrWhiteSpace(item.Plan) ? "" : "\r\n\r\nPlan\r\n" + item.Plan) +
                (string.IsNullOrWhiteSpace(item.Review) ? "" : "\r\n\r\nDernière revue · " + item.ReviewState + "\r\n" + item.Review) +
                "\r\n\r\n" + string.Join("\r\n\r\n", item.Steps.Select(FormatStep)) +
                (string.IsNullOrWhiteSpace(item.Conclusion) ? "" : "\r\n\r\nConclusion\r\n" + item.Conclusion);
        };
        LoadTasks(project);
        var inventory = Readout();
        inventory.Text = Tools();
        capabilities.Padding = new Padding(12);
        capabilities.Controls.Add(inventory);
    }

    void LoadTasks(string project)
    {
        recent=TaskNotebook.Recent(project);
        var previous=state.SelectedItem as string;
        state.Items.Clear();state.Items.Add("Tous les états");
        state.Items.AddRange(recent.Select(t=>t.State).Where(t=>!string.IsNullOrEmpty(t)).Distinct().OrderBy(t=>t).ToArray());
        state.SelectedIndex=Math.Max(0,state.Items.IndexOf(previous??""));
        FilterTasks();
    }
    void FilterTasks()
    {
        var selected=tasks.SelectedItem;
        tasks.Items.Clear();
        report.Text = "Les étapes, commandes et résultats apparaissent ici après une tâche Agent ou Orchestration.";
        var needle=filter.Text.Trim();
        tasks.Items.AddRange(recent.Where(t=>(state.SelectedIndex<=0 || t.State==(string)state.SelectedItem) &&
            (t.Goal+" "+t.Project+" "+t.Mode+" "+string.Join(" ",(t.Lots??new System.Collections.Generic.List<TaskNotebook.Lot>()).Select(l=>l.Title+" "+l.Model))).IndexOf(needle,StringComparison.OrdinalIgnoreCase)>=0).ToArray());
        tally.Text=tasks.Items.Count+" / "+recent.Length;
        if(selected!=null && tasks.Items.Contains(selected)) {tasks.SelectedItem=selected;return;}
        if (tasks.Items.Count > 0) tasks.SelectedIndex = 0;
    }

    static string FormatStep(TaskNotebook.Step item)
    {
        return item.Phase + " · " + item.Action + (string.IsNullOrEmpty(item.Result) ? "" : "\n" + item.Result);
    }

    static TextBox Readout()
    {
        return new TextBox { Dock = DockStyle.Fill, Multiline = true, ReadOnly = true, ScrollBars = ScrollBars.Vertical,
            BackColor = Panel, ForeColor = Ink, BorderStyle = BorderStyle.None, Font = new Font("Segoe UI", 10) };
    }

    static string Tools()
    {
        string local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        string installed = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles);
        string packages = Path.Combine(local, "Microsoft", "WinGet", "Packages");
        bool godot = Directory.Exists(packages) && Directory.GetDirectories(packages, "GodotEngine.GodotEngine*").Length > 0;
        return string.Join("\r\n\r\n", new[] {
            Line("llama.cpp", File.Exists(ModelHub.Server), "Modèles GGUF, chat et banc d’essai."),
            Line("Godot", godot, "Éditeur, lancement de projet et vérification headless."),
            Line("Godot MCP", File.Exists(Path.Combine(local, @"Programs\GodotMCP\node_modules\@coding-solo\godot-mcp\build\index.js")), "Lecture des informations d’un projet."),
            UnrealSetup.Detect(null).Describe().Replace("\n", "\r\n"),
            Line("VS Code", File.Exists(Path.Combine(local, @"Programs\Microsoft VS Code\Code.exe")), "Ouverture des dossiers et édition."),
            Line("Git", File.Exists(Path.Combine(installed, @"Git\cmd\git.exe")), "Statut du dépôt, accessible depuis Atelier."),
            Line("Tailscale", File.Exists(Path.Combine(installed, @"Tailscale\tailscale.exe")), "Accès à travers le réseau privé si configuré.")
        });
    }

    static string Line(string name, bool found, string purpose)
    {
        return name + " · " + (found ? "détecté" : "absent de l’emplacement standard") + "\r\n" + purpose;
    }
}
