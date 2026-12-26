"use strict";

// Relire les réponses déjà enregistrées sans renoter la base ni solliciter les modèles.
// Les autres domaines (notamment les consignes exactes) gardent leur note d'origine.
const Review = (() => {
  const keys = new Set(["expert_raisonnement","expert_connaissances","expert_contexte"]);
  const knownPrefix = String.raw`^(?:r[ée]ponse(?: finale)?\s*[:=：]\s*)?`;
  const knownSuffix = String.raw`\.?$`;
  const cache = new Map();

  // L'attendu enregistré est un motif Python. Ne jamais le compiler en JavaScript.
  function expected(x) {
    if (!keys.has(x.suite)) return "";
    const raw = x.expected || "";
    let v = "";
    if (raw.startsWith(knownPrefix) && raw.endsWith(knownSuffix)) {
      v = raw.slice(knownPrefix.length, -knownSuffix.length)
        .replaceAll("\\s*/\\s*", "/").replaceAll("\\s+", " ");
    } else if (raw.startsWith("\\A") && raw.endsWith("\\Z")) {
      v = raw.slice(2,-2);
    }
    return /^[A-Z0-9,:= /-]+$/.test(v) ? v : "";
  }

  function plain(line) {
    let v = line.trim();
    for (let n=0; n<4; n++) {
      const wrapped = v.match(/^(\*\*|__|\x60|\$\$|\$)(.+)\1$/);
      if (wrapped) v = wrapped[2].trim();
      v = v.replace(/^\\boxed\{(.+)\}$/,"$1").replace(/^\\(?:d?frac)\{(\d+)\}\{(\d+)\}$/, "$1/$2")
        .replace(/^r[ée]ponse(?: finale)?\s*[:=：]\s*/i,"").replace(/\.$/,"").trim();
    }
    return v.replaceAll("\\text{-}","-").replaceAll("{:}",":").replaceAll("\\ "," ")
      .replaceAll("−","-").replace(/\s*\/\s*/g,"/").replace(/\s+/g," ");
  }
  function detected(x) {
    const target = expected(x);
    if (!target || x.score !== 0 || !x.output || /réponse coupée|^erreur :/i.test(x.detail || "")) return false;
    const lines = x.output.trim().split(/\r?\n/).map(v=>v.trim()).filter(v => v && !/^\x60{3}\w*$/.test(v));
    if (!lines.length) return false;
    // Un résultat isolé au début ou à la fin, jamais un nombre quelconque dans les calculs.
    const candidates = [...new Set([lines[0], lines.at(-1)])].map(plain);
    return candidates.includes(target) && !candidates.some(v => v !== target && /^[A-Z0-9,:= /-]+$/.test(v));
  }

  function inspect(run) {
    const rows = run.results.filter(x=>EXPERT.includes(x.suite) && x.score != null);
    const matches = rows.filter(detected);
    const rates = EXPERT.map(k => {
      const tests = rows.filter(x=>x.suite===k);
      if (!tests.length) return null;
      const bonus = matches.filter(x=>x.suite===k).length;
      return Math.round((tests.reduce((n,x)=>n+x.score,0)+bonus)*1000/tests.length)/10;
    }).filter(v=>v != null);
    return { matches, adjusted:rates.length ? Math.round(rates.reduce((a,b)=>a+b,0)*10/rates.length)/10 : null,
      cut:rows.filter(x=>/réponse coupée/i.test(x.detail || "")).length,
      errors:rows.filter(x=>/^erreur :/i.test(x.detail || "")).length };
  }
  function summary(run, info) {
    const label = [info.matches.length + " écart" + (info.matches.length===1?"":"s") + " de format"];
    if (info.cut) label.push(info.cut + " réponse" + (info.cut===1?" coupée":"s coupées"));
    if (info.errors) label.push(info.errors + " erreur(s) technique(s)");
    return `<details class="review-row"><summary>
      <span><b>${esc(run.model_name)}</b><small>${label.join(" · ")}</small></span>
      <span class="review-numbers"><span>${F.score(run.summary.score)}</span><strong>${F.score(info.adjusted)}</strong></span>
    </summary>
    <div class="review-list">${info.matches.map(x=>`<button data-review-run="${run.id}" data-review-test="${esc(x.test_id)}">
      <span>${esc(x.title)}</span><code>${esc(expected(x))}</code></button>`).join("") || "<p>Aucune réponse supplémentaire détectée.</p>"}
      <a href="#/run/${run.id}">Détail de l’exécution #${run.id} →</a></div></details>`;
  }
  function bind(el,items) {
    $$("button[data-review-run]",el).forEach(b=>b.onclick=()=>{
      const match = items.get(+b.dataset.reviewRun)?.matches.find(x=>x.test_id===b.dataset.reviewTest);
      if (match) showResult(match);
    });
  }
  async function load(row) {
    if (!cache.has(row.id)) {
      const promise = api.get("/runs/"+row.id+"?view=review").then(inspect);
      cache.set(row.id,promise);
      try { await promise; } catch (e) { cache.delete(row.id); throw e; }
      if (cache.size>16) cache.delete(cache.keys().next().value);
    }
    return cache.get(row.id);
  }
  function panel(el, rows) {
    el.hidden = !rows.length;
    el.innerHTML = "";
    if (!rows.length) return;
    const ordered = [...rows].sort((a,b)=>b.summary.score-a.summary.score);
    const top = ordered[0], fast = ordered.filter(r=>r.summary.tg>0).sort((a,b)=>b.summary.tg-a.summary.tg)[0];
    const card = (title,r,v) => `<a class="review-metric" href="#/run/${r.id}"><small>${title}</small><strong>${v}</strong><span>${esc(r.model_name)}</span></a>`;
    el.innerHTML = `<div class="review-metrics">${card("Meilleur score strict",top,F.score(top.summary.score)+" / 100")}${fast?card("Écriture médiane",fast,F.tps(fast.summary.tg)):""}</div>
      <div class="review-tools"><div><b>Réponses et mise en forme</b><p>Vérifier si une réponse correcte a perdu des points à cause de sa présentation.</p></div>
      <button>Analyser les réponses</button></div><div class="review-output" aria-live="polite"></div>`;
    const action = $("button",el), out = $(".review-output",el);
    action.onclick = async () => {
      if (out.childElementCount) {
        out.hidden=!out.hidden;
        action.textContent=out.hidden?"Afficher l’analyse":"Masquer l’analyse";
        return;
      }
      action.disabled=true;
      const items=new Map(), queue=[...ordered];
      let failed = false;
      async function worker() {
        while (queue.length && action.isConnected) {
          const r=queue.shift();
          items.set(r.id,await load(r));
          if (failed) return;
          action.textContent=`Lecture ${items.size}/${ordered.length}`;
        }
      }
      try {
        await Promise.all([worker(),worker()]);
        if (!action.isConnected) return;
        out.innerHTML=`<p>Le second score estime le résultat si on accepte une réponse exacte et isolée en début ou fin de texte, même avec du Markdown ou une explication. Cette estimation concerne le raisonnement, les connaissances et le contexte. Les notes enregistrées sont conservées.</p>
          <div class="review-head"><span>Modèle · ouvrir pour vérifier</span><span class="review-numbers"><span>Strict</span><span>Estimé</span></span></div>
          ${ordered.map(r=>summary(r,items.get(r.id))).join("")}`;
        bind(out,items);
        action.textContent="Masquer l’analyse";
      } catch(e) { failed=true; queue.length=0; fail(e); action.textContent="Réessayer"; }
      finally { action.disabled=false; }
    };
  }
  return {panel, detected, expected, inspect};
})();
