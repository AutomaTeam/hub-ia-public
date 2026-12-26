using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Threading.Tasks;
using System.Windows.Forms;
using System.Drawing;

sealed class IsolatedTask
{
    public static readonly string Store = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"AtelierAgent","Worktrees");
    public string Root, DirectoryPath, Baseline;
    string Checkout { get { return Path.Combine(DirectoryPath,"project"); } }
    string privateRepo;
    string Repo { get { return privateRepo ?? RepoRoot(Root); } }
    string RelativeRoot { get { return privateRepo!=null ? "" : Root.Substring(Repo.Length).TrimStart(Path.DirectorySeparatorChar); } }
    public string Work { get { return Path.Combine(Checkout,RelativeRoot); } }
    static string RepoRoot(string folder)
    {
        for(var dir=new DirectoryInfo(folder);dir!=null;dir=dir.Parent)
            if(File.Exists(Path.Combine(dir.FullName,".git")) || Directory.Exists(Path.Combine(dir.FullName,".git"))) return dir.FullName;
        return null;
    }
    static string Q(string text) { return "\"" + text + "\""; }
    static string Git(string folder,string args,string index=null,string database=null)
    {
        var setup=new ProcessStartInfo("git.exe","-c core.quotepath=false -c user.name=Atelier -c user.email=atelier@localhost " + args) {
            WorkingDirectory=folder,UseShellExecute=false,CreateNoWindow=true,RedirectStandardOutput=true,RedirectStandardError=true,
            StandardOutputEncoding=System.Text.Encoding.UTF8,StandardErrorEncoding=System.Text.Encoding.UTF8 };
        if(database!=null) {
            setup.EnvironmentVariables["GIT_DIR"]=database;
            setup.EnvironmentVariables["GIT_WORK_TREE"]=folder;
        }
        if(index!=null)setup.EnvironmentVariables["GIT_INDEX_FILE"]=index;
        using(var process=Process.Start(setup)) {
            var output=process.StandardOutput.ReadToEndAsync(); var error=process.StandardError.ReadToEndAsync();
            process.WaitForExit(); Task.WaitAll(output,error);
            if(process.ExitCode!=0)throw new IOException(error.Result.Trim());
            return output.Result;
        }
    }
    string Snapshot(string folder)
    {
        string index=Path.Combine(DirectoryPath,Guid.NewGuid().ToString("N")+".index");
        try {
            if(privateRepo!=null && string.Equals(folder,Root,StringComparison.OrdinalIgnoreCase)) {
                Git(folder,"read-tree --empty",index,privateRepo);
                Git(folder,"add -A -- .",index,privateRepo);
                return Git(folder,"write-tree",index,privateRepo).Trim();
            }
            string live=Git(folder,"rev-parse --path-format=absolute --git-path index").Trim();
            if(File.Exists(live) && Git(folder,"rev-parse --shared-index-path").Trim().Length==0) File.Copy(live,index);
            else {
                try { Git(folder,"read-tree HEAD",index); }
                catch(IOException) { Git(folder,"read-tree --empty",index); }
            }
            Git(folder,"add -A -- .",index);
            return Git(folder,"write-tree",index).Trim();
        } finally { if(File.Exists(index))File.Delete(index); }
    }
    void AddCheckout(string folder,string commit)
    {
        string repo=Repo;
        string relative=RelativeRoot;
        bool narrow=relative.Length>0 && File.Exists(Path.Combine(Root,"project.godot"));
        if(!narrow) { Git(repo,"worktree add --detach "+Q(folder)+" "+commit); return; }
        Git(repo,"worktree add --detach --no-checkout "+Q(folder)+" "+commit);
        try {
            Git(folder,"sparse-checkout set --cone -- "+Q(relative.Replace(Path.DirectorySeparatorChar,'/')));
            Git(folder,"reset --hard "+commit);
        } catch {
            Git(repo,"worktree remove --force "+Q(folder));
            throw;
        }
    }
    public static IsolatedTask Start(string folder)
    {
        string repo=RepoRoot(folder);
        if(repo==null && (Store+Path.DirectorySeparatorChar).StartsWith(Path.GetFullPath(folder).TrimEnd(Path.DirectorySeparatorChar)+Path.DirectorySeparatorChar,StringComparison.OrdinalIgnoreCase))
            throw new IOException("Choisis un dossier projet distinct du dossier de stockage Atelier.");
        var task=new IsolatedTask {Root=folder,DirectoryPath=Path.Combine(Store,DateTime.Now.ToString("yyyyMMdd-HHmmss")+"-"+Guid.NewGuid().ToString("N").Substring(0,8))};
        Directory.CreateDirectory(task.DirectoryPath);
        if(repo==null) {
            repo=task.privateRepo=Path.Combine(task.DirectoryPath,"baseline.git");
            Git(task.DirectoryPath,"init --bare "+Q(repo));
        }
        string tree=task.Snapshot(task.privateRepo==null?repo:folder);
        task.Baseline=Git(repo,"commit-tree "+tree+" -m Atelier").Trim();
        task.AddCheckout(task.Checkout,task.Baseline);
        File.WriteAllLines(Path.Combine(task.DirectoryPath,"session.txt"),new[]{folder,task.Baseline,task.privateRepo??""});
        return task;
    }
    public static IsolatedTask Open(string path,string root)
    {
        string[] meta=File.ReadAllLines(Path.Combine(path,"session.txt"));
        if(!string.Equals(root,meta[0],StringComparison.OrdinalIgnoreCase))throw new IOException("Projet différent.");
        return new IsolatedTask{Root=root,DirectoryPath=path,Baseline=meta[1],privateRepo=meta.Length>2 && meta[2].Length>0 ? meta[2] : null};
    }
    public IsolatedTask Replay()
    {
        var copy = new IsolatedTask { Root=Root, Baseline=Baseline, privateRepo=privateRepo, DirectoryPath=Path.Combine(Store,Guid.NewGuid().ToString("N")) };
        Directory.CreateDirectory(copy.DirectoryPath);
        copy.AddCheckout(copy.Checkout,Baseline);
        File.WriteAllLines(Path.Combine(copy.DirectoryPath,"session.txt"),new[]{Root,Baseline,privateRepo??""});
        return copy;
    }

    public async Task<string> ReferenceTests(Func<string,Task<string>> execute)
    {
        string prefix = Git(Work,"rev-parse --show-prefix").Trim() + "tests";
        string original = Git(Checkout,"ls-tree -r --name-only -z "+Baseline+" -- "+Q(prefix));
        if (!original.Split('\0').Contains(prefix+"/atelier_gameplay.gd") && !original.Split('\0').Contains(prefix+"/atelier_visuel.gd"))
            return "Aucun scénario de référence.";
        string tree=Snapshot(Checkout);
        string changed=Git(Checkout,"diff --name-status "+Baseline+" "+tree+" -- "+Q(prefix)).Trim();
        string commit=Git(Checkout,"commit-tree "+tree+" -m Validation").Trim();
        string folder=Path.Combine(DirectoryPath,"validation-"+Guid.NewGuid().ToString("N"));
        AddCheckout(folder,commit);
        try {
            Git(folder,"restore --source="+Baseline+" --staged --worktree -- "+Q(prefix));
            return "Tests modifiés : "+(changed.Length==0?"aucun":changed)+"\n"+await execute(Path.Combine(folder,RelativeRoot));
        } finally {
            if (Path.GetDirectoryName(Path.GetFullPath(folder)) == Path.GetFullPath(DirectoryPath))
                Git(Repo,"worktree remove --force "+Q(folder));
        }
    }
    internal string SourceVersion() { return Snapshot(Checkout); }

    internal string Prepare(out string[] paths)
    {
        string tree=Snapshot(Checkout), range=Baseline+" "+tree;
        paths=Git(Checkout,"diff --no-renames --name-only -z "+range).Split(new[]{'\0'},StringSplitOptions.RemoveEmptyEntries);
        string prefix=RelativeRoot.Replace(Path.DirectorySeparatorChar,'/').TrimEnd('/');
        if(prefix.Length>0 && paths.Any(path=>!path.StartsWith(prefix+"/",StringComparison.OrdinalIgnoreCase)))
            throw new IOException("La copie contient des modifications hors du dossier projet. Examine ces chemins avant l’intégration :\n"+
                string.Join("\n",paths.Where(path=>!path.StartsWith(prefix+"/",StringComparison.OrdinalIgnoreCase)).Take(12)));
        string patch=Path.Combine(DirectoryPath,"review-"+Guid.NewGuid().ToString("N")+".patch");
        Git(Checkout,"diff --no-ext-diff --no-textconv --binary --full-index --output="+Q(patch)+" "+range);
        return patch;
    }
    internal void Apply(string patch,string[] paths)
    {
        string target=privateRepo==null?Repo:Root;
        string current=Snapshot(target);
        var changed=Git(Repo,"diff --no-renames --name-only -z "+Baseline+" "+current).Split('\0');
        var conflicts=paths.Intersect(changed,StringComparer.OrdinalIgnoreCase).ToArray();
        if(conflicts.Length>0)throw new IOException("Fichiers modifiés dans le projet depuis le départ :\n"+string.Join("\n",conflicts));
        Git(target,"apply --check "+Q(patch)); Git(target,"apply "+Q(patch));
        File.WriteAllText(Path.Combine(DirectoryPath,"integrated"),DateTime.UtcNow.ToString("o"));
    }
    public void Review(Form owner)
    {
        string[] paths;
        string patch=Prepare(out paths);
        if(paths.Length==0){MessageBox.Show(owner,"Aucun changement à intégrer.");return;}
        using(var form=new Form {Text="Changements de la tâche isolée",Size=new Size(950,650),StartPosition=FormStartPosition.CenterParent}) {
            var apply=new Button{Text="Intégrer ces changements",Dock=DockStyle.Bottom,Height=36};
            var box=new RichTextBox{Dock=DockStyle.Fill,ReadOnly=true,WordWrap=false,Font=new Font("Consolas",10)};
            using(var reader=new StreamReader(patch)){var buffer=new char[180000];int n=reader.ReadBlock(buffer,0,buffer.Length);box.Text=string.Join("\n",paths)+"\n\n"+new string(buffer,0,n)+(reader.Peek()<0?"":"\nAperçu tronqué.");}
            apply.Click+=delegate {
                try {
                    Apply(patch,paths);
                    form.DialogResult=DialogResult.OK;
                }catch(Exception e){MessageBox.Show(form,e.Message);}
            };
            form.Controls.Add(box); form.Controls.Add(apply);form.ShowDialog(owner);
        }
    }
}
