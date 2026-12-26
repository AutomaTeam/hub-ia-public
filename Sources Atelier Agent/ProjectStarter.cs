using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;
using System.Windows.Forms;

internal static class ProjectStarter
{
    internal static readonly string[] Types = {
        "Application Windows C# (WinForms)", "Application web (HTML, CSS, JS)",
        "Application Node.js", "Application Python", "Jeu Godot 3D", "Projet libre"
    };

    internal static string Create(string parent, string name, int type)
    {
        if (type < 0 || type >= Types.Length) throw new ArgumentException("Choisis un type de projet.");
        if (!Directory.Exists(parent)) throw new DirectoryNotFoundException("Le dossier parent est introuvable.");
        name = name.Trim();
        if (name.Length == 0 || name.Length > 80 || name.IndexOfAny(Path.GetInvalidFileNameChars()) >= 0 ||
            name.EndsWith(".") || Regex.IsMatch(name, @"^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\.|$)", RegexOptions.IgnoreCase))
            throw new ArgumentException("Choisis un nom de dossier Windows valide.");
        string target = Path.Combine(Path.GetFullPath(parent), name);
        if (Directory.Exists(target) || File.Exists(target)) throw new IOException("Ce nom est déjà utilisé dans le dossier parent.");
        string stage = Path.Combine(parent, ".atelier-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(stage);
        try {
            Write(stage, ".gitignore", "bin/\nobj/\n.godot/\nnode_modules/\n__pycache__/\n.venv/\n");
            Write(stage, "README.md", "# " + name + "\n\n" + Types[type] + "\n\n" + Instructions(type));
            switch (type) {
                case 0: Windows(stage); break;
                case 1: Web(stage, name); break;
                case 2: Node(stage); break;
                case 3: Python(stage); break;
                case 4: Godot(stage); break;
            }
            Directory.Move(stage, target);
            return target;
        } finally {
            if (Directory.Exists(stage)) {
                if(Path.GetDirectoryName(Path.GetFullPath(stage)).Equals(Path.GetFullPath(parent).TrimEnd(Path.DirectorySeparatorChar),StringComparison.OrdinalIgnoreCase)
                    && Path.GetFileName(stage).StartsWith(".atelier-",StringComparison.Ordinal))Directory.Delete(stage,true);
            }
        }
    }

    static string Instructions(int type)
    {
        return new[] {
            "Compiler et lancer : .\\Demarrer.cmd\nSource : App.cs (WinForms, compilateur C# .NET Framework de Windows).",
            "Ouvrir index.html dans un navigateur. Le projet est autonome et fonctionne en local.",
            "Lancer : node main.js\nTester : node --test",
            "Lancer : python main.py\nTester : python -m unittest",
            "Ouvrir project.godot dans Godot 4, puis F6 ou F5.",
            "Décris ton objectif dans Atelier Agent pour ajouter les premiers fichiers et les commandes du projet."
        }[type];
    }

    static void Windows(string folder)
    {
        Write(folder, "App.cs", @"using System;
using System.Drawing;
using System.Windows.Forms;

internal static class App
{
    [STAThread]
    static void Main()
    {
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        var window = new Form { Text = ""Mon application"", ClientSize = new Size(600, 340),
            StartPosition = FormStartPosition.CenterScreen, BackColor = Color.FromArgb(20, 28, 40), ForeColor = Color.White };
        var label = new Label { Text = ""L’application est prête."", Dock = DockStyle.Fill,
            TextAlign = ContentAlignment.MiddleCenter, Font = new Font(""Segoe UI"", 18) };
        window.Controls.Add(label);
        Application.Run(window);
    }
}
");
        Write(folder, "Demarrer.cmd", "@echo off\r\nsetlocal\r\ncd /d \"%~dp0\"\r\nif not exist bin mkdir bin\r\n\"%WINDIR%\\Microsoft.NET\\Framework64\\v4.0.30319\\csc.exe\" /nologo /codepage:65001 /target:winexe /out:bin\\Application.exe App.cs\r\nif errorlevel 1 (\r\n  pause\r\n  exit /b 1\r\n)\r\nstart \"\" \"%~dp0bin\\Application.exe\"\r\n");
    }

    static void Web(string folder, string name)
    {
        string title = System.Net.WebUtility.HtmlEncode(name);
        Write(folder, "index.html", "<!doctype html>\n<html lang=\"fr\"><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width, initial-scale=1\"><title>" +
            title + "</title><link rel=\"stylesheet\" href=\"style.css\"><main><h1>" + title +
            "</h1><button id=\"increment\">Incrémenter</button><output id=\"count\" aria-live=\"polite\">0</output></main><script src=\"app.js\" defer></script></html>\n");
        Write(folder, "style.css", ":root { color-scheme: dark; font-family: system-ui; }\nbody { margin: 0; min-height: 100vh; display: grid; place-items: center; background: #101724; color: #e8effa; }\nmain { padding: 2rem; }\nbutton { background: #5ff6d6; color: #101724; border: 0; border-radius: .5rem; padding: .75rem 1rem; font: inherit; }\noutput { margin-inline-start: 1rem; }\n");
        Write(folder, "app.js", "const output = document.querySelector('#count');\ndocument.querySelector('#increment').addEventListener('click', () => {\n    output.value = Number(output.value) + 1;\n});\n");
        Write(folder,"playwright.config.cjs","module.exports={testDir:'./tests',use:{channel:'msedge'},workers:1};\n");
        Directory.CreateDirectory(Path.Combine(folder,"tests"));
        Write(folder,@"tests\compteur.spec.cjs","const {test,expect}=require('@playwright/test');\nconst {pathToFileURL}=require('node:url');\nconst path=require('node:path');\ntest('le compteur réagit au clic',async({page})=>{\n    await page.goto(pathToFileURL(path.join(__dirname,'..','index.html')).href);\n    await page.getByRole('button',{name:'Incrémenter'}).click();\n    await expect(page.locator('output')).toHaveText('1');\n});\n");
    }

    static void Node(string folder)
    {
        Write(folder, "package.json", "{\n  \"name\": \"atelier-app\",\n  \"private\": true,\n  \"scripts\": { \"start\": \"node main.js\", \"test\": \"node --test\" }\n}\n");
        Write(folder, "main.js", "function greeting(name = 'Atelier') {\n    return 'Bonjour, ' + name + ' !';\n}\n\nif (require.main === module) console.log(greeting());\nmodule.exports = { greeting };\n");
        Write(folder, "main.test.js", "const test = require('node:test');\nconst assert = require('node:assert/strict');\nconst { greeting } = require('./main');\n\ntest('greeting', () => assert.equal(greeting('Atelier'), 'Bonjour, Atelier !'));\n");
    }

    static void Python(string folder)
    {
        Write(folder, "main.py", "def greeting(name='Atelier'):\n    return f'Bonjour, {name} !'\n\n\nif __name__ == '__main__':\n    print(greeting())\n");
        Write(folder, "test_main.py", "import unittest\n\nfrom main import greeting\n\n\nclass AppTest(unittest.TestCase):\n    def test_greeting(self):\n        self.assertEqual(greeting('Atelier'), 'Bonjour, Atelier !')\n");
    }

    static void Godot(string folder)
    {
        Write(folder, "project.godot", "config_version=5\n\n[application]\nconfig/name=\"Projet Atelier\"\nrun/main_scene=\"res://main.tscn\"\n\n[rendering]\nrenderer/rendering_method=\"gl_compatibility\"\n");
        Write(folder, "main.tscn", "[gd_scene load_steps=2 format=3]\n\n[sub_resource type=\"BoxMesh\" id=\"BoxMesh_main\"]\n\n[node name=\"Main\" type=\"Node3D\"]\n\n[node name=\"Cube\" type=\"MeshInstance3D\" parent=\".\"]\nmesh = SubResource(\"BoxMesh_main\")\n\n[node name=\"Camera3D\" type=\"Camera3D\" parent=\".\"]\nposition = Vector3(0, 0, 4)\ncurrent = true\n\n[node name=\"Light\" type=\"DirectionalLight3D\" parent=\".\"]\nrotation_degrees = Vector3(-30, 20, 0)\n");
        string template=Path.Combine(AppDomain.CurrentDomain.BaseDirectory,@"templates\gdUnit4");
        if(Directory.Exists(template)) {
            string addon=Path.Combine(folder,@"addons\gdUnit4");
            foreach(string source in Directory.GetFiles(template,"*",SearchOption.AllDirectories)) {
                string dest=Path.Combine(addon,source.Substring(template.Length+1));
                Directory.CreateDirectory(Path.GetDirectoryName(dest));
                File.Copy(source,dest);
            }
            Directory.CreateDirectory(Path.Combine(folder,"tests"));
            Write(folder,@"tests\MainSceneTest.gd","extends GdUnitTestSuite\n\nfunc test_main_contains_camera() -> void:\n    var scene = preload(\"res://main.tscn\").instantiate()\n    assert_that(scene.get_node_or_null(\"Camera3D\")).is_not_null()\n    scene.free()\n");
        }
    }

    static void Write(string folder, string file, string content)
    {
        File.WriteAllText(Path.Combine(folder, file), content, new UTF8Encoding(false));
    }

    internal static string NodePath()
    {
        string tools = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Programs", "GodotMCP");
        if (Directory.Exists(tools)) {
            string portable = Directory.GetDirectories(tools, "node-*-win-x64").Select(path => Path.Combine(path, "node.exe")).FirstOrDefault(File.Exists);
            if (portable != null) return portable;
        }
        return "node.exe";
    }
}

internal sealed class ProjectPicker : Form
{
    readonly TextBox name, parent;
    readonly ComboBox type;
    public string ProjectPath { get; private set; }

    public ProjectPicker(string defaultParent)
    {
        Text = "Créer un projet";
        ClientSize = new Size(540, 225);
        FormBorderStyle = FormBorderStyle.FixedDialog;
        StartPosition = FormStartPosition.CenterParent;
        MaximizeBox = MinimizeBox = false;
        BackColor = Color.FromArgb(23, 30, 42);
        ForeColor = Color.White;
        Font = new Font("Segoe UI", 10);
        var layout = new TableLayoutPanel { Dock = DockStyle.Fill, Padding = new Padding(14), ColumnCount = 3, RowCount = 4 };
        layout.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 105));
        layout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        layout.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 91));
        for (int i = 0; i < 4; i++) layout.RowStyles.Add(new RowStyle(SizeType.Percent, 25));
        Controls.Add(layout);
        name = new TextBox { Dock = DockStyle.Fill, AccessibleName = "Nom du projet" };
        type = new ComboBox { Dock = DockStyle.Fill, DropDownStyle = ComboBoxStyle.DropDownList, AccessibleName = "Type de projet" };
        type.Items.AddRange(ProjectStarter.Types);
        type.SelectedItem = "Projet libre";
        parent = new TextBox { Text = defaultParent, Dock = DockStyle.Fill, AccessibleName = "Dossier parent" };
        layout.Controls.Add(new Label { Text = "Nom", AutoSize = true }, 0, 0);
        layout.Controls.Add(new Label { Text = "Type", AutoSize = true }, 0, 1);
        layout.Controls.Add(new Label { Text = "Dossier parent", AutoSize = true }, 0, 2);
        layout.Controls.Add(name, 1, 0); layout.SetColumnSpan(name, 2);
        layout.Controls.Add(type, 1, 1); layout.SetColumnSpan(type, 2);
        layout.Controls.Add(parent, 1, 2);
        var browse = new Button { Text = "Parcourir", Width = 85 };
        browse.Click += delegate {
            using (var picker = new FolderBrowserDialog { SelectedPath = parent.Text, ShowNewFolderButton = true })
                if (picker.ShowDialog(this) == DialogResult.OK) parent.Text = picker.SelectedPath;
        };
        layout.Controls.Add(browse, 2, 2);
        var create = new Button { Text = "Créer", BackColor = Color.FromArgb(95, 246, 214), ForeColor = Color.Black, Width = 85 };
        create.Click += delegate {
            try {
                ProjectPath = ProjectStarter.Create(parent.Text, name.Text, type.SelectedIndex);
                DialogResult = DialogResult.OK;
            } catch (Exception error) { MessageBox.Show(this, error.Message, "Créer un projet"); }
        };
        layout.Controls.Add(create, 2, 3);
        AcceptButton = create;
    }
}
