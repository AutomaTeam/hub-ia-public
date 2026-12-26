using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Xml;

sealed class WebAccess : IDisposable
{
    readonly HttpClient client = new HttpClient(new HttpClientHandler {
        AllowAutoRedirect = false, UseCookies = false, UseProxy = false,
        AutomaticDecompression = DecompressionMethods.GZip | DecompressionMethods.Deflate
    });

    public WebAccess()
    {
        ServicePointManager.SecurityProtocol |= SecurityProtocolType.Tls12;
        client.DefaultRequestHeaders.UserAgent.ParseAdd("AtelierAgent/1.0");
    }

    public async Task<string> Search(string query, CancellationToken token)
    {
        var uri = new Uri("https://www.bing.com/search?format=rss&setlang=fr-fr&q=" + Uri.EscapeDataString(query));
        var rss = await Fetch(uri, token);
        var rows = new List<string>();
        using (var reader = XmlReader.Create(new StringReader(rss), new XmlReaderSettings { DtdProcessing = DtdProcessing.Prohibit, XmlResolver = null })) {
            var doc = new XmlDocument { XmlResolver = null };
            doc.Load(reader);
            foreach (XmlNode node in doc.SelectNodes("/rss/channel/item")) {
                Uri target;
                if (!Uri.TryCreate(ReadItem(node, "link"), UriKind.Absolute, out target) ||
                    (target.Scheme != "http" && target.Scheme != "https")) continue;
                rows.Add(Clean(ReadItem(node, "title")) + "\n" + target.AbsoluteUri + "\n" + AgentEngine.Clip(Clean(ReadItem(node, "description")), 240));
                if (rows.Count == 6) break;
            }
        }
        return rows.Count == 0 ? "Aucun résultat exploitable." : string.Join("\n\n", rows);
    }

    static string ReadItem(XmlNode row, string name) { var node = row.SelectSingleNode(name); return node == null ? "" : node.InnerText; }

    public async Task<string> ReadPage(string address, CancellationToken token)
    {
        Uri uri;
        if (!Uri.TryCreate(address, UriKind.Absolute, out uri)) throw new IOException("Adresse web invalide.");
        string body = await Fetch(uri, token);
        return uri.AbsoluteUri + "\n\n" + AgentEngine.Clip(Clean(body), 4300);
    }

    async Task<string> Fetch(Uri uri, CancellationToken token)
    {
        using (var timeout = CancellationTokenSource.CreateLinkedTokenSource(token)) {
            timeout.CancelAfter(12000);
            var scan = timeout.Token;
            try {
                for (int hop = 0; hop < 3; hop++) {
                    if (uri.Scheme != "https" || uri.Port != 443 || uri.HostNameType != UriHostNameType.Dns ||
                        uri.UserInfo.Length != 0 || !uri.IdnHost.TrimEnd('.').Contains(".") ||
                        uri.IdnHost.EndsWith(".local", StringComparison.OrdinalIgnoreCase) ||
                        uri.IdnHost.EndsWith(".ts.net", StringComparison.OrdinalIgnoreCase))
                        throw new IOException("Seules les pages HTTPS publiques sont lisibles.");
                    var lookup = Dns.GetHostAddressesAsync(uri.IdnHost);
                    if (await Task.WhenAny(lookup, Task.Delay(3500, scan)) != lookup) throw new IOException("Résolution DNS trop longue.");
                    var addresses = await lookup;
                    if (addresses.Length == 0 || addresses.Any(address => !PublicAddress(address)))
                        throw new IOException("Adresse privée ou réservée.");
                    using (var response = await client.GetAsync(uri, HttpCompletionOption.ResponseHeadersRead, scan)) {
                        int code = (int)response.StatusCode;
                        if (code >= 300 && code < 400 && response.Headers.Location != null) {
                            var next = new Uri(uri, response.Headers.Location);
                            if (!string.Equals(uri.IdnHost, next.IdnHost, StringComparison.OrdinalIgnoreCase))
                                throw new IOException("Le site redirige vers un autre domaine. Demande une nouvelle lecture pour " + next.AbsoluteUri);
                            uri = next;
                            continue;
                        }
                        if (!response.IsSuccessStatusCode) throw new IOException("Le site a répondu HTTP " + code + ".");
                        string contentType = response.Content.Headers.ContentType == null ? "" : response.Content.Headers.ContentType.MediaType;
                        if (!contentType.StartsWith("text/", StringComparison.OrdinalIgnoreCase) &&
                            !new[] { "application/xml", "application/rss+xml", "application/xhtml+xml" }.Contains(contentType, StringComparer.OrdinalIgnoreCase))
                            throw new IOException("Cette adresse ne renvoie pas du texte lisible.");
                        using (var stream = await response.Content.ReadAsStreamAsync())
                        using (scan.Register(stream.Dispose))
                        using (var data = new MemoryStream()) {
                            var bytes = new byte[8192];
                            while (data.Length < 256 * 1024) {
                                int count = await stream.ReadAsync(bytes, 0, bytes.Length, scan);
                                if (count == 0) break;
                                data.Write(bytes, 0, count);
                            }
                            return Encoding.UTF8.GetString(data.ToArray());
                        }
                    }
                }
                throw new IOException("Trop de redirections.");
            } catch (Exception) {
                token.ThrowIfCancellationRequested();
                if (scan.IsCancellationRequested) throw new IOException("Le site a mis trop longtemps à répondre.");
                throw;
            }
        }
    }

    internal static bool PublicAddress(IPAddress address)
    {
        if (address.IsIPv4MappedToIPv6) address = address.MapToIPv4();
        byte[] b = address.GetAddressBytes();
        if (b.Length == 16)
            return (b[0] & 0xe0) == 0x20 && !(b[0] == 0x20 && b[1] == 0x01 && (b[2] < 2 || (b[2] == 0x0d && b[3] == 0xb8)))
                && !(b[0] == 0x20 && b[1] == 0x02);
        return b[0] != 0 && b[0] != 10 && b[0] != 127 && b[0] < 224 &&
            !(b[0] == 100 && b[1] >= 64 && b[1] < 128) &&
            !(b[0] == 169 && b[1] == 254) && !(b[0] == 172 && b[1] >= 16 && b[1] <= 31) &&
            !(b[0] == 192 && (b[1] == 168 || (b[1] == 0 && (b[2] == 0 || b[2] == 2)))) &&
            !(b[0] == 198 && (b[1] == 18 || b[1] == 19 || (b[1] == 51 && b[2] == 100))) &&
            !(b[0] == 203 && b[1] == 0 && b[2] == 113);
    }

    static string Clean(string html)
    {
        var wait = TimeSpan.FromSeconds(1);
        html = Regex.Replace(html, @"<!--.*?-->|<(script|style|svg|noscript)\b[^>]*>.*?</\1\s*>", " ", RegexOptions.IgnoreCase | RegexOptions.Singleline, wait);
        html = Regex.Replace(html, @"<[^>]+>", " ", RegexOptions.None, wait);
        return Regex.Replace(WebUtility.HtmlDecode(html), @"\s+", " ", RegexOptions.None, wait).Trim();
    }

    public void Dispose() { client.Dispose(); }
}
