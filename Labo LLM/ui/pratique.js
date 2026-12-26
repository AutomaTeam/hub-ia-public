"use strict";

const Pratique = (() => {
  const names = {outils_reels:"Outils", mcp_reel:"MCP", code_integral:"Python"};
  const pending = r => ["en cours","en attente"].includes(r.status);
  const selected = r => r.suites.some(id => PRACTICE.includes(id));

  function card(r) {
    const by = r.summary?.by_suite || {};
    const complete = id => by[id]?.scored > 0 && by[id].scored === by[id].n;
    const total = r.status === "terminé" && PRACTICE.every(complete)
      ? PRACTICE.reduce((sum,id) => sum + by[id].score,0)/3 : null;
    const tiles = PRACTICE.map(id => {
      const row = by[id];
      const code = id === "code_integral";
      const passed = complete(id) ? code ? (row.strict_cases ?? Math.round(row.score * 9 * row.n / 100)) : row.passed : null;
      const hint = passed != null ? (code ? `${row.passed}/${row.n} fichiers complets` : "scénarios réussis")
        : !r.suites.includes(id) ? "hors sélection" : row ? "incomplet" : r.status;
      return `<button type="button" class="pr-tile" data-domain="${id}" aria-expanded="false"
          ${row?.n ? "" : "disabled"}>
        <span>${names[id]}</span><b>${passed==null ? "—" : `${passed}<small>/${row.n*(code?9:1)}</small>`}</b>
        <span class="pr-track"><i style="width:${row?.score || 0}%"></i></span>
        <small>${esc(hint)}</small>
      </button>`;
    }).join("");
    const progress = r.progress ? `<p class="small muted" role="status">${r.progress.length} épreuve(s) enregistrée(s) · ${esc(r.progress.at(-1)?.title || "Préparation du modèle")}</p>` : "";
    return {total, html:`<article class="card pr-card" data-run="${r.id}">
      <header><div><a href="#/run/${r.id}">${esc(r.model_name)}</a>
        <div class="muted small">#${r.id} · ${F.date(r.created)} · ${esc(r.quant || r.model_kind)}</div></div>
        ${total == null ? statusPill(r.status) : `<strong>${F.score(total)}<small> / 100</small></strong>`}</header>
      ${progress}
      <div class="pr-tiles">${tiles}</div>
      ${by.code_integral?.functional_cases > by.code_integral?.strict_cases ? `<p class="small muted">Sans balises Markdown, Python atteint ${by.code_integral.functional_cases}/${by.code_integral.cases} cas. La note porte sur le fichier brut.</p>` : ""}
      <div class="pr-details" hidden></div></article>`};
  }

  async function page(el) {
    el.innerHTML = `<div class="head"><div><a class="small" href="#/results">← Résultats</a>
      <h1>Tests pratiques</h1><p>Dernière exécution pratique de chaque modèle. Ouvre un domaine pour examiner les appels ou le code.</p></div>
      ${S.sys.practical ? '<a class="btn primary" href="#/tests/pratique">Préparer un test</a>' : ""}</div>
      <div class="expert-hint">Trois domaines de même poids. Pour les outils et MCP, la séquence, les arguments et la réponse doivent être exacts. Pour Python, chaque entrée réussie compte.
        <details><summary>Comment les tests fonctionnent</summary>
          <p>Les fonctions du musée s’exécutent en mémoire. Le Labo découvre les outils de stock et de livraison sur un serveur MCP local isolé, puis renvoie leurs résultats au modèle. Aucune connexion à tes services personnels.</p>
          <p>Chaque programme Python est exécuté tel quel dans Docker sans réseau, avec 9 entrées cachées et 2 secondes par entrée. Le code entouré de balises Markdown échoue au contrôle du fichier brut.</p>
        </details></div>
      ${S.sys.practical ? "" : '<p class="muted">Les résultats sont accessibles. Relance le Labo pour activer les nouvelles épreuves.</p>'}
      <section class="pr-grid"></section>`;
    const grid = $(".pr-grid",el);
    let next = 0, signature = "";
    async function refresh() {
      if (Date.now() < next || !el.isConnected) return;
      next = Infinity;
      try {
        const runs = (await api.get("/runs")).filter(selected);
        if (!el.isConnected) return;
        const latest = new Map();
        for (const r of runs) if (!latest.has(r.model_key)) latest.set(r.model_key,r);
        const current = [...latest.values()].find(r=>r.status === "en cours");
        if (current) {
          const data = await api.get("/runs/"+current.id+"?view=progress");
          current.progress = data.results.filter(x=>PRACTICE.includes(x.suite));
        }
        const key = runs.map(r=>r.id+r.status+(r.progress?.length || 0)).join();
        next = Date.now() + (runs.some(pending) ? 5000 : 30000);
        if (key === signature && grid.childElementCount) return;
        signature = key;
        const cards = [...latest.values()].map(card).sort((a,b)=>(b.total ?? -1)-(a.total ?? -1));
        if (!cards.length) {
          grid.innerHTML = '<div class="card">Aucun test pratique enregistré.</div>';
          return;
        }
        const previous = new Map($$(".pr-card",grid).map(node=>[node.dataset.run,node]));
        const fragment = document.createDocumentFragment();
        for (const c of cards) {
          const node = h(c.html);
          const existing = previous.get(node.dataset.run);
          fragment.append(existing?.querySelector("[data-domain]:enabled") ? existing : node);
        }
        grid.replaceChildren(fragment);
      } catch (e) { next = Date.now()+10000; throw e; }
    }
    await refresh();
    if (!el.isConnected) return;
    onLive(refresh);
    bindDetails(grid);
  }

  function bindDetails(grid) {
    const cache = new Map();
    grid.onclick = async e => {
      const tile = e.target.closest("[data-domain]");
      if (!tile) return;
      const article = tile.closest(".pr-card");
      const id = article.dataset.run, domain = tile.dataset.domain, box = $(".pr-details", article);
      const closing = tile.getAttribute("aria-expanded") === "true";
      $$("[data-domain]",article).forEach(b=>b.setAttribute("aria-expanded",String(!closing && b === tile)));
      box.hidden = closing;
      if (closing) return;
      box.textContent = "Chargement…";
      try {
        if (!cache.has(id)) cache.set(id,api.get("/runs/"+id+"?view=compare").then(data=>data.results));
        const rows = (await cache.get(id)).filter(x=>x.suite === domain);
        if (!box.isConnected || tile.getAttribute("aria-expanded") !== "true") return;
        const cases = domain==="godot_4" ? 6 : domain==="code_integral" ? 9 : 0;
        box.innerHTML = rows.map(x=>`<button type="button"><span>${esc(x.title)}</span>
          <b>${x.score==null ? "Non évalué" : cases ? Math.round(x.score*cases)+"/"+cases : x.passed ? "Réussi" : "Échec"}</b>›</button>`).join("") || '<p class="muted small">Aucun détail disponible.</p>';
        $$("button",box).forEach((b,i)=>b.onclick=()=>showResult(rows[i]));
      } catch (error) { cache.delete(id); box.textContent="Détail indisponible. Réessaie dans un instant."; fail(error); }
    };
  }
  function trace(x) {
    if (!["mcp_reel","outils_reels"].includes(x.suite) || !x.output) {
      return `<pre class="out">${esc(x.output || "(vide)")}</pre>`;
    }
    const lines = x.output.split("\n");
    const html = [];
    let n = 0;
    for (let i=0; i<lines.length; i++) {
      const line = lines[i];
      if (line.startsWith("Réponse · ")) {
        const answer = [line.slice("Réponse · ".length), ...lines.slice(i+1)].join("\n");
        html.push(`<div class="pr-response">Réponse finale <b>${esc(answer || "(vide)")}</b></div>`);
        break;
      }
      const match = /^→ ([a-z0-9_]+)\((.*)\)( → erreur)?$/i.exec(line);
      if (match && lines[i+1]?.startsWith("← ")) {
        let reply = lines[++i].slice(2);
        try {
          const fields = Object.entries(JSON.parse(reply));
          reply = fields.map(([k,v])=>k+" = "+JSON.stringify(v)).join("\n");
        } catch { /* Conserver les retours non JSON. */ }
        html.push(`<div class="pr-step${match[3]?" pr-error":""}">
          <b>${++n} · ${esc(match[1])}${match[3] ? " · Erreur" : ""}</b>
          <code>${esc(match[2])}</code><span>Retour de l’outil</span><code>${esc(reply)}</code></div>`);
      } else {
        html.push(`<div class="pr-protocol">${esc(line)}</div>`);
      }
    }
    return html.join("");
  }

  return {page, trace, bindDetails};
})();
