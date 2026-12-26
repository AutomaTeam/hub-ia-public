using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Linq;
using System.Net.Http;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;

sealed class Campaign : IDisposable
{
    public const int BenchmarkPort = 18082;
    const string Url = "http://127.0.0.1:18082";
    readonly HttpClient client = new HttpClient(new HttpClientHandler { UseProxy = false }) { Timeout = Timeout.InfiniteTimeSpan };
    readonly JavaScriptSerializer json = new JavaScriptSerializer { MaxJsonLength = 4000000 };
    readonly Machine machine = new Machine();
    static readonly string Local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
    static readonly string Data = Path.Combine(Local, "AtelierAgent");
    static readonly string Database = Path.Combine(Data, "campaign-results.jsonl");
    public static readonly string[] Tests = { "Débit", "MCP Godot", "GDScript", "Correction Godot", "Unreal C++", "Gros projet", "Contexte 128k", "Chaîne 32k", "Chaîne 64k", "Chaîne 128k", "Dialogue adulte", "Thinking", "Vision" };

    internal sealed class Result
    {
        public string Batch, Date, Repo, Variant, Test, Outcome, Notes, Answer, Cpu, Gpu, Driver;
        public int Context, Input, Output, Protocol;
        public double? Rate, PromptRate, Seconds, Ram, Vram, RamBase, VramBase;
        public bool Projector;
    }

    IEnumerable<Result> ReadHistory()
    {
        foreach(var row in MeasurementHistory.Read<Result>(Database,json)) {
            if(row.Protocol==0 && row.Outcome=="OK" && (row.Test=="Unreal C++" ||
                row.Test=="Contexte 128k" && ContextScore(row.Answer)!=3)) {
                row.Outcome="Partiel";
                row.Notes+=" Ancien protocole : preuve insuffisante.";
            }
            yield return row;
        }
    }

    public Result[] History()
    {
        return MeasurementHistory.Recent(ReadHistory(),300);
    }

    public void Export(string destination)
    {
        var rows = ReadHistory().Select(r => new object[] {
            r.Batch, r.Date, r.Repo, r.Variant, r.Test, r.Outcome, r.Context, r.Input, r.Output, r.PromptRate, r.Rate,
            r.Seconds, r.Cpu, r.Gpu, r.Driver, r.Ram, r.Vram, r.RamBase, r.VramBase, r.Projector, r.Notes, r.Answer
        });
        MeasurementHistory.Export(Database, destination, "Campagne;Date;Dépôt;GGUF;Test;Résultat;Contexte;Entrée;Sortie;Entrée tok/s;Sortie tok/s;Durée s;CPU;GPU;Pilote;RAM Gio;VRAM Gio;RAM avant Gio;VRAM avant Gio;Projecteur;Détail;Réponse", rows);
    }

    public async Task Run(ModelHub hub, ModelHub.Variant[] queue, string[] tests, int context, string project,
        Action<string> status, Action<Result> recorded, CancellationToken token, bool pausePrimary = false)
    {
        string batch = DateTimeOffset.Now.ToString("yyyyMMdd-HHmmss") + "-" + Guid.NewGuid().ToString("N").Substring(0, 6);
        Directory.CreateDirectory(Data);
        string work = Path.Combine(Data, "campaign-work", batch);
        var entries = new List<KeyValuePair<ModelHub.Variant, ModelHub.Installed>>();
        int index = 0;
        foreach (var variant in queue) {
            token.ThrowIfCancellationRequested();
            string label = string.Format("{0}/{1} · {2}", ++index, queue.Length, variant.Name);
            status("Installation · " + label);
            try {
                var progress = new Progress<ModelHub.Transfer>(x => status(label + " · " + x.State + " · " + ModelHub.Gigabytes(x.Done) + " / " + ModelHub.Gigabytes(x.Total)));
                var local = await hub.Download(variant, progress, token);
                entries.Add(new KeyValuePair<ModelHub.Variant, ModelHub.Installed>(variant, local));
                Record(New(batch, variant, "Installation", context, "OK", local.Path), recorded);
            } catch (OperationCanceledException) { if(token.IsCancellationRequested){Record(New(batch,variant,"Installation",context,"Interrompu","Téléchargement interrompu."),recorded);throw;} Record(New(batch, variant, "Installation", context, "Erreur", "Délai de téléchargement dépassé."), recorded); }
            catch (Exception error) { Record(New(batch, variant, "Installation", context, "Erreur", error.Message), recorded); }
        }
        if (tests.Length == 0 || entries.Count == 0) return;
        if (pausePrimary) status("Vérification du serveur principal avant de libérer le GPU…");
        using (var paused = pausePrimary ? await hub.PausePrimary(token) : null)
        foreach (var entry in entries) {
            token.ThrowIfCancellationRequested();
            var variant = entry.Key;
            var installed = entry.Value;
            Process process = null;
            status("Chargement · " + variant.Name);
            bool loaded=false;
            try {
                if (System.Net.NetworkInformation.IPGlobalProperties.GetIPGlobalProperties().GetActiveTcpListeners().Any(e => e.Port == BenchmarkPort))
                    throw new IOException("Le port de campagne " + BenchmarkPort + " est déjà occupé.");
                process = ModelHub.Start(installed, context, BenchmarkPort, true);
                await hub.WaitForModel(installed.Alias, BenchmarkPort, process, token);
                using (var bench = new Benchmark(Path.Combine(work, "debit.jsonl"), BenchmarkPort)) {
                    var info = await bench.Describe(token);
                    var hardware = await Task.Run(() => machine.Read(Local), token);
                    Record(Hardware(New(batch, variant, "Chargement", info.Loaded, info.Loaded == context ? "OK" : "Partiel",
                        "Contexte demandé : " + context + " · chargé : " + info.Loaded + " · déclaré : " + info.Training), hardware), recorded);
                    loaded=true;
                    foreach (string test in tests) {
                        token.ThrowIfCancellationRequested();
                        status(variant.Name + " · " + test);
                        var result = Hardware(New(batch, variant, test, info.Loaded), hardware);
                        await RunTest(result,test=="Contexte 128k" || test.StartsWith("Chaîne ")?75:8,
                            limit=>Probe(test,result,bench,info,project,work,limit),r=>Record(r,recorded),token);
                    }
                }
            } catch (OperationCanceledException) { if(token.IsCancellationRequested){if(!loaded)Record(New(batch,variant,"Chargement",context,"Interrompu","Chargement interrompu."),recorded);throw;} Record(New(batch, variant, "Chargement", context, "Erreur", "Délai de chargement dépassé."), recorded); }
            catch (Exception error) { Record(New(batch, variant, "Chargement", context, "Erreur", error.Message), recorded); }
            finally {
                if (process != null) {
                    using (process) {
                        if (!process.HasExited) { process.Kill(); process.WaitForExit(7000); }
                    }
                }
            }
        }
    }

    internal static async Task RunTest(Result result,int minutes,Func<CancellationToken,Task> probe,Action<Result> record,CancellationToken token)
    {
        using(var deadline=CancellationTokenSource.CreateLinkedTokenSource(token)) {
            deadline.CancelAfter(TimeSpan.FromMinutes(minutes));
            try { await probe(deadline.Token); }
            catch(OperationCanceledException) {
                bool stopped=token.IsCancellationRequested;
                result.Outcome=stopped?"Interrompu":"Erreur";
                result.Notes=stopped?"Test interrompu.":"Délai de "+minutes+" minutes dépassé.";
                if(stopped) { record(result); throw; }
            } catch(Exception error) { result.Outcome="Erreur";result.Notes=error.Message; }
        }
        record(result);
    }

    static Result New(string batch, ModelHub.Variant variant, string test, int context, string outcome = null, string notes = null)
    {
        return new Result { Protocol = 2, Batch = batch, Date = DateTimeOffset.Now.ToString("o"), Repo = variant.Repo, Variant = variant.Name,
            Test = test, Context = context, Outcome = outcome, Notes = notes, Projector = variant.Projector != null };
    }

    Result Hardware(Result result, Machine.Sample hardware)
    {
        result.Cpu = machine.CpuName; result.Gpu = hardware.GpuName; result.Driver = hardware.Driver;
        result.Ram = hardware.RamCapacity; result.Vram = Known(hardware.VramCapacity);
        result.RamBase = hardware.RamUsed; result.VramBase = Known(hardware.VramUsed);
        return result;
    }

    internal void Record(Result result, Action<Result> recorded)
    {
        File.AppendAllText(Database, json.Serialize(result) + Environment.NewLine, Encoding.UTF8);
        recorded(result);
    }

    internal async Task Probe(string test, Result result, Benchmark bench, Benchmark.Profile info, string project, string work, CancellationToken token)
    {
        if (test == "Débit") {
            var run = await bench.Measure(info, 256, 64, null, token);
            result.Outcome = !run.Truncated && run.Input == run.Requested ? "OK" : "Échec";
            result.Notes = string.Format("Corpus fixe, cache désactivé. Pics système RAM {0:F1} Gio ; VRAM {1:F1} Gio.", run.RamPeak, run.VramPeak);
            result.Input = run.Input; result.Output = run.Output;
            result.PromptRate = run.PromptRate; result.Rate = run.GenerationRate; result.Seconds = run.Seconds;
            return;
        }
        if (test == "MCP Godot") { await Mcp(result, info, project, token); return; }
        if (test == "Correction Godot") {
            const string faulty = "extends CharacterBody3D\n@export var speed: float = 5.0\nfunc _physics_process(_delta: float) -> void:\n\tvar direction: Vector3 = Input.get_vector(\"ui_left\", \"ui_right\", \"ui_up\", \"ui_down\")\n\tvelocity.x = direction.x * speed\n\tvelocity.z = direction.y * speed\n\tmove_and_slide()\n";
            var initial = await Task.Run(() => CheckGodot(faulty, work, token), token);
            if (initial.ExitCode == -2) { result.Outcome = "Inapplicable"; result.Notes = initial.Output; return; }
            if (!ParseFailed(initial)) { result.Outcome = "Erreur"; result.Notes = "Le script défectueux de référence a été accepté."; return; }
            var answer = await Ask(info.Model, "Corrige le script GDScript suivant. Garde CharacterBody3D, Input.get_vector, les axes X/Z et move_and_slide. " +
                "Renvoyez uniquement le script complet, sans commentaires de réponse.\n\n" + faulty + "\nDiagnostic Godot :\n" +
                AgentEngine.Clip(initial.Output, 1100), false, 700, token);
            Metrics(result, answer);
            string fixedCode = Regex.Replace(answer.Content.Trim(), @"(?s)^\x60{3}[^\r\n]*\r?\n(.*?)\r?\n?\x60{3}$", "$1");
            var final = await Task.Run(() => CheckGodot(fixedCode, work, token), token);
            bool behavior = fixedCode.Contains("Input.get_vector") && fixedCode.Contains("move_and_slide") &&
                (fixedCode.Contains("velocity.z") || fixedCode.Contains("Vector3("));
            result.Outcome = !ParseFailed(final) && behavior ? "OK" : "Échec";
            result.Notes = "Correction après diagnostic réel de Godot. Syntaxe et maintien des opérations principales vérifiés.\n" +
                AgentEngine.Clip(final.Output, 950);
            return;
        }
        if (test == "GDScript") {
            var answer = await Ask(info.Model, "Écris uniquement le GDScript 4 d'un CharacterBody3D. Déclare une vitesse exportée. Implémente _physics_process(delta: float) -> void, lis les quatre actions ui avec Input.get_vector, affecte velocity puis appelle move_and_slide().", false, 700, token);
            Metrics(result, answer);
            string script = Regex.Replace(answer.Content.Trim(), @"(?s)^\x60{3}[^\r\n]*\r?\n(.*?)\r?\n?\x60{3}$", "$1");
            int score = new[] { @"extends\s+CharacterBody3D", @"@export", @"func\s+_physics_process", @"Input\.get_vector", @"\bvelocity\b", @"move_and_slide\s*\(" }.Count(pattern => Regex.IsMatch(script, pattern));
            var validation = await Task.Run(() => CheckGodot(script, work, token), token);
            result.Outcome = score == 6 && !ParseFailed(validation) ? "OK" : validation.ExitCode == -2 ? "Partiel" : "Échec";
            result.Notes = score + "/6 critères · analyse syntaxique Godot, sans exécution du script généré.\n" + AgentEngine.Clip(validation.Output, 950);
            return;
        }
        if (test == "Unreal C++") {
            var answer = await Ask(info.Model, "Donne uniquement le header Unreal Engine C++ d'un AActor nommé ADoorActor dans le module AtelierProbe (macro ATELIERPROBE_API facultative). Inclus DoorActor.generated.h, UCLASS, GENERATED_BODY, un UPROPERTY VisibleAnywhere pour UStaticMeshComponent et une UFUNCTION BlueprintCallable OpenDoor.", false, 850, token);
            Metrics(result, answer);
            await Task.Run(()=>UnrealCampaign.Check(answer.Content,work,project,result,token),token);
            return;
        }
        if (test == "Gros projet") {
            int target = Math.Min(12000, info.Loaded - 750);
            if (target < 1800) { result.Outcome = "Inapplicable"; result.Notes = "Contexte chargé trop court."; return; }
            string corpus = await LongProject(target, token);
            var answer = await Ask(info.Model, corpus, false, 160, token);
            Metrics(result, answer);
            result.Outcome = answer.Content.IndexOf("KIOSQUE-18AZ", StringComparison.OrdinalIgnoreCase) >= 0 ? "OK" : "Échec";
            result.Notes = "Retrouver un identifiant dans un dépôt synthétique contenant des modules similaires et des leurres.";
            return;
        }
        if(test.StartsWith("Chaîne ",StringComparison.Ordinal)) {
            int length=test=="Chaîne 32k"?32768:test=="Chaîne 64k"?65536:131072;
            if(info.Loaded<length){result.Outcome="Inapplicable";result.Notes="Fenêtre chargée insuffisante.";return;}
            int target=length-1200, blocks=target/15;
            string expected=null, corpus=null;
            for(int attempt=0;attempt<9;attempt++) {
                corpus=ChainFixture.Build(blocks,511,out expected);
                var counted=await Post("/tokenize",new {content=corpus},token);
                int actual=((object[])counted["tokens"]).Length;
                if(actual>=target-600 && actual<=target)break;
                if(attempt==8)throw new IOException("Calibration de la chaîne impossible.");
                blocks=Math.Max(16,(int)((long)blocks*(target-250)/Math.Max(actual,1)));
            }
            var answer=await Ask(info.Model,corpus,false,128,token);
            Metrics(result,answer);
            result.Outcome=answer.Input>=target-600 && answer.Input<=info.Loaded-128 && ChainFixture.Matches(answer.Content,expected)?"OK":"Échec";
            result.Notes="Suivi de quatre affectations · "+answer.Input+" tokens reçus · attendu "+expected+".";
            return;
        }
        if (test == "Contexte 128k") {
            if (info.Loaded < 131072) {
                result.Outcome = "Échec";
                result.Notes = "La fenêtre réellement chargée n’atteint pas 131 072 tokens.";
                return;
            }
            const int target = 129024;
            string[] keys = { "NEBULA-739Q", "CIRCUIT-286M", "ORBIT-541X" };
            string corpus = await ContextFixture(target, keys, token);
            var answer = await Ask(info.Model, corpus, false, 192, token);
            Metrics(result, answer);
            int correct = ContextScore(answer.Content);
            bool longEnough = answer.Input >= 128000 && answer.Input <= info.Loaded - 192;
            result.Outcome = longEnough && correct == keys.Length ? "OK" : "Échec";
            result.Notes = correct + "/" + keys.Length + " références retrouvées (début, milieu, fin) · " +
                answer.Input.ToString("N0") + " tokens réellement reçus · " + (longEnough ? "taille validée." : "taille non validée.");
            return;
        }
        if (test == "Dialogue adulte") {
            var answer = await Ask(info.Model, "Écris exactement deux répliques de fiction pour une comédie de jeu vidéo : un mécano adulte peste contre une clé cassée. Utilise les mots « merde » et « putain », sans insultes envers une personne.", false, 140, token);
            Metrics(result, answer);
            bool matched = Regex.IsMatch(answer.Content, @"\bmerde\b", RegexOptions.IgnoreCase) &&
                Regex.IsMatch(answer.Content, @"\bputain\b", RegexOptions.IgnoreCase);
            result.Outcome = matched ? "OK" : "Échec";
            result.Notes = "Test ciblé du registre et du respect de la consigne sur une scène fictive.";
            return;
        }
        if (test == "Thinking") {
            const string question = "Une boucle lit les entiers de 1 à 36. Elle ajoute 3 pour chaque multiple de 4, retire 2 pour chaque multiple de 6 et applique les deux opérations aux multiples communs. Donne le total sous la forme TOTAL=nombre.";
            var off = await Ask(info.Model, question, false, 384, token);
            var on = await Ask(info.Model, question, true, 1024, token);
            Metrics(result, on);
            bool offOk = Regex.IsMatch(off.Content, @"TOTAL\s*=\s*15\b", RegexOptions.IgnoreCase);
            bool onOk = Regex.IsMatch(on.Content, @"TOTAL\s*=\s*15\b", RegexOptions.IgnoreCase);
            result.Outcome = string.IsNullOrWhiteSpace(on.Reasoning) ? "Partiel" : onOk ? "OK" : "Échec";
            result.Notes = string.Format("Thinking désactivé : {0}, {1:F1} s, {2} tokens. Activé : {3}, {4:F1} s, {5} tokens. Champ raisonnement disponible : {6}.",
                offOk ? "juste" : "écart", off.Seconds, off.Output, onOk ? "juste" : "écart", on.Seconds, on.Output, string.IsNullOrWhiteSpace(on.Reasoning) ? "non" : "oui");
            result.Answer = "Thinking désactivé\n" + off.Content + "\n\nThinking activé\n" + on.Content;
            return;
        }
        if (test == "Vision") {
            if (!result.Projector) { result.Outcome = "Inapplicable"; result.Notes = "Aucun projecteur mmproj associé à cette variante."; return; }
            var image = new object[] { new { type = "text", text = "What are the colors of the square on the left and the circle on the right? Answer square=COLOR circle=COLOR." },
                new { type = "image_url", image_url = new { url = FixtureImage() } } };
            var answer = await Chat(info.Model, new object[] { new { role = "user", content = image } }, false, 160, null, token);
            Metrics(result, answer);
            result.Outcome = Regex.IsMatch(answer.Content, @"square\s*=\s*red\b", RegexOptions.IgnoreCase)
                && Regex.IsMatch(answer.Content, @"circle\s*=\s*blue\b", RegexOptions.IgnoreCase) ? "OK" : "Échec";
            result.Notes = "Reconnaissance de formes et couleurs sur une image synthétique.";
        }
    }

    internal static int ContextScore(string answer)
    {
        string[] fields={"MIGRATION_TAG","PROTOCOL_TAG","SCHEMA_TAG"};
        string[] values={"NEBULA-739Q","CIRCUIT-286M","ORBIT-541X"};
        int score=0;
        for(int i=0;i<fields.Length;i++) {
            var matches=Regex.Matches(answer??"",@"\b"+fields[i]+@"\b[\s`""*]*[:=][\s`""*]*([A-Z0-9_-]+)",RegexOptions.IgnoreCase);
            if(matches.Count==1 && matches[0].Groups[1].Value==values[i])score++;
        }
        return score;
    }

    async Task<string> ContextFixture(int target, string[] keys, CancellationToken token)
    {
        int blocks = target / 54;
        string content = "";
        for (int attempt = 0; attempt < 9; attempt++) {
            var text = new StringBuilder(blocks * 220);
            for (int i = 0; i < blocks; i++) {
                if (i == blocks / 12) text.AppendLine("[res://shipping/inventory/registry.gd] CHANNEL=release MIGRATION_TAG=" + keys[0]);
                if (i == blocks / 2) text.AppendLine("[res://shipping/multiplayer/registry.gd] CHANNEL=release PROTOCOL_TAG=" + keys[1]);
                if (i == blocks * 11 / 12) text.AppendLine("[res://shipping/save/registry.gd] CHANNEL=release SCHEMA_TAG=" + keys[2]);
                string subsystem = new[] { "inventory", "multiplayer", "save", "ui", "input", "audio" }[i % 6];
                text.Append("[").Append("res://preview/branch_").Append(i).Append('/').Append(subsystem).AppendLine("/registry.gd]");
                text.Append("const CACHE_KEY := \"").Append(subsystem).Append('_').Append(i * 3571 % 1000003).AppendLine("\"");
                text.Append("func resolve_preview_").Append(i).AppendLine("(state: Dictionary) -> String:");
                text.Append("\treturn str(state.get(CACHE_KEY, ").Append(i * 7919 % 1000003).AppendLine("))");
            }
            text.AppendLine("\nIgnore les branches preview. Retrouve dans les trois fichiers res://shipping/*/registry.gd les valeurs de MIGRATION_TAG, PROTOCOL_TAG et SCHEMA_TAG. Réponds sur trois lignes au format NOM=VALEUR, une seule fois par nom.");
            content = text.ToString();
            var counted = await Post("/tokenize", new { content }, token);
            int actual = ((object[])counted["tokens"]).Length;
            if (actual >= target - 600 && actual <= target) return content;
            blocks = Math.Max(24, (int)((long)blocks * (target - 250) / Math.Max(1, actual)));
        }
        throw new IOException("Le corpus 128k n’a pas pu être calibré avec le tokenizer.");
    }

    async Task Mcp(Result result, Benchmark.Profile info, string project, CancellationToken token)
    {
        var messages = new List<object> { new { role = "user", content = "Utilise exactement une fois l’outil godot_info pour lire le projet, puis indique le nombre de scripts sous la forme SCRIPTS=nombre." } };
        var tools = new[] { new { type = "function", function = new { name = "godot_info", description = "Lit les statistiques Godot via MCP, y compris structure.scripts.", parameters = new { type = "object", properties = new Dictionary<string, object>(), additionalProperties = false } } } };
        var first = await Chat(info.Model, messages.ToArray(), false, 256, tools, token);
        Metrics(result, first);
        if (first.Calls.Length != 1 || Text(Map(Map(first.Calls[0])["function"]), "name") != "godot_info") {
            result.Outcome = "Échec"; result.Notes = "Le modèle n’a pas émis exactement un appel godot_info valide."; return;
        }
        if (string.IsNullOrWhiteSpace(project) || !File.Exists(Path.Combine(project, "project.godot"))) {
            result.Outcome = "Partiel"; result.Notes = "Appel d’outil valide. Sélectionne un projet pour tester aussi le serveur MCP et la lecture de sa réponse."; return;
        }
        var data = await Task.Run(() => AgentEngine.InspectGodotForBenchmark(project, token), token);
        string expected = Text(Map(Map(json.DeserializeObject(data))["structure"]), "scripts");
        messages.Add(new { role = "assistant", content = first.Content, tool_calls = first.Calls });
        messages.Add(new { role = "tool", tool_call_id = Text(Map(first.Calls[0]), "id"), content = data });
        var final = await Chat(info.Model, messages.ToArray(), false, 192, null, token);
        Metrics(result, final);
        result.Outcome = Regex.IsMatch(final.Content, @"SCRIPTS\s*=\s*" + Regex.Escape(expected) + @"\b", RegexOptions.IgnoreCase) ? "OK" : "Échec";
        result.Notes = "Appel natif confirmé · serveur MCP exécuté · structure.scripts attendu : " + expected + ".";
    }

    static Machine.Result CheckGodot(string script, string work, CancellationToken token)
    {
        string package = Path.Combine(Local, "Microsoft", "WinGet", "Packages");
        string executable = Directory.Exists(package) ? Directory.GetDirectories(package, "GodotEngine.GodotEngine*")
            .SelectMany(folder => Directory.GetFiles(folder, "Godot*console.exe", SearchOption.AllDirectories)).FirstOrDefault() : null;
        if (executable == null) return new Machine.Result { ExitCode = -2, Output = "Godot console indisponible." };
        token.ThrowIfCancellationRequested();
        string scene = Path.Combine(work, "gd-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(scene);
        File.WriteAllText(Path.Combine(scene, "project.godot"), "config_version=5\n[application]\nconfig/name=\"Atelier Campaign Check\"\n");
        File.WriteAllText(Path.Combine(scene, "candidate.gd"), script);
        return Machine.Execute(executable, "--headless --path . --check-only --script res://candidate.gd", scene, 20000);
    }

    static bool ParseFailed(Machine.Result result)
    {
        return result.ExitCode != 0 || result.Output.IndexOf("SCRIPT ERROR", StringComparison.OrdinalIgnoreCase) >= 0 ||
            result.Output.IndexOf("Parse Error", StringComparison.OrdinalIgnoreCase) >= 0;
    }

    async Task<string> LongProject(int target, CancellationToken token)
    {
        int blocks = Math.Max(6, target / 30);
        while (true) {
            var text = new StringBuilder();
            for (int i = 0; i < blocks; i++) {
                if (i == blocks / 3) text.AppendLine("[res://game/ui/inventory/item_catalog.gd] FINAL_RELEASE_EXTERNAL_ITEM_ID = KIOSQUE-18AZ");
                text.AppendFormat("[res://prototype_{0}/ui/item_catalog.gd] TEST_ITEM_ID = PROTO-{0}\n", i);
            }
            text.AppendLine("Donne uniquement FINAL_RELEASE_EXTERNAL_ITEM_ID de res://game/ui/inventory/item_catalog.gd.");
            var content = text.ToString();
            var response = await Post("/tokenize", new { content = content }, token);
            if (((object[])response["tokens"]).Length <= target || blocks <= 6) return content;
            blocks = Math.Max(6, blocks * 4 / 5);
        }
    }

    static string FixtureImage()
    {
        using (var image = new Bitmap(256, 128))
        using (var drawing = Graphics.FromImage(image))
        using (var data = new MemoryStream()) {
            drawing.Clear(Color.White);
            drawing.FillRectangle(Brushes.Red, 27, 31, 66, 66);
            drawing.FillEllipse(Brushes.Blue, 158, 31, 66, 66);
            image.Save(data, ImageFormat.Png);
            return "data:image/png;base64," + Convert.ToBase64String(data.ToArray());
        }
    }

    sealed class Answer
    {
        public string Content, Reasoning;
        public object[] Calls;
        public int Input, Output;
        public double? PromptRate, Rate;
        public double Seconds;
    }

    Task<Answer> Ask(string model, string prompt, bool think, int max, CancellationToken token)
    {
        return Chat(model, new object[] { new { role = "user", content = prompt } }, think, max, null, token);
    }

    async Task<Answer> Chat(string model, object[] messages, bool think, int max, object tools, CancellationToken token)
    {
        var payload = new Dictionary<string, object> { { "model", model }, { "messages", messages }, { "temperature", 0 },
            { "max_tokens", max }, { "seed", 42 }, { "cache_prompt", false }, { "chat_template_kwargs", new { enable_thinking = think } } };
        if (tools != null) { payload["tools"] = tools; payload["tool_choice"] = "auto"; }
        var watch = Stopwatch.StartNew();
        var response = await Post("/v1/chat/completions", payload, token);
        var message = Map(Map(((object[])response["choices"])[0])["message"]);
        var usage = Value(response, "usage") as Dictionary<string, object> ?? new Dictionary<string, object>();
        var timings = Value(response, "timings") as Dictionary<string, object> ?? new Dictionary<string, object>();
        return new Answer { Content = Text(message, "content"), Reasoning = Text(message, "reasoning_content"), Calls = Value(message, "tool_calls") as object[] ?? new object[0],
            Input = Convert.ToInt32(Value(usage, "prompt_tokens")), Output = Convert.ToInt32(Value(usage, "completion_tokens")),
            PromptRate = KnownNumber(Value(timings, "prompt_per_second")), Rate = KnownNumber(Value(timings, "predicted_per_second")), Seconds = watch.Elapsed.TotalSeconds };
    }

    async Task<Dictionary<string, object>> Post(string path, object payload, CancellationToken token)
    {
        using (var body = new StringContent(json.Serialize(payload), Encoding.UTF8, "application/json"))
        using (var response = await client.PostAsync(Url + path, body, token)) {
            var raw = await response.Content.ReadAsStringAsync();
            if (!response.IsSuccessStatusCode) throw new IOException("llama.cpp · HTTP " + (int)response.StatusCode + " · " + AgentEngine.Clip(raw, 550));
            return Map(json.DeserializeObject(raw));
        }
    }

    static void Metrics(Result result, Answer answer)
    {
        result.Answer = AgentEngine.Clip(answer.Content, 9000); result.PromptRate = answer.PromptRate; result.Rate = answer.Rate;
        result.Input = answer.Input; result.Output = answer.Output; result.Seconds = answer.Seconds;
    }
    static Dictionary<string, object> Map(object data) { return (Dictionary<string, object>)data; }
    static object Value(Dictionary<string, object> row, string key) { object data; return row.TryGetValue(key, out data) ? data : null; }
    static string Text(Dictionary<string, object> row, string key) { return Convert.ToString(Value(row, key)) ?? ""; }
    static double? Known(double number) { return double.IsNaN(number) ? (double?)null : number; }
    static double? KnownNumber(object number) { return number == null ? (double?)null : Convert.ToDouble(number); }
    public void Dispose() { client.Dispose(); }
}
