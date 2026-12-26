using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using System.Web.Script.Serialization;

sealed class TaskNotebook
{
    public static readonly string DirectoryPath = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "AtelierAgent", "Tasks");
    readonly JavaScriptSerializer json = new JavaScriptSerializer();
    readonly string path;
    readonly Action<string> error;
    readonly Summary task;

    public sealed class Summary
    {
        public string Project, Goal, State, Updated, Conclusion, Mode, Plan, ReviewState, Review, Isolation;
        public List<Step> Steps = new List<Step>();
        public List<Lot> Lots = new List<Lot>();
        public override string ToString() { return State + " · " + AgentEngine.Clip((Goal ?? "").Replace('\n', ' '), 70); }
    }
    public sealed class Lot
    {
        public string Title, Depends, Test, State = "À faire", Review, TestLog, Model, Attempt, Captures;
        public string TestedVersion;
        public int Budget;
        public bool FirstPass, ReferencePassed;
        public long Tokens;
        public double Seconds;
        public Dictionary<string,string> Files = new Dictionary<string,string>();
        public override string ToString() { return State + " · " + Title + " · dépend de " + Depends + " · " + Test; }
    }
    public List<Lot> Lots { get { return task.Lots; } }
    public string Plan { get { return task.Plan; } }
    public IsolatedTask Isolation { get { return task.Isolation == null ? null : IsolatedTask.Open(task.Isolation,task.Project); } }
    public void Checkpoint() { Save(); }
    public void SetIsolation(string folder) { task.Isolation = folder; Save(); }
    public static string Fingerprint(string file)
    {
        if (!File.Exists(file)) return "absent";
        using (var stream = File.OpenRead(file))
        using (var sha = System.Security.Cryptography.SHA256.Create()) return Convert.ToBase64String(sha.ComputeHash(stream));
    }
    internal static bool IsContinuation(string text)
    {
        return new[]{"continue","continuer","continu","poursuis","reprends","go","ok go","la suite"}.Contains(
            text.Trim().TrimEnd('.','!','?').Trim().ToLowerInvariant());
    }
    internal static string Handoff(Summary prior)
    {
        var lot=prior.Lots.FirstOrDefault(l=>l.State!="Validé");
        if(lot==null)return "Objectif : "+prior.Goal+"\nPlanification interrompue · reprendre la préparation du premier lot.";
        return "Lot : "+lot.Title+"\nÉtat : "+lot.State+"\nTest attendu : "+lot.Test+
            "\nFichiers : "+AgentEngine.Clip(string.Join(", ",lot.Files.Keys),500)+
            "\nDernière vérification : "+AgentEngine.Clip(lot.Review??prior.Review??"",900)+
            "\nDernier test : "+AgentEngine.Clip(lot.TestLog??"",700);
    }
    public void Resume(Summary previous)
    {
        task.Lots = previous.Lots;
        task.Plan = previous.Plan;
        var latest = new Dictionary<string,Lot>(StringComparer.OrdinalIgnoreCase);
        foreach (var lot in task.Lots) foreach (string file in lot.Files.Keys) latest[file] = lot;
        var isolation=Isolation;
        string version=isolation==null ? null : isolation.SourceVersion();
        string root=isolation==null ? task.Project : isolation.Work;
        foreach (var lot in task.Lots) {
            if(lot.State=="Validé" || lot.State=="À revérifier") {
                if(version==null || version!=lot.TestedVersion ||
                    lot.Files.Any(p => latest[p.Key] == lot && Fingerprint(Path.Combine(root,p.Key)) != p.Value))
                    lot.State="À revérifier";
            } else lot.State="À reprendre";
        }
        Save();
    }
    public sealed class Step
    {
        public string Phase, Action, Result;
    }

    public TaskNotebook(string workspace, string request, string mode, Action<string> log, string directory = null)
    {
        error = log;
        path = Path.Combine(directory ?? DirectoryPath, DateTime.UtcNow.ToString("yyyyMMddTHHmmssfff") + "-" + Guid.NewGuid().ToString("N") + ".json");
        task = new Summary { Project = workspace, Goal = AgentEngine.Clip(request, 8000), Mode = mode, State = "En cours" };
        Save();
    }

    public void Record(string phase, string action, string result)
    {
        if (task.Steps.Count >= 180) task.Steps.RemoveAt(0);
        task.Steps.Add(new Step { Phase = phase, Action = AgentEngine.Clip(action, 250), Result = AgentEngine.Clip(result ?? "", 1500) });
        Save();
    }

    public void Finish(string state, string conclusion = "")
    {
        task.State = state;
        task.Conclusion = AgentEngine.Clip(conclusion, 12000);
        Save();
    }

    public void SavePlan(string plan)
    {
        task.Plan = plan;
        foreach (string line in plan.Split('\n')) {
            var parts = line.Trim().TrimStart('-','*',' ').TrimEnd('*').Split('|').Select(p => p.Trim()).ToArray();
            if (parts.Length == 3 && parts[0].StartsWith("LOT ", StringComparison.OrdinalIgnoreCase))
                task.Lots.Add(new Lot { Title = parts[0], Depends = parts[1], Test = parts[2] });
        }
        if (task.Lots.Count == 0) task.Lots.Add(new Lot { Title = task.Goal, Depends = "aucun", Test = "Critères du plan" });
        Save();
    }

    public void SaveReview(string state, string review)
    {
        task.ReviewState = state;
        task.Review = AgentEngine.Clip(review, 10000);
        Record("Vérification", state, review);
        Save();
    }

    public string Evidence()
    {
        var actions = task.Steps.Where(item => (item.Phase == "Réalisation" || item.Phase == "Correction") &&
            (item.Action.StartsWith("create_file") || item.Action.StartsWith("replace_text") || item.Action.StartsWith("run_command")));
        return string.Join("\n", actions.Reverse().Take(12).Reverse()
            .Select(item => "- " + item.Action + " → " + AgentEngine.Clip(item.Result, 430)));
    }

    void Save()
    {
        task.Updated = DateTimeOffset.Now.ToString("o");
        try {
            Directory.CreateDirectory(Path.GetDirectoryName(path));
            string temp = path + ".tmp";
            File.WriteAllText(temp, json.Serialize(task), new UTF8Encoding(false));
            if (File.Exists(path)) File.Replace(temp, path, null);
            else File.Move(temp, path);
        } catch (IOException failure) { if (error != null) error("Journal · " + failure.Message); }
        catch (UnauthorizedAccessException failure) { if (error != null) error("Journal · " + failure.Message); }
    }

    public static Summary[] Recent(string project)
    {
        if (!Directory.Exists(DirectoryPath)) return new Summary[0];
        var reader = new JavaScriptSerializer();
        var result = new List<Summary>();
        foreach (var file in Directory.EnumerateFiles(DirectoryPath, "*.json").OrderByDescending(Path.GetFileName)) {
            try {
                var item = reader.Deserialize<Summary>(File.ReadAllText(file, Encoding.UTF8));
                if (item != null && (project == null || string.Equals(project, item.Project, StringComparison.OrdinalIgnoreCase)))
                {
                    item.Goal = item.Goal ?? "";
                    item.Steps = (item.Steps ?? new List<Step>()).Where(x=>x!=null).ToList();
                    item.Lots = (item.Lots ?? new List<Lot>()).Where(x=>x!=null).ToList();
                    foreach(var lot in item.Lots) if(lot.Files==null) lot.Files=new Dictionary<string,string>();
                    result.Add(item);
                }
            } catch (IOException) { }
            catch (UnauthorizedAccessException) { }
            catch (ArgumentException) { }
            catch (InvalidOperationException) { }
            if (result.Count == 60) break;
        }
        return result.ToArray();
    }
}
