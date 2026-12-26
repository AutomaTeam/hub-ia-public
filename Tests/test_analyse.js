// Exécuter avec node Tests/test_analyse.js. Aucune connexion au Hub.
"use strict";
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const assert = require("node:assert/strict");
const root = path.join(__dirname, "..", "Labo LLM");
const source = fs.readFileSync(path.join(root,"ui","analyse.js"),"utf8");
const review = vm.runInNewContext(source + "\nReview");
const refs = JSON.parse(fs.readFileSync(path.join(__dirname,"expert_references.json"),"utf8"));
for (const suite of ["expert_raisonnement","expert_connaissances","expert_contexte"]) {
  const cfg = JSON.parse(fs.readFileSync(path.join(root,"suites",suite + ".json"),"utf8"));
  for (const test of cfg.tests) {
    const expected = refs[suite][test.id];
    const row = {suite,score:0,expected:test.eval.value,output:"**" + expected + "**"};
    assert.equal(review.expected(row),expected);
    assert.ok(review.detected(row));
    assert.ok(review.detected({...row, output:"Explication\n" + row.output}));
    assert.ok(!review.detected({...row, output:"Il existe plusieurs valeurs dont " + expected}));
    assert.ok(!review.detected({...row, output:row.output + "\n**123456**"}));
    assert.ok(!review.detected({...row, score:1}));
    assert.ok(!review.detected({...row, detail:"réponse coupée"}));
    assert.ok(!review.detected({...row, suite:"expert_consignes"}));
  }
}
console.log("Analyse Expert · 24 réponses et contre-exemples validés");
