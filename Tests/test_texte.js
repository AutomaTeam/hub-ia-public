// Exécuter avec node Tests/test_texte.js. Rendu des réponses sur le téléphone : mise en forme, couleurs et sûreté.
"use strict";
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const assert = require("node:assert/strict");
const ui = path.join(__dirname, "..", "Labo LLM", "ui");
const esc = s => String(s ?? "").replace(/[&<>"']/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
const { md, colorer } = vm.runInNewContext(fs.readFileSync(path.join(ui, "texte.js"), "utf8") + "\n({md, colorer})", { esc });
const contient = (src, ...bouts) => { const r = md(src); for (const b of bouts) assert.ok(r.includes(b), `« ${b} » absent de ${r}`); return r; };

// mise en forme
contient("# Titre\n\nUn **mot** et *un autre*, ~~barré~~ et `a < b`.", "<h2>Titre</h2>", "<b>mot</b>", "<em>un autre</em>", "<s>barré</s>", "<code>a &lt; b</code>");
contient("1. un\n2. deux\n   - petit\n   - autre\n3. trois", "<ol><li>un</li><li>deux<ul><li>petit</li><li>autre</li></ul></li><li>trois</li></ol>");
contient("4. suite\n5. fin", '<ol start="4">');
contient("- [x] fait\n- [ ] reste", '<li class="fait">fait</li>', '<li class="a-faire">reste</li>');
contient("- un\n\n- deux", "<ul><li>un</li><li>deux</li></ul>");
contient("| Nom | Prix |\n|:--|--:|\n| Café | 2 € |\n| `a|b` | x \\| y |", "<th>Nom</th>", '<th class="right">Prix</th>', '<td class="right">2 €</td>', "<code>a|b</code>", "x | y");
contient("> cité\n> **ici**", "<blockquote><p>cité<br><b>ici</b></p></blockquote>");
contient("Voir https://exemple.fr/a_b_c.\nEt [ici](https://exemple.fr/?a=1&b=2)", '<a href="https://exemple.fr/a_b_c"', "</a>.", 'href="https://exemple.fr/?a=1&amp;b=2"');
contient("1. Code :\n   ```py\n   x = 1\n   ```\n2. Suite", '<li>Code :<pre data-langue="py"><code>x = ', "</pre></li><li>Suite</li>");
assert.equal(md("fichier_un_deux et 2*3*4 et __init__.py"), "<p>fichier_un_deux et 2*3*4 et __init__.py</p>");
// un bloc encore en cours d'écriture s'affiche déjà comme du code
contient("Voici :\n```js\nconst a = 1;", '<pre data-langue="js"><code><span class="c-mot">const</span> a');

// couleurs
const py = colorer('def f(x):  # note\n    return "a#b" + str(12)', "python");
for (const b of ['<span class="c-mot">def</span>', '<span class="c-nom">f</span>', '<span class="c-note"># note</span>', '<span class="c-texte">&quot;a#b&quot;</span>', '<span class="c-nombre">12</span>']) assert.ok(py.includes(b), b + " absent de " + py);
assert.ok(colorer("+plus\n-moins", "diff").includes('<span class="c-plus">+plus</span>'));
assert.ok(colorer('<a href="x">', "html").includes('<span class="c-mot">&lt;a</span>'));
const texteSeul = html => html.replace(/<[^>]*>/g, "").replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&quot;/g, '"').replace(/&#39;/g, "'").replace(/&amp;/g, "&");
// aucune lettre perdue ni ajoutée, quel que soit le langage
for (const f of ["texte.js", "conversations.css", "index.html"]) {
  const t = fs.readFileSync(path.join(ui, f), "utf8").slice(0, 40000);
  for (const l of ["js", "py", "ps1", "css", "html", "sql", "json", "c", "diff", "inconnu", "constructor"]) assert.equal(texteSeul(colorer(t, l)), t, f + " en " + l);
}

// sûreté : rien de ce qu'écrit le modèle ne devient une balise ou un attribut
const PERMISES = /^<\/?(?:p|br|b|em|s|code|pre|h[2-6]|hr|blockquote|ul|ol|li|table|thead|tbody|tr|th|td|div|span|a)(?: (?:class|start|data-langue|tabindex|role|aria-label|href|target|rel)="[^"<>]*")*>$/;
const attaques = ["<script>alert(1)</script>", "<img src=x onerror=alert(1)>", "[x](javascript:alert(1))", '[x](https://a.fr/"onmouseover="alert(1))', "![x](https://a.fr/a.png)",
  "```js\"onload=alert(1)\n<b>\n```", "`<img src=x onerror=alert(1)>`", "\u00000\u0000 \u0000999\u0000", "| <script> | b |\n|---|---|\n| <img src=x onerror=1> | `</code><script>` |",
  "https://a.fr/<script>alert(1)</script>", "[**a**<svg onload=1>](https://a.fr)", "1. <iframe src=javascript:1>\n   > <style>*{}</style>", "```html\n<script>alert('x')</script>\n```",
  "<a href='javascript:1'>x</a>", "**<u onclick=1>**", "[a](https://a.fr/`x`\"b)", "https://a.fr/\"onclick=\"x"];
for (const a of attaques) for (const m of md(a).matchAll(/<[^>]*>/g)) assert.match(m[0], PERMISES, "Balise non prévue pour " + a);
for (const m of attaques.map(md).join("").matchAll(/href="([^"]*)"/g)) assert.match(m[1], /^https?:\/\//);
assert.ok(!md(attaques[7]).includes("undefined"));

// vitesse : une très longue réponse, et des textes piégés, restent instantanés
const longue = ("Un paragraphe **important** avec `du code`.\n\n- un\n- deux\n\n```py\nx = 1  # note\n```\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\n").repeat(800);
for (const [nom, t, max] of [["longue réponse", longue, 700], ["étoiles", "*".repeat(20000), 700], ["crochets", "[".repeat(20000), 700], ["accents graves", "` ".repeat(8000), 900],
  ["balises", "<a ".repeat(8000), 900], ["puces", "- a\n".repeat(8000), 900], ["citations", "> ".repeat(3000) + "x", 700], ["barres", "|".repeat(8000) + "\n" + "|-".repeat(4000), 900]]) {
  const t0 = performance.now(); md(t); const d = performance.now() - t0;
  assert.ok(d < max, `${nom} : ${Math.round(d)} ms`);
}
console.log("Texte des réponses · mise en forme, couleurs, sûreté et vitesse vérifiées");
