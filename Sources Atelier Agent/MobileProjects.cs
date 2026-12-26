using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text;

sealed class MobileProjects
{
    readonly string index;
    readonly List<string> folders = new List<string>();

    public MobileProjects(string index)
    {
        this.index = index;
        try {
            if (File.Exists(index))
                folders.AddRange(File.ReadAllLines(index).Where(Directory.Exists).Distinct(StringComparer.OrdinalIgnoreCase));
        } catch (IOException) { }
        catch (UnauthorizedAccessException) { }
    }

    public void Remember(string folder)
    {
        if (!Directory.Exists(folder) || folders.Contains(folder, StringComparer.OrdinalIgnoreCase)) return;
        folders.Add(folder);
        try { File.AppendAllText(index, folder + Environment.NewLine, new UTF8Encoding(false)); }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
    }

    public static string Id(string folder)
    {
        if (folder == null) return "none";
        using (var hash = SHA256.Create())
            return Convert.ToBase64String(hash.ComputeHash(Encoding.UTF8.GetBytes(folder.ToUpperInvariant())))
                .Replace("/", "_").Replace("+", "-").TrimEnd('=');
    }

    public string Find(string id)
    {
        return folders.FirstOrDefault(folder => Id(folder) == id && Directory.Exists(folder));
    }

    public object Snapshot(string active)
    {
        var available = folders.Where(Directory.Exists).ToArray();
        return new {
            active = Id(active),
            projects = available.Select(folder => {
                string name = Path.GetFileName(folder.TrimEnd(Path.DirectorySeparatorChar));
                if (string.IsNullOrEmpty(name)) name = folder;
                return new { id = Id(folder), name, location = Location(folder) };
            }).OrderBy(project => project.name, StringComparer.CurrentCultureIgnoreCase).ToArray()
        };
    }

    static string Location(string folder)
    {
        string desktop = Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory);
        string documents = Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments);
        if (folder.StartsWith(desktop + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase)) return "Bureau";
        if (folder.StartsWith(documents + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase)) return "Documents";
        return "";
    }
}
