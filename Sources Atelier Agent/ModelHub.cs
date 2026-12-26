using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Security.Cryptography;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;

sealed class ModelHub : IDisposable
{
    internal static readonly string Root = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Programs", "GodotLocalAI");
    internal static readonly string Server = Path.Combine(Root, "llama.cpp", "llama-server.exe");
    internal static readonly string Original = Path.Combine(Root, "Qwen3.6-35B-A3B-Q4_K_M.gguf");
    internal static readonly int[] ContextSizes = { 4096, 8192, 16384, 32768, 65536, 131072, 262144 };
    static readonly string LaunchProfile = Path.Combine(Root, "atelier-startup.json");
    static readonly SemaphoreSlim PrimaryLoad = new SemaphoreSlim(1);

    internal Installed PreferredModel()
    {
        var inventory = Inventory();
        if (File.Exists(LaunchProfile)) {
            try {
                var saved = json.Deserialize<Installed>(File.ReadAllText(LaunchProfile));
                if (saved != null && (saved.Context == 0 || ContextSizes.Contains(saved.Context))) {
                    var installed = inventory.FirstOrDefault(entry => entry.Alias == saved.Alias);
                    if (installed != null) { installed.Context = saved.Context; installed.Adaptive = saved.Adaptive; return installed; }
                }
            } catch (ArgumentException) { }
            catch (IOException) { }
            catch (InvalidOperationException) { }
        }
        var first = inventory.FirstOrDefault();
        if (first != null) first.Context = 0;
        return first;
    }

    void SaveLaunchProfile(Installed model, int context)
    {
        string pending = LaunchProfile + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try {
            File.WriteAllText(pending, json.Serialize(new Installed { Alias = model.Alias, Context = context, Adaptive = model.Adaptive }));
            if (File.Exists(LaunchProfile)) ReplaceFile(pending, LaunchProfile);
            else File.Move(pending, LaunchProfile);
        } finally { if (File.Exists(pending)) File.Delete(pending); }
    }

    // File.Replace échoue (« fichier introuvable ») à travers la jonction GodotLocalAI -> Données\GodotLocalAI :
    // dans ce cas, simple copie par-dessus. Sans ce repli, chaque chargement de modèle finissait en erreur.
    static void ReplaceFile(string pending, string destination)
    {
        try { File.Replace(pending, destination, null); }
        catch (IOException) {
            if (!File.Exists(pending) || !File.Exists(destination)) throw;
            File.Copy(pending, destination, true);
            File.Delete(pending);
        }
    }
    const string OriginalSha = "b46fedd33e0bfb0cae308aa3c158d0a4b2c4a1d2185a1ed6f093cdaf39064772";
    const string Hub = "https://huggingface.co";
    readonly string library;
    readonly HttpClient http = new HttpClient { Timeout = TimeSpan.FromSeconds(45) };
    readonly HttpClient local = new HttpClient(new HttpClientHandler { UseProxy = false }) { Timeout = TimeSpan.FromSeconds(2) };
    readonly JavaScriptSerializer json = new JavaScriptSerializer { MaxJsonLength = 8000000 };

    internal static readonly string[] Favorites = {
        "bartowski/Qwen_Qwen3.6-35B-A3B-GGUF",
        "Qwen/Qwen3-Coder-Next-GGUF",
        "llmfan46/Qwen3.6-35B-A3B-uncensored-heretic-GGUF",
        "mradermacher/Qwen3.6-35B-A3B-uncensored-heretic-Native-MTP-Preserved-GGUF"
    };

    public ModelHub(string libraryPath = null)
    {
        ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12;
        library = libraryPath ?? Path.Combine(Root, "HuggingFace");
        http.DefaultRequestHeaders.UserAgent.ParseAdd("AtelierAgent/1.1");
    }

    internal sealed class Repository
    {
        public string Id;
        public bool Moe, Uncensored;
        public override string ToString()
        {
            return Id + (Moe ? "  ·  MoE" : "") + (Uncensored ? "  ·  uncensored" : "");
        }
    }

    internal sealed class Artifact
    {
        public string Path, Sha;
        public long Bytes;
    }

    internal sealed class Variant
    {
        public string Repo, Revision, Name;
        public Artifact[] Files;
        public Artifact[] Projectors = new Artifact[0];
        public Artifact Projector;
        public IEnumerable<Artifact> InstallationFiles { get { return Projector == null ? Files : Files.Concat(new[] { Projector }); } }
        public long Bytes { get { return InstallationFiles.Sum(file => file.Bytes); } }
        public Variant WithProjector(Artifact file)
        {
            return new Variant { Repo = Repo, Revision = Revision, Name = Name, Files = Files, Projectors = Projectors, Projector = file };
        }
        public override string ToString()
        {
            return Name + "  ·  " + Gigabytes(Bytes) + (Files.Length > 1 ? "  ·  " + Files.Length + " parties" : "") + (Projector == null ? "" : "  ·  vision");
        }
    }

    internal sealed class Installed
    {
        public string Name, Path, Alias, Projector;
        public Artifact[] Parts;
        public long Bytes;
        public int Context = 16384;
        public bool Adaptive;
        public override string ToString() { return Name; }
    }

    internal sealed class Transfer
    {
        public long Done, Total;
        public string State;
    }

    public static Repository Describe(string identifier, string tags = "")
    {
        string text = identifier + " " + tags;
        return new Repository {
            Id = identifier,
            Moe = Regex.IsMatch(text, @"moe|mixture.of.experts|[-_]\d+b[-_]a\d+(?:\.\d+)?b|coder-next|glm-4\.7-flash|deepseek-v[34]", RegexOptions.IgnoreCase),
            Uncensored = Regex.IsMatch(text, @"uncensored|heretic|abliterat|decensor", RegexOptions.IgnoreCase)
        };
    }

    public async Task<Repository[]> Search(string term, bool moe, bool uncensored, CancellationToken token)
    {
        term = term.Trim();
        if (Regex.IsMatch(term, @"^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$"))
            return new[] { Describe(term) };
        if (term.Length == 0 && !moe && !uncensored) return Favorites.Select(id => Describe(id)).ToArray();
        string query = term.Length != 0 ? term : uncensored ? "heretic" : "A3B";
        string route = "/api/models?filter=gguf&sort=downloads&direction=-1&limit=80&search=" + Uri.EscapeDataString(query);
        object[] rows = (object[])await GetJson(route, token);
        return rows.Select(item => {
            var row = (Dictionary<string, object>)item;
            var tags = Value(row, "tags") as object[] ?? new object[0];
            return Describe(Field(row, "id"), string.Join(" ", tags));
        }).Where(repo => repo.Id.Length > 0 && (!moe || repo.Moe) && (!uncensored || repo.Uncensored)).ToArray();
    }

    public async Task<Variant[]> Files(string identifier, CancellationToken token)
    {
        if (!Regex.IsMatch(identifier, @"^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$") ||
            identifier.Split('/').Any(segment => segment == "." || segment == ".."))
            throw new InvalidOperationException("Saisis un identifiant Hugging Face auteur/dépôt.");
        var data = (Dictionary<string, object>)await GetJson("/api/models/" + RemotePath(identifier) + "?blobs=true", token);
        string revision = Field(data, "sha");
        if (!Regex.IsMatch(revision, "^[a-fA-F0-9]{40}$")) throw new InvalidDataException("Révision Hugging Face absente.");
        var siblings = Value(data, "siblings") as object[] ?? new object[0];
        var weights = new List<Artifact>();
        var projectors = new List<Artifact>();
        foreach (Dictionary<string, object> row in siblings) {
            string path = Field(row, "rfilename");
            if (!path.EndsWith(".gguf", StringComparison.OrdinalIgnoreCase) ||
                Regex.IsMatch(Path.GetFileName(path), @"^mtp[-_.]|^draft[-_.]|(?:^|[-_.])(?:imatrix|tokenizer|metadata)\.gguf$", RegexOptions.IgnoreCase)) continue;
            var lfs = Value(row, "lfs") as Dictionary<string, object>;
            if (lfs == null) continue;
            long length;
            string sha = Field(lfs, "sha256");
            if (!long.TryParse(Field(lfs, "size"), out length) || length < 24 || !Regex.IsMatch(sha, "^[a-fA-F0-9]{64}$")) continue;
            if (!SafeFileName(Path.GetFileName(path))) continue;
            var artifact = new Artifact { Path = path, Bytes = length, Sha = sha };
            if (Regex.IsMatch(Path.GetFileName(path), @"mmproj|projector", RegexOptions.IgnoreCase)) projectors.Add(artifact);
            else weights.Add(artifact);
        }
        return weights.GroupBy(file => SplitName(file.Path)).Select(group => {
            Artifact[] parts = group.OrderBy(file => file.Path, StringComparer.Ordinal).ToArray();
            return new Variant { Name = Path.GetFileName(group.Key), Repo = identifier, Revision = revision, Files = parts, Projectors = projectors.ToArray() };
        }).Where(Complete).OrderByDescending(variant => Preference(variant.Name)).ThenBy(variant => variant.Bytes).ToArray();
    }

    static readonly Regex Shard = new Regex(@"-(\d{5})-of-(\d{5})\.gguf$", RegexOptions.IgnoreCase);
    static string SplitName(string name) { return Shard.Replace(name, ".gguf"); }
    static bool Complete(Variant variant)
    {
        var match = Shard.Match(variant.Files[0].Path);
        if (!match.Success) return variant.Files.Length == 1;
        int expected = int.Parse(match.Groups[2].Value);
        return expected == variant.Files.Length && variant.Files.Select((file, index) => {
            var part = Shard.Match(file.Path);
            return part.Success && int.Parse(part.Groups[1].Value) == index + 1 && int.Parse(part.Groups[2].Value) == expected;
        }).All(valid => valid);
    }

    static int Preference(string name)
    {
        if (name.IndexOf("Q4_K_M", StringComparison.OrdinalIgnoreCase) >= 0) return 4;
        if (name.IndexOf("Q4_K_S", StringComparison.OrdinalIgnoreCase) >= 0) return 3;
        if (name.IndexOf("Q5_K_M", StringComparison.OrdinalIgnoreCase) >= 0) return 2;
        return 1;
    }

    public long Required(Variant variant)
    {
        if (MatchesOriginal(variant)) return 0;
        string folder = VariantDirectory(variant);
        return variant.InstallationFiles.Sum(file => {
            if (OriginalWeight(file)) return 0;
            string target = LocalArtifact(folder, variant, file);
            var existing = new FileInfo(target);
            var partial = new FileInfo(target + ".part");
            if (existing.Exists && existing.Length == file.Bytes) return 0;
            return file.Bytes - (partial.Exists ? Math.Min(file.Bytes, partial.Length) : 0);
        });
    }

    public long FreeBytes()
    {
        return new DriveInfo(Path.GetPathRoot(library)).AvailableFreeSpace;
    }

    public async Task<Installed> Download(Variant variant, IProgress<Transfer> progress, CancellationToken token)
    {
        if (MatchesOriginal(variant)) {
            Report(progress, 0, variant.Bytes, "Vérification du Qwen déjà installé…");
            if (!await Task.Run(() => Verify(Original, variant.Files[0], token), token))
                throw new InvalidDataException("Le Qwen d’origine est présent mais son empreinte a changé.");
            Report(progress, variant.Bytes, variant.Bytes, "Déjà installé · SHA-256 vérifié");
            return Inventory().First(item => item.Alias == "qwen3.6-35b-a3b");
        }
        if (Required(variant) + 512L * 1024 * 1024 > FreeBytes()) throw new IOException("Espace disque insuffisant avec la réserve de 512 Mio.");
        string folder = VariantDirectory(variant);
        Directory.CreateDirectory(folder);
        long complete = 0;
        foreach (Artifact file in variant.InstallationFiles) {
            token.ThrowIfCancellationRequested();
            string target = LocalArtifact(folder, variant, file);
            string partial = target + ".part";
            await DownloadOne(variant, file, target, partial, complete, progress, token);
            complete += file.Bytes;
        }
        var installed = new Installed {
            Name = variant.Repo + "\n" + variant.Name,
            Path = LocalArtifact(folder, variant, variant.Files[0]),
            Projector = variant.Projector == null ? null : LocalArtifact(folder, variant, variant.Projector),
            Alias = "hf-" + Fingerprint(variant.Repo + "/" + variant.Name + "/" + variant.Revision +
                (variant.Projector == null ? "" : "/" + variant.Projector.Sha)).Substring(0, 16),
            Bytes = variant.Bytes,
            Parts = variant.InstallationFiles.Where(file => LocalArtifact(folder, variant, file) != Original)
                .Select(file => new Artifact { Path = Path.GetFileName(LocalArtifact(folder, variant, file)), Bytes = file.Bytes, Sha = file.Sha }).ToArray()
        };
        string manifest = Path.Combine(folder, variant.Projector == null ? "installed.json" : "installed-" + installed.Alias + ".json");
        string pending = manifest + ".new";
        File.WriteAllText(pending, json.Serialize(installed));
        if (File.Exists(manifest)) ReplaceFile(pending, manifest);
        else File.Move(pending, manifest);
        Report(progress, complete, variant.Bytes, "Installé · SHA-256 vérifié");
        return installed;
    }

    async Task DownloadOne(Variant variant, Artifact file, string target, string partial, long complete, IProgress<Transfer> progress, CancellationToken token)
    {
        if (File.Exists(target)) {
            Report(progress, complete, variant.Bytes, "Vérification du fichier installé…");
            if (await Task.Run(() => Verify(target, file, token), token)) return;
            throw new IOException("Un fichier du même nom existe mais son empreinte diffère : " + target);
        }
        long offset = File.Exists(partial) ? new FileInfo(partial).Length : 0;
        if (offset > file.Bytes) { File.Delete(partial); offset = 0; }
        if (offset < file.Bytes) {
            string url = Hub + "/" + RemotePath(variant.Repo) + "/resolve/" + variant.Revision + "/" + RemotePath(file.Path) + "?download=true";
            using (var request = new HttpRequestMessage(HttpMethod.Get, url)) {
                if (offset > 0) request.Headers.Range = new RangeHeaderValue(offset, null);
                using (var response = await http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, token)) {
                    response.EnsureSuccessStatusCode();
                    if (response.StatusCode == HttpStatusCode.PartialContent) {
                        var range = response.Content.Headers.ContentRange;
                        if (range == null || range.From != offset || range.Length != file.Bytes)
                            throw new IOException("La plage reçue ne correspond pas au fichier attendu.");
                        if (offset > 0) Report(progress, complete + offset, variant.Bytes, "Reprise du téléchargement…");
                    } else offset = 0;
                    using (var source = await response.Content.ReadAsStreamAsync())
                    using (var destination = new FileStream(partial, offset == 0 ? FileMode.Create : FileMode.Append, FileAccess.Write, FileShare.Read, 1024 * 256, true))
                    using (token.Register(source.Dispose)) {
                        var buffer = new byte[1024 * 256];
                        var throttle = Stopwatch.StartNew();
                        while (offset < file.Bytes) {
                            int received;
                            try { received = await source.ReadAsync(buffer, 0, buffer.Length, token); }
                            catch (Exception) { token.ThrowIfCancellationRequested(); throw; }
                            if (received == 0) break;
                            if (offset + received > file.Bytes) throw new InvalidDataException("Hugging Face a renvoyé trop de données.");
                            await destination.WriteAsync(buffer, 0, received, token);
                            offset += received;
                            if (throttle.ElapsedMilliseconds >= 250) {
                                Report(progress, complete + offset, variant.Bytes, "Téléchargement…");
                                throttle.Restart();
                            }
                        }
                    }
                }
            }
        }
        if (offset != file.Bytes) throw new IOException("Téléchargement incomplet. Sélectionne de nouveau cette variante pour reprendre.");
        Report(progress, complete + offset, variant.Bytes, "Vérification SHA-256…");
        if (!await Task.Run(() => Verify(partial, file, token), token)) {
            File.Delete(partial);
            throw new InvalidDataException("Le fichier reçu n’a pas l’empreinte GGUF attendue. Le téléchargement doit être repris.");
        }
        File.Move(partial, target);
    }

    public static bool Verify(string path, Artifact file, CancellationToken token)
    {
        var info = new FileInfo(path);
        if (!info.Exists || info.Length != file.Bytes) return false;
        using (var stream = File.OpenRead(path))
        using (var hash = SHA256.Create()) {
            var buffer = new byte[1024 * 1024];
            int count = stream.Read(buffer, 0, buffer.Length);
            if (count < 4 || buffer[0] != 71 || buffer[1] != 71 || buffer[2] != 85 || buffer[3] != 70) return false;
            while (count > 0) {
                token.ThrowIfCancellationRequested();
                hash.TransformBlock(buffer, 0, count, buffer, 0);
                count = stream.Read(buffer, 0, buffer.Length);
            }
            hash.TransformFinalBlock(new byte[0], 0, 0);
            return Hex(hash.Hash).Equals(file.Sha, StringComparison.OrdinalIgnoreCase);
        }
    }

    public Installed[] Inventory()
    {
        var items = new List<Installed>();
        if (File.Exists(Original)) items.Add(new Installed { Name = "Qwen3.6 35B A3B · installation d’origine", Path = Original, Alias = "qwen3.6-35b-a3b", Bytes = new FileInfo(Original).Length });
        if (!Directory.Exists(library)) return items.ToArray();
        foreach (string folder in Directory.GetDirectories(library))
        foreach (string manifest in Directory.GetFiles(folder, "installed*.json")) {
            try {
                var item = json.Deserialize<Installed>(File.ReadAllText(manifest));
                if (item != null && !string.IsNullOrEmpty(item.Path) && File.Exists(item.Path) &&
                    (Path.GetDirectoryName(item.Path).Equals(folder, StringComparison.OrdinalIgnoreCase) || item.Path == Original) &&
                    (item.Projector == null || (Path.GetDirectoryName(item.Projector).Equals(folder, StringComparison.OrdinalIgnoreCase) && File.Exists(item.Projector))) &&
                    (item.Parts == null || item.Parts.All(part => {
                        if (!SafeFileName(part.Path)) return false;
                        var info = new FileInfo(Path.Combine(folder, part.Path));
                        return info.Exists && info.Length == part.Bytes;
                    }))) items.Add(item);
            } catch (ArgumentException) { }
            catch (IOException) { }
            catch (InvalidOperationException) { }
        }
        return items.ToArray();
    }

    public async Task<string> Active(int port, CancellationToken token)
    {
        try {
            using (var response = await local.GetAsync("http://127.0.0.1:" + port + "/v1/models", token)) {
                if (!response.IsSuccessStatusCode) return null;
                var payload = (Dictionary<string, object>)json.DeserializeObject(await response.Content.ReadAsStringAsync());
                var entries = Value(payload, "data") as object[];
                return entries != null && entries.Length > 0 ? Field((Dictionary<string, object>)entries[0], "id") : null;
            }
        } catch (HttpRequestException) { return null; }
        catch (TaskCanceledException) { token.ThrowIfCancellationRequested(); return null; }
        catch (ArgumentException) { return null; }
    }

    public async Task Load(Installed model, int context, CancellationToken token)
    {
        if (!await PrimaryLoad.WaitAsync(0, token)) throw new InvalidOperationException("Un chargement est déjà en cours.");
        try { await LoadPrimary(model, context, token); }
        finally { PrimaryLoad.Release(); }
    }

    async Task LoadPrimary(Installed model, int context, CancellationToken token)
    {
        if (!File.Exists(Server) || !File.Exists(model.Path)) throw new FileNotFoundException("llama.cpp ou fichier GGUF absent.");
        if (context != 0 && !ContextSizes.Contains(context)) throw new ArgumentException("Contexte non pris en charge.");
        int requested = context;
        int trained = await Task.Run(() => GgufContext.Read(model.Path), token);
        if (requested == 0 && trained < 131072)
            throw new IOException("Le mode Auto exige un GGUF qui déclare au moins 128k. Choisis une fenêtre manuelle si nécessaire.");
        if (requested > 0 && trained > 0 && requested > trained)
            throw new IOException("Le GGUF déclare " + trained.ToString("N0") + " tokens. Choisis une fenêtre compatible.");
        string previous = await Active(8080, token);
        int previousContext = previous == null ? 0 : await ActiveContext(token);
        var preferred = PreferredModel();
        if (previous == model.Alias && previousContext == context && preferred != null &&
            preferred.Alias == previous && preferred.Context == context && preferred.Adaptive) return;
        if (previous != null && !Inventory().Any(item => item.Alias == previous))
            throw new InvalidOperationException("Un autre modèle utilise le port 8080. Arrête son serveur avant de continuer.");
        Installed fallback = Inventory().FirstOrDefault(item => item.Alias == previous);
        if (fallback != null && previousContext > 0) {
            fallback.Context = previousContext;
            fallback.Adaptive = preferred != null && preferred.Alias == previous &&
                (preferred.Context == 0 || preferred.Context == previousContext) && preferred.Adaptive;
        }
        var portStatus = await Task.Run(() => Machine.Execute("netstat.exe", "-ano -p tcp", null, 5000), token);
        if (portStatus.ExitCode != 0) throw new IOException("Impossible d’identifier le programme sur le port 8080.");
        var match = Regex.Match(portStatus.Output, @"(?mi)^\s*TCP\s+127\.0\.0\.1:8080\s+0\.0\.0\.0:0\s+\S+\s+(\d+)\s*$");
        if (match.Success) {
            if (fallback == null) throw new InvalidOperationException("Le port 8080 est occupé ou le modèle est encore en cours de chargement.");
            using (var live = new LiveContext(8080)) {
                var state = await live.Read();
                if (!state.Online || state.Slots == 0 || state.BusySlots != 0)
                    throw new InvalidOperationException("Le serveur local travaille ou son état est inconnu. Réessaie quand il est libre.");
            }
            using (var current = Process.GetProcessById(int.Parse(match.Groups[1].Value))) {
                if (!string.Equals(current.MainModule.FileName, Server, StringComparison.OrdinalIgnoreCase))
                    throw new InvalidOperationException("Le port 8080 est occupé par un autre programme.");
                token.ThrowIfCancellationRequested();
                current.Kill();
                await Task.Run(() => current.WaitForExit(6500));
                if (!current.HasExited) throw new IOException("Le serveur précédent n’a pas libéré le port.");
            }
        }
        Process next = null;
        try {
            token.ThrowIfCancellationRequested();
            double reserve = Machine.WorkspaceReserve();
            double available = Machine.AvailableRam;
            double weights = model.Bytes / 1073741824.0;
            if (requested == 0) context = SelectAutoContext(trained, available, reserve, weights);
            double required = RequiredRam(context == 0 ? 131072 : context, reserve, weights);
            if (context == 0 || available < required)
                throw new IOException(string.Format("Budget RAM prudent · {0:N1} Gio disponibles, {1:N1} Gio estimés avec {2:N0} Gio de réserve. Libère de la mémoire et réessaie.",
                    available, required, reserve));
            while (true) {
                try {
                    next = await Task.Run(() => Start(model, context, 8080, true), token);
                    await WaitForModel(model.Alias, 8080, next, token);
                    int loaded = await ActiveContext(token);
                    if (loaded != context) throw new IOException("Contexte demandé : " + context + ". Contexte chargé : " + loaded + ".");
                    available = Machine.AvailableRam;
                    if (available < reserve)
                        throw new IOException(string.Format("Après chargement, {0:N1} Gio de RAM disponibles pour une cible de {1:N0} Gio.", available, reserve));
                    await Warmup(8080, token);
                    break;
                } catch (IOException) {
                    if (requested != 0 || context <= 131072 || next == null) throw;
                    token.ThrowIfCancellationRequested();
                    if (!next.HasExited) { next.Kill(); if (!next.WaitForExit(6500)) throw; }
                    next.Dispose();
                    next = null;
                    context = 131072;
                    if (Machine.AvailableRam < RequiredRam(context, reserve, weights)) throw;
                }
            }
        } catch {
            if (next != null && !next.HasExited) {
                next.Kill();
                next.WaitForExit(6500);
            }
            if (fallback != null) {
                try { using (Start(fallback, fallback.Context, 8080, fallback.Adaptive)) { } }
                catch (Exception error) { throw new IOException("Le chargement a échoué. Le démarrage du modèle précédent a également échoué : " + error.Message); }
            }
            throw;
        } finally { if (next != null) next.Dispose(); }
        model.Adaptive = true;
        SaveLaunchProfile(model, requested);
    }

    internal static int SelectAutoContext(int trained, double available, double reserve, double weights)
    {
        return ContextSizes.Where(value => value >= 131072 && value <= trained && available >= RequiredRam(value, reserve, weights))
            .DefaultIfEmpty(0).Max();
    }

    static double RequiredRam(int context, double reserve, double weights)
    {
        return weights + 3 + context / 65536.0 + reserve;
    }

    public async Task<int> ActiveContext(CancellationToken token)
    {
        using (var bench = new Benchmark()) {
            return (await bench.Describe(token)).Loaded;
        }
    }

    public async Task<IDisposable> PausePrimary(CancellationToken token)
    {
        string alias = await Active(8080, token);
        if (alias == null) return null;
        var model = Inventory().FirstOrDefault(item => item.Alias == alias);
        if (model == null) throw new IOException("Le modèle principal n’est pas géré par Atelier.");
        model.Context = await ActiveContext(token);
        var preferred = PreferredModel();
        model.Adaptive = preferred != null && preferred.Alias == alias &&
            (preferred.Context == 0 || preferred.Context == model.Context) && preferred.Adaptive;
        using (var live = new LiveContext(8080)) {
            var state = await live.Read();
            if (!state.Online || state.Slots == 0 || state.BusySlots != 0)
                throw new IOException("Le serveur principal travaille ou son état est inconnu. Attends avant de libérer le GPU.");
        }
        var result = await Task.Run(() => Machine.Execute("netstat.exe", "-ano -p tcp", null, 5000), token);
        var match = Regex.Match(result.Output, @"(?mi)^\s*TCP\s+127\.0\.0\.1:8080\s+0\.0\.0\.0:0\s+\S+\s+(\d+)\s*$");
        if (!match.Success) throw new IOException("Impossible d’identifier le serveur principal.");
        var lease = new PrimaryPause(model);
        using (var current = Process.GetProcessById(int.Parse(match.Groups[1].Value))) {
            if (!string.Equals(current.MainModule.FileName, Server, StringComparison.OrdinalIgnoreCase))
                throw new IOException("Le port principal appartient à un autre programme.");
            token.ThrowIfCancellationRequested();
            current.Kill();
            if (!current.WaitForExit(8000)) throw new IOException("Le serveur principal ne s’est pas arrêté à temps.");
        }
        return lease;
    }

    sealed class PrimaryPause : IDisposable
    {
        readonly Installed model;
        public PrimaryPause(Installed model) { this.model = model; }
        public void Dispose()
        {
            using (Start(model, model.Context, 8080, model.Adaptive)) { }
        }
    }

    // Qwen4 35B-A3B (Q4) : --fit ne met que 10 couches sur 40 sur une carte de 8 Go et l'attention des autres tourne
    // sur le CPU. Toute l'attention + le cache sur le GPU et les experts des 41 couches (MTP compris) sur le CPU :
    // ~25 tok/s au lieu de ~7 (RTX 3060 Ti, mesure du 08/12/2026), valide jusqu'a 262 144 tokens de contexte.
    // La couche MTP integree du Q4 unsloth (draft-mtp) monte a ~30-36 tok/s ; celle de l'uncensored est desaccordee.
    static string AdaptivePlacement(Installed model, int context)
    {
        string alias = model.Alias ?? "";
        if (alias.StartsWith("qwen4-35b-a3b", StringComparison.OrdinalIgnoreCase) && context > 0 && context <= 262144) {
            // lots de 2048 : lecture des prompts ~1,8x plus rapide qu'avec 512 par defaut (551 contre 306 tok/s) ;
            // plafond de reflexion : evite les reflexions de 15 000+ tokens qui bloquent l'agent.
            string placement = " --fit off --gpu-layers 99 --n-cpu-moe 41 --load-mode none" +
                " --batch-size 4096 --ubatch-size 2048 --cache-ram 16384 --reasoning-budget 4096";
            if (!string.IsNullOrEmpty(model.Projector)) placement += " --no-mmproj-offload";
            if (alias.Equals("qwen4-35b-a3b-ud-q4_k_m", StringComparison.OrdinalIgnoreCase))
                placement += " --spec-type draft-mtp --spec-draft-n-max 3";
            return placement;
        }
        return " --fit on --fit-target " + Machine.GpuReserveMiB();
    }

    public static Process Start(Installed model, int context, int port, bool adaptive = false)
    {
        if (!Regex.IsMatch(model.Alias ?? "", "^[a-zA-Z0-9_.-]+$")) throw new ArgumentException("Identifiant local du modèle invalide.");
        var start = new ProcessStartInfo(Server,
            "--model \"" + model.Path + "\" --alias " + model.Alias +
            (string.IsNullOrEmpty(model.Projector) ? "" : " --mmproj \"" + model.Projector + "\"") +
            " --host 127.0.0.1 --port " + port +
            (port == 8080 ? " --ui-config-file \"" + Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "atelier-webui.json") + "\"" : "") +
            (adaptive ? AdaptivePlacement(model, context) + " --cache-type-k q8_0 --cache-type-v q8_0" : " --gpu-layers 99 --cpu-moe") +
            " --ctx-size " + context + " --parallel 1 --threads " + (adaptive ? Machine.InferenceThreads() : Math.Max(1, Math.Min(8, Environment.ProcessorCount / 2))) +
            " --flash-attn on --log-file \"" + Path.Combine(Root, "atelier-llama-" + port + ".log") + "\"") {
            UseShellExecute = false, CreateNoWindow = true, WorkingDirectory = Path.GetDirectoryName(Server)
        };
        return Process.Start(start);
    }

    // Échauffement : un premier prompt d'environ 5 000 tokens juste après le chargement. Sans lui, llama.cpp passe
    // parfois dans un état 2 à 3 fois plus lent (lecture ~150-380 tok/s au lieu de ~550, écriture à 25k tokens ~16 tok/s
    // au lieu de ~32) après des requêtes courtes qui réutilisent le cache, le rythme d'une boucle d'agent.
    // Mesure du 09/12/2026 (Qwen4 Q4 + MTP) : 7 lancements lents sur 9 sans échauffement, 0 sur 10 avec. Coûte ~9 s.
    static async Task Warmup(int port, CancellationToken token)
    {
        var text = new System.Text.StringBuilder();
        for (int i = 1; i <= 200; i++) text.AppendLine("Ligne " + i + " : le mur numéro " + i + " résiste à " + (200 + i % 41) + " dégâts.");
        text.Append("Résistance du mur 77 ?");
        var body = new Dictionary<string, object> {
            { "messages", new object[] { new Dictionary<string, object> { { "role", "user" }, { "content", text.ToString() } } } },
            { "max_tokens", 1 }, { "cache_prompt", false }, { "stream", false } };
        try {
            using (var client = new HttpClient(new HttpClientHandler { UseProxy = false }) { Timeout = TimeSpan.FromSeconds(180) })
            using (var content = new StringContent(new JavaScriptSerializer().Serialize(body), System.Text.Encoding.UTF8, "application/json"))
            using (await client.PostAsync("http://127.0.0.1:" + port + "/v1/chat/completions", content, token)) { }
        } catch (OperationCanceledException) { if (token.IsCancellationRequested) throw; }
        catch (HttpRequestException) { }   // le modèle reste utilisable sans échauffement
    }

    public async Task WaitForModel(string alias, int port, Process process, CancellationToken token)
    {
        for (int attempt = 0; attempt < 90; attempt++) {
            token.ThrowIfCancellationRequested();
            if (process.HasExited) throw new IOException("llama.cpp a quitté avec le code " + process.ExitCode + ". Consulte le journal du moteur.");
            if (await Active(port, token) == alias) return;
            await Task.Delay(1200, token);
        }
        throw new IOException("Le modèle ne répond pas après le délai de chargement.");
    }

    async Task<object> GetJson(string route, CancellationToken token)
    {
        using (var response = await http.GetAsync(Hub + route, token)) {
            if (!response.IsSuccessStatusCode) throw new IOException("Hugging Face a répondu HTTP " + (int)response.StatusCode + ". Vérifie que le dépôt est public.");
            return json.DeserializeObject(await response.Content.ReadAsStringAsync());
        }
    }

    public string LibraryDirectory() { return library; }
    static bool MatchesOriginal(Variant variant)
    {
        return variant.Projector == null && variant.Files.Length == 1 && OriginalWeight(variant.Files[0]);
    }
    static bool OriginalWeight(Artifact file) {
        return string.Equals(file.Sha, OriginalSha, StringComparison.OrdinalIgnoreCase) && File.Exists(Original) && new FileInfo(Original).Length == file.Bytes;
    }
    static string LocalArtifact(string folder, Variant variant, Artifact file) {
        return file == variant.Projector
            ? Path.Combine(folder, "vision-" + file.Sha.Substring(0, 12) + "-" + Path.GetFileName(file.Path))
            : OriginalWeight(file) ? Original : Path.Combine(folder, Path.GetFileName(file.Path));
    }
    string VariantDirectory(Variant variant) { return Path.Combine(library, Fingerprint(variant.Repo + "/" + variant.Name + "/" + variant.Revision).Substring(0, 28)); }
#if INTERNAL_TESTS
    internal string PartialForTest(Variant variant)
    {
        string folder = VariantDirectory(variant);
        Directory.CreateDirectory(folder);
        return Path.Combine(folder, Path.GetFileName(variant.Files[0].Path) + ".part");
    }
#endif
    static bool SafeFileName(string file)
    {
        return Regex.IsMatch(file, @"^[a-zA-Z0-9_][a-zA-Z0-9_.+ -]{0,200}\.gguf$", RegexOptions.IgnoreCase) &&
            !Regex.IsMatch(file, @"^(con|prn|aux|nul|com[1-9]|lpt[1-9])\.", RegexOptions.IgnoreCase);
    }
    static string RemotePath(string path) { return string.Join("/", path.Split('/').Select(Uri.EscapeDataString)); }
    static string Hex(byte[] data) { return BitConverter.ToString(data).Replace("-", "").ToLowerInvariant(); }
    static string Fingerprint(string data) { using (var hash = SHA256.Create()) return Hex(hash.ComputeHash(System.Text.Encoding.UTF8.GetBytes(data))); }
    static object Value(Dictionary<string, object> data, string key) { object value; return data.TryGetValue(key, out value) ? value : null; }
    static string Field(Dictionary<string, object> data, string key) { return Convert.ToString(Value(data, key), CultureInfo.InvariantCulture) ?? ""; }
    public static string Gigabytes(long bytes) { return (bytes / 1000000000.0).ToString(bytes >= 1e9 ? "F1" : "F3") + " Go"; }
    static void Report(IProgress<Transfer> progress, long done, long total, string state)
    {
        if (progress != null) progress.Report(new Transfer { Done = done, Total = total, State = state });
    }
    public void Dispose() { http.Dispose(); local.Dispose(); }
}
