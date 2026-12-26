' Lance le Labo LLM sans fenetre de console (pythonw), puis ouvre sa fenetre.
Set sh = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")
dossier = fso.GetParentFolderName(WScript.ScriptFullName)
' Python embarque par l'installateur du hub (Donnees\Python), sinon Python 3.12 installe, sinon celui du PATH
pyw = fso.GetParentFolderName(dossier) & "\Donn" & ChrW(233) & "es\Python\pythonw.exe"
If Not fso.FileExists(pyw) Then pyw = sh.ExpandEnvironmentStrings("%LOCALAPPDATA%") & "\Programs\Python\Python312\pythonw.exe"
If Not fso.FileExists(pyw) Then pyw = "pythonw.exe"
sh.CurrentDirectory = dossier
sh.Run """" & pyw & """ """ & dossier & "\labo.py""", 0, False
