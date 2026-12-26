using System;
using System.Diagnostics;
using System.IO;
using System.Text.RegularExpressions;
using System.Threading;

static class UnrealCampaign
{
    internal static void Check(string answer,string work,string project,Campaign.Result result,CancellationToken token)
    {
        string header=Regex.Replace(answer.Trim(),@"(?s)^\x60{3}[^\r\n]*\r?\n(.*?)\r?\n?\x60{3}$","$1");
        string source=Regex.Replace(header,@"/\*[\s\S]*?\*/|//[^\r\n]*"," ");
        string[] requirements={@"(?m)^\s*#\s*include\s*""DoorActor\.generated\.h""",
            @"\bUCLASS\s*\([^)]*\)\s*class\s+(?:\w+_API\s+)?ADoorActor\s*(?:final\s*)?:\s*public\s+AActor\b",
            @"\bGENERATED_BODY\s*\(\s*\)",@"\bUPROPERTY\s*\([^)]*\bVisibleAnywhere\b[^)]*\)\s*(?:class\s+)?(?:UStaticMeshComponent\s*\*|TObjectPtr\s*<\s*UStaticMeshComponent\s*>)\s*\w+\s*;",
            @"\bUFUNCTION\s*\([^)]*\bBlueprintCallable\b[^)]*\)\s*(?:virtual\s+)?void\s+OpenDoor\s*\("};
        foreach(string rule in requirements)if(!Regex.IsMatch(source,rule)){
            result.Outcome="Échec";result.Notes="Déclarations Unreal demandées absentes ou incomplètes.";return;
        }
        token.ThrowIfCancellationRequested();
        var setup=UnrealSetup.Detect(project);
        if(setup.BuildScript==null || !setup.Compiler || !setup.Sdk){
            result.Outcome="Partiel";result.Notes="Structure reconnue. Compilation indisponible sur cette configuration.";return;
        }
        string root=Path.Combine(work,"ue-"+Guid.NewGuid().ToString("N"));
        string module=Path.Combine(root,"Source","AtelierProbe");
        Directory.CreateDirectory(module);
        string descriptor=Path.Combine(root,"AtelierProbe.uproject");
        File.WriteAllText(descriptor,"{\"FileVersion\":3,\"Modules\":[{\"Name\":\"AtelierProbe\",\"Type\":\"Runtime\",\"LoadingPhase\":\"Default\"}]}");
        File.WriteAllText(Path.Combine(root,"Source","AtelierProbeEditor.Target.cs"),"using UnrealBuildTool; public class AtelierProbeEditorTarget : TargetRules { public AtelierProbeEditorTarget(TargetInfo t):base(t){Type=TargetType.Editor;DefaultBuildSettings=BuildSettingsVersion.Latest;ExtraModuleNames.Add(\"AtelierProbe\");}}");
        File.WriteAllText(Path.Combine(module,"AtelierProbe.Build.cs"),"using UnrealBuildTool; public class AtelierProbe : ModuleRules {public AtelierProbe(ReadOnlyTargetRules t):base(t){PublicDependencyModuleNames.AddRange(new[]{\"Core\",\"CoreUObject\",\"Engine\"});}}");
        File.WriteAllText(Path.Combine(module,"DoorActor.h"),header);
        string unit=Path.Combine(module,"DoorActor.cpp");
        File.WriteAllText(unit,"#include \"DoorActor.h\"\nstatic_assert(sizeof(ADoorActor)>0, \"Missing actor\");\n");
        var start=new ProcessStartInfo(Environment.GetEnvironmentVariable("ComSpec"),
            "/d /v:off /s /c \"\"%ATELIER_BUILD%\" AtelierProbeEditor Win64 Development -Project=\"%ATELIER_PROJECT%\" -SingleFile=\"%ATELIER_UNIT%\" -NoHotReloadFromIDE -NoUBTMakefiles\""){
            WorkingDirectory=root,UseShellExecute=false,CreateNoWindow=true,RedirectStandardOutput=true,RedirectStandardError=true};
        start.EnvironmentVariables["ATELIER_BUILD"]=setup.BuildScript;
        start.EnvironmentVariables["ATELIER_PROJECT"]=descriptor;
        start.EnvironmentVariables["ATELIER_UNIT"]=unit;
        var build=AgentEngine.Capture(start,token,420);
        result.Outcome=build.Code==0?"OK":build.Code==-1?"Erreur":"Échec";
        result.Notes=build.Code==0?"En-tête compilé avec UnrealBuildTool.":AgentEngine.Clip(build.Output,2000);
    }
}
