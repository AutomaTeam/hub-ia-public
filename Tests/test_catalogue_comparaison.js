"use strict";
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const assert = require("node:assert/strict");
const src = fs.readFileSync(path.join(__dirname, "..", "Labo LLM", "ui", "app.js"), "utf8");
const extract = (start, end) => src.slice(src.indexOf(start), src.indexOf(end, src.indexOf(start)));
const runs = [1,2].map(id => ({
  id, status:"terminé", model_key:"same-model", options:{ngl:0},
  model_name:"Modèle", summary:{score:90, vram_peak:7}
}));
const state = {runner:{current:{run_id:2, total:44, done:8}, queue:[]}};
const progress = {};
const ctx = vm.createContext({
  api:{get:async () => runs}, S:state, esc:String, statusPill:String,
  scoreBar:String, onLive:fn=>fn(), $:()=>progress
});
vm.runInContext(extract("function auxiliaryWeight(", "async function localModels(") +
  extract("async function compareRuns(", "PAGES.compare ="),ctx);
const make = (key,level,bits) => ({key,fit:{level},bits});
const draft = make("Q8/dflash-Muse-Glimmer-Q8_0.gguf","gpu",8.5);
const main = make("Muse-Glimmer-Q4_K_M.gguf","mixte",4.8);
const model = {recommended:draft.key,variants:[draft,main]};
ctx.standaloneVariants(model);
assert.deepEqual(model.variants,[main]);
assert.equal(model.recommended,main.key);
assert.ok(ctx.auxiliaryWeight("C:\\test\\model-DFlash2-Q4.gguf"));
assert.ok(!ctx.auxiliaryWeight("Qwen3.8-Flash-Next-Q8_0.gguf"));
const only = {recommended:draft.key,variants:[draft]};
ctx.standaloneVariants(only);
assert.equal(only.recommended,null);
assert.equal(only.variants.length,0);
(async () => {
  const el = {isConnected:true};
  const rows = await ctx.compareRuns(el,["2","1"]);
  assert.equal(rows[0].runs[0],2);
  assert.notEqual(rows[0].model_key,rows[1].model_key);
  assert.equal(rows[0].summary.vram_peak,null);
  assert.equal(runs[0].summary.vram_peak,7);
  await assert.rejects(ctx.compareRuns(el,["2","2"]));
  await assert.rejects(ctx.compareRuns(el,["1","3"]));
  runs[1].status="en cours";
  await ctx.compareRuns(el,["1","2"]);
  assert.match(el.innerHTML,/#\/run\/2/);
  assert.match(progress.textContent,/8 \/ 44/);
  console.log("Catalogue et comparaison validés");
})().catch(err=>{ console.error(err); process.exitCode=1; });
