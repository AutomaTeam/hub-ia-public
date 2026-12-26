using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Net.Http;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;

sealed class Benchmark : IDisposable
{
    const string BaseUrl = "http://127.0.0.1:8080";
    readonly HttpClient client = new HttpClient(new HttpClientHandler { UseProxy = false }) { Timeout = Timeout.InfiniteTimeSpan };
    readonly JavaScriptSerializer json = new JavaScriptSerializer { MaxJsonLength = 12000000 };
    readonly Machine machine = new Machine();
    readonly string history;
    readonly Uri endpoint;

    internal Benchmark(string historyFile = null, int port = 8080)
    {
        history = historyFile ?? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "AtelierAgent", "benchmarks.jsonl");
        endpoint = new Uri(port == 8080 ? BaseUrl : "http://127.0.0.1:" + port);
    }

    internal sealed class Profile
    {
        public string Model, File, Quant;
        public int Loaded, Training;
        public long Bytes;
    }

    internal sealed class Run
    {
        public string At, Model, File, Quant, Cpu, Gpu, Driver;
        public int Loaded, Training, Requested, Input, Output;
        public bool Truncated;
        public double PromptRate, GenerationRate, PrefillSeconds, Seconds, Ram, RamBase, RamPeak;
        public double? Vram, VramBase, VramPeak, GpuTempPeak;
    }

    internal async Task<Profile> Describe(CancellationToken token)
    {
        using (var deadline = CancellationTokenSource.CreateLinkedTokenSource(token)) {
            deadline.CancelAfter(5000);
            var models = await Call("/v1/models", null, deadline.Token);
            var entries = Value(models, "data") as object[];
            if (entries == null || entries.Length == 0) throw new InvalidDataException("Aucun modèle actif.");
            var model = Map(entries[0]);
            var meta = Value(model, "meta") as Dictionary<string, object> ?? new Dictionary<string, object>();
            var props = await Call("/props", null, deadline.Token);
            var settings = Value(props, "default_generation_settings") as Dictionary<string, object>;
            int context = settings == null ? 0 : (int)Number(settings, "n_ctx");
            string path = Convert.ToString(Value(props, "model_path"));
            return new Profile {
                Model = Convert.ToString(Value(model, "id")),
                File = string.IsNullOrEmpty(path) ? null : Path.GetFileName(path),
                Quant = Convert.ToString(Value(meta, "ftype")),
                Loaded = context > 0 ? context : (int)Number(meta, "n_ctx"),
                Training = (int)Number(meta, "n_ctx_train"),
                Bytes = (long)Number(meta, "size")
            };
        }
    }

    internal async Task<Run> Measure(Profile profile, int requested, int generate, IProgress<string> progress, CancellationToken token)
    {
        if (requested < 64 || generate < 4 || requested + generate + 32 > profile.Loaded)
            throw new ArgumentException("Garde une réserve de 32 tokens en plus de la sortie dans le contexte chargé.");
        using (var deadline = CancellationTokenSource.CreateLinkedTokenSource(token)) {
            deadline.CancelAfter(TimeSpan.FromMinutes(25));
            var scan = deadline.Token;
            Say(progress, "Tokenisation du corpus Godot…");
            int[] tokens = await Corpus(requested, scan);
            var sample = await Task.Run(() => machine.Read(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData)), scan);
            var run = new Run {
                At = DateTimeOffset.Now.ToString("o", CultureInfo.InvariantCulture),
                Model = profile.Model, File = profile.File, Quant = profile.Quant, Loaded = profile.Loaded, Training = profile.Training,
                Requested = requested, Cpu = machine.CpuName, Gpu = sample.GpuName, Driver = sample.Driver,
                Ram = sample.RamCapacity, RamBase = sample.RamUsed, RamPeak = sample.RamUsed,
                Vram = Known(sample.VramCapacity), VramBase = Known(sample.VramUsed), VramPeak = Known(sample.VramUsed), GpuTempPeak = Known(sample.Temperature)
            };
            var stopwatch = Stopwatch.StartNew();
            Say(progress, "Traitement du contexte et génération…");
            var request = Call("/completion", new {
                prompt = tokens, n_predict = generate, temperature = 0, seed = 42,
                cache_prompt = false, stream = false, ignore_eos = true
            }, scan);
            var elapsed = request.ContinueWith(task => stopwatch.Elapsed.TotalSeconds,
                CancellationToken.None, TaskContinuationOptions.ExecuteSynchronously, TaskScheduler.Default);
            while (await Task.WhenAny(request, Task.Delay(1400, scan)) != request) {
                scan.ThrowIfCancellationRequested();
                sample = await Task.Run(() => machine.Read(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData)), scan);
                run.RamPeak = Math.Max(run.RamPeak, sample.RamUsed);
                run.VramPeak = Peak(run.VramPeak, sample.VramUsed);
                run.GpuTempPeak = Peak(run.GpuTempPeak, sample.Temperature);
                Say(progress, string.Format("{0:F0} s · pic RAM {1:F1} Gio · pic VRAM {2}", stopwatch.Elapsed.TotalSeconds, run.RamPeak,
                    run.VramPeak.HasValue ? run.VramPeak.Value.ToString("F1") + " Gio" : "—"));
            }
            var result = await request;
            var timing = Map(result["timings"]);
            run.Seconds = await elapsed;
            run.Input = (int)Number(timing, "prompt_n");
            run.Output = (int)Number(timing, "predicted_n");
            run.PromptRate = Number(timing, "prompt_per_second");
            run.GenerationRate = Number(timing, "predicted_per_second");
            run.PrefillSeconds = Number(timing, "prompt_ms") / 1000.0;
            run.Truncated = object.Equals(Value(result, "truncated"), true);
            if (run.Input == 0 || run.Output == 0) throw new InvalidDataException("Le serveur n’a pas fourni de mesures complètes.");
            if (!string.Equals(Convert.ToString(Value(result, "model")), profile.Model, StringComparison.OrdinalIgnoreCase))
                throw new InvalidOperationException("Le modèle actif a changé pendant l’essai.");
            Directory.CreateDirectory(Path.GetDirectoryName(history));
            File.AppendAllText(history, json.Serialize(run) + Environment.NewLine);
            return run;
        }
    }

    async Task<int[]> Corpus(int requested, CancellationToken token)
    {
        // Repeat deterministic, numbered GDScript snippets so each model tokenizer gets the same text.
        var text = new StringBuilder(requested * 5);
        int line = 0;
        while (text.Length < requested * 7) {
            text.AppendFormat(CultureInfo.InvariantCulture,
                "func update_actor_{0}(delta: float) -> void:\n\tvar checked_speed := clampf(speed * delta, 0.0, 12.0)\n\tposition += Vector3(checked_speed, 0.0, 0.0)\n\n", ++line);
        }
        var reply = await Call("/tokenize", new { content = text.ToString(), add_special = true, parse_special = false }, token);
        var items = Value(reply, "tokens") as object[];
        if (items == null || items.Length < requested)
            throw new InvalidDataException("Le tokenizer n’a pas renvoyé assez de tokens.");
        return items.Take(requested).Select(Convert.ToInt32).ToArray();
    }

    public Run[] History()
    {
        return MeasurementHistory.Recent(MeasurementHistory.Read<Run>(history,json),200);
    }

    public void Export(string destination)
    {
        var rows = MeasurementHistory.Read<Run>(history,json).Select(run => new object[] {
            run.At, run.Model, run.File, run.Quant, run.Cpu, run.Gpu, run.Driver, run.Ram, run.Vram,
                run.Loaded, run.Training, run.Requested, run.Input, run.Output, run.PromptRate, run.GenerationRate, run.PrefillSeconds,
                run.Seconds, run.RamBase, run.RamPeak, run.VramBase, run.VramPeak, run.GpuTempPeak, run.Truncated
        });
        MeasurementHistory.Export(history, destination, "Date;Modèle;Fichier;Quantification;CPU;GPU;Pilote;RAM totale Gio;VRAM totale Gio;Contexte chargé;Contexte déclaré;Entrée demandée;Entrée traitée;Sortie;Entrée tok/s;Sortie tok/s;Préremplissage s;Durée s;RAM avant Gio;Pic RAM Gio;VRAM avant Gio;Pic VRAM Gio;Pic GPU °C;Tronqué", rows);
    }

    async Task<Dictionary<string, object>> Call(string path, object payload, CancellationToken token)
    {
        using (var request = new HttpRequestMessage(payload == null ? HttpMethod.Get : HttpMethod.Post, new Uri(endpoint, path))) {
            if (payload != null) request.Content = new StringContent(json.Serialize(payload), Encoding.UTF8, "application/json");
            using (var response = await client.SendAsync(request, token)) {
                string raw = await response.Content.ReadAsStringAsync();
                if (!response.IsSuccessStatusCode)
                    throw new InvalidOperationException("llama.cpp · HTTP " + (int)response.StatusCode + " · " + AgentEngine.Clip(raw, 420));
                return Map(json.DeserializeObject(raw));
            }
        }
    }

    static Dictionary<string, object> Map(object value) { return (Dictionary<string, object>)value; }
    static object Value(Dictionary<string, object> row, string field) { object data; return row.TryGetValue(field, out data) ? data : null; }
    static double Number(Dictionary<string, object> row, string field) { return Convert.ToDouble(Value(row, field), CultureInfo.InvariantCulture); }
    static double? Known(double x) { return double.IsNaN(x) ? (double?)null : x; }
    static double? Peak(double? previous, double x) { return double.IsNaN(x) ? previous : !previous.HasValue ? x : Math.Max(previous.Value, x); }
    static void Say(IProgress<string> progress, string message) { if (progress != null) progress.Report(message); }
    public void Dispose() { client.Dispose(); }
}
