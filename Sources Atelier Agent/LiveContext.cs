using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Net.Http;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading.Tasks;
using System.Web.Script.Serialization;

sealed class LiveContext : IDisposable
{
    readonly HttpClient client = new HttpClient(new HttpClientHandler { UseProxy = false }) { Timeout = TimeSpan.FromMilliseconds(1500) };
    readonly JavaScriptSerializer json = new JavaScriptSerializer { MaxJsonLength = 4000000 };
    readonly string origin;
    static readonly Regex GenerationTiming = new Regex(
        @"print_timing:.*?\|\s*eval time\s*=\s*[\d.]+\s*ms\s*/\s*(\d+)\s*tokens\s*\([^\r\n]*?,\s*([\d.]+)\s*tokens per second");

    public LiveContext(int port)
    {
        origin = "http://127.0.0.1:" + port;
    }

    public sealed class Reading
    {
        public int Capacity, Slots, BusySlots;
        public int? Used, SlotId, Cached, Decoded;
        public bool Online;

        public double Percent { get { return Used.HasValue && Capacity > 0 ? 100.0 * Used.Value / Capacity : double.NaN; } }
        public string Value {
            get {
                if (Capacity <= 0) return "—";
                return (Used.HasValue ? Used.Value.ToString("N0") : "—") + " / " + Capacity.ToString("N0");
            }
        }
        public string State {
            get {
                if (!Online) return "Serveur indisponible";
                if (!Used.HasValue) return "Compteur indisponible";
                string ratio = Percent.ToString("F0") + " %";
                if (Slots <= 1 || !SlotId.HasValue) return ratio + " · " + Phase;
                return ratio + " · Slot " + SlotId.Value + " · " + BusySlots + "/" + Slots + " actif(s)";
            }
        }
        public string Phase {
            get {
                if (!Online) return "Modèle hors ligne";
                if (Slots == 0) return "Activité indisponible";
                if (BusySlots == 0) return "Au repos";
                if (!Decoded.HasValue) return "En traitement";
                return Decoded.Value > 0 ? "Génération" : "Préparation du contexte";
            }
        }
    }

    public async Task<Reading> Read()
    {
        try {
            using (var response = await client.GetAsync(origin + "/slots")) {
                if (response.IsSuccessStatusCode) {
                    var payload = json.DeserializeObject(await response.Content.ReadAsStringAsync());
                    var slots = payload as object[];
                    if (slots == null && payload is Dictionary<string, object>) slots = new[] { payload };
                    var parsed = (slots ?? new object[0]).OfType<Dictionary<string, object>>()
                        .Select(item => new Reading {
                            Capacity = Number(item, "n_ctx") ?? 0, Used = Number(item, "n_prompt_tokens"),
                            SlotId = Number(item, "id"), Cached = Number(item, "n_prompt_tokens_cache"),
                            Decoded = NestedNumber(item, "next_token", "n_decoded"),
                            BusySlots = Flag(item, "is_processing") ? 1 : 0, Online = true
                        }).Where(item => item.Capacity > 0).ToArray();
                    if (parsed.Length > 0) {
                        Reading chosen = parsed.OrderByDescending(item => item.BusySlots)
                            .ThenByDescending(item => item.Used.HasValue).ThenByDescending(item => item.Percent).First();
                        chosen.Slots = parsed.Length;
                        chosen.BusySlots = parsed.Count(item => item.BusySlots > 0);
                        return chosen;
                    }
                }
            }
            // A disabled /slots endpoint still permits reading capacity from /props.
            using (var response = await client.GetAsync(origin + "/props")) {
                if (response.IsSuccessStatusCode) {
                    var props = json.DeserializeObject(await response.Content.ReadAsStringAsync()) as Dictionary<string, object>;
                    object raw;
                    if (props != null && props.TryGetValue("default_generation_settings", out raw)) {
                        var settings = raw as Dictionary<string, object>;
                        if (settings != null) return new Reading { Capacity = Number(settings, "n_ctx") ?? 0, Online = true };
                    }
                    return new Reading { Online = true };
                }
            }
        } catch (HttpRequestException) { }
        catch (TaskCanceledException) { }
        catch (ObjectDisposedException) { }
        catch (ArgumentException) { }
        catch (InvalidOperationException) { }
        return new Reading();
    }

    static bool Flag(Dictionary<string, object> json, string key)
    {
        object value;
        return json.TryGetValue(key, out value) && object.Equals(value, true);
    }

    static int? NestedNumber(Dictionary<string, object> item, string section, string key)
    {
        object value;
        if (!item.TryGetValue(section, out value)) return null;
        var fields = value as Dictionary<string, object>;
        if (fields != null) return Number(fields, key);
        var choices = value as object[];
        return choices == null ? null : choices.OfType<Dictionary<string, object>>().Select(choice => Number(choice, key)).Max();
    }

    public static string LastGenerationRate()
    {
        string path = Path.Combine(ModelHub.Root, "atelier-llama-8080.log");
        try {
            using (var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete)) {
                long end = stream.Length;
                var tail = new byte[(int)Math.Min(end, 32768)];
                stream.Position = end - tail.Length;
                int length = stream.Read(tail, 0, tail.Length);
                var timings = GenerationTiming.Matches(Encoding.UTF8.GetString(tail, 0, length));
                for (int i = timings.Count - 1; i >= 0; i--) {
                    var timing = timings[i];
                    int count;
                    double rate;
                    if (int.TryParse(timing.Groups[1].Value, out count) && count > 0 &&
                        double.TryParse(timing.Groups[2].Value, NumberStyles.AllowDecimalPoint, CultureInfo.InvariantCulture, out rate))
                        return rate.ToString("0.#") + " tok/s · " + count.ToString("N0") + " tokens";
                }
            }
        } catch (IOException) { }
        catch (UnauthorizedAccessException) { }
        return null;
    }

    static int? Number(Dictionary<string, object> json, string key)
    {
        object value;
        int result;
        return json.TryGetValue(key, out value) && value != null && int.TryParse(value.ToString(), out result) && result >= 0 ? result : (int?)null;
    }

    public void Dispose() { client.Dispose(); }
}
