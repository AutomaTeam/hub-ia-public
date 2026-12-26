"use strict";

// Une session par destination. Les clés d’API ne font pas partie de l’identifiant.
const sandboxThreads = new Map();
const sandboxImageLimit = 4;
const sandboxImagePrompt = "Décris les images jointes.";
let sandboxSelected = null;
function sandboxThread(id) {
  if (!sandboxThreads.has(id)) {
    let saved;
    try { saved = JSON.parse(sessionStorage.getItem(id)); } catch {}
    const messages = Array.isArray(saved?.messages) ? saved.messages.filter(m =>
      ["assistant","user"].includes(m?.role) && typeof m.content === "string")
      .map(({role,content,reasoning,stats}) => ({role,content,reasoning,stats})) : [];
    sandboxThreads.set(id, {id, messages, busy:false, draft:"", images:[], converting:false, system:typeof saved?.system === "string" ? saved.system : ""});
  }
  return sandboxThreads.get(id);
}
function saveSandbox(t) {
  // Rien de l’échange illustré, y compris les réponses du modèle, ne quitte la mémoire.
  const firstPhoto = t.messages.findIndex(m => m.images);
  const messages = (firstPhoto < 0 ? t.messages : t.messages.slice(0,firstPhoto)).slice(-60);
  try { sessionStorage.setItem(t.id, JSON.stringify({messages, system:t.system})); } catch {}
}

// Garder les quatre photos les plus récentes pour les questions de suivi.
// On ne retire les anciennes du fil qu’une fois le nouvel envoi confirmé.
function sandboxContext(messages, vision, prune = false) {
  let left = vision ? sandboxImageLimit : 0;
  return [...messages].reverse().map(m => {
    const {role,content,images} = m;
    if (!images?.length) return {role,content};
    const kept = images.slice(Math.max(0, images.length - left));
    left -= kept.length;
    if (prune && kept.length < images.length) {
      m.omitted = (m.omitted || 0) + images.length - kept.length;
      m.images = kept;
    }
    return {role,content:kept.length ? [
      {type:"text",text:content},
      ...kept.map(url => ({type:"image_url",image_url:{url}}))
    ] : content};
  }).reverse();
}

function sandboxPreview(url, number) {
  const img = new Image();
  img.className = "sandbox-preview";
  img.alt = "Image " + number;
  img.src = url;
  modal({title:img.alt, body:img, wide:true});
}

PAGES.playground = async (el) => {
  const ms = await localModels();
  if (!el.isConnected) return;
  const hub = S.sys.hub, eps = store.get("endpoints", []);
  const pre = store.get("play", null); store.set("play", null);
  el.innerHTML = `<div class="head"><div><h1>Bac à sable</h1><p>Discutez avec un modèle pour juger à l'œil, avec les vitesses affichées à chaque réponse.</p></div></div>
  <div class="split sandbox">
    <details class="sticky sandbox-controls" ${compact.matches ? "" : "open"}>
      <summary><span id="p-title"></span><span class="small">Réglages</span></summary>
      <div class="card stack"><h2>Modèle</h2>
        <select aria-label="Serveur" id="p-target"><option value="engine">Modèle local (moteur du Labo)</option>${hub.running ? `<option value="hub">Serveur Qwen du hub</option>` : ""}${eps.map((e, i) => `<option value="ep${i}">${esc(e.name || e.model)} (API)</option>`).join("")}</select>
        <div class="sandbox-vision small" id="p-vision" role="status"></div>
        <div id="p-local" class="stack"><select aria-label="Modèle local" id="p-model">${ms.map(m => `<option value="${esc(m.key)}">${esc(m.name)} · ${esc(m.quant || "")}</option>`).join("")}</select>
          <div class="row"><label class="f" style="flex:1"><span>Contexte</span><select id="p-ctx">${[4096, 8192, 16384, 32768, 65536, 131072].map(c => `<option value="${c}" ${c === 16384 ? "selected" : ""}>${F.ctx(c)}</option>`).join("")}</select></label>
          <label class="f" style="flex:1"><span>Couches GPU</span><input id="p-ngl" placeholder="auto"></label></div>
          <div class="row"><button class="primary" id="p-load">Charger</button><button id="p-unload">Décharger</button></div><div id="p-eng" class="small"></div></div>
      </div>
      <div class="card stack"><h2>Paramètres</h2>
        <label class="f"><span>Consigne système</span><textarea id="p-sys" style="min-height:60px" placeholder="(facultatif)"></textarea></label>
        <div class="row"><label class="f" style="flex:1"><span>Température <b id="p-tv"></b></span><input type="range" id="p-temp" min="0" max="1.5" step="0.05" value="0.7"></label><label class="f" style="width:110px"><span>Jetons max</span><input id="p-max" min="1" type="number" value="1024" step="1"></label></div>
        <label class="chk"><input type="checkbox" id="p-think"> Autoriser la réflexion (thinking)</label>
        <button id="p-clear">Effacer la conversation</button>
      </div>
    </details>
    <div class="card sandbox-body">
      <div class="chat" id="p-chat" aria-live="polite"></div>
      <div class="sandbox-compose">
        <div id="p-images" aria-label="Images à envoyer"></div>
        <div id="p-image-note" class="small muted" role="status" hidden></div>
        <div class="sandbox-input">
          <button class="ghost" id="p-photo" title="Joindre des images" aria-label="Joindre des images" hidden>${icon("photo")}</button>
          <input type="file" id="p-file" accept="image/*" multiple hidden>
          <textarea id="p-in" rows="2" autocomplete="off" aria-label="Message" placeholder="Votre message…"></textarea>
          <button class="primary" id="p-send">Envoyer</button>
        </div>
      </div>
    </div>
  </div>`;
  if (pre?.key) $("#p-model").value = pre.key;
  else if (S.engine.running && S.engine.key) $("#p-model").value = S.engine.key;
  const tv = () => $("#p-tv").textContent = $("#p-temp").value; $("#p-temp").oninput = tv; tv();
  const pick = $("#p-target"), model = $("#p-model"), settings = $(".sandbox-controls");
  const field = $("#p-in"), system = $("#p-sys"), box = $("#p-chat"), submit = $("#p-send");
  const photo = $("#p-photo"), picker = $("#p-file"), strip = $("#p-images"), note = $("#p-image-note");
  const target = () => {
    if (pick.value === "engine") return {kind:"engine", key:model.value};
    if (pick.value === "hub") return {kind:"hub", model_path:S.sys.hub.model_path};
    return {...eps[+pick.value.slice(2)], kind:"endpoint"};
  };
  const id = () => {
    const t = target();
    return "labo.sandbox." + JSON.stringify([t.kind, t.url, t.model, t.key, t.kind === "hub" ? S.sys.hub.model_path : null]);
  };
  if (!pre?.key) {
    if (sandboxSelected && [...pick.options].some(o => o.value === sandboxSelected.kind) &&
        (sandboxSelected.kind === "engine" || sandboxSelected.kind === "hub" ||
         eps[+sandboxSelected.kind.slice(2)]?.url === sandboxSelected.url && eps[+sandboxSelected.kind.slice(2)]?.model === sandboxSelected.model)) {
      pick.value = sandboxSelected.kind;
      if (ms.some(m => m.key === sandboxSelected.key)) model.value = sandboxSelected.key;
    } else if (!S.engine.running && hub.running) pick.value = "hub";
  }
  let thread;
  function ready() {
    if (pick.value === "engine") return S.engine.running && model.value && S.engine.key === model.value;
    return pick.value !== "hub" || S.sys.hub.running;
  }
  const capability = () => ms.find(m => m.key === model.value)?.capabilities;
  function enabled() {
    const c = capability();
    return Boolean(c?.vision_available && c.vision);
  }
  function visionReady() {
    if (!ready()) return false;
    if (pick.value === "hub") return S.sys.hub.vision === true;
    return pick.value === "engine" && enabled() && S.engine.vision === true;
  }
  function visionStatus() {
    if (visionReady()) return "Vision active · jusqu’à quatre images dans le contexte.";
    if (pick.value === "hub") return "Texte seul. La vision se règle sur le serveur Qwen du Hub.";
    if (pick.value !== "engine") return "Texte seul. Les images restent sur le PC ou le téléphone.";
    if (enabled()) return ready() ? "Rechargez le modèle pour activer la vision." : "Vision activée au prochain chargement.";
    if (capability()?.vision_available) return "Vision désactivée dans Mes modèles.";
    return capability()?.vision_note || "Modèle en mode texte.";
  }
  function canSend() {
    return !thread.busy && !thread.converting && ready() && thread.id === id() &&
      (thread.images.length ? visionReady() : Boolean(field.value.trim()));
  }
  function controls() {
    const local = pick.value === "engine", e = S.engine, vision = visionReady();
    $("#p-local").hidden = !local;
    $("#p-title").textContent = local ? (model.selectedOptions[0]?.textContent || "Choisir un modèle") : pick.selectedOptions[0].textContent;
    $("#p-eng").textContent = e.running ? `${e.model} chargé${e.load_time ? " en " + F.n(e.load_time,1) + " s" : ""} ${e.info?.offload || ""}${e.info?.n_ctx ? " · contexte " + F.n(e.info.n_ctx,0) : ""}` : "Aucun modèle chargé.";
    $("#p-unload").disabled = thread.busy || !e.running;
    $("#p-load").disabled = thread.busy || !model.value;
    $("#p-load").textContent = enabled() && local ? (ready() ? "Recharger avec vision" : "Charger avec vision") : "Charger";
    $("#p-clear").disabled = thread.busy || !thread.messages.length;
    const state = $("#p-vision"), label = visionStatus();
    if (state.textContent !== label) state.textContent = label;
    state.classList.toggle("active", vision);
    submit.disabled = !canSend();
    photo.hidden = !vision;
    photo.disabled = thread.busy || thread.converting || thread.images.length >= sandboxImageLimit;
    field.readOnly = thread.busy;
    field.placeholder = thread.busy ? "Réponse en cours…" : ready() ? (thread.images.length ? "Décris les images…" : "Votre message…") :
      local ? "Chargez le modèle dans Réglages" : "Serveur arrêté";
    const hint = $(".empty",box);
    if (hint) hint.textContent = ready() ? (vision ? "Posez une question ou joignez une image." : "Envoyez un premier message pour essayer ce modèle.") :
      local ? "Sélectionnez un modèle dans Réglages puis touchez Charger." : "Démarrez Qwen depuis le Hub.";
    const count = thread.messages.reduce((n,m) => n + (m.images?.length || 0), 0);
    const info = thread.converting ? "Préparation des images…" :
      !vision && thread.images.length ? "Vision indisponible. Retirez les images ou réactivez la vision." :
      !vision && count ? "Mode texte. Les images précédentes ne seront pas envoyées." :
      count + thread.images.length > sandboxImageLimit ? "Le modèle ne recevra que les quatre images les plus récentes." :
      thread.images.length || count ? "L’échange illustré s’efface au rechargement de la page." : "";
    if (note.textContent !== info) note.textContent = info;
    note.hidden = !info;
  }
  function drawPhotos() {
    strip.replaceChildren();
    thread.images.forEach((url,i) => {
      const row = h(`<div><button aria-label="Agrandir l’image ${i+1}"><img alt=""></button>
        <button aria-label="Retirer l’image ${i+1}">${icon("close")}</button></div>`);
      $("img",row).src = url;
      const [expand,remove] = $$("button",row);
      expand.onclick = () => sandboxPreview(url, i+1);
      remove.onclick = () => { thread.images.splice(i,1); drawPhotos(); controls(); };
      strip.append(row);
    });
  }
  function draw() {
    if (!el.isConnected) return;
    field.value = thread.draft;
    system.value = thread.system;
    box.innerHTML = thread.messages.map((m,i) => `<div class="msg ${m.role}">${m.role === "assistant" ? md(m.content) : esc(m.content)}${m.reasoning ? `<details class="small"><summary>Raisonnement</summary><div>${esc(m.reasoning)}</div></details>` : ""}${m.stats ? `<div class="stats">${esc(m.stats)}</div>` : ""}${m.role === "assistant" ? `<button class="ghost sm" data-copy="${i}">${convCopyIcon} Copier</button>` : ""}</div>`).join("") || '<div class="empty"></div>';
    $$(".msg",box).forEach((bubble,i) => {
      const m = thread.messages[i];
      if (!m.images) return;
      const row = h('<div class="sandbox-history"></div>');
      if (m.omitted) row.append(h('<span class="small muted">Images sorties du contexte · ' + m.omitted + '</span>'));
      m.images.forEach((url,j) => {
        const button = h(`<button aria-label="Agrandir l’image ${j+1} du message ${i+1}"><img alt="" loading="lazy"></button>`);
        $("img",button).src = url;
        button.onclick = () => sandboxPreview(url,j+1);
        row.append(button);
      });
      bubble.prepend(row);
    });
    drawPhotos();
    if (thread.busy) box.append(h('<div class="msg assistant"><span class="loader"></span> Le modèle écrit…</div>'));
    $$("[data-copy]",box).forEach(b => b.onclick = () => convCopy(thread.messages[+b.dataset.copy].content));
    controls();
    box.scrollTop = box.scrollHeight;
  }
  function selectThread() {
    const t = target();
    sandboxSelected = {kind:pick.value, key:t.key, url:t.url, model:t.model};
    thread = sandboxThread(id());
    draw();
  }
  pick.onchange = model.onchange = selectThread;
  field.onfocus = () => { if (compact.matches && ready()) { settings.open = false; box.scrollTop = box.scrollHeight; } };
  field.oninput = () => { thread.draft = field.value; submit.disabled = !canSend(); };
  system.oninput = () => { thread.system = system.value; saveSandbox(thread); };
  // Capturer la destination avant d’ouvrir le sélecteur. Un changement de modèle
  // pendant le décodage ne transfère jamais les photos au nouveau destinataire.
  let picking;
  photo.onclick = () => { picking = thread; picker.click(); };
  picker.onchange = () => {
    const files = [...picker.files];
    picker.value = "";
    if (!picking || picking === thread) attach(files);
    picking = null;
  };
  async function attach(files) {
    if (!files.length || !el.isConnected || thread.busy || thread.converting || thread.id !== id()) return;
    if (!visionReady()) return toast(esc(visionStatus()), "warn");
    const t = thread, remaining = sandboxImageLimit - t.images.length;
    if (files.length > remaining) toast("Maximum quatre images. Les fichiers en trop n’ont pas été ajoutés.", "warn");
    if (!remaining) return;
    t.converting = true; controls();
    try {
      for (const f of files.slice(0,remaining)) {
        try {
          if (!f.type.startsWith("image/") || f.type === "image/svg+xml") throw new Error("Choisissez une photo ou une capture d’écran.");
          if (f.size > 20 * 1024 * 1024) throw new Error("Image trop volumineuse. Limite de 20 Mo par fichier.");
          const {data} = await convImage(f);
          const url = "data:image/jpeg;base64," + data;
          if (url.length > 2 * 1024 * 1024) throw new Error("Image encore trop lourde après réduction. Essayez de la recadrer.");
          t.images.push(url);
        } catch (e) { fail(e); }
      }
    } finally {
      t.converting = false;
      window.dispatchEvent(new CustomEvent("sandboxreply", {detail:t}));
    }
  }
  field.onpaste = e => {
    const files = [...(e.clipboardData?.files || [])];
    if (files.length) { e.preventDefault(); attach(files); }
  };
  const body = $(".sandbox-body",el);
  body.ondragover = e => {
    if (!e.dataTransfer.types.includes("Files")) return;
    e.preventDefault();
    e.dataTransfer.dropEffect = visionReady() && !photo.disabled ? "copy" : "none";
  };
  body.ondrop = e => {
    if (!e.dataTransfer.files.length) return;
    e.preventDefault(); attach([...e.dataTransfer.files]);
  };
  $("#p-load").onclick = async () => {
    try {
      await api.post("/engine/start", {key:model.value, options:{ctx:+$("#p-ctx").value,ngl:$("#p-ngl").value || "auto",mmproj:enabled()}});
      toast("Chargement…");
    } catch (e) { fail(e); }
  };
  $("#p-unload").onclick = () => api.post("/engine/stop").catch(fail);
  $("#p-clear").onclick = async () => {
    const t = thread;
    if (t.busy || !await confirmDlg("Effacer cet échange ?", "Les messages de ce modèle seront supprimés de cet onglet.", "Effacer", true)) return;
    t.messages = []; saveSandbox(t); if (t === thread) draw();
  };
  const send = async () => {
    if (!canSend()) return;
    const t = thread, draft = field.value, images = t.images, vision = visionReady();
    const max = +$("#p-max").value;
    if (!Number.isInteger(max) || max < 1) { settings.open = true; return fail("Indiquez un nombre de jetons positif."); }
    t.messages.push({role:"user",content:draft.trim() || sandboxImagePrompt, images:images.length ? images : undefined});
    t.draft = ""; t.images = []; t.busy = true;
    if (compact.matches) settings.open = false;
    draw();
    const messages = sandboxContext(t.messages,vision);
    if (t.system.trim()) messages.unshift({role:"system",content:t.system.trim()});
    try {
      const r = await api.post("/chat", {target:target(),messages,temperature:+$("#p-temp").value,max_tokens:max,thinking:$("#p-think").checked});
      if (images.length) sandboxContext(t.messages,vision,true);
      t.messages.push({role:"assistant",content:r.text || "(vide)",reasoning:r.reasoning,stats:`${F.tps(r.tg_tps)} · ${r.completion_tokens ?? "?"} jetons · premier jeton ${F.ms(r.ttft)} · lecture ${F.tps(r.pp_tps)} · ${F.ms(r.duration)}${r.finish === "length" ? " · limite atteinte" : ""}`});
    } catch (e) {
      t.messages.pop(); t.draft = draft; t.images = images; fail(e);
    } finally {
      t.busy = false; saveSandbox(t);
      // L’utilisateur peut avoir quitté puis rouvert la page pendant le calcul.
      window.dispatchEvent(new CustomEvent("sandboxreply", {detail:t}));
    }
  };
  submit.onclick = send;
  field.onkeydown = e => {
    if (e.key === "Enter" && !e.shiftKey && !e.isComposing && (!compact.matches || e.ctrlKey || e.metaKey)) { e.preventDefault(); send(); }
  };
  selectThread();
  if (!ready()) settings.open = true;
  onLive(() => { if (thread.id !== id()) selectThread(); else controls(); });
  box.onreply = t => { if (thread === t) draw(); };
};
window.addEventListener("sandboxreply", e => $("#p-chat")?.onreply?.(e.detail));
