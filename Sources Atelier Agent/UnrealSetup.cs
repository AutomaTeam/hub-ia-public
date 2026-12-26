using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Web.Script.Serialization;
using Microsoft.Win32;

sealed class UnrealSetup
{
    public string[] Projects;
    public string Editor, BuildScript, Association;
    public bool Compiler, Sdk, Launcher;

    public static UnrealSetup Detect(string workspace)
    {
        string programs = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles);
        string x86 = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86);
        string data = Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData);
        var result = new UnrealSetup {
            Projects = Directory.Exists(workspace) ? Directory.GetFiles(workspace, "*.uproject") : new string[0],
            Launcher = new[] { programs, x86 }.Any(root => File.Exists(Path.Combine(root, @"Epic Games\Launcher\Portal\Binaries\Win64\EpicGamesLauncher.exe")) ||
                File.Exists(Path.Combine(root, @"Epic Games\Launcher\Portal\Binaries\Win32\EpicGamesLauncher.exe")))
        };
        var roots = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        using (var builds = Registry.CurrentUser.OpenSubKey(@"Software\Epic Games\Unreal Engine\Builds"))
            if (builds != null)
                foreach (string key in builds.GetValueNames()) roots[key] = builds.GetValue(key) as string;
        using (var versions = Registry.LocalMachine.OpenSubKey(@"SOFTWARE\EpicGames\Unreal Engine"))
            if (versions != null)
                foreach (string key in versions.GetSubKeyNames())
                    using (var version = versions.OpenSubKey(key))
                        if (version != null) roots[key] = version.GetValue("InstalledDirectory") as string;
        foreach (string root in Directories(Path.Combine(programs, "Epic Games"), "UE_*"))
            roots[Path.GetFileName(root).Substring(3)] = root;
        string manifest = Path.Combine(data, @"Epic\UnrealEngineLauncher\LauncherInstalled.dat");
        var launcher = ReadJson(manifest);
        object installs;
        if (launcher.TryGetValue("InstallationList", out installs) && installs is object[]) {
            foreach (var item in ((object[])installs).OfType<Dictionary<string, object>>()) {
                string name = Value(item, "AppName");
                if (name.StartsWith("UE_", StringComparison.Ordinal)) roots[name.Substring(3)] = Value(item, "InstallLocation");
            }
        }
        if (result.Projects.Length == 1)
            result.Association = Value(ReadJson(result.Projects[0]), "EngineAssociation");
        var candidates = roots.Where(item => !string.IsNullOrWhiteSpace(item.Value) &&
            File.Exists(Path.Combine(item.Value, @"Engine\Binaries\Win64\UnrealEditor.exe"))).ToArray();
        string selected = candidates.Where(item => string.IsNullOrEmpty(result.Association) || item.Key == result.Association)
            .OrderByDescending(item => EngineVersion(item.Key)).Select(item => item.Value).FirstOrDefault();
        if (selected != null) {
            result.Editor = Path.Combine(selected, @"Engine\Binaries\Win64\UnrealEditor.exe");
            string script = Path.Combine(selected, @"Engine\Build\BatchFiles\Build.bat");
            if (File.Exists(script)) result.BuildScript = script;
        }
        string vswhere = Path.Combine(x86, @"Microsoft Visual Studio\Installer\vswhere.exe");
        if (File.Exists(vswhere)) {
            var vs = Machine.Execute(vswhere, "-products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath", null, 2500);
            result.Compiler = vs.ExitCode == 0 && vs.Output.Split('\n').Select(line => line.Trim())
                .Where(line => Directory.Exists(line)).SelectMany(line => Directories(Path.Combine(line, @"VC\Tools\MSVC"), "*"))
                .Any(line => File.Exists(Path.Combine(line, @"bin\Hostx64\x64\cl.exe")));
        }
        string sdkRoot = Registry.GetValue(@"HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows Kits\Installed Roots", "KitsRoot10", null) as string;
        result.Sdk = Directories(Path.Combine(sdkRoot ?? Path.Combine(x86, @"Windows Kits\10"), "Include"), "10.*")
            .Any(line => File.Exists(Path.Combine(line, @"um\Windows.h")));
        return result;
    }

    public string Describe()
    {
        return string.Join("\n", new[] {
            "Epic Games Launcher · " + (Launcher ? "détecté" : "non détecté"),
            "Unreal Editor · " + (Editor ?? "installation compatible non détectée"),
            "UnrealBuildTool · " + (BuildScript ?? "script Build.bat non détecté"),
            "MSVC x64 · " + (Compiler ? "détecté" : "non détecté"),
            "SDK Windows · " + (Sdk ? "détecté" : "non détecté"),
            "Dossier projet · " + (Projects.Length == 0 ? "aucun .uproject à la racine" :
                string.Join(", ", Projects.Take(12).Select(Path.GetFileName))),
            "Version demandée · " + (string.IsNullOrEmpty(Association) ? "aucune association explicite détectée" : Association),
            "Blueprints et .uasset · inspection et modification via Unreal Editor ; aucune passerelle Unreal intégrée.",
            "Compilation · la détection des composants ne vaut pas un build réussi."
        });
    }

    static Dictionary<string, object> ReadJson(string path)
    {
        try {
            if (File.Exists(path) && new FileInfo(path).Length <= 1024 * 1024)
                return new JavaScriptSerializer().DeserializeObject(File.ReadAllText(path)) as Dictionary<string, object>
                    ?? new Dictionary<string, object>();
        } catch (IOException) { }
        catch (UnauthorizedAccessException) { }
        catch (ArgumentException) { }
        catch (InvalidOperationException) { }
        return new Dictionary<string, object>();
    }

    static string Value(Dictionary<string, object> values, string key)
    {
        object value;
        return values.TryGetValue(key, out value) ? value as string ?? "" : "";
    }

    static Version EngineVersion(string value)
    {
        Version version;
        return Version.TryParse(value, out version) ? version : new Version();
    }

    static string[] Directories(string root, string pattern)
    {
        try { return Directory.Exists(root) ? Directory.GetDirectories(root, pattern) : new string[0]; }
        catch (UnauthorizedAccessException) { return new string[0]; }
        catch (IOException) { return new string[0]; }
    }
}
