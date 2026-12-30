"use strict";
/* Panneau « Modifications » d’une discussion : fichiers changés par Qwen, version par version. Même moteur et mêmes copies que
   sur le PC (labo/modifs.py). Plein écran sur le téléphone, à droite de la discussion sur un écran large. */
const MODIFS_COULEUR = {Nouveau:"add", "Supprimé":"del", "Modifié":"mod"};
const modifsCompte = f => (f.plus ? `<i class="add">+${f.plus}</i>` : "") + (f.moins ? `<i class="del">−${f.moins}</i>` : "");

// lignes d’un fichier : numéro, signe, texte ; mêmes couleurs dans le panneau et dans une demande d’accord
const modifsLignes = lignes => lignes.map(([g, a, b, debut, milieu, fin]) =>
  `<div class="${{"+":"plus", "-":"moins", "@":"saut"}[g] || ""}"><i>${g === "-" ? a : b}</i><u>${g === "@" ? "" : g}</u><span>${esc(debut)}${milieu ? `<mark>${esc(milieu)}</mark>` : ""}${esc(fin)}</span></div>`).join("");

// demande d’accord : ce que Qwen veut changer, avant d’autoriser. Jusqu’à 30 lignes, tout ; au-delà, les 24 premières et un bouton
function modifsApercu(it) {
  const p = it.apercu;
  if (!p) return "";
  if (p.attente) return `<p class="mf-note">Préparation de l’aperçu…</p>`;
  const long = p.lignes.length > 30, corps = l => `<div class="mf-body mf-diff" tabindex="0" aria-label="Changements proposés">${modifsLignes(l)}</div>`;
  const compte = [p.nouveau && "<i>Nouveau fichier</i>", modifsCompte(p)].filter(Boolean).join(" ");
  const coupe = p.total > p.lignes.length ? `<p class="mf-note mod">Seules les ${F.n(p.lignes.length, 0)} premières lignes sur ${F.n(p.total, 0)} sont envoyées ici. Tout est visible sur le PC.</p>` : "";
  const tout = titre => `<details class="mf-tout"><summary>${titre}</summary>${corps(p.lignes)}${coupe}</details>`;
  return `<div class="mf-apercu">${compte ? `<div class="mf-compte">${compte}</div>` : ""}${p.message ? `<p class="mf-note">${esc(p.message)}</p>` : ""}${
    !p.lignes.length ? "" : it.answered ? tout("Revoir les changements") : long ? corps(p.lignes.slice(0, 24)) + tout(`Afficher les ${F.n(p.lignes.length, 0)} lignes`) : corps(p.lignes)}</div>`;
}

// carte sous la réponse de Qwen
function modifsCard(it) {
  if (it.refus) return `<div class="conv-note">Les modifications de fichiers ne seront pas affichées pour ce dossier : ${esc(it.refus)}</div>`;
  if (!it.nb && !it.hors?.length && !it.tot) return "";
  const reste = it.nb - (it.noms || []).length;
  return `<div class="mf-card">${it.nb ? `<button class="mf-open" data-mf="${it.tour}"><b>${esc(it.titre)}</b>${modifsCompte(it)}<span>Voir</span></button>
    ${it.noms.map(n => `<button class="mf-file" data-mf="${it.tour}" data-path="${esc(n.chemin)}"><em class="${MODIFS_COULEUR[n.libelle] || ""}">${esc(n.libelle)}</em><span>${esc(n.nom)}</span></button>`).join("")}
    ${reste > 0 ? `<small>et ${reste} autre${reste > 1 ? "s" : ""}</small>` : ""}` : ""}
    ${it.tot ? `<small class="mod">Premier passage dans ce dossier : les tout premiers changements de cette réponse peuvent manquer ici.</small>` : ""}
    ${it.hors?.length ? `<small class="mod">Aussi modifié hors du dossier du projet, sans avant / après : ${esc(it.hors.join(", "))}</small>` : ""}</div>`;
}

function modifsPanel(layout, etat) {
  const wide = matchMedia("(min-width:981px)");
  let dlg = null, version = null, fichier = null, vue = null, mode = "", jeton = 0, total = 0;
  const q = params => "?" + new URLSearchParams(params);

  function close() {
    if (!dlg) return;
    const d = dlg;
    dlg = null; fichier = vue = version = null; jeton++;
    wide.removeEventListener("change", place);
    d.close(); d.remove();
    layout.classList.remove("with-modifs");
  }
  function place() {
    if (!dlg) return;
    if (dlg.open) dlg.close();
    layout.classList.toggle("with-modifs", wide.matches);
    wide.matches ? dlg.show() : dlg.showModal();
  }
  function note(texte, erreur = false) {
    const n = $(".mf-note", dlg);
    n.textContent = texte; n.hidden = !texte;
    n.classList.toggle("del", erreur);
  }
  async function open(tour, chemin = "") {
    if (!dlg) {
      dlg = h(`<dialog class="mf" aria-label="Modifications">
        <header><h2>Modifications</h2><nav hidden><button class="ghost" data-go="-" aria-label="Réponse précédente">‹</button><span></span>
          <button class="ghost" data-go="+" aria-label="Réponse suivante">›</button><button class="ghost" data-go="tout" aria-pressed="false" title="Tous les changements depuis le début de la discussion">Tout</button></nav>
          <button class="ghost" data-close aria-label="Fermer les modifications">${icon("close")}</button></header>
        <p class="mf-sub"></p>
        <div class="mf-list" role="listbox" aria-label="Fichiers modifiés"></div>
        <div class="mf-bar" hidden><div role="group" aria-label="Affichage"></div><button class="ghost" data-copy aria-label="Copier le texte du fichier" title="Copier le texte du fichier">${convCopyIcon}</button><button class="danger" data-undo></button></div>
        <p class="mf-note" role="status" hidden></p>
        <div class="mf-body" tabindex="0" aria-label="Contenu du fichier"></div></dialog>`);
      dlg.onclick = click;
      dlg.oncancel = e => { e.preventDefault(); close(); };
      layout.append(dlg);
      wide.addEventListener("change", place);
      place();
    }
    await load(tour, chemin);
  }
  async function load(tour, chemin = "") {
    const j = ++jeton, d = dlg;
    note("Lecture…");
    let v;
    try { v = await api.get("/conv/modifs" + q({tour})); }
    catch (e) { if (j === jeton && dlg === d) { version = null; list(); note(e.message, true); } return; }
    if (j !== jeton || dlg !== d) return;
    version = v; total = v.total;
    const garde = chemin || fichier?.chemin;
    fichier = v.fichiers.find(f => f.chemin === garde) || v.fichiers[0] || null;
    list();
    if (fichier) await show(true);
    else note(tour < 0 ? "Au total, rien n’a changé : les fichiers sont revenus comme au début." : "Cette version n’est plus disponible.");
  }
  function list() {
    const v = version, nav = $("nav", dlg);
    nav.hidden = !v || v.total < 2;
    $(".mf-bar", dlg).hidden = true;
    $(".mf-body", dlg).replaceChildren();
    if (!v) { $(".mf-list", dlg).replaceChildren(); return; }
    const tout = v.tour < 0;
    $("span", nav).textContent = tout ? `${v.total} réponses` : `${v.tour + 1} sur ${v.total}`;
    $("[data-go='-']", nav).disabled = v.tour === 0;
    $("[data-go='+']", nav).disabled = tout || v.tour >= v.total - 1;
    $("[data-go=tout]", nav).setAttribute("aria-pressed", String(tout));
    const jour = new Date(v.heure), meme = jour.toDateString() === new Date().toDateString();
    const heure = jour.toLocaleString("fr-FR", meme ? {hour:"2-digit", minute:"2-digit"} : {day:"2-digit", month:"2-digit", hour:"2-digit", minute:"2-digit"});
    const message = v.message.replace(/\s+/g, " ").trim();
    $(".mf-sub", dlg).textContent = tout ? "Depuis le début de la discussion"
      : [heure, v.titre, message && `« ${message} »`].filter(Boolean).join("  ·  ");
    $(".mf-list", dlg).innerHTML = v.fichiers.map((f, i) => `<button role="option" aria-selected="${f === fichier}" data-file="${i}">
      <em class="${MODIFS_COULEUR[f.libelle] || ""}">${esc(f.libelle)}</em><span><b>${esc(f.nom)}</b><small>${esc(f.detail)}</small></span>${modifsCompte(f)}</button>`).join("")
      + (v.enPlus ? `<small>et ${v.enPlus} autres fichiers, non listés</small>` : "");
    $("[aria-selected=true]", dlg)?.scrollIntoView({block:"nearest"});
  }
  async function show(nouveau) {
    const j = ++jeton, f = fichier, tour = version.tour;
    $$("[data-file]", dlg).forEach((b, i) => b.setAttribute("aria-selected", String(version.fichiers[i] === f)));
    if (nouveau) { mode = ""; vue = null; $(".mf-body", dlg).replaceChildren(); $(".mf-bar", dlg).hidden = true; }
    note("Lecture…");       // un document Word, Excel ou PDF prend une ou deux secondes
    let r;
    try { r = await api.get("/conv/modifs/fichier" + q({tour, chemin:f.chemin})); }
    catch (e) { r = {genre:"message", message:e.message, lignes:[]}; }
    if (j !== jeton || !dlg) return;
    vue = r;
    content();
  }
  function modes() {
    const texte = vue.genre === "texte", f = fichier, la = f.etat !== "D" && !f.remis;
    return [
      ["page", "Aperçu", texte && la && /\.(html?|svg)$/i.test(f.chemin)],
      ["md", "Aperçu", texte && f.etat !== "D" && /\.(md|markdown)$/i.test(f.chemin)],
      ["diff", "Changements", texte && vue.lignes.length && "MR".includes(f.etat)],
      ["apres", "Fichier", texte && vue.apres != null],
      ["avant", "Avant", texte && vue.avant != null]
    ].filter(m => m[2]);
  }
  function content() {
    const possible = modes(), body = $(".mf-body", dlg), bar = $(".mf-bar", dlg), f = fichier, j = ++jeton;
    if (!possible.some(m => m[0] === mode)) mode = (f.etat === "A" ? possible[0] : possible.find(m => m[0] === "diff") || possible.find(m => m[0] === "apres") || possible[0])?.[0] || "";
    bar.hidden = false;
    $("[role=group]", bar).innerHTML = possible.map(m => `<button data-mode="${m[0]}" aria-pressed="${m[0] === mode}">${m[1]}</button>`).join("");
    $("[data-copy]", bar).hidden = vue.genre !== "texte";
    const undo = $("[data-undo]", bar);
    undo.hidden = f.lourd;
    undo.textContent = f.remis ? "Rétablir" : "Annuler";
    undo.className = f.remis ? "" : "danger";
    undo.disabled = false;
    note([vue.message, vue.extrait && "Texte tiré du document : ouvre-le pour voir sa mise en page.", mode === "page" && "La page telle qu’elle est maintenant."].filter(Boolean).join(" "));
    body.className = "mf-body mf-" + mode;
    body.replaceChildren();
    body.scrollTop = 0;
    if (vue.genre === "image") {
      for (const [id, nom, c] of [[vue.imageAvant, "Avant", "del"], [vue.imageApres, "Après", "add"]])
        if (id) body.append(h(`<figure><figcaption class="${c}">${nom}</figcaption><img alt="${nom}" src="/api/conv/image/${id}"></figure>`));
    } else if (mode === "md") body.append(h(`<div class="msg assistant">${md(vue.apres)}</div>`));
    else if (mode === "page") {
      note("Ouverture de la page…");
      api.get("/conv/modifs/page" + q({tour:version.tour, chemin:f.chemin})).then(d => {
        if (j !== jeton || !dlg) return;
        // cadre isolé : la page s’exécute sans accès au Labo ni aux fichiers du PC
        const frame = document.createElement("iframe");
        frame.setAttribute("sandbox", "allow-scripts");
        frame.referrerPolicy = "no-referrer";
        frame.title = "Aperçu de " + f.nom;
        frame.srcdoc = d.html;
        body.append(frame);
        note("La page telle qu’elle est maintenant.");
      }).catch(e => { if (j === jeton && dlg) note(e.message, true); });
    } else if (mode) {
      const max = 6000;
      let lignes = vue.lignes;
      if (mode !== "diff") {
        const t = vue[mode].split("\n");
        if (t.length > 1 && t[t.length - 1] === "") t.pop();
        lignes = t.slice(0, max).map((l, i) => [" ", i + 1, i + 1, l, "", ""]);
        if (t.length > max) note(`Seules les ${F.n(max, 0)} premières lignes sont affichées.`);
      }
      body.innerHTML = modifsLignes(lignes);
    }
  }
  async function undo(bouton) {
    const f = fichier, v = version, nom = esc(f.nom);
    if (etat().occupe) return toast("Qwen travaille encore : attends la fin de sa réponse.", "warn");
    if (!f.remis) {
      const quoi = f.etat === "A" ? `Retirer « ${nom} », que Qwen a créé ? Il part à la corbeille du PC.` : f.etat === "D" ? `Faire revenir « ${nom} » ?` : `Remettre « ${nom} » comme avant ?`;
      const suite = v.tour >= 0 && v.tour < v.total - 1 ? "<br><br>Les changements faits ensuite sur ce fichier partiront aussi." : "";
      if (!await modal({title:"Annuler ce changement ?", body:`<p>${quoi}${suite}<br><br>Le bouton « Rétablir » permet de changer d’avis.</p>`,
        buttons:[{label:"Garder", value:false}, {label:"Annuler le changement", kind:"danger", value:true}]})) return;
    }
    if (!dlg || fichier !== f) return;
    bouton.disabled = true;
    try {
      const r = await api.post("/conv/modifs/annuler", {tour:v.tour, chemin:f.chemin, retablir:!!f.remis});
      f.remis = r.remis;
      toast(r.remis ? `« ${nom} » remis comme avant.` : `« ${nom} » : changements rétablis.`, "good");
      CV.tick?.();
      if (dlg && fichier === f && vue) content();
    } catch (e) { fail(e); if (bouton.isConnected) bouton.disabled = false; }
  }
  function click(e) {
    const b = e.target.closest("button");
    if (!b) return;
    const {go:vers, file, mode:m} = b.dataset;
    if ("close" in b.dataset) close();
    else if (vers) load(vers === "tout" ? (version.tour < 0 ? version.total - 1 : -1) : vers === "+" ? version.tour + 1 : version.tour < 0 ? version.total - 1 : version.tour - 1);
    else if (file) { fichier = version.fichiers[+file]; show(true); }
    else if (m) { mode = m; content(); }
    else if ("copy" in b.dataset) convCopy(vue.apres ?? vue.avant);
    else if ("undo" in b.dataset) undo(b);
  }
  return {
    open, close, active:() => !!dlg,
    // nouvelle réponse : le panneau suit, sauf si on regardait une version plus ancienne
    update(n) { if (dlg && version && n > total && version.tour === total - 1) load(n - 1); else if (dlg && version && n > total) { total = version.total = n; const s = $("nav", dlg); s.hidden = false; $("[data-go='+']", s).disabled = version.tour < 0; $("span", s).textContent = version.tour < 0 ? `${n} réponses` : `${version.tour + 1} sur ${n}`; } }
  };
}
