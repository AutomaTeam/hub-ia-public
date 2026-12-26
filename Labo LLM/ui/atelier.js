"use strict";
const $=id=>document.getElementById(id);
const query=new URLSearchParams(location.search);
const native=window===parent && window.chrome?.webview;
const notify=(type,data={})=>{
  const msg={type,...data};
  if(native)native.postMessage(JSON.stringify(msg));
  else if(window!==parent)parent.postMessage(msg,location.origin);
};
let actual=false, project, mobile=false, frame, busy=false, waiting=false, prior, dirty=false;
const width=()=>mobile?390:1280, height=()=>mobile?844:800;
function note(msg,error=false){$("status").textContent=msg;$("status").classList.toggle("err",error)}
function update(){
  for(const id of ["fix","check","reload","scale","forget"])$(id).disabled=busy||waiting||!project?.preview;
  for(const id of ["desktop","mobile","url","save"])$(id).disabled=busy||waiting||!project;
  $("address").querySelector("button").disabled=busy||waiting||!project;
}
async function run(fn){
  if(busy)return;
  busy=true;update();
  try{await fn()}catch(e){note(e.message,true)}
  finally{busy=false;update()}
}
async function api(path,body){
  const res=await fetch("/api/workspace"+path,body?{method:"POST",headers:{"Content-Type":"application/json"},body:JSON.stringify(body)}:{cache:"no-store"});
  const data=await res.json();
  if(!res.ok||data.error)throw Error(data.error||"Opération impossible");
  return data;
}
async function save(fields){
  const result=await api("",{id:project.id,rev:project.rev,...fields});
  project.rev=result.rev;
}
function tab(memory){
  $("memory").hidden=!memory;
  $("preview").hidden=memory;
  $("tabPreview").setAttribute("aria-pressed",String(!memory));
  $("tabMemory").setAttribute("aria-pressed",String(memory));
  if(!memory){if(!frame&&project?.preview)display();fit()}
}
function fit(){
  if(!frame)return;
  const w=$("stage").clientWidth,h=$("stage").clientHeight;
  const scale=actual?1:Math.min(w/width(),h/height(),1);
  $("stage").style.overflow=actual?"auto":"hidden";
  frame.width=width();frame.height=height();
  frame.style.transform="translateX("+Math.max(0,Math.round((w-width()*scale)/2))+"px) scale("+scale+")";
}
new ResizeObserver(fit).observe($("stage"));
function local(url){
  const u=new URL(url);
  if(u.protocol!=="http:"||!["localhost","127.0.0.1"].includes(u.hostname)||u.username||u.password||u.search||+u.port<1024||[+location.port,8765,8080,8091].includes(+u.port))throw Error("Indique l’adresse HTTP locale de ton projet avec son port, sans paramètres.");
}
function display(){
  if(!project?.preview)return;
  local(project.preview);
  frame?.remove();
  frame=document.createElement("iframe");
  frame.setAttribute("sandbox","allow-scripts allow-same-origin");
  frame.referrerPolicy="no-referrer";
  frame.title="Page du projet en direct";
  frame.src=project.preview;
  $("empty").hidden=true;
  $("stage").append(frame);
  fit();
}
function reset(){prior=null;$("report").hidden=true;note("")}
function size(value){
  mobile=value;
  $("desktop").setAttribute("aria-pressed",String(!mobile));
  $("mobile").setAttribute("aria-pressed",String(mobile));
  $("size").textContent=width()+" × "+height();
  reset();fit();
}
function photo(label,src){
  const b=document.createElement("button"),img=new Image();
  b.textContent=label;img.src="data:image/png;base64,"+src;img.alt=label;
  b.prepend(img);
  b.onclick=()=>{$("zoom").querySelector("img").src=img.src;$("zoom").showModal()};
  $("photos").append(b);
}
async function audit(after=false){
  if($("url").value.trim()!==project.preview)throw Error("Clique sur Afficher pour charger cette adresse.");
  note(after?"Contrôle après correction…":"Mesure de la mise en page…");
  const report=await api("/audit",{id:project.id,url:project.preview,mobile});
  const issues=report.metrics.issues;
  $("photos").replaceChildren();$("issues").replaceChildren();
  $("report").hidden=false;$("report").open=true;
  const compare=after&&prior;
  $("report").querySelector("summary").textContent=compare?
    "Points à vérifier · "+prior.metrics.issues.length+" → "+issues.length:
    issues.length+" point"+(issues.length===1?"":"s")+" à vérifier";
  if(compare)photo("Avant",prior.png);
  photo(compare?"Après":"Capture",report.png);
  for(const i of issues){
    const li=document.createElement("li");
    li.textContent=i.type+" · "+i.element+(i.px?" · "+i.px+" px":"");
    $("issues").append(li);
  }
  prior=report;
  note(issues.length?"Mesures indicatives, à confirmer visuellement.":"Aucun défaut mesuré par les contrôles automatiques.");
}
$("address").onsubmit=e=>{
  e.preventDefault();
  run(async()=>{
    const preview=$("url").value.trim();local(preview);
    if(project.preview!==preview)await save({op:"preview",preview});
    project.preview=preview;$("url").value=preview;
    reset();display();note("Adresse enregistrée pour ce projet.");
  });
};
$("tabPreview").onclick=()=>tab(false);$("tabMemory").onclick=()=>tab(true);
$("desktop").onclick=()=>size(false);$("mobile").onclick=()=>size(true);
$("scale").onclick=()=>{actual=!actual;$("scale").textContent=actual?"Adapter":"100 %";fit()};
$("forget").onclick=()=>run(async()=>{
  await save({op:"preview",preview:""});
  project.preview="";$("url").value="";frame?.remove();frame=null;
  $("empty").hidden=false;reset();note("Adresse supprimée du projet.");
});
$("reload").onclick=()=>{reset();display()};
$("check").onclick=()=>run(()=>audit());
$("fix").onclick=()=>run(async()=>{
  await audit();
  waiting=true;
  note("Correction en cours · vérifie les demandes d’autorisation dans le fil.");
  notify("correct",{url:project.preview,mobile});
});
$("zoomClose").onclick=()=>$("zoom").close();
$("real").onclick=()=>{$("real").textContent=$("zoom").querySelector("img").classList.toggle("full")?"Adapter":"100 %"};
$("close").onclick=()=>{
  if(dirty&&!confirm("Fermer sans enregistrer la mémoire ?"))return;
  notify("close");
};
function count(){$("count").textContent=$("facts").value.length+" / 4000"}
$("facts").oninput=()=>{dirty=true;count()};$("enabled").onchange=()=>{dirty=true};
$("save").onclick=()=>run(async()=>{
  await save({op:"memory",memory:$("facts").value,remember:$("enabled").checked});
  dirty=false;note("Mémoire enregistrée. Elle sera mise à jour au prochain envoi.");
});
function receive(msg){
  if(msg.type==="tab")tab(msg.mode==="memory");
  if(msg.type==="refresh"&&project&&!dirty){
    run(async()=>{
      const next=(await api("")).projects.find(p=>p.id===project.id);
      if(next){project=next;$("facts").value=next.memory||"";$("enabled").checked=!!next.remember;count()}
    });
  }
  if(msg.type==="seed"&&project){
    tab(true);
    const text=[$("facts").value,msg.text].filter(Boolean).join("\n\n");
    if(text.length>4000){note("Mémoire trop longue. Réduis le texte avant de l’enregistrer.",true)}
    $("facts").value=text;$("enabled").checked=true;dirty=true;count();
  }
  if(msg.type==="error"){waiting=false;update();note(msg.error,true)}
  if(msg.type==="finished"&&(!busy||waiting)){
    display();
    if(waiting){waiting=false;run(()=>audit(true))}
  }
}
if(native)native.addEventListener("message",e=>receive(e.data));
else window.addEventListener("message",e=>{if(e.source===parent&&e.origin===location.origin)receive(e.data)});
tab(query.get("mode")==="memory");
run(async()=>{
  const data=await api("");
  project=data.projects.find(p=>p.id===query.get("id"));
  if(!project)throw Error("Projet introuvable. Actualise le Hub.");
  $("project").textContent=project.nom;
  $("facts").value=project.memory||"";$("enabled").checked=!!project.remember;count();
  $("url").value=project.preview||"";
  if(!data.local){tab(true);$("tabPreview").hidden=true;note("L’aperçu en direct est disponible sur le PC du Hub.")}
  else if(project.preview&&!$("preview").hidden)display();
  notify("ready");
});
