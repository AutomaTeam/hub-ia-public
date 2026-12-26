using System;
using System.IO;
using System.Linq;
using System.Text;

static class FolderAccess
{
    public static string Resolve(string root, string relative)
    {
        if (string.IsNullOrWhiteSpace(relative)) relative = ".";
        if (Path.IsPathRooted(relative) || relative.Contains(":")) throw new IOException("Chemin relatif requis.");
        string boundary = Path.GetFullPath(root).TrimEnd('\\') + "\\";
        string path = Path.GetFullPath(Path.Combine(boundary, relative));
        if (!path.StartsWith(boundary, StringComparison.OrdinalIgnoreCase) &&
            !path.Equals(boundary.TrimEnd('\\'), StringComparison.OrdinalIgnoreCase))
            throw new IOException("Le chemin sort du dossier de référence.");
        string current = boundary;
        if ((File.GetAttributes(current) & FileAttributes.ReparsePoint) != 0)
            throw new IOException("Les liens Windows sont exclus.");
        string suffix = path.Length > boundary.Length ? path.Substring(boundary.Length) : "";
        foreach (string part in suffix.Split(new[] { '\\' }, StringSplitOptions.RemoveEmptyEntries)) {
            if (part.TrimEnd(' ', '.') != part || part.Equals(".git", StringComparison.OrdinalIgnoreCase))
                throw new IOException("Chemin exclu.");
            current = Path.Combine(current, part);
            if ((File.GetAttributes(current) & FileAttributes.ReparsePoint) != 0)
                throw new IOException("Les liens Windows sont exclus.");
        }
        return current;
    }

    public static string Read(string path)
    {
        using (var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
        using (var reader = new StreamReader(stream, new UTF8Encoding(false, true), true)) {
            if (stream.Length > 1024 * 1024) throw new IOException("Fichier texte limité à 1 Mio.");
            var buffer = new char[4200];
            int read = reader.ReadBlock(buffer, 0, buffer.Length);
            if (Array.IndexOf(buffer, '\0', 0, read) >= 0) throw new IOException("Fichier non textuel.");
            return new string(buffer, 0, read) + (reader.EndOfStream ? "" : "\n[… extrait]");
        }
    }
}
