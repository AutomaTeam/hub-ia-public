/* Petits graphiques SVG sans dependance : courbes, barres, radar, nuage de points. */
const Charts = (() => {
  const NS = "http://www.w3.org/2000/svg";
  const PALETTE = ["var(--c-glace)", "var(--c-menthe)", "var(--c-ambre)", "var(--c-corail)", "var(--c-lilas)", "var(--c-gris)", "var(--c-mousse)", "var(--c-cuivre)"];
  const esc = s => String(s ?? "").replace(/[&<>"]/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]));
  let tipEl, tipOwner = null, tipEvent;
  function tip(html, ev, owner = null) {
    if (tipOwner && tipOwner !== owner) tipOwner.querySelector(".hair")?.style.setProperty("display", "none");
    tipOwner = html ? owner : null; tipEvent = ev;
    if (!html && !tipEl) return;
    if (!tipEl) { tipEl = document.createElement("div"); tipEl.className = "tip"; document.body.appendChild(tipEl); }
    if (!html) { tipEl.style.display = "none"; return; }
    tipEl.innerHTML = html; tipEl.style.display = "block";
    const x = Math.min(ev.clientX + 14, innerWidth - tipEl.offsetWidth - 8), y = Math.min(ev.clientY + 14, innerHeight - tipEl.offsetHeight - 8);
    tipEl.style.left = x + "px"; tipEl.style.top = y + "px";
  }
  // Au doigt, le navigateur ne signale pas la sortie du graphique : défiler ou toucher ailleurs ferme la bulle.
  for (const type of ["scroll", "pointerdown"]) addEventListener(type, e => {
    if (tipOwner && (type === "scroll" ? e.target.contains?.(tipOwner) : !tipOwner.contains(e.target))) tip(null);
  }, { capture: true, passive: true });
  function niceMax(v) {
    if (!v || v <= 0) return 1;
    const p = Math.pow(10, Math.floor(Math.log10(v))); const n = v / p;
    return (n <= 1 ? 1 : n <= 2 ? 2 : n <= 2.5 ? 2.5 : n <= 5 ? 5 : 10) * p;
  }
  const fmtDefault = v => (Math.abs(v) >= 100 ? v.toFixed(0) : Math.abs(v) >= 10 ? v.toFixed(1) : v.toFixed(2)).replace(/\.0+$/, "");

  /* series: [{name, color, points:[[x,y]...]}] ; options: {height, ymax, ymin, yfmt, xfmt, area} */
  function line(el, series, o = {}) {
    const W = el.clientWidth || 600, H = o.height || 180, L = 44, R = 10, T = 10, B = 22;
    const xs = series.flatMap(s => s.points.map(p => p[0])), ys = series.flatMap(s => s.points.map(p => p[1])).filter(v => v != null);
    if (!xs.length) { if (tipOwner === el) tip(null); el.innerHTML = `<div class="empty small">${o.empty || "Pas encore de données"}</div>`; return; }
    const x0 = o.xmin ?? Math.min(...xs), x1 = o.xmax ?? Math.max(...xs), y0 = o.ymin ?? 0, y1 = o.ymax ?? niceMax(Math.max(...ys, 0.0001) * 1.05);
    const X = x => L + (x1 === x0 ? 0 : (x - x0) / (x1 - x0)) * (W - L - R), Y = y => T + (1 - (y - y0) / (y1 - y0 || 1)) * (H - T - B);
    const yf = o.yfmt || fmtDefault, xf = o.xfmt || (v => v);
    let g = "";
    for (let i = 0; i <= 4; i++) { const v = y0 + (y1 - y0) * i / 4, y = Y(v); g += `<line class="gridl" x1="${L}" x2="${W - R}" y1="${y}" y2="${y}"/><text x="${L - 6}" y="${y + 4}" text-anchor="end">${esc(yf(v))}</text>`; }
    for (let i = 0; i <= 4; i++) { const v = x0 + (x1 - x0) * i / 4; g += `<text x="${X(v)}" y="${H - 5}" text-anchor="middle">${esc(xf(v))}</text>`; }
    series.forEach((s, i) => {
      const c = s.color || PALETTE[i % PALETTE.length];
      const pts = s.points.filter(p => p[1] != null);
      if (!pts.length) return;
      const d = pts.map((p, j) => (j ? "L" : "M") + X(p[0]).toFixed(1) + "," + Y(p[1]).toFixed(1)).join("");
      if (o.area !== false) g += `<path d="${d}L${X(pts[pts.length - 1][0])},${Y(y0)}L${X(pts[0][0])},${Y(y0)}Z" fill="${c}" opacity=".10"/>`;
      g += `<path d="${d}" fill="none" stroke="${c}" stroke-width="1.8" stroke-linejoin="round"/>`;
      if (o.dots) pts.forEach(p => g += `<circle cx="${X(p[0])}" cy="${Y(p[1])}" r="2.6" fill="${c}"/>`);
    });
    el.innerHTML = `<svg viewBox="0 0 ${W} ${H}" height="${H}">${g}<line class="hair" x1="0" x2="0" y1="${T}" y2="${H - B}" stroke="#ffffff30" style="display:none"/></svg>` +
      (series.length > 1 || o.legend ? `<div class="legend">${series.map((s, i) => `<span><i style="background:${s.color || PALETTE[i % 8]}"></i>${esc(s.name)}</span>`).join("")}</div>` : "");
    const svg = el.querySelector("svg"), hair = svg.querySelector(".hair");
    svg.onmousemove = ev => {
      const r = svg.getBoundingClientRect(), px = (ev.clientX - r.left) * W / r.width;
      if (px < L || px > W - R) { hair.style.display = "none"; tip(null); return; }
      const xv = x0 + (px - L) / (W - L - R) * (x1 - x0);
      hair.setAttribute("x1", px); hair.setAttribute("x2", px); hair.style.display = "";
      const rows = series.map((s, i) => {
        let best = null; for (const p of s.points) if (p[1] != null && (!best || Math.abs(p[0] - xv) < Math.abs(best[0] - xv))) best = p;
        return best ? `<div><i style="display:inline-block;width:8px;height:8px;border-radius:2px;background:${s.color || PALETTE[i % 8]};margin-right:6px"></i>${esc(s.name)} : <b>${esc(yf(best[1]))}</b>${s.unit ? " " + s.unit : ""}</div>` : "";
      }).join("");
      tip(`<div class="dim">${esc(xf(xv))}</div>${rows}`, ev, el);
    };
    svg.onmouseleave = () => { hair.style.display = "none"; tip(null); };
    if (tipOwner === el) svg.onmousemove(tipEvent);   // graphique en direct : la bulle suit les nouvelles mesures
  }

  function spark(el, values, color = PALETTE[0], max) {
    const W = 200, H = 34, v = values.filter(x => x != null);
    if (v.length < 2) { el.innerHTML = ""; return; }
    const m = max || Math.max(...v, 0.001);
    const d = v.map((y, i) => (i ? "L" : "M") + (i / (v.length - 1) * W).toFixed(1) + "," + (H - y / m * (H - 2)).toFixed(1)).join("");
    el.innerHTML = `<svg viewBox="0 0 ${W} ${H}" preserveAspectRatio="none" width="100%" height="100%"><path d="${d}L${W},${H}L0,${H}Z" fill="${color}" opacity=".25"/><path d="${d}" fill="none" stroke="${color}" stroke-width="1.5" vector-effect="non-scaling-stroke"/></svg>`;
  }

  /* items: [{label, value, color, sub, title}] */
  function bars(el, items, o = {}) {
    if (!items.length) { el.innerHTML = `<div class="empty small">${o.empty || "Aucune donnée"}</div>`; return; }
    const max = o.max || niceMax(Math.max(...items.map(i => i.value || 0)));
    const f = o.fmt || fmtDefault;
    el.innerHTML = `<div style="display:grid;grid-template-columns:minmax(120px,${o.labelWidth || "34%"}) 1fr 64px;gap:7px 10px;align-items:center">` +
      items.map((it, i) => `<div class="small" style="overflow:hidden;text-overflow:ellipsis;white-space:nowrap" title="${esc(it.title || it.label)}">${esc(it.label)}${it.sub ? ` <span class="dim">${esc(it.sub)}</span>` : ""}</div>
        <div style="height:14px;background:var(--line);border-radius:4px;overflow:hidden"><div style="height:100%;width:${Math.max(0, Math.min(100, (it.value || 0) / max * 100))}%;background:${it.color || PALETTE[i % 8]};border-radius:4px;transition:width .5s"></div></div>
        <div class="small num right">${it.value == null ? "—" : esc(f(it.value))}${o.unit ? " " + o.unit : ""}</div>`).join("") + "</div>";
  }

  /* axes: [{key,label}], series: [{name,color,values:{key:0..100}}] */
  function radar(el, axes, series, o = {}) {
    const S = o.size || 320, c = S / 2, r = S / 2 - 52, n = axes.length;
    if (n < 3 || !series.length) { el.innerHTML = `<div class="empty small">${o.empty || "Au moins 3 suites notées sont nécessaires pour le radar"}</div>`; return; }
    const pt = (i, v) => { const a = -Math.PI / 2 + i * 2 * Math.PI / n; return [c + Math.cos(a) * r * v, c + Math.sin(a) * r * v]; };
    let g = "";
    for (let k = 1; k <= 4; k++) g += `<polygon points="${axes.map((_, i) => pt(i, k / 4).join(",")).join(" ")}" fill="none" stroke="var(--line)"/>`;
    axes.forEach((a, i) => {
      const [x, y] = pt(i, 1), [lx, ly] = pt(i, 1.2);
      g += `<line x1="${c}" y1="${c}" x2="${x}" y2="${y}" stroke="var(--line)"/><text x="${lx}" y="${ly + 4}" text-anchor="${Math.abs(lx - c) < 8 ? "middle" : lx > c ? "start" : "end"}">${esc(a.label)}</text>`;
    });
    series.forEach((s, j) => {
      const col = s.color || PALETTE[j % 8];
      const pts = axes.map((a, i) => pt(i, Math.max(0, Math.min(1, (s.values[a.key] ?? 0) / 100))).join(","));
      g += `<polygon points="${pts.join(" ")}" fill="${col}" fill-opacity=".14" stroke="${col}" stroke-width="2"/>`;
      axes.forEach((a, i) => { const [x, y] = pt(i, Math.max(0, Math.min(1, (s.values[a.key] ?? 0) / 100))); g += `<circle cx="${x}" cy="${y}" r="3" fill="${col}"><title>${esc(s.name)} — ${esc(a.label)} : ${s.values[a.key] ?? "—"}</title></circle>`; });
    });
    el.innerHTML = `<svg viewBox="-80 -6 ${S + 160} ${S + 12}" style="max-width:${S + 200}px;margin:auto">${g}</svg><div class="legend" style="justify-content:center">${series.map((s, j) => `<span><i style="background:${s.color || PALETTE[j % 8]}"></i>${esc(s.name)}</span>`).join("")}</div>`;
  }

  /* points: [{x,y,label,color,r}] */
  function scatter(el, points, o = {}) {
    const W = el.clientWidth || 600, H = o.height || 300, L = 50, R = 16, T = 14, B = 40;
    const pts = points.filter(p => p.x != null && p.y != null);
    if (!pts.length) { el.innerHTML = `<div class="empty small">${o.empty || "Aucune donnée"}</div>`; return; }
    const x1 = niceMax(Math.max(...pts.map(p => p.x)) * 1.08), y1 = o.ymax || niceMax(Math.max(...pts.map(p => p.y)) * 1.05);
    const X = x => L + x / x1 * (W - L - R), Y = y => T + (1 - y / y1) * (H - T - B);
    let g = "";
    for (let i = 0; i <= 4; i++) {
      const yv = y1 * i / 4, xv = x1 * i / 4;
      g += `<line class="gridl" x1="${L}" x2="${W - R}" y1="${Y(yv)}" y2="${Y(yv)}"/><text x="${L - 6}" y="${Y(yv) + 4}" text-anchor="end">${fmtDefault(yv)}</text>`;
      g += `<line class="gridl" y1="${T}" y2="${H - B}" x1="${X(xv)}" x2="${X(xv)}"/><text x="${X(xv)}" y="${H - B + 15}" text-anchor="middle">${fmtDefault(xv)}</text>`;
    }
    g += `<text x="${(L + W - R) / 2}" y="${H - 4}" text-anchor="middle">${esc(o.xlabel || "")}</text><text x="12" y="${(T + H - B) / 2}" transform="rotate(-90 12 ${(T + H - B) / 2})" text-anchor="middle">${esc(o.ylabel || "")}</text>`;
    pts.forEach((p, i) => {
      const col = p.color || PALETTE[i % 8];
      g += `<g class="pt" data-i="${i}"><circle cx="${X(p.x)}" cy="${Y(p.y)}" r="${p.r || 7}" fill="${col}" fill-opacity=".75" stroke="${col}" stroke-width="2"/>` +
        (X(p.x) > W * 0.62 ? `<text x="${X(p.x) - 10}" y="${Y(p.y) + 4}" text-anchor="end" style="fill:var(--text);font-size:11px">${esc((p.label || "").slice(0, 30))}</text></g>`
          : `<text x="${X(p.x) + 10}" y="${Y(p.y) + 4}" style="fill:var(--text);font-size:11px">${esc((p.label || "").slice(0, 30))}</text></g>`);
    });
    el.innerHTML = `<svg viewBox="0 0 ${W} ${H}" height="${H}">${g}</svg>`;
    el.querySelectorAll(".pt").forEach(n => {
      const p = pts[+n.dataset.i];
      n.onmousemove = ev => tip(`<b>${esc(p.label)}</b><br>${esc(o.xlabel)} : ${fmtDefault(p.x)}<br>${esc(o.ylabel)} : ${fmtDefault(p.y)}${p.extra ? "<br>" + p.extra : ""}`, ev, el);
      n.onmouseleave = () => tip(null);
      if (p.onclick) { n.style.cursor = "pointer"; n.onclick = p.onclick; }
    });
  }

  return { line, spark, bars, radar, scatter, PALETTE, niceMax, tip };
})();
