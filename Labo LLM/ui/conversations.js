"use strict";
/* Les pièces jointes et le brouillon restent dans cette page, jamais sur disque. */
const CV = { timer: null, draft: null, focus: false, resourcesOpen: false };
const convNormalize = text => text.normalize("NFD").replace(/[\u0300-\u036f]/g,"").toLowerCase();
const convCopyIcon = '<svg aria-hidden="true" class="symbol" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8"><rect x="8" y="8" width="12" height="13" rx="2"/><path d="M5 16H4a1 1 0 0 1-1-1V5a2 2 0 0 1 2-2h10a1 1 0 0 1 1 1v1"/></svg>';

async function convCopy(text) {
  try {
    await navigator.clipboard.writeText(text);
  } catch {
    // Safari en HTTP sur Tailscale peut ne pas proposer l’API Clipboard.
    const field = h('<textarea class="cv-clipboard" readonly aria-label="Texte à copier"></textarea>');
    const lastFocus = document.activeElement;
    field.value = text;
    document.body.append(field);
    function select() {
      field.focus({preventScroll:true});
      field.select();
      field.setSelectionRange(0, text.length);
    }
    let copied = false;
    try { select(); copied = document.execCommand("copy"); } catch {}
    field.remove();
    if (!copied) {
      field.className = "cv-manual";
      await modal({title:"Sélectionne le texte puis choisis « Copier »", body:field, onOpen:select});
    }
    if (lastFocus?.isConnected) lastFocus.focus({preventScroll:true});
    if (!copied) return;
  }
  toast("Copié", "good", 1600);
}

// Mettre à jour un message sans refaire ce qui n’a pas changé. Pendant une réponse, le texte déjà
// écrit garde sa sélection et un bloc de code garde son défilement.
function convPatch(old, fresh) {
  let a = old.firstChild, b = fresh.firstChild;
  while (a && b) {
    const nextA = a.nextSibling, nextB = b.nextSibling;
    if (!a.isEqualNode(b)) {
      if (a.nodeType === 1 && b.nodeType === 1 && a.cloneNode().isEqualNode(b.cloneNode())) convPatch(a,b);
      else if (a.nodeType === 3 && b.nodeType === 3 && b.data.startsWith(a.data)) a.appendData(b.data.slice(a.length));
      else a.replaceWith(b);
    }
    a = nextA; b = nextB;
  }
  while (a) { const next = a.nextSibling; a.remove(); a = next; }
  while (b) { const next = b.nextSibling; old.append(b); b = next; }
}

// Une réponse compte une fois, même si le terme revient dans plusieurs blocs de code.
function convSearch(el, fil) {
  const panel = $("#cv-search",el), field = $("#cv-query",el), open = $("#cv-find",el);
  const prev = $("#cv-prev",el), next = $("#cv-next",el), count = $("#cv-count",el);
  let current = null, matches = [], query = "";
  function clearMark() {
    current?.classList.remove("cv-selected");
    const mark = current?.querySelector("mark");
    if (mark) {
      const parent = mark.parentElement;
      mark.replaceWith(mark.textContent);
      parent.normalize();
    }
  }
  function markFirst() {
    const walker = document.createTreeWalker($(".msg",current),NodeFilter.SHOW_TEXT);
    while (walker.nextNode()) {
      const node = walker.currentNode;
      if (node.parentElement.closest("button")) continue;
      const i = convNormalize(node.data).indexOf(query);
      if (i < 0) continue;
      // Retrouver les indices UTF-16 d’origine, y compris les accents décomposés.
      let start = 0, end = 0, pos = 0;
      for (const char of node.data) {
        const part = convNormalize(char);
        if (pos >= i + query.length && part) break;
        if (pos <= i) start = end;
        end += char.length;
        pos += part.length;
      }
      const mark = document.createElement("mark");
      const range = document.createRange();
      range.setStart(node,start);
      range.setEnd(node,end);
      range.surroundContents(mark);
      return mark;
    }
  }
  function show(index, scroll = true) {
    clearMark();
    const length = matches.length;
    current = length ? matches[(index + length) % length] : null;
    prev.disabled = next.disabled = length < 2;
    count.textContent = !query ? "" : length ? `${matches.indexOf(current)+1}/${length}` : "Aucun";
    if (!current) return;
    current.classList.add("cv-selected");
    const hit = markFirst() || current;
    if (scroll) hit.scrollIntoView({block:"center",inline:"nearest"});
  }
  function refresh(changed = false) {
    if (panel.hidden) return;
    query = convNormalize(field.value.trim());
    matches = query ? $$(".msg",fil).filter(m => {
      if (!convNormalize(m.textContent).includes(query)) return false;
      if (!$("button",m)) return true;
      const copy = m.cloneNode(true);
      $$("button",copy).forEach(button => button.remove());
      return convNormalize(copy.textContent).includes(query);
    }).map(m => m.parentElement) : [];
    const index = matches.indexOf(current);
    show(changed || index < 0 ? matches.length-1 : index, changed || index < 0);
  }
  function toggle(visible) {
    panel.hidden = !visible;
    $(".conv-head",el).hidden = visible;
    open.setAttribute("aria-expanded",String(visible));
    if (visible) { field.focus(); refresh(); }
    else {
      clearMark(); current = null; matches = []; field.value = query = "";
      open.focus({preventScroll:true});
    }
  }
  open.onclick = () => toggle(true);
  $("#cv-end-search",el).onclick = () => toggle(false);
  prev.onclick = () => show(matches.indexOf(current)-1);
  next.onclick = () => show(matches.indexOf(current)+1);
  field.oninput = () => refresh(true);
  panel.onkeydown = e => {
    if (e.isComposing) return;
    if (e.key === "Escape") { e.preventDefault(); toggle(false); }
    else if (e.target === field && e.key === "Enter") { e.preventDefault(); (e.shiftKey ? prev : next).click(); }
  };
  return { refresh, active:() => !panel.hidden };
}

PAGES.conv = async (el) => {
  let st = await api.get("/conv/state?v=0");
  if (!el.isConnected) return;
  if (st.etat === "arrete") { CV.draft = null; return PAGES.discussions(el, []); }
  if (!CV.draft || CV.draft.project !== st.dossier || (CV.draft.session && CV.draft.session !== st.session)) {
    CV.draft = {project: st.dossier, session: st.session, text:"", images:[], files:[], sending:false};
  }
  const draft = CV.draft;
  el.innerHTML = `<div class="conv">
    <div class="cv-top">
    <div class="conv-head">
      <div class="cv-identity"><div class="conv-titre" id="cv-titre"></div><div class="small dim" id="cv-sous"></div></div>
      <button id="cv-stop" class="danger" title="Arrêter la réponse" aria-label="Arrêter la réponse" hidden><span></span></button>
      <button id="cv-task" class="ghost" title="Créer une tâche pour ce projet" aria-label="Créer une tâche pour ce projet">${icon("suivi")}</button>
      <button id="cv-find" class="ghost" title="Rechercher dans les messages" aria-label="Rechercher dans les messages" aria-controls="cv-search" aria-expanded="false">${icon("catalog")}</button>
      <button id="cv-close">Fermer</button>
      <button id="cv-focus" aria-label="Masquer la navigation" aria-pressed="false">${icon("expand")}</button></div>
    <div class="cv-workbar"><button id="cv-memory">${icon("notes")}Mémoire</button><button id="cv-live">${icon("expand")}Aperçu en direct</button><button id="cv-modifs" hidden>${icon("edit")}Modifications</button></div>
    <div id="cv-search" role="search" aria-label="Messages de cette conversation" hidden>
      <input id="cv-query" type="search" placeholder="Messages…" aria-label="Chercher dans les messages" autocomplete="off" spellcheck="false">
      <span id="cv-count" role="status" class="num small"></span>
      <button id="cv-prev" class="ghost" aria-label="Message précédent">${icon("up")}</button>
      <button id="cv-next" class="ghost" aria-label="Message suivant">${icon("down")}</button>
      <button id="cv-end-search" class="ghost" aria-label="Fermer la recherche">${icon("close")}</button>
    </div>
    <section class="cv-resources" aria-label="Contexte et ressources du PC">
      <div class="cv-context">
        <div class="cv-context-line"><span>Contexte</span><strong id="cv-ctx">—</strong><span id="cv-context-pct" hidden></span></div>
        <progress id="cv-context-meter" aria-label="Part du contexte utilisée" hidden></progress>
      </div>
      <button id="cv-resource-toggle" type="button" aria-controls="cv-pc-metrics" aria-expanded="${CV.resourcesOpen}">
        Ressources PC ${icon("down")}</button>
      <dl id="cv-pc-metrics" class="cv-pc-metrics">
        <div><dt>RAM</dt><dd id="cv-ram">—</dd></div>
        <div><dt>CPU</dt><dd id="cv-cpu">—</dd></div>
        <div><dt>GPU</dt><dd id="cv-gpu">—</dd></div>
        <div><dt>VRAM</dt><dd id="cv-vram">—</dd></div>
      </dl>
    </section>
    </div>
    <div class="thread"><div class="conv-fil" id="cv-fil" role="log" aria-label="Messages" aria-live="off"></div>
      <button id="cv-bottom" aria-label="Dernier message" hidden>${icon("down")}</button></div>
    <div class="conv-saisie"><div class="cv-status small" id="cv-status" role="status" hidden></div><div id="cv-imgs" class="row" style="gap:6px"></div>
      <div class="row" style="flex-wrap:nowrap;gap:8px;align-items:flex-end">
        <button class="conv-photo" aria-label="Joindre des fichiers">${icon("clip")}</button><input type="file" id="cv-file" multiple hidden>
        <textarea id="cv-in" autocomplete="off" aria-label="Message pour Qwen" rows="1" placeholder="Écris à Qwen…"></textarea>
        <button class="primary" id="cv-send" aria-label="Envoyer">${icon("up")}</button></div>
      <div class="cv-keyboard-hint" aria-hidden="true">Entrée pour envoyer · Maj+Entrée pour une nouvelle ligne</div>
    </div></div>`;
  const fil = $("#cv-fil"), input = $("#cv-in");
  const search = convSearch(el,fil);
  const layout=$(".conv",el);
  let pane, stopMessages, correcting=false;
  // Quitter la page arrête la lecture du fil et l’écoute des messages de l’aperçu.
  CV.leave = () => { clearInterval(CV.timer); closePane(); files.close(); CV.leave = CV.tick = null; };
  const files = modifsPanel(layout, () => st), filesButton = $("#cv-modifs", el);
  const showFiles = (tour, chemin) => { closePane(); files.open(tour, chemin).catch(fail); };   // une seule chose à la fois à droite
  filesButton.onclick = () => files.active() ? files.close() : showFiles(st.modifs - 1);
  fil.addEventListener("click", e => { const b = e.target.closest("[data-mf]"); if (b) showFiles(+b.dataset.mf, b.dataset.path); });
  function notifyPane(msg){pane?.contentWindow?.postMessage(msg,location.origin)}
  function closePane(){
    stopMessages?.abort(); pane?.remove(); pane=null;
    layout.classList.remove("with-atelier");correcting=false;
  }
  async function live(){
    if(pane){notifyPane({type:"tab",mode:"preview"});return}
    const project=await Workspace.chatProject(st.dossier);
    if(!el.isConnected||pane)return;
    files.close();
    pane=document.createElement("iframe");
    pane.className="cv-atelier";pane.title="Aperçu et mémoire du projet";
    pane.src="/atelier.html?id="+encodeURIComponent(project.id);
    stopMessages=new AbortController();
    window.addEventListener("message",async e=>{
      if(!el.isConnected){closePane();return}
      if(e.source!==pane?.contentWindow||e.origin!==location.origin)return;
      const msg=e.data;
      if(msg.type==="close")return closePane();
      if(msg.type!=="correct")return;
      try{
        if(st.etat!=="pret"||st.occupe||correcting||draft.sending||closing)throw Error("Attends la fin de la réponse avant de corriger.");
        if(!st.codeMode)throw Error("Active Outils et Code Mode puis rouvre la discussion.");
        const current=await Workspace.chatProject(st.dossier);
        if(!msg.url||current.preview!==msg.url||current.id!==project.id)throw Error("La page a changé, rouvre l’aperçu.");
        if(!el.isConnected||e.source!==pane?.contentWindow)return;
        if(st.occupe)throw Error("La discussion est occupée.");
        const size=msg.mobile?"390 × 844":"1280 × 800";
        const text="Autocorrection visuelle de "+msg.url+" en "+size+". Utilise mcp__codemode__audit. Vérifie les défauts, corrige uniquement ceux qui sont confirmés dans les fichiers de ce projet, puis refais le même contrôle. Deux passes maximum. Résume les changements et les problèmes restants.";
        correcting=true;
        await api.post("/conv/send",{text,project:project.id});
        tick();
      }catch(err){correcting=false;notifyPane({type:"error",error:err.message})}
    },{signal:stopMessages.signal});
    layout.classList.add("with-atelier");layout.append(pane);
  }
  $("#cv-live",el).onclick=()=>live().catch(fail);
  const remember=text=>Workspace.chatProject(st.dossier).then(p=>Workspace.editMemory(p,text)).catch(fail);
  $("#cv-memory",el).onclick=()=>remember("");
  const focus = $("#cv-focus"), stop = $("#cv-stop"), close = $("#cv-close");
  $("#cv-task").onclick=()=>Workspace.taskFromChat(st).catch(fail);
  const send = $("#cv-send"), jump = $("#cv-bottom"), photos = $("#cv-imgs"), photo = $(".conv-photo",el);
  const status = $("#cv-status"), nearBottom = () => fil.scrollHeight - fil.clientHeight - fil.scrollTop < 48;
  const bottom = () => { fil.scrollTop = fil.scrollHeight; jump.hidden = true; };
  const resourceToggle = $("#cv-resource-toggle", el);
  const contextMeter = $("#cv-context-meter", el);
  const contextPct = $("#cv-context-pct", el);
  const contextCard = $(".cv-context", el);
  resourceToggle.onclick = () => {
    const follow = nearBottom() && !search.active();
    CV.resourcesOpen = !CV.resourcesOpen;
    resourceToggle.setAttribute("aria-expanded", String(CV.resourcesOpen));
    if (follow) bottom();
    else fil.onscroll();
  };
  fil.onscroll = () => {
    jump.hidden = nearBottom();
    if (jump.hidden) jump.classList.remove("cv-unread");
  };
  jump.onclick = bottom;
  focus.onclick = () => {
    const follow = nearBottom();
    const full = CV.focus = $(".conv", el).classList.toggle("focus");
    focus.setAttribute("aria-pressed", String(full));
    focus.setAttribute("aria-label", full ? "Afficher la navigation" : "Masquer la navigation");
    focus.innerHTML = icon(full ? "shrink" : "expand");
    if (follow) bottom();
    else fil.onscroll();
  };
  if (CV.focus) focus.click();
  let converting = false, closing = false, offline = false;
  function enableSend() {
    const unavailable = closing || offline || st.etat === "erreur";
    close.disabled = closing || draft.sending || converting;
    const noImages = st.vision === false || st.etat === "preparation";
    photo.disabled = closing || draft.sending || converting || st.etat !== "pret";
    photo.title = "Joindre des images, documents, archives, sons ou vidéos";
    photo.setAttribute("aria-label", photo.title);
    send.disabled = unavailable || (noImages && !!draft.images.length) || draft.sending || converting || (!input.value.trim() && !draft.images.length && !draft.files.length);
    const action = st.occupe ? "Mettre le message en file d’attente" : "Envoyer";
    send.title = action;
    send.setAttribute("aria-label", action);
    input.placeholder = st.occupe ? "Prépare le message suivant…" : "Écris à Qwen…";
    const message = offline ? "Connexion interrompue · nouvel essai automatique…" :
      closing ? "Fermeture…" : draft.sending ? "Envoi…" : converting ? (draft.progress || "Préparation des fichiers…") :
      st.etat === "erreur" ? "Qwen s’est arrêté. Rouvre la conversation depuis Projets." :
      noImages && draft.images.length ? "Vision indisponible pour le moment. Conserve ou retire les photos." :
      draft.error || "";
    if (status.textContent !== message) status.textContent = message;
    status.hidden = !message;
  }
  input.oninput = () => {
    const follow = nearBottom() && !search.active();
    draft.text = input.value;
    draft.error = "";
    input.style.height = "auto";
    input.style.height = Math.min(input.scrollHeight + 2, 150) + "px";
    enableSend();
    if (follow) bottom();
  };
  input.value = draft.text;
  const previousError = draft.error;
  input.oninput();
  draft.error = previousError;
  input.onkeydown = e => {
    if (!e.isComposing && e.key === "Enter" && !e.shiftKey && (!compact.matches || e.metaKey || e.ctrlKey)) {
      e.preventDefault(); envoyer();
    }
  };
  close.onclick = async () => {
    const warnings = [];
    if (st.occupe) warnings.push("Qwen travaille encore. Quitter arrêtera sa réponse.");
    if (draft.text.trim() || draft.images.length || draft.files.length) warnings.push("Ton brouillon et les fichiers non envoyés seront effacés.");
    if (warnings.length && !await confirmDlg("Revenir aux projets ?", warnings.join("<br>"), "Quitter", true)) return;
    if (!el.isConnected) return;
    closing = true; enableSend();
    try { await api.post("/conv/close"); if (el.isConnected) { CV.draft = null; go("#/projects"); } }
    catch (e) { closing = false; enableSend(); fail(e); }
  };
  stop.onclick = async () => {
    stop.disabled = true;
    try { await api.post("/conv/interrupt"); tick(); }
    catch (e) { fail(e); }
    finally { stop.disabled = false; }
  };
  photo.onclick = () => $("#cv-file",el).click();
  async function attach(files) {
    if (photo.disabled) return toast("Attends que Qwen soit prêt.");
    converting = true; enableSend();
    try {
      for (const f of files) {
        // une image va droit à un modèle qui voit ; tout le reste part comme fichier, lu sur le PC
        const image = f.type.startsWith("image/") && st.vision && draft.images.length < 6 ? await convImage(f).catch(() => null) : null;
        if (image) draft.images.push(image);
        else if (draft.files.length >= 20) { toast("Maximum 20 fichiers par message.", "warn"); break; }
        else draft.files.push(await convFile(f, p => { draft.progress = `Envoi de ${f.name} · ${p} %`; enableSend(); }));
        if (!el.isConnected) return;
      }
    } catch (x) { fail(x); }
    finally { converting = false; draft.progress = ""; drawImgs(); }
  }
  $("#cv-file").onchange = e => { attach([...e.target.files]); e.target.value = ""; };
  input.onpaste = e => {
    const files = [...e.clipboardData.files];
    if (files.length && !e.clipboardData.getData("text/plain")) { e.preventDefault(); attach(files); }
  };
  const drawImgs = () => {
    const follow = nearBottom() && !search.active();
    photos.innerHTML = draft.images.map((im, i) => `<span class="conv-mini"><img alt="Pièce jointe ${i+1}" src="data:${im.media_type};base64,${im.data}"><button aria-label="Retirer la photo ${i+1}" data-i="${i}">✕</button></span>`).join("")
      + draft.files.map((f, i) => `<span class="conv-piece${f.manque ? " manque" : ""}"><span><b>${esc(f.nom)}</b><small>${f.manque ? "Lecture à installer (" + esc(f.manque.taille) + ")" : fileSize(f.taille)}</small></span>${f.manque ? `<button data-inst="${esc(f.manque.cle)}">Installer</button>` : ""}<button aria-label="Retirer ${esc(f.nom)}" data-f="${i}">✕</button></span>`).join("");
    $$("[data-i]", photos).forEach(b => b.onclick = () => { draft.images.splice(+b.dataset.i, 1); drawImgs(); });
    $$("[data-f]", photos).forEach(b => b.onclick = () => { draft.files.splice(+b.dataset.f, 1); drawImgs(); });
    $$("[data-inst]", photos).forEach(b => b.onclick = () => installReader(b.dataset.inst));
    enableSend();
    if (follow) bottom();
  };
  drawImgs();
  async function installReader(key) {
    if (converting) return;
    converting = true; draft.progress = "Installation…"; enableSend();
    try {
      await api.post("/lecture/installer", { cle:key });
      let s;
      do {
        await new Promise(r => setTimeout(r, 1000));
        s = await api.get("/lecture/etat").catch(() => ({}));       // réseau du téléphone coupé un instant : on continue de suivre
        if (s.texte) { draft.progress = `${s.texte} · ${s.pourcent} %`; if (el.isConnected) enableSend(); }
      } while (!s.fini);
      if (!s.ok) throw Error(s.texte || "Installation impossible.");
      draft.files.forEach(f => { if (f.manque?.cle === key || (key === "voix" && f.manque?.cle === "documents")) f.manque = null; });
      toast("Installé. Qwen peut lire ce type de fichier.", "good");
    } catch (x) { fail(x); }
    finally { converting = false; draft.progress = ""; if (el.isConnected) drawImgs(); }
  }
  fil.addEventListener("click", e => { const b = e.target.closest("[data-inst]"); if (b) installReader(b.dataset.inst); });
  async function envoyer() {
    if (send.disabled) return;
    const text = input.value, images = draft.images, files = draft.files;
    draft.sending = true; draft.images = []; draft.files = [];
    input.value = ""; input.oninput(); drawImgs(); bottom();
    try { await api.post("/conv/send", { text:text.trim(), images, files:files.map(f => f.id) }); tick(); }
    catch (e) {
      fail(e);
      draft.text = text + (draft.text ? "\n" + draft.text : "");
      draft.images.unshift(...images); draft.files.unshift(...files);
      if (el.isConnected) { input.value = draft.text; input.oninput(); drawImgs(); }
      draft.error = "Envoi non confirmé. Vérifie le fil avant de renvoyer le message.";
    } finally {
      draft.sending = false; enableSend();
      if (!el.isConnected && CV.draft === draft && $("#cv-fil")) render();
    }
  }
  send.onpointerdown = e => { if (document.activeElement === input) e.preventDefault(); };
  send.onclick = envoyer;
  const nodes = new Map();
  const vue = it => {
    switch (it.kind) {
      case "user": return `<div class="msg user">${it.images && !it.media?.length ? `<div class="small" style="color:#c4b5fd">🖼 ${it.images} image${it.images > 1 ? "s" : ""}</div>` : ""}${esc(it.text)}</div>`;
      case "text": return `<div class="msg assistant">${md(it.text || "")}${it.done ? "" : ` <span class="loader"></span>`}</div>`;
      case "thinking": return `<details class="conv-reflex"><summary>${it.done ? "Réflexion" : "Qwen réfléchit…"}</summary><div class="dim">${esc(it.text)}</div></details>`;
      case "tool": return `<details class="conv-outil ${it.error ? "err" : ""}"><summary><b>${esc(it.name)}</b> <span class="dim">${esc(it.resume)}</span> ${it.result == null ? `<span class="loader"></span>` : it.error ? "✗" : "✓"}</summary>${it.result ? `<pre>${esc(it.result)}</pre>` : ""}</details>${/^\[\[installer:(documents|voix|archives)\]\]/.test(it.result || "") ? `<div class="conv-piece manque"><span><b>Lecture à installer</b><small>Gratuit, installé sur le PC</small></span><button data-inst="${it.result.match(/:(\w+)/)[1]}">Installer</button></div>` : ""}`;
      case "perm": return `<div class="card conv-perm"><div>Qwen veut utiliser <b>${esc(it.tool)}</b></div><div class="dim small mono">${esc(it.resume)}</div>
        ${it.answered ? `<div class="small" style="margin-top:6px">→ ${esc({ oui: "autorisé", toujours: "autorisé (toujours)", non: "refusé" }[it.answered] || it.answered)}</div>`
          : `<div class="row" style="margin-top:8px"><button class="primary" data-r="oui">Autoriser</button><button data-r="toujours">Toujours</button><button class="danger" data-r="non">Refuser</button></div>`}</div>`;
      case "modifs": return modifsCard(it);
      case "error": return `<div class="conv-note err">⚠ ${esc(it.text)}</div>`;
      case "note": {
        const [info, cache] = it.text.split(/\s+·\s+Cache\s*:\s*/, 2);
        if (cache && /^terminé en /i.test(info)) {
          return `<div class="conv-note cv-turn"><span>${esc(info)}</span> <span class="cv-cache"><b>Cache</b> ${esc(cache)}</span></div>`;
        }
        return `<div class="conv-note">${esc(it.text)}</div>`;
      }
      default: return `<div class="conv-note">${esc(it.text)}</div>`;
    }
  };
  function viewImage(img) {
    const dlg = h(`<dialog class="cv-lightbox" aria-label="Aperçu de l’image"><header>
      <span></span><button data-zoom>100 %</button><button data-attach>Joindre</button>
      <a download>Enregistrer</a><button aria-label="Fermer" data-close>✕</button>
      </header><div><img alt="Aperçu agrandi"></div></dialog>`);
    const full = $("img",dlg), save = $("a",dlg), zoom = $("[data-zoom]",dlg);
    full.src = img.src;
    $("span",dlg).textContent = img.naturalWidth + " × " + img.naturalHeight;
    save.href = img.src;
    save.download = "image-" + img.src.slice(-8);
    zoom.onclick = () => { zoom.textContent = dlg.classList.toggle("actual") ? "Adapter" : "100 %"; };
    $("[data-close]",dlg).onclick = () => dlg.close();
    $("[data-attach]",dlg).disabled = photo.disabled || !st.vision;
    $("[data-attach]",dlg).onclick = async () => {
      try {
        const res = await fetch(img.src);
        if (!res.ok) throw Error("Image indisponible");
        const blob = await res.blob();
        dlg.close();
        await attach([new File([blob], "image." + blob.type.split("/")[1], {type:blob.type})]);
      } catch (e) { fail(e); }
    };
    dlg.onclose = () => dlg.remove();
    el.append(dlg); dlg.showModal();
  }
  function showMedia(n,it) {
    const grid = h('<div class="cv-visuals"></div>');
    for (const id of it.media || []) {
      if (!/^[a-f0-9]{32}$/.test(id)) continue;
      const button = h('<button type="button" aria-label="Agrandir l’image"><img loading="lazy" decoding="async" alt="Image de la conversation"></button>');
      const img = $("img",button);
      button.onclick = () => { if (img.naturalWidth) viewImage(img); };
      img.onerror = () => { button.disabled = true; button.textContent = "Aperçu indisponible"; };
      img.src = "/api/conv/image/" + id;
      grid.append(button);
    }
    if (grid.childElementCount) ($(".msg.user",n) || n).append(grid);
  }
  function update(it) {
    let n = nodes.get(it.id);
    if (!n) {
      n = h('<div class="conv-it"></div>');
      nodes.set(it.id, n);
      fil.append(n);
    }
    const opened = $("details",n)?.open, live = n;
    n = h('<div class="conv-it"></div>');
    n.innerHTML = it.kind === "image" ? (it.media?.length ? "" : "Aperçu indisponible") : vue(it);
    if (it.media?.length) showMedia(n,it);
    if (opened && $("details",n)) $("details",n).open = true;
    if (it.text && (it.kind === "user" || (it.kind === "text" && it.done))) {
      const copy = h(`<button class="ghost cv-copy" aria-label="Copier ${it.kind === "user" ? "le message" : "la réponse"}">${convCopyIcon}<span>Copier</span></button>`);
      copy.onclick = () => convCopy(live.item.text);
      n.append(copy);
      const memo=h('<button class="ghost cv-copy cv-remember">Mémoriser</button>');
      memo.onclick=()=>remember(live.item.text);
      n.append(memo);
    }
    for (const pre of $$(".msg pre",n)) {
      const button = h(`<button class="ghost cv-copy" aria-label="Copier le code">${convCopyIcon} Code</button>`);
      button.onclick = () => convCopy(button.nextElementSibling.textContent);
      pre.before(button);
    }
    const buttons = $$("button[data-r]",n);
    buttons.forEach(b => b.onclick = async () => {
      buttons.forEach(x => x.disabled = true);
      try { await api.post("/conv/permission", { item: it.id, rep: b.dataset.r }); tick(); }
      catch (e) { buttons.forEach(x => x.disabled = false); fail(e); }
    });
    live.item = it;
    convPatch(live,n);
  }
  function applyState(d) {
    updateResources(d);
    if (d.etat === "arrete" || d.dossier !== draft.project || (draft.session && draft.session !== d.session) || d.v < st.v) return render();
    if (d.session) draft.session = d.session;
    const follow = nearBottom() && !search.active();
    offline = false;
    if (d.first !== st.first) {
      for (const [id,n] of nodes) {
        if (d.first && id >= d.first) break;
        n.remove(); nodes.delete(id);
      }
    }
    for (const it of d.items) update(it);
    if (d.items.length || d.first !== st.first) search.refresh();
    if(pane&&d.etat==="erreur"&&correcting){
      correcting=false;
      notifyPane({type:"error",error:"La session s’est arrêtée. Rouvre la discussion."});
    }else if(pane&&!d.occupe&&(st.occupe||correcting&&d.items.some(i=>i.kind==="note"||i.kind==="error"))){
      correcting=false;
      notifyPane({type:"finished"});
    }
    st = d;
    filesButton.hidden = !d.modifs;
    files.update(d.modifs || 0);
    const title = $("#cv-titre");
    title.textContent = title.title = d.titre || "Conversation";
    const etat = { preparation:"préparation de Qwen…", pret:d.occupe ? "Qwen travaille…" : "prêt", erreur:"arrêtée (erreur)" }[d.etat] || d.etat;
    $("#cv-sous").innerHTML = `<span class="dot ${d.etat === "erreur" ? "bad" : d.occupe || d.etat === "preparation" ? "warn" : "good"}"></span> ${esc(etat)}${d.tools === false ? " · sans outils" : ""} · ${esc(d.nom)}${d.vitesse ? ` · ${F.n(d.vitesse, 0)} j/s` : ""}`;
    stop.hidden = !d.occupe || d.etat !== "pret";
    enableSend();
    if (follow) bottom();
    else {
      fil.onscroll();
      if (!jump.hidden && d.items.length) jump.classList.add("cv-unread");
    }
  }
  let pending = false;
  function updateResources(d) {
    const r = last(), cap = S.sys?.hub?.n_ctx;
    const used = d.memoire == null ? "—" : F.n(d.memoire, 0);
    const ratio = (used, total) => used != null && total > 0 ? `${F.n(used, 1)} / ${F.n(total, 1)} Go` : "—";
    const percent = value => value == null ? "—" : `${F.n(value, 0)} %`;
    const texts = {
      "cv-ctx": cap > 0 ? `${used} / ${F.n(cap, 0)} jetons` : d.memoire != null ? `${used} jetons` : "—",
      "cv-ram": ratio(r.ram_used, r.ram_total),
      "cv-cpu": percent(r.cpu),
      "cv-gpu": percent(r.gpu_util) + (r.gpu_temp == null ? "" : ` · ${F.n(r.gpu_temp, 0)} °C`),
      "cv-vram": ratio(r.vram_used, r.vram_total)
    };
    for (const [id, label] of Object.entries(texts)) {
      const item = $("#" + id, el);
      if (item.textContent !== label) item.textContent = label;
    }
    const hasContext = cap > 0 && d.memoire != null;
    contextMeter.hidden = !hasContext;
    contextPct.hidden = !hasContext;
    contextCard.classList.toggle("cv-context-high", hasContext && d.memoire / cap >= 0.9);
    if (hasContext) {
      contextMeter.max = cap;
      contextMeter.value = Math.max(0, Math.min(d.memoire, cap));
      const percentUsed = `${F.n(100 * d.memoire / cap, 0)} %`;
      if (contextPct.textContent !== percentUsed) contextPct.textContent = percentUsed;
    }
  }
  async function tick() {
    if(!el.isConnected){closePane();return}
    if (pending || closing || hubHidden || document.hidden) return;
    pending = true;
    let d;
    try { d = await api.get("/conv/state?v=" + st.v); }
    catch {
      if (el.isConnected) { offline = true; enableSend(); }
      return;
    } finally { pending = false; }
    if (el.isConnected && !closing && (offline || d.v !== st.v || d.items.length)) applyState(d);
  }
  applyState(st);
  onLive(() => { if (el.isConnected) updateResources(st); });
  // Au repos, une lecture sur trois suffit. Un envoi, un retour sur la page ou une réponse relance le suivi.
  let rest = 0;
  CV.tick = tick;
  CV.timer = setInterval(() => { if (st.occupe || st.etat !== "pret" || offline || ++rest % 3 === 0) tick(); }, 900);
};

async function convChoix(el) {
  const pr = (await api.get("/conv/projects")).projets;
  if (!el.isConnected) return;
  el.innerHTML = `<div class="head"><div><h1>Conversations Qwen</h1><p>Qwen agit sur les fichiers du projet avec les permissions du Hub.</p></div></div>
    <input id="find-chat" type="search" aria-label="Rechercher un projet ou une conversation" placeholder="Projet ou conversation…">
    <div class="stack" id="projects"></div>`;
  const box = $("#projects",el), search = $("#find-chat",el);
  const expanded = new Set();
  const normalize = convNormalize;
  const draw = () => {
    const query = normalize(search.value.trim());
    box.innerHTML = pr.map((p, i) => {
      const match = normalize(p.nom).includes(query);
      const conversations = match ? p.convs : p.convs.filter(c => normalize(c.titre || "").includes(query));
      if (!match && !conversations.length) return "";
      const list = expanded.has(i) ? conversations : conversations.slice(0,5);
      return `<div class="card stack conv-projet"><div class="conv-head"><div style="min-width:0"><h2 style="margin:0">${esc(p.nom)}</h2><div class="dim small mono conv-chemin">${esc(p.dossier)}</div></div><span class="spacer"></span><button class="primary" data-n="${i}">Nouvelle</button></div>
        <div class="conv-liste">${list.map(c => `<button data-p="${i}" data-id="${esc(c.id)}"><span>${esc(c.titre || "Sans titre")}</span><span class="dim small">${F.date(c.quand)}</span></button>`).join("")}</div>
        ${conversations.length > list.length ? `<button class="ghost" data-more="${i}">Voir les ${conversations.length} conversations</button>` : ""}</div>`;
    }).join("") || `<div class="card">${pr.length ? "Aucun résultat." : "Choisis un premier projet dans le Hub sur le PC."}</div>`;
  };
  let busy = false;
  box.onclick = async e => {
    const btn = e.target.closest("button"); if (!btn || busy) return;
    const {more,n,p,id} = btn.dataset;
    if (more != null) { expanded.add(+more); draw(); return; }
    busy = true; btn.disabled = true;
    try { await api.post("/conv/open", { dossier: pr[n ?? p].dossier, id: id || null }); if (el.isConnected) render(); }
    catch (e) { fail(e); }
    finally { busy = false; btn.disabled = false; }
  };
  search.oninput = draw;
  draw();
}
const fileSize = n => n >= 1073741824 ? (n / 1073741824).toFixed(1).replace(".", ",") + " Go" : n >= 1048576 ? (n / 1048576).toFixed(1).replace(".", ",") + " Mo" : Math.max(1, Math.round(n / 1024)) + " Ko";
// envoi d'un fichier au PC (XMLHttpRequest : fetch ne donne pas l'avancement d'un envoi)
function convFile(f, progress) {
  return new Promise((ok, ko) => {
    const x = new XMLHttpRequest();
    x.open("POST", "/api/conv/file");
    x.setRequestHeader("X-Nom", encodeURIComponent(f.name));
    x.setRequestHeader("Content-Type", "application/octet-stream");
    x.upload.onprogress = e => { if (e.lengthComputable) progress(Math.floor(100 * e.loaded / e.total)); };
    x.onerror = () => ko(Error("Envoi interrompu. Réessaie."));
    x.onload = () => {
      let d = null;
      try { d = JSON.parse(x.responseText); } catch {}
      if (x.status === 200 && d) ok(d); else ko(Error(d?.error || "Envoi impossible."));
    };
    x.send(f);
  });
}
// photo du telephone : reduite a 1568 px (cote le plus long), en JPEG
async function convImage(f) {
  const img = new Image(), url = URL.createObjectURL(f);
  try {
    img.src = url;
    await img.decode();
    const k = Math.min(1, 1568 / Math.max(img.naturalWidth, img.naturalHeight));
    const canvas = document.createElement("canvas");
    canvas.width = Math.max(1,Math.round(img.naturalWidth * k));
    canvas.height = Math.max(1,Math.round(img.naturalHeight * k));
    canvas.getContext("2d").drawImage(img, 0, 0, canvas.width, canvas.height);
    const data = canvas.toDataURL("image/jpeg", 0.85).split(",")[1];
    if (!data) throw new Error();
    return { media_type:"image/jpeg", data };
  } catch { throw new Error("Image illisible. Essaie une photo JPEG ou PNG."); }
  finally { URL.revokeObjectURL(url); }
}
