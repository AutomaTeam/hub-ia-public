"use strict";
function prepare({models, runs, tests, data}) {
  const run = id => runs.find(r => r.id === Number(id)) ?? null;
  const results = id => {
    const rows = tests.filter(t => t.run_id === Number(id)).reverse();
    const expected = run(id)?.tests;
    if (expected != null && rows.length < expected) throw Error("Exercices hors historique ou incomplets.");
    return rows;
  };
  function compare(a,b) {
    const left = run(a), right = run(b);
    if (!left || !right) throw Error("Essai inconnu.");
    const key = t => JSON.stringify([t.suite,t.test]);
    const other = new Map(results(b).map(t => [key(t),t]));
    const shared = results(a).filter(t => other.has(key(t)));
    const differences = shared.filter(t => t.score !== other.get(key(t)).score)
      .map(t => ({suite:t.suite, test:t.test, left:t.score, right:other.get(key(t)).score}));
    return {left, right, shared:shared.length, differences};
  }
  function stats(xs) {
    const sorted = xs.filter(Number.isFinite).sort((a,b) => a-b);
    const count = sorted.length, mid = Math.floor(count/2);
    return {count, min:sorted[0] ?? null, max:sorted[count-1] ?? null,
      mean:count ? sorted.reduce((a,b) => a+b,0)/count : null,
      median:count ? (sorted[mid]+sorted[Math.floor((count-1)/2)])/2 : null};
  }
  return {hub:Object.freeze({models:()=>models,runs:()=>runs,run,tests:results,compare,stats}),data};
}
