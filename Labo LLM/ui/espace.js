"use strict";
// L'identifiant de projet reste stable quand la liste des dossiers récents change.
const Workspace = (() => {
  const states = {todo:"À faire", doing:"En cours", done:"Terminé"};
  const labels = {dashboard:"Tableau de bord",catalog:"Catalogue",local:"Mes modèles",downloads:"Téléchargements",
    tests:"Lancer des tests",queue:"File d’attente",results:"Résultats",compare:"Comparer",suites:"Suites de tests",playground:"Bac à sable"};
  const colors = ["glace","menthe","ambre","lilas","corail"].map(c => `var(--c-${c})`);
  const group = k => embedded && k === "settings" ? "labo" : k === "conv" ? "discussions" : ["model","run",...Object.keys(labels)].includes(k) ? "labo" : k;
  const status = p => p.tasks.filter(t => t.state==="done").length;
  const progress = p => p.tasks.length ? Math.round(100*status(p)/p.tasks.length) : 0;
  const tint = p => colors[parseInt(p.id.slice(0,3),16)%colors.length];
  const mark = p => `<span class="ws-mark" style="--project:${tint(p)}">${icon("projects")}</span>`;
  const day = () => { const d = new Date(); return new Date(+d-d.getTimezoneOffset()*60000).toISOString().slice(0,10); };
  const date = ts => new Date(ts*1000).toLocaleString("fr-FR",{day:"numeric",month:"short",hour:"2-digit",minute:"2-digit"});
  const overdue = t => t.state!=="done" && t.due && t.due<day();
  const when = t => !t.due ? "" : `<span class="ws-due ${overdue(t)?"late":""}">${icon("calendar")}${t.due===day()?"Aujourd’hui":new Date(t.due+"T12:00").toLocaleDateString("fr-FR",{day:"numeric",month:"short",year:t.due.slice(0,4)!==day().slice(0,4)?"numeric":undefined})}</span>`;
  let projects = [], local = false, parent = "", active = null, loading = null;
  let busy = false;
  function nav() {
    $("#nav").innerHTML = MAIN_NAV.map(([id,,name]) => `<a href="#/${id}" data-p="${id}"><span class="ic">${icon(id)}</span>${name}<span class="badge" id="b-${id}" hidden></span></a>`).join("")+'<div id="ws-links"></div>';
    load().catch(()=>{});
  }
  function links() {
    const area = $("#ws-links");
    if (!area) return;
    let html;
    if (group(currentPage)==="labo") {
      const current = ({model:"catalog",run:"results"})[currentPage]||currentPage;
      html = (embedded ? '<a class="ws-sub" href="#/labo">'+icon("labo")+'Accueil</a>' : "") + LAB_NAV.map(([id,title]) => id==="sep" ? `<div class="sep">${title}</div>` :
        `<a class="ws-sub ${current===id?"on":""}" href="#/${id}">${icon(id)}${labels[id]}<span class="badge" id="b-${id}" style="display:none"></span></a>`).join("");
    } else {
      html = '<div class="sep">Mes projets</div>'+projects.map(p=>`<a class="ws-sub ${currentPage==="projects" && active?.id===p.id?"on":""}" href="#/projects/${p.id}" title="${esc(p.dossier)}">${mark(p)}<span>${esc(p.nom)}</span>${p.pinned?icon("pin"):""}</a>`).join("")+
        (local ? '<button id="ws-add-side" class="ghost">'+icon("plus")+'Ajouter un projet</button>' : "");
    }
    if (area._last !== html) {
      const link = area.contains(document.activeElement) && document.activeElement.getAttribute("href");
      setHTML(area,html);
      if (link) $$("a",area).find(a=>a.getAttribute("href")===link)?.focus({preventScroll:true});
      if ($("#ws-add-side")) $("#ws-add-side").onclick=()=>addProject().catch(fail);
    }
  }
  function section(page) {
    const id = group(page);
    document.body.dataset.section=id;
    document.body.classList.toggle('ws-lab-home',page==='labo');
    $$("#nav [data-p]").forEach(a=>a.classList.toggle("on",a.dataset.p===id));
    links();
    if (!compact.matches) $("#ws-links .on")?.scrollIntoView({block:"nearest",inline:"nearest"});
    if (hubWindow && ["projects","suivi","labo","discussions"].includes(id)) hubWindow.postMessage("section:"+id);
  }
  // Les pages statiques peuvent être mises à jour avant le service du PC.
  let legacy=false, firstId="";
  const cacheKey=p=>"hub.suivi."+p.dossier.toLowerCase();
  async function readWorkspace(){
    let result;
    try { result=await api.get("/workspace"); }
    catch(e) {
      if(e.message!=="route inconnue")throw e;
      const {projets}=await api.get("/conv/projects");
      legacy=true;
      return {local:false,parent:"",projects:projets.map(p=>{
        let stored={};
        try { stored=JSON.parse(localStorage.getItem(cacheKey(p))||"{}"); } catch { /* consultation sans stockage */ }
        let hash=0; for(const c of p.dossier.toLowerCase())hash=(Math.imul(hash,31)+c.charCodeAt(0))>>>0;
        return {...p,id:hash.toString(16),total:p.convs.length,rev:0,tasks:[],notes:"",goal:"",pinned:false,...stored};
      })};
    }
    legacy=false;
    for(const p of result.projects){
      const key=cacheKey(p);
      let text;
      try { text=localStorage.getItem(key); } catch { continue; }
      if(!text)continue;
      if(p.rev){p.pending=true;continue;}
      try{
        await api.post("/workspace",{...JSON.parse(text),op:"import",id:p.id,rev:0});
        localStorage.removeItem(key);
        result.refresh=true;
      }catch{p.pending=true;}
    }
    if(result.refresh)return api.get("/workspace");
    return result;
  }
  function saveLocal(p, fields) {
    const {rev,tasks,goal,notes,pinned}=p;
    const value={rev:rev+1,tasks:tasks.slice(),goal,notes,pinned};
    const key=cacheKey(p);
    if((JSON.parse(localStorage.getItem(key)||"{}").rev||0)!==rev)throw Error("Actualise la page avant de modifier ce projet.");
    if(fields.op==="edit")Object.assign(value,{goal:fields.goal,notes:fields.notes});
    if(fields.op==="pin")value.pinned=!pinned;
    if(fields.op==="remove")value.tasks=tasks.filter(t=>t.id!==fields.taskId);
    if(fields.op==="task"){
      const id=fields.taskId||Date.now().toString(16);
      const item={...fields.task,id};
      if(!item.title.trim())throw Error("Saisis une tâche.");
      value.tasks=fields.taskId?tasks.map(t=>t.id===id?item:t):tasks.concat(item);
    }
    localStorage.setItem(key,JSON.stringify(value));
  }
  async function load() {
    if (!loading) loading = readWorkspace().then(d=>{
      firstId=d.projects[0]?.id;
      local=d.local; parent=d.parent;
      projects=d.projects.sort((a,b)=>Number(b.pinned)-Number(a.pinned));
      active=projects.find(p=>p.id===(active?.id||store.get("project","")))||projects[0];
      links();
    }).finally(()=>{loading=null;});
    return loading;
  }
  const find = () => projects.flatMap(p=>[
    {id:"projects",title:p.nom,sub:"Projet",route:"projects/"+p.id},
    ...p.tasks.map(t=>({id:"suivi",title:t.title,sub:p.nom+" · "+states[t.state],route:"suivi/"+p.id+"/"+t.id})),
    ...p.convs.map(c=>({id:"conv",title:c.titre,sub:p.nom,route:"discussions/"+p.id+"/"+encodeURIComponent(c.id)}))
  ]);
  const top = (title,sub,right="") => `<header class="ws-top"><div><h1>${title}</h1><p>${sub}</p></div><div class="ws-actions">${right}</div></header>`;
  const action = (id,title,ic="plus",cls="primary")=>`<button class="${cls}" data-act="${id}">${icon(ic)}${title}</button>`;
  const select = (id,all=false,dialog=false)=>`<select aria-label="Projet" ${dialog?"":'id="ws-select"'}>${all?'<option value="">Tous les projets</option>':""}${projects.map(p=>`<option value="${p.id}" ${p.id===id?"selected":""}>${esc(p.nom)}</option>`).join("")}</select>`;
  const projectLink = p=>`<a class="ws-project-link" href="#/projects/${p.id}">${mark(p)}${esc(p.nom)}</a>`;
  const input = (label,name,value="",max=180)=>`<label>${label}<input type="text" name="${name}" maxlength="${max}" value="${esc(value)}" required></label>`;
  function form(title,body,save,submit="Enregistrer",extra) {
    const dialog=h(`<dialog class="modal-bg" aria-label="${esc(title)}"><form class="modal ws-form"><h2>${esc(title)}</h2>${body}
      <p class="ws-error" role="alert"></p><footer>${extra?'<button type="button" class="danger" data-delete>Supprimer</button>':""}
      <button type="button" class="ghost" data-cancel>Annuler</button><button class="primary" type="submit">${submit}</button></footer></form></dialog>`);
    document.body.append(dialog);
    dialog.onclose=()=>dialog.remove();
    $("[data-cancel]",dialog).onclick=()=>dialog.close();
    const run=async fn=>{
      const buttons=$$("button",dialog);
      buttons.forEach(b=>b.disabled=true);
      try { if(await fn()!==false) dialog.close(); }
      catch(e) { $(".ws-error",dialog).textContent=e.message; }
      finally { buttons.forEach(b=>b.disabled=false); }
    };
    if (extra) $("[data-delete]",dialog).onclick=()=>run(extra);
    $("form",dialog).onsubmit=e=>{e.preventDefault(); const values=Object.fromEntries(new FormData(e.target)); run(()=>save(values));};
    dialog.showModal();
    return dialog;
  }
  async function addProject() {
    const dlg=form("Ajouter un projet",`<label>Emplacement<select name="mode"><option value="create">Nouveau dossier</option><option value="existing">Dossier existant</option></select></label>
      <label><span id="ws-folder-label">Nom du projet</span><input type="text" name="folder" required maxlength="400" autocomplete="off"></label>
      <small id="ws-path"></small>`,async d=>{
        const out=await api.post("/workspace",{op:"add",folder:d.folder,create:d.mode==="create"});
        await load();
        const link="#/projects/"+out.id;
        if(location.hash===link) render(); else go(link);
      },"Ajouter");
    const mode=$("select",dlg);
    mode.onchange=()=>{
      const create=mode.value==="create";
      $("#ws-folder-label",dlg).textContent=create?"Nom du projet":"Chemin complet du dossier";
      $("#ws-path",dlg).textContent=create?"Le dossier sera créé dans "+parent:"Les fichiers existants resteront inchangés.";
    };
    mode.onchange();
  }
  async function save(p,fields) {
    if(busy) throw Error("Une modification est déjà en cours.");
    busy=true;
    try {
      if(legacy)saveLocal(p,fields);
      else await api.post("/workspace",{...fields,id:p.id,rev:p.rev});
      if(currentPage==="conv" && $("#cv-fil")) {
        await load();
        $(".cv-atelier")?.contentWindow?.postMessage({type:"refresh"},location.origin);
        toast(fields.op==="memory"?"Mémoire du projet enregistrée.":"Tâche enregistrée dans le suivi.","good");
      } else await render();
    } finally {busy=false;}
  }
  function editMemory(p,extra="") {
    const text=[p.memory,extra].filter(Boolean).join("\n\n");
    form("Mémoire · "+p.nom,`<label><span><input type="checkbox" name="remember" ${p.remember||extra?"checked":""}> Partager les repères (Qwen par défaut)</span></label>
      <label>Décisions, préférences et conventions<textarea name="memory" maxlength="4000" rows="8" placeholder="Ex. Utiliser les composants existants, conserver les raccourcis…">${esc(text)}</textarea></label>
      <small>Au prochain message, le modèle recevra ces repères, l’objectif, les tâches prioritaires et l’adresse locale. Les notes privées restent séparées. Les messages déjà envoyés restent dans leur fil.</small>`,
      d=>save(p,{op:"memory",memory:d.memory,remember:!!d.remember}));
  }
  async function chatProject(folder) {
    await load();
    const p=projects.find(x=>x.dossier.toLowerCase()===folder.toLowerCase());
    if(!p)throw Error("Ajoute le dossier dans Projets pour activer la mémoire et l’aperçu.");
    return p;
  }
  function editProject(p) {
    form(p.nom,`<label>Objectif<textarea name="goal" maxlength="300" rows="2" placeholder="Quel résultat veux-tu obtenir ?">${esc(p.goal)}</textarea></label>
      <label>Notes<textarea name="notes" maxlength="5000" rows="6" placeholder="Décisions, points à vérifier, liens…">${esc(p.notes)}</textarea></label>`,
      d=>save(p,{op:"edit",...d}));
  }
  function editTask(p,t,state="todo",session=t?.session||"") {
    const dlg=form(t?"Modifier la tâche":"Nouvelle tâche",
      `<label>Projet${select(p.id,false,true)}</label>${input("Tâche","title",t?.title)}
      <label>Discussion liée<select name="session"></select></label>
      <div class="ws-pair"><label>État<select name="state">${Object.entries(states).map(([k,v])=>`<option value="${k}" ${(t?.state||state)===k?"selected":""}>${v}</option>`).join("")}</select></label>
      <label>Échéance<input type="date" name="due" value="${esc(t?.due||"")}"></label></div>
      <label class="ws-priority"><input type="checkbox" name="important" ${t?.important?"checked":""}> Prioritaire</label>`,
      d=>save(t?p:projects.find(x=>x.id===$("select",dlg).value),{op:"task",taskId:t?.id,task:{...d,important:!!d.important}}),
      t?"Enregistrer":"Ajouter la tâche", t?async()=>{
        if (!await confirmDlg("Supprimer cette tâche ?",esc(t.title),"Supprimer",true)) return false;
        return save(p,{op:"remove",taskId:t.id});
      }:null);
    const folder=$("select",dlg), link=$("select[name=session]",dlg);
    function options(project,selected=""){
      link.replaceChildren(new Option("Aucune", ""));
      for(const c of project.convs)link.add(new Option(c.titre||"Sans titre",c.id));
      if(selected&&!project.convs.some(c=>c.id===selected))link.add(new Option("Discussion associée",selected));
      link.value=selected;
    }
    options(p,session);
    folder.disabled=!!t;
    folder.onchange=()=>options(projects.find(x=>x.id===folder.value),folder.value===p.id?session:"");
    $('input[name="title"]',dlg).focus();
  }
  async function taskFromChat(st) {
    await load();
    const p=projects.find(x=>x.dossier.toLowerCase()===st.dossier.toLowerCase());
    if(!p)throw Error("Ajoute le dossier dans Projets pour créer une tâche.");
    editTask(p,null,"todo",st.session||"");
  }
  async function openConversation(p,id) {
    if(busy)return;
    busy=true;
    try {
      const st=await api.get("/conv/state?v=999999999");
      if(id && st.session===id && st.dossier===p.dossier && st.etat==="pret") return go("#/conv");
      if(st.occupe || st.etat==="preparation") throw Error("Une discussion est en cours. Reviens à la discussion active avant de changer.");
      if(CV.draft?.text?.trim() || CV.draft?.images?.length) {
        if(!await confirmDlg("Changer de discussion ?","Le brouillon et les pièces jointes non envoyées seront perdus.","Changer",true))return;
      }
      await api.post("/conv/open",{dossier:p.dossier,id:id||null});
      CV.draft=null;
      store.set("project",p.id); active=p;
      if(currentPage==="conv")render();else go("#/conv");
    } finally { busy=false; }
  }
  function taskRow(p,t,board=false) {
    const chat=t.session && p.convs.find(c=>c.id===t.session);
    return `<article class="ws-task ${t.state}" data-project="${p.id}" data-task="${t.id}" ${board?'draggable="true"':""}>
      <button class="ws-check" data-act="toggle" aria-label="${t.state==="done"?"Rouvrir":"Terminer"} · ${esc(t.title)}">${t.state==="done"?icon("check"):""}</button>
      <button class="ws-task-title" data-act="edit">${esc(t.title)}</button>
      <div class="ws-meta">${board?projectLink(p):`<span>${states[t.state]}</span>`}${t.important?'<b>Prioritaire</b>':""}${when(t)}
        ${chat?`<a class="ws-from" href="#/discussions/${p.id}/${encodeURIComponent(chat.id)}" title="${esc(chat.titre)}">${icon("conv")}Discussion liée</a>`:""}</div>
      ${board?`<select aria-label="État de la tâche ${esc(t.title)}" data-move>${Object.entries(states).map(([k,v])=>`<option value="${k}" ${k===t.state?"selected":""}>${v}</option>`).join("")}</select>`:""}</article>`;
  }
  function conversation(p,c,show=false) {
    return `<div class="ws-conv-row"><button data-act="open" class="ws-chat" data-project="${p.id}" data-session="${esc(c.id)}">
      ${show?mark(p):icon("conv")}<span><strong>${esc(c.titre||"Sans titre")}</strong></span><time>${show?esc(p.nom)+" · ":""}${date(c.quand)}</time></button>
      <button class="ghost ws-plan" data-act="plan" data-project="${p.id}" data-chat="${esc(c.id)}" aria-label="Créer une tâche depuis cette discussion" title="Créer une tâche liée à cette discussion">${icon("plus")} Tâche</button></div>`;
  }
  const ordered = tasks=>tasks.slice().sort((a,b)=>Number(b.important)-Number(a.important)||(a.due||"9999").localeCompare(b.due||"9999"));
  const blank = (label)=>`<div class="ws-blank">${label}</div>`;
  const search = text=>`<div class="ws-search">${icon("catalog")}<input type="search" id="ws-query" aria-label="${text}" placeholder="${text}"></div>`;
  function bind(el,p) {
    const get = target=>projects.find(x=>x.id===target.closest("[data-project]")?.dataset.project)||p;
    const task = target=>get(target)?.tasks.find(x=>x.id===target.closest("[data-task]")?.dataset.task);
    const move=(target,state)=>save(get(target),{op:"task",taskId:task(target).id,task:{...task(target),state}}).catch(e=>{fail(e);render();});
    el.onclick=async e=>{
      const b=e.target.closest("[data-act]"); if(!b)return;
      const item=get(b);
      try {
        switch(b.dataset.act) {
          case "add": return addProject();
          case "new": return await openConversation(item);
          case "open": return await openConversation(item,b.dataset.session);
          case "plan": return editTask(item,null,"todo",b.dataset.chat);
          case "pin": return await save(item,{op:"pin"});
          case "goal": return editProject(item);
          case "memory": return editMemory(item);
          case "task": return editTask(item,null,b.dataset.state);
          case "edit": return editTask(item,task(b));
          case "toggle": return move(b,task(b).state==="done"?"todo":"done");
        }
      } catch(err){fail(err);}
    };
    el.onchange=e=>{
      if(e.target.matches("[data-move]")) move(e.target,e.target.value);
      if(e.target.id==="ws-select") go("#/"+(currentPage==="conv"?"discussions":currentPage)+"/"+e.target.value);
    };
    let drag;
    el.ondragstart=e=>{drag=e.target.closest("[data-task]");if(drag){e.dataTransfer.effectAllowed="move";e.dataTransfer.setData("text/plain",drag.dataset.task);}};
    el.ondragover=e=>{if(drag&&e.target.closest("[data-lane]"))e.preventDefault();};
    el.ondrop=e=>{const lane=e.target.closest("[data-lane]");if(drag&&lane){e.preventDefault();if(task(drag).state!==lane.dataset.lane)move(drag,lane.dataset.lane);} drag=null;};
    el.ondragend=()=>drag=null;
  }
  function shell(el,content,p) {
    el.classList.add("workspace");
    el.innerHTML=content;
    if(p && legacy) el.insertAdjacentHTML("beforeend",'<p class="ws-info">Suivi enregistré dans ce navigateur jusqu’au prochain démarrage du Labo. Pour ajouter un dossier, utilise Discussions sur Windows.</p>');
    if(p && p.pending){
      const a=h('<a class="ws-info" download="suivi-local.json">Une version locale distincte a été conservée. Télécharger cette version</a>');
      a.href="data:application/json;charset=utf-8,"+encodeURIComponent(localStorage.getItem(cacheKey(p)));
      el.prepend(a);
    }
    bind(el,p);
  }
  const choose=(el,ids)=>{
    if(!projects.length) {
      shell(el,top("Projets","Associe une discussion et son suivi à un dossier.",local?action("add","Ajouter un projet"):"")+blank("Choisis un dossier sur le PC pour commencer."));
      return null;
    }
    const p=projects.find(x=>x.id===(ids[0]==="active"?firstId:ids[0]));
    if(p){ active=p; store.set("project",p.id); }
    links();
    return p||active;
  };
  PAGES.projects=async (el,ids=[])=>{
    await load(); if(!el.isConnected)return;
    const p=choose(el,ids); if(!p)return;
    const next=ordered(p.tasks.filter(t=>t.state!=="done"));
    const percent=progress(p);
    shell(el,top("Projets",projects.length+" projet"+(projects.length>1?"s":"")+" dans ton espace",
        select(p.id)+(local?action("add","Ajouter","plus",""):""))+
      `<section class="ws-hero" style="--project:${tint(p)}">
        <div class="ws-id">${mark(p)}<div><h2>${esc(p.nom)}</h2><small>${esc(p.dossier)}</small></div>
        <button data-act="pin" aria-label="${p.pinned?"Désépingler":"Épingler"} le projet" aria-pressed="${p.pinned}" title="${p.pinned?"Désépingler":"Épingler"}">${icon("pin")}</button></div>
        <div class="ws-hero-row"><button data-act="goal" class="ws-goal">${icon("edit")}${esc(p.goal||"Définir l’objectif du projet")}</button>
        ${action("new","Nouvelle discussion")}</div>
        ${!p.tasks.length?`<div class="ws-progress is-empty"><a href="#/discussions/${p.id}">${icon("conv")}${p.total} discussion${p.total===1?"":"s"}</a><a href="#/suivi/${p.id}">${icon("suivi")}Aucune tâche</a></div>`:`<div class="ws-progress"><div><span>Avancement</span><b>${status(p)} / ${p.tasks.length} tâche${p.tasks.length===1?"":"s"}</b></div>
        <progress value="${percent}" max="100" aria-label="Avancement du projet"></progress><strong>${percent} %</strong></div>`}
      </section>
      <div class="ws-split"><section class="ws-box"><header><h2>${icon("conv")}Discussions récentes</h2><a href="#/discussions/${p.id}">Tout voir ${icon("arrow")}</a></header>
        ${p.convs.slice(0,6).map(c=>conversation(p,c)).join("")||blank("Aucune discussion dans ce projet.")}</section>
      <div class="ws-stack"><section class="ws-box"><header><h2>${icon("suivi")}Prochaines tâches</h2><button class="ghost" data-act="task" aria-label="Ajouter une tâche">${icon("plus")} Ajouter</button></header>
        ${next.slice(0,4).map(t=>taskRow(p,t)).join("")||blank(p.tasks.length?"Toutes les tâches sont terminées.":"Ajoute une tâche pour commencer le suivi.")}
        <a class="ws-foot" href="#/suivi/${p.id}">Ouvrir le tableau de suivi ${icon("arrow")}</a></section>
        <details class="ws-box ws-fold" ${p.notes?"open":""}><summary>Notes</summary>
        <p class="ws-notes">${esc(p.notes||"Garde ici tes décisions et les points à vérifier.")}</p>
        <button data-act="goal">Modifier les notes</button></details>
        <details class="ws-box ws-fold"><summary>Mémoire</summary>
        <p class="ws-notes">${p.remember?"Active · Qwen":"Désactivée"}${p.memory?"\n"+esc(p.memory.slice(0,200)):""}</p>
        <button data-act="memory">${p.remember?"Modifier les repères":"Configurer la mémoire"}</button></details></div></div>
        <details class="ws-all ws-fold"><summary>Tous les projets</summary><header class="ws-list-filter">${search("Filtrer par projet ou dossier")}</header><div>${projects.map(x=>`<a href="#/projects/${x.id}" class="ws-brief ${p===x?"selected":""}">${mark(x)}<div><strong>${esc(x.nom)}</strong><small>${x.total} discussion${x.total===1?"":"s"} · ${x.tasks.length?`${status(x)}/${x.tasks.length} tâche${x.tasks.length===1?"":"s"}`:"aucune tâche"}</small></div>${icon("arrow")}</a>`).join("")}</div></details>`,p);
    const q=$("#ws-query",el), cards=$$(".ws-all .ws-brief",el);
    const empty=h('<p class="ws-no-project" hidden role="status">Aucun projet correspondant. Essaie un autre nom ou efface le filtre.</p>');
    $(".ws-all",el).append(empty);
    q.oninput=()=>{
      const key=convNormalize(q.value.trim());
      let visible=0;
      cards.forEach((card,i)=>{
        const x=projects[i];
        card.hidden=!convNormalize(x.nom+" "+x.dossier).includes(key);
        if (!card.hidden) visible++;
      });
      empty.hidden=visible!==0;
    };
  };
  PAGES.discussions=async(el,ids=[])=>{
    const [,state]=await Promise.all([load(),api.get("/conv/state?v=999999999")]); if(!el.isConnected)return;
    const p=choose(el,ids); if(!p)return;
    const rows=projects.filter(x=>!ids[0]||x===p).flatMap(x=>x.convs.map(c=>[x,c])).sort((a,b)=>b[1].quand-a[1].quand);
    shell(el,top("Discussions","Reprends une discussion ou démarre dans un projet.",
       action("new","Nouvelle discussion"))+
      (state.etat!=="arrete"?`<a class="ws-active" href="#/conv"><span class="dot good"></span><strong>${state.occupe?"Réponse en cours":"Discussion ouverte"}</strong><span>${esc(state.nom)} · ${esc(state.titre)}</span>${icon("arrow")}</a>`:"")+
      `<div class="ws-tools">${search("Rechercher par titre ou projet")}${select(ids[0]?p.id:"",true)}</div>
       <section class="ws-box" id="ws-list"></section>`,p);
    if(!ids[0]) $('[data-act="new"]',el).onclick=async e=>{
      e.stopPropagation();
      let selected=p.id;
      if(projects.length>1) selected=await modal({title:"Nouvelle discussion",body:'<label class="ws-pick">Choisir le projet'+select(p.id,false,true)+'</label>',
        buttons:[{label:"Annuler",value:null},{label:"Ouvrir",kind:"primary",value:d=>$("select",d).value}]});
      if(selected)openConversation(projects.find(x=>x.id===selected)).catch(fail);
    };
    const q=$("#ws-query",el);
    const draw=()=>{
      const items=rows.filter(([x,c])=>convNormalize(x.nom+" "+c.titre).includes(convNormalize(q.value.trim())));
      $("#ws-list",el).innerHTML=`<header><h2>${icon("conv")}${items.length} discussion${items.length===1?"":"s"}</h2>${ids[0]?projectLink(p):""}</header>`+
      (items.map(([x,c])=>conversation(x,c,true)).join("")||blank("Aucune discussion à afficher."));
    };
    q.oninput=draw;draw();
    const match=$$("[data-session]",el).find(b=>b.dataset.session===ids[1]);
    if(match){match.classList.add("ws-found");match.focus();}
  };
  PAGES.suivi=async(el,ids=[])=>{
    await load();if(!el.isConnected)return;
    const p=choose(el,ids);if(!p)return;
    const rows=projects.filter(x=>!ids[0]||x===p).flatMap(x=>ordered(x.tasks).map(t=>[x,t]));
    const count=rows.filter(([,t])=>t.state==="done").length;
    shell(el,top("Suivi",rows.length?`${count} tâche${count>1?"s":""} terminée${count>1?"s":""} sur ${rows.length} · ${rows.filter(([,t])=>overdue(t)).length} en retard`:"Organise les tâches de tes projets.",action("task","Nouvelle tâche"))+
      `<div class="ws-tools">${select(ids[0]?p.id:"",true)}${search("Filtrer les tâches")}<label><input id="ws-urgent" type="checkbox"> Prioritaires</label><label><input id="ws-late" type="checkbox"> En retard</label></div>
       <div class="ws-filter-status" hidden><span role="status"></span><button class="ghost" type="button" data-reset>Effacer les filtres</button></div>
       <div class="ws-board"></div>`,p);
    const q=$("#ws-query",el), priority=$("#ws-urgent",el), late=$("#ws-late",el);
    const summary=$(".ws-filter-status",el);
    const draw=()=>{
      const query=convNormalize(q.value.trim());
      const shown=rows.filter(([x,t])=>(!priority.checked||t.important)&&(!late.checked||overdue(t))&&convNormalize(t.title+" "+x.nom).includes(query));
      summary.hidden=!query&&!late.checked&&!priority.checked;
      $("span",summary).textContent=shown.length ? `${shown.length} sur ${rows.length} · Tâches affichées` : "Aucune tâche ne correspond aux filtres.";
      $(".ws-board",el).innerHTML=Object.entries(states).map(([k,v])=>{
        const items=shown.filter(([,t])=>t.state===k);
        return `<section class="ws-lane ${k}" data-lane="${k}"><header><span></span>${v}<b>${items.length}</b><button class="ghost" data-act="task" data-state="${k}" aria-label="Ajouter dans ${v}">${icon("plus")}</button></header>
          ${items.map(([x,t])=>taskRow(x,t,true)).join("")||blank(icon(({todo:"notes",doing:"clock",done:"check"})[k])+"Aucune tâche")}</section>`;
      }).join("");
    };
    q.oninput=priority.onchange=late.onchange=draw;
    $("[data-reset]",summary).onclick=()=>{ q.value="";priority.checked=late.checked=false;draw();q.focus(); };
    draw();
    if(ids[1]==="ajouter" && ids[2]) {
      history.replaceState(null,"","#/suivi/"+p.id);
      if(p.convs.some(c=>c.id===ids[2])) editTask(p,null,"todo",ids[2]);
      else toast("Cette discussion ne figure plus parmi les discussions récentes.");
    }
    const match=$$("[data-task]",el).find(b=>b.dataset.task===ids[1]);
    if(match){match.classList.add("ws-found");$(".ws-task-title",match).focus();}
  };
  PAGES.labo=async el=>{
    const groups=[["Modèles",["local","catalog","downloads"]],["Tests et comparaisons",["tests","queue","results","compare","suites"]],["Expérimentation",["playground","dashboard"]]];
    const tips={local:"Configuration et capacités",catalog:"Trouver un modèle",downloads:"Progression et historique",tests:"Choisir les scénarios",queue:"Suivre les exécutions",results:"Scores et réponses",compare:"Comparer deux résultats",suites:"Gérer les scénarios",playground:"Essayer un modèle",dashboard:"Activité et performances"};
    shell(el,top("Labo","Modèles, campagnes de tests et performances.")+
      '<div id="ws-live"></div><div class="ws-lab">'+groups.map(([name,keys])=>`<section class="ws-box"><header><h2>${icon(keys[0])}${name}</h2></header>
      ${keys.map(k=>`<a href="#/${k}">${icon(k)}<span class="ws-tool-copy">${labels[k]}<small>${tips[k]}</small></span>${icon("arrow")}</a>`).join("")}</section>`).join("")+'</div>');
    onLive(()=>{if(!el.isConnected)return;const c=S.runner.current;
      setHTML($("#ws-live",el),c?`<a class="ws-active" href="#/queue"><span class="dot good"></span>Test en cours · ${esc(c.model)} · ${c.done}/${c.total}${icon("arrow")}</a>`:"");});
  };
  return {nav,section,group,find,taskFromChat,chatProject,editMemory};
})();
