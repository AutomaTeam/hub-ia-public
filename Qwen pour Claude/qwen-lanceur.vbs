' Ouvre le HUB IA (qwen-lanceur.ps1) sans fenetre noire.
' Un dossier glisse sur le raccourci arrive ici en argument et devient le projet actif.
' -Reduit (raccourci du dossier Demarrage de Windows) : le hub demarre dans la zone de notification.
Set sh = CreateObject("WScript.Shell")
dossierScript = CreateObject("Scripting.FileSystemObject").GetParentFolderName(WScript.ScriptFullName)
cmd = "powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File """ & dossierScript & "\qwen-lanceur.ps1"""
For Each a In WScript.Arguments
  If LCase(a) = "-reduit" Then
    cmd = cmd & " -Reduit"
  Else
    cmd = cmd & " -Dossier """ & a & """"
  End If
Next
sh.Run cmd, 0, False
