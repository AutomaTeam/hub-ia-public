using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;
using System.Web.Script.Serialization;

static class MeasurementHistory
{
    public static IEnumerable<T> Read<T>(string path, JavaScriptSerializer serializer) where T : class
    {
        if (!File.Exists(path)) yield break;
        foreach (string line in File.ReadLines(path)) {
            if (string.IsNullOrWhiteSpace(line)) continue;
            T value;
            try { value = serializer.Deserialize<T>(line); }
            catch (ArgumentException) { continue; }
            catch (InvalidOperationException) { continue; }
            if (value != null) yield return value;
        }
    }

    public static T[] Recent<T>(IEnumerable<T> values, int limit)
    {
        var queue = new Queue<T>(limit);
        foreach (T item in values) {
            if (queue.Count == limit) queue.Dequeue();
            queue.Enqueue(item);
        }
        return queue.Reverse().ToArray();
    }

    public static void Export(string source, string destination, string header, IEnumerable<object[]> rows)
    {
        destination = Path.GetFullPath(destination);
        if (string.Equals(destination,Path.GetFullPath(source),StringComparison.OrdinalIgnoreCase))
            throw new IOException("Choisis un fichier CSV distinct de la base de mesures.");
        string temp = Path.Combine(Path.GetDirectoryName(destination),".atelier-"+Guid.NewGuid().ToString("N")+".tmp");
        try {
            using (var writer = new StreamWriter(temp,false,new UTF8Encoding(true))) {
                writer.WriteLine(header);
                foreach (var row in rows) writer.WriteLine(string.Join(";",row.Select(Field)));
            }
            if (File.Exists(destination)) File.Replace(temp,destination,null);
            else File.Move(temp,destination);
        } finally { if (File.Exists(temp)) File.Delete(temp); }
    }

    static string Field(object item)
    {
        string text = Convert.ToString(item,CultureInfo.CurrentCulture) ?? "";
        string trimmed = text.TrimStart();
        if (item is string && trimmed.Length > 0 && "=+-@".Contains(trimmed[0])) text = "'" + text;
        return "\"" + text.Replace("\"","\"\"") + "\"";
    }
}
