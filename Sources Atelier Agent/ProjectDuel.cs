using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Collections.Generic;
using System.Drawing;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows.Forms;

sealed class ProjectDuel : Form
{
    readonly string root;
    readonly string hardware;
    readonly ModelHub hub=new ModelHub();
    readonly ComboBox a=new ComboBox(), b=new ComboBox();
    readonly ComboBox category=new ComboBox{DropDownStyle=ComboBoxStyle.DropDownList,Width=115};
    readonly TextBox prompt=new TextBox {Multiline=true,Dock=DockStyle.Fill};
    readonly RichTextBox results=new RichTextBox {Dock=DockStyle.Fill,ReadOnly=true};
    readonly Button run=new Button {Text="Comparer",AutoSize=true}, cancel=new Button {Text="Arrêter",Enabled=false};
    readonly CheckBox audit = new CheckBox { Text="Audit en lecture seule", AutoSize=true };
    CancellationTokenSource stop;
    readonly Func<string,string,bool> approve;
    static readonly string History=Path.Combine(TaskNotebook.DirectoryPath,"Comparaisons");
    public sealed class Result {
        public string Project, Group, Model, Goal, Commit, State, Category, Hardware;
        public int Context, Budget, Seed, Protocol;
        public long Tokens;
        public double Seconds, LoadSeconds, Ram;
        public double? Vram;
        public bool Passed, First, Audit;
    }
    public ProjectDuel(string project,Func<string,string,bool> approveCommand) {
        approve=approveCommand;
        root=project;
        var machine=new Machine();
        var snapshot=machine.Read(project);
        hardware=machine.CpuName+" · "+snapshot.RamCapacity.ToString("F0")+" Gio · "+snapshot.GpuName+" · "+snapshot.VramCapacity.ToString("F0")+" Gio";
        Text="Comparaison sur projet · contexte 128k · budget 24k"; Size=new Size(980,620);MinimumSize=new Size(760,490);
        var panel=new TableLayoutPanel {Dock=DockStyle.Fill,RowCount=3,ColumnCount=1,Padding=new Padding(10)};
        panel.RowStyles.Add(new RowStyle(SizeType.Absolute,65));panel.RowStyles.Add(new RowStyle(SizeType.AutoSize));panel.RowStyles.Add(new RowStyle(SizeType.Percent,100));
        var row=new FlowLayoutPanel{Dock=DockStyle.Fill,AutoSize=true};var models=hub.Inventory();
        category.Items.AddRange(new object[]{"Godot GDScript","Appels MCP","Unreal C++","Autre"});
        category.SelectedIndex=File.Exists(Path.Combine(root,"project.godot"))?0:Directory.GetFiles(root,"*.uproject").Length>0?2:3;
        row.Controls.Add(category); row.Controls.Add(audit);
        foreach(var list in new[]{a,b}) {list.Width=205;list.DropDownStyle=ComboBoxStyle.DropDownList;list.Items.AddRange(models);row.Controls.Add(list);}
        if(models.Length>0)a.SelectedIndex=0;if(models.Length>1)b.SelectedIndex=1;
        var swap=new Button {Text="Permuter",AutoSize=true};
        swap.Click+=delegate{if(stop!=null)return;int first=a.SelectedIndex;a.SelectedIndex=b.SelectedIndex;b.SelectedIndex=first;};
        row.Controls.Add(swap);
        var history=new Button{Text="Historique",AutoSize=true};
        history.Click+=delegate{try{Directory.CreateDirectory(History);Process.Start("explorer.exe","\""+History+"\"");}catch(Exception e){MessageBox.Show(this,e.Message);}};
        row.Controls.Add(history);
        var read=new Button{Text="Lire / exporter",AutoSize=true};
        read.Click+=delegate{ReportReader.Show(this,"Rapport du comparatif",results.Text);};
        row.Controls.Add(read);
        Action ready=delegate{run.Enabled=stop==null && a.SelectedIndex>=0 && b.SelectedIndex>=0 && a.SelectedIndex!=b.SelectedIndex && prompt.Text.Trim().Length>0;};
        a.SelectedIndexChanged+=delegate{ready();};b.SelectedIndexChanged+=delegate{ready();};prompt.TextChanged+=delegate{ready();};ready();
        row.Controls.Add(run);row.Controls.Add(cancel);panel.Controls.Add(prompt,0,0);panel.Controls.Add(row,0,1);panel.Controls.Add(results,0,2);Controls.Add(panel);
        run.Click+=async delegate {await Compare();};cancel.Click+=delegate{if(stop!=null)stop.Cancel();};
        FormClosing+=delegate(object sender,FormClosingEventArgs e){if(stop!=null){stop.Cancel();e.Cancel=true;}};
        FormClosed+=delegate{hub.Dispose();};Summary();
        audit.CheckedChanged+=delegate{results.Clear();Summary();};
        category.SelectedIndexChanged+=delegate{results.Clear();Summary();};
    }
    void Log(string s){results.AppendText(s+"\n");results.ScrollToCaret();}
    void Summary() {
        if(!Directory.Exists(History))return;
        var rows=new List<Result>();var json=new JavaScriptSerializer();
        foreach(var file in Directory.EnumerateFiles(History,"*.json").OrderByDescending(Path.GetFileName)){
            Result[] data;
            try{data=json.Deserialize<Result[]>(File.ReadAllText(file));}
            catch(IOException){continue;}catch(ArgumentException){continue;}catch(InvalidOperationException){continue;}
            if(data!=null && data.Length==2 && data.All(r=>r!=null) && data[0].Audit==audit.Checked && string.Equals(data[0].Project,root,StringComparison.OrdinalIgnoreCase) && data[0].Hardware==hardware && data[0].Category==(string)category.SelectedItem)rows.AddRange(data);
            if(rows.Count>=10)break;
        }
        if(rows.Count==0)return;
        Log("Dernières comparaisons terminées · "+rows.Count/2+" paire(s)");
        foreach(var row in rows) Log(string.Format("{0} · {1} · {2} · {3:N0} tokens · {4:F1} s · RAM {5:F1} Gio / VRAM {6} Gio",row.Goal,row.Model,row.State,row.Tokens,row.Seconds,row.Ram,row.Vram));
        if(audit.Checked)return;
        foreach(var pair in rows.GroupBy(r=>r.Group)) {
            var runs=pair.ToArray();
            if(runs.Length!=2 || runs.Any(r=>r.Protocol!=2) || runs[0].Commit!=runs[1].Commit || runs[0].Goal!=runs[1].Goal ||
                runs[0].Context!=runs[1].Context || runs[0].Budget!=runs[1].Budget || runs[0].Seed!=runs[1].Seed)continue;
            var ordered=runs.Where(r=>r.Passed).OrderByDescending(r=>r.First).ThenBy(r=>r.Seconds).ToArray();
            Log(ordered.Length==0?"Aucun résultat validé pour cette paire.":"Pour cette consigne · "+AgentEngine.Clip(runs[0].Goal,90)+" · "+ordered[0].Model);
        }
    }
    async Task Compare(){
        var models=new[]{a.SelectedItem as ModelHub.Installed,b.SelectedItem as ModelHub.Installed};
        string goal=prompt.Text.Trim();
        if(goal.Length==0 || models.Any(m=>m==null) || models[0].Alias==models[1].Alias){Log("Choisis deux modèles distincts et saisis une demande.");return;}
        if(AgentEngine.RequestsAudit(goal))audit.Checked=true;
        bool readOnly=audit.Checked;
        audit.Enabled=false;
        stop=new CancellationTokenSource();var token=stop.Token;category.Enabled=run.Enabled=a.Enabled=b.Enabled=prompt.Enabled=false;cancel.Enabled=true;
        try{
            string active=await hub.Active(8080,token);
            var previous=hub.Inventory().FirstOrDefault(m=>m.Alias==active);
            if(previous==null)throw new IOException("Charge un modèle local géré dans Atelier avant le comparatif.");
            int context=await hub.ActiveContext(token);
            var saved=hub.PreferredModel();if(saved!=null && saved.Alias==active && saved.Context==0)context=0;
            var seed=await Task.Run(()=>IsolatedTask.Start(root),token);
            if(seed==null)throw new IOException("Le comparatif demande un projet Git.");
            var rows=new List<Result>();
            Exception interrupted=null;
            try {
                foreach(var model in models){
                    token.ThrowIfCancellationRequested();
                    var task=rows.Count==0?seed:await Task.Run(()=>seed.Replay(),token);
                    Log("Essai "+(rows.Count+1)+"/2 · "+model.Alias+" · commit "+seed.Baseline);
                    var book=new TaskNotebook(root,goal,"Comparatif",Log);book.SetIsolation(task.DirectoryPath);
                    var r=new Result{Project=root,Group=seed.DirectoryPath,Commit=seed.Baseline,Goal=goal,Model=model.Alias,Category=(string)category.SelectedItem,
                        Protocol=2,Hardware=hardware,Audit=readOnly,Context=131072,Budget=24576,Seed=1};
                    var machine=new Machine();var elapsed=Stopwatch.StartNew();
                    using(var sampling=new CancellationTokenSource()){
                        var poll=Task.Run(async ()=>{
                            while(!sampling.IsCancellationRequested){
                                var sample=machine.Read(root);r.Ram=Math.Max(r.Ram,sample.RamUsed);
                                if(!double.IsNaN(sample.VramUsed))r.Vram=Math.Max(r.Vram??0,sample.VramUsed);
                                try{await Task.Delay(1500,sampling.Token);}catch(OperationCanceledException){break;}
                            }
                        });
                        try{
                            await hub.Load(model,131072,token);r.LoadSeconds=elapsed.Elapsed.TotalSeconds;
                            using(var engine=new AgentEngine(task.Work,c=>approve(c,task.Work),Log,notebook:book)){
                                engine.FolderApproval=(cmd,folder)=>!token.IsCancellationRequested && approve(cmd,folder);
                                engine.SamplingSeed=1;
                                try{await engine.Run(model.Alias,readOnly?AgentEngine.AuditMode:"Projet",goal,"",token,projectBudget:24576);}
                                finally{r.Tokens=engine.TotalTokens;}
                                r.State=engine.ProjectState;
                                r.Passed=book.Lots.Count>0 && book.Lots.All(l=>l.State=="Validé");
                                r.First=r.Passed && book.Lots.All(l=>l.FirstPass);
                            }
                        }catch(OperationCanceledException ex){book.Finish("Interrompue");interrupted=ex;}
                        catch(Exception ex){r.State="Échec · "+ex.Message;}
                        finally{r.Seconds=elapsed.Elapsed.TotalSeconds;sampling.Cancel();}
                        await poll;
                        if(interrupted!=null)throw interrupted;
                    }
                    book.Finish(r.State??"À vérifier");rows.Add(r);
                    Log(string.Format("{0} · {1} · validation des lots : {2} · {3:N0} tokens · {4:F1} s dont chargement {5:F1} s · pics RAM {6:F1} Gio / VRAM {7} Gio",r.Model,r.State,readOnly?"hors audit":r.Passed?"validés":"non validés",r.Tokens,r.Seconds,r.LoadSeconds,r.Ram,r.Vram.HasValue?r.Vram.Value.ToString("F1"):"?"));
                }
                Directory.CreateDirectory(History);
                string path=Path.Combine(History,DateTime.UtcNow.ToString("yyyyMMddHHmmssfff")+"-"+Guid.NewGuid().ToString("N")+".json");
                File.WriteAllText(path+".tmp",new JavaScriptSerializer().Serialize(rows));
                File.Move(path+".tmp",path);
                Summary();
            }catch(Exception ex){interrupted=ex;}
            using(var lease=new LiveContext(8080)) {
                for(int retry=0;retry<30;retry++) {
                    var activity=await lease.Read();
                    if(!activity.Online || activity.BusySlots==0)break;
                    await Task.Delay(1000);
                }
            }
            await hub.Load(previous,context,CancellationToken.None);
            if(interrupted!=null)throw interrupted;
        }catch(Exception e){Log(e.Message);}
        finally{stop.Dispose();stop=null;category.Enabled=run.Enabled=a.Enabled=b.Enabled=prompt.Enabled=true;cancel.Enabled=false;audit.Enabled=true;}
    }
}
