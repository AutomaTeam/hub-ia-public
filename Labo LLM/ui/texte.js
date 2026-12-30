"use strict";
/* Texte des réponses et des fiches : titres, listes, tableaux, citations et code coloré. Tout ce qui vient du modèle passe par
   esc() avant d’entrer dans la page : une balise écrite dans une réponse s’affiche, elle ne s’exécute jamais. */

/* ---------- code coloré ---------- */
const CODE_MOTS = (() => {
  const mots = s => new Set(s.split(" "));
  const js = mots("abstract any as async await boolean break case catch class const continue debugger declare default delete do else enum export extends false finally for from function get if implements import in instanceof interface keyof let namespace new null number of private protected public readonly return set static string super switch this throw true try type typeof undefined var void while with yield");
  const py = mots("False None True and as assert async await break case class continue def del elif else except finally for from global if import in is lambda match nonlocal not or pass raise return self try while with yield");
  const c = mots("abstract as auto base bool break byte case catch char class const constexpr continue decimal default defer delegate delete do double else enum event explicit extends extern false final finally fixed float fn for foreach func go goto if impl implements import in include inline int interface internal is let lock long loop match mod mut namespace new nil null nullptr object operator out override package params private protected pub public readonly ref return sbyte sealed self short signed sizeof static string struct super switch template this throw throws trait true try type typedef typename typeof uint ulong union unsafe unsigned use using var virtual void volatile where while yield");
  const sh = mots("begin break case catch continue do done elif else end esac exit export false fi finally for foreach function if in local param process return set switch then throw trap true try until while");
  const gd = mots("and as assert await break breakpoint class class_name const continue elif else enum extends false for func if in is match not null or pass preload return self signal static super true var void when while yield");
  const sql = mots("add all alter and as asc begin between by case check column commit constraint create cross default delete desc distinct drop else end exists foreign from full group having if in index inner insert into is join key left like limit not null offset on or order outer primary references right rollback select set table then transaction union unique update values view when where with");
  const json = mots("true false null");
  return {js, jsx:js, ts:js, tsx:js, mjs:js, javascript:js, typescript:js, py, python:py, c, cpp:c, "c++":c, h:c, cs:c, csharp:c, "c#":c, java:c, go:c,
    rust:c, rs:c, php:c, kotlin:c, swift:c, sh, bash:sh, shell:sh, zsh:sh, ps1:sh, powershell:sh, pwsh:sh, bat:sh, cmd:sh, gd, gdscript:gd, godot:gd, sql, json, jsonc:json,
    yaml:json, yml:json, toml:json, ini:json, css:new Set(), scss:new Set(), html:null, xml:null, svg:null, xaml:null, vue:null, diff:null, patch:null};
})();
const CODE_DIESE = /^(py|python|sh|bash|shell|zsh|ps1|powershell|pwsh|gd|gdscript|godot|yaml|yml|toml|ini|php)$/;
const codeBout = (classe, texte) => `<span class="${classe}">${esc(texte)}</span>`;

function colorer(code, langue) {
  const l = String(langue || "").toLowerCase();
  if (code.length > 60000 || !Object.hasOwn(CODE_MOTS, l)) return esc(code);
  if (l === "diff" || l === "patch") {
    return code.split("\n").map(x => /^\+/.test(x) ? codeBout("c-plus", x) : /^-/.test(x) ? codeBout("c-moins", x) : /^@@/.test(x) ? codeBout("c-note", x) : esc(x)).join("\n");
  }
  const mots = CODE_MOTS[l], balises = mots === null;
  const chaine = String.raw`"(?:\\[\s\S]|[^"\\\n])*"?|'(?:\\[\s\S]|[^'\\\n])*'?`;
  const motif = balises ? /(<!--[\s\S]*?(?:-->|$))|("[^"\n]*"|'[^'\n]*')|(<\/?[\w:.-]+|\/?>)/g
    : new RegExp([
      `(${CODE_DIESE.test(l) ? "<#[\\s\\S]*?(?:#>|$)|#[^\\n]*" : l === "sql" ? "--[^\\n]*|/\\*[\\s\\S]*?(?:\\*/|$)" : /^s?css$/.test(l) ? "/\\*[\\s\\S]*?(?:\\*/|$)" : "//[^\\n]*|/\\*[\\s\\S]*?(?:\\*/|$)"})`,
      `("""[\\s\\S]*?(?:"""|$)|'''[\\s\\S]*?(?:'''|$)|\`(?:\\\\[\\s\\S]|[^\`\\\\])*\`?|${chaine})`,
      String.raw`(\b\d[\d_]*(?:\.\d+)?(?:[eE][+-]?\d+)?[a-zA-Z%]*|#[0-9a-fA-F]{3,8}\b)`,
      String.raw`([A-Za-z_][\w]*)(?=(\s*\()|)`].join("|"), "g");
  let sortie = "", fin = 0;
  for (const m of code.matchAll(motif)) {
    let classe = "";
    if (m[1]) classe = "c-note";
    else if (m[2]) classe = "c-texte";
    else if (m[3]) classe = balises ? "c-mot" : "c-nombre";
    else if (m[4]) classe = mots.has(l === "sql" ? m[4].toLowerCase() : m[4]) ? "c-mot" : m[5] ? "c-nom" : "";
    if (!classe) continue;
    sortie += esc(code.slice(fin, m.index)) + codeBout(classe, m[0]);
    fin = m.index + m[0].length;
  }
  return sortie + esc(code.slice(fin));
}

/* ---------- une ligne de texte ---------- */
function mdLigne(texte) {
  const gardes = [], garder = html => `\u0000${gardes.push(html) - 1}\u0000`;
  const lien = (nom, url) => garder(`<a href="${url}" target="_blank" rel="noopener noreferrer">${nom}</a>`);
  let s = texte.replace(/(`+)(?!`)([^\n]*?[^`\n])\1(?!`)/g, (_, b, c) => garder(`<code>${esc(b.length > 1 ? c.trim() : c)}</code>`));
  s = esc(s)
    .replace(/&lt;(\/?)(br|p|div|img|a|h\d|span|picture|source|table|tr|td|th|thead|tbody|ul|li|ol|em|strong|b|i|sup|sub|details|summary|center)\b(?:(?!&gt;|&lt;).)*&gt;/gi, "")
    .replace(/!\[[^\]\n]*\]\([^)\s]+[^)\n]*\)/g, "")
    .replace(/\[([^\[\]\n]+)\]\((https?:\/\/[^)\s\u0000]+)[^)\n\u0000]*\)/g, (_, n, u) => lien(n, u))
    .replace(/\bhttps?:\/\/[^\s<>\u0000]+/g, u => {
      const reste = u.match(/(?:&quot;|&#39;|&gt;|&lt;|[.,;:!?)\]*_])+$/)?.[0] || "";
      const net = u.slice(0, u.length - reste.length);
      return lien(net, net) + reste;
    });
  s = s.replace(/\*\*(?=\S)([^\n]*?\S)\*\*/g, "<b>$1</b>").replace(/(^|[^\w])__(?=\S)([^\n]*?\S)__(?!\w|\.\w|\()/g, "$1<b>$2</b>")
    .replace(/(^|[^\w*])\*(?=[^\s*])([^*\n]*[^\s*])\*(?![\w*])/g, "$1<em>$2</em>").replace(/(^|[^\w])_(?=[^\s_])([^_\n]*[^\s_])_(?!\w)/g, "$1<em>$2</em>")
    .replace(/~~(?=\S)([^~\n]*\S)~~/g, "<s>$1</s>");
  // un lien peut contenir du code gardé avant lui : deux passages suffisent
  for (let i = 0; i < 2; i++) s = s.replace(/\u0000(\d+)\u0000/g, (_, n) => gardes[n] ?? "");
  return s;
}

/* ---------- blocs ---------- */
const MD_LISTE = /^(\s*)([-*+•]|\d{1,9}[.)])\s+(.*)$/;
const MD_REGLE = /^\s*\|?\s*:?-+:?\s*(?:\|\s*:?-+:?\s*)*\|?\s*$/;
const mdRetrait = l => l.match(/^\s*/)[0].replace(/\t/g, "    ").length;

function mdCellules(ligne) {
  const cellules = [""];
  let code = false;
  const l = ligne.trim().replace(/^\|/, "").replace(/([^\\])\|$/, "$1");
  for (let i = 0; i < l.length; i++) {
    if (l[i] === "`") code = !code;
    if (l[i] === "\\" && l[i + 1] === "|") { cellules[cellules.length - 1] += "|"; i++; }
    else if (l[i] === "|" && !code) cellules.push("");
    else cellules[cellules.length - 1] += l[i];
  }
  return cellules.map(c => c.trim());
}

function mdBlocs(lignes, niveau = 0) {
  const sortie = [];
  let texte = [];
  const clore = () => { if (texte.length) { sortie.push(`<p>${texte.map(mdLigne).join("<br>")}</p>`); texte = []; } };
  for (let i = 0; i < lignes.length; i++) {
    const l = lignes[i];
    if (!l.trim()) { clore(); continue; }
    const bloc = l.match(/^\s*(`{3,}|~{3,})\s*([\w+#.-]*)[^`]*$/);
    if (bloc) {
      clore();
      const fin = new RegExp(`^\\s*${bloc[1][0]}{${bloc[1].length},}\\s*$`), code = [], retrait = mdRetrait(l);
      while (++i < lignes.length && !fin.test(lignes[i])) code.push(retrait ? lignes[i].replace(new RegExp(`^\\s{0,${retrait}}`), "") : lignes[i]);
      sortie.push(`<pre${bloc[2] ? ` data-langue="${esc(bloc[2])}"` : ""}><code>${colorer(code.join("\n"), bloc[2])}</code></pre>`);
      continue;
    }
    const titre = l.match(/^\s{0,3}(#{1,6})\s+(.*?)\s*#*$/);
    if (titre) { clore(); const n = Math.max(2, titre[1].length); sortie.push(`<h${n}>${mdLigne(titre[2])}</h${n}>`); continue; }
    if (/^\s{0,3}([-*_])(?:\s*\1){2,}\s*$/.test(l)) { clore(); sortie.push("<hr>"); continue; }
    if (niveau < 8 && /^\s{0,3}>/.test(l)) {
      clore();
      const cite = [];
      while (i < lignes.length && /^\s{0,3}>/.test(lignes[i])) cite.push(lignes[i++].replace(/^\s{0,3}>\s?/, ""));
      i--;
      sortie.push(`<blockquote>${mdBlocs(cite, niveau + 1)}</blockquote>`);
      continue;
    }
    if (l.includes("|") && i + 1 < lignes.length && lignes[i + 1].includes("-") && MD_REGLE.test(lignes[i + 1])) {
      const tetes = mdCellules(l), regles = mdCellules(lignes[i + 1]);
      if (tetes.length === regles.length) {
        clore();
        const cotes = regles.map(r => /^:-+:$/.test(r) ? "center" : /-:$/.test(r) ? "right" : "");
        const cellule = (t, c, j) => `<${t}${cotes[j] ? ` class="${cotes[j]}"` : ""}>${mdLigne(c || "")}</${t}>`;
        const corps = [];
        for (i += 2; i < lignes.length && lignes[i].trim() && lignes[i].includes("|"); i++) corps.push(mdCellules(lignes[i]));
        i--;
        sortie.push(`<div class="tablewrap md-tableau" tabindex="0" role="group" aria-label="Tableau"><table><thead><tr>${tetes.map((c, j) => cellule("th", c, j)).join("")}</tr></thead><tbody>${
          corps.map(r => `<tr>${tetes.map((_, j) => cellule("td", r[j], j)).join("")}</tr>`).join("")}</tbody></table></div>`);
        continue;
      }
    }
    const puce = l.match(MD_LISTE);
    if (niveau < 8 && puce) {
      clore();
      const base = mdRetrait(l), ordre = /\d/.test(puce[2]), elements = [];
      for (; i < lignes.length; i++) {
        const x = lignes[i], m = x.match(MD_LISTE), r = mdRetrait(x);
        if (m && r <= base + 1) {
          if (r < base || /\d/.test(m[2]) !== ordre) break;
          elements.push([m[3]]);
        } else if (!x.trim()) {
          const suite = lignes.slice(i + 1).find(y => y.trim());
          if (suite == null || (mdRetrait(suite) <= base && !MD_LISTE.test(suite))) break;
          elements.at(-1).push("");
        } else if (r > base) elements.at(-1).push(x.replace(/^\t/, "    ").replace(new RegExp(`^\\s{0,${base + (ordre ? 3 : 2)}}`), ""));
        else break;
      }
      i--;
      const debut = ordre ? parseInt(puce[2], 10) : 1;
      sortie.push(`<${ordre ? "ol" : "ul"}${ordre && debut !== 1 ? ` start="${debut}"` : ""}>${elements.map(e => {
        const case_ = e[0].match(/^\[([ xX])\]\s+(.*)$/);
        const dedans = mdBlocs(case_ ? [case_[2], ...e.slice(1)] : e, niveau + 1).replace(/^<p>([\s\S]*?)<\/p>/, "$1");
        return `<li${case_ ? ` class="${case_[1] === " " ? "a-faire" : "fait"}"` : ""}>${dedans}</li>`;
      }).join("")}</${ordre ? "ol" : "ul"}>`);
      continue;
    }
    texte.push(l);
  }
  clore();
  return sortie.join("");
}

function md(src) {
  return mdBlocs(String(src ?? "").replace(/\u0000/g, "").replace(/\r\n?/g, "\n").split("\n"));
}
