#!/usr/bin/env node
// Unit tests for src/reference-logic.js, the website's copy of the app's calculators.
// They mirror ios/Tests/ReferenceTests.swift so the two stay in step.  Usage: node tools/test_reference_logic.js
'use strict';
const fs = require('fs');
const path = require('path');
const vm = require('vm');
const assert = require('assert');

const ROOT = path.resolve(__dirname, '..');
const ctx = { console };
vm.createContext(ctx);
vm.runInContext(fs.readFileSync(path.join(ROOT, 'src/reference-logic.js'), 'utf8'), ctx);
const R = ctx.PSRef;
const bundle = JSON.parse(fs.readFileSync(path.join(ROOT, 'reference.json'), 'utf8'));

let passed = 0, failed = 0;
function test(name, fn) {
  try { fn(); passed++; }
  catch (e) { failed++; console.log('FAIL ' + name + '\n  ' + (e && e.message)); }
}
// Objects made inside the vm context have that context's prototypes: compare their JSON shape.
const plain = (v) => (v !== null && typeof v === 'object') ? JSON.parse(JSON.stringify(v)) : v;
const eq = (a, b, msg) => assert.deepStrictEqual(plain(a), plain(b), msg);
const near = (a, b, tol, msg) => assert.ok(Math.abs(a - b) <= (tol || 1e-9), (msg || '') + ` (${a} vs ${b})`);
const sel = (on, choices) => ({ on: new Set(on || []), choices: choices || {} });

// ---------- scores ----------
test('RCRI', () => {
  const d = R.score('rcri');
  eq(R.scoreMax(d), 6);
  eq(R.scoreTotal(d, sel()), 0);
  assert.ok(R.scoreBand(d, 0).label.startsWith('Class I '));
  eq(R.scoreTotal(d, sel(['surgery', 'insulin'])), 2);
  assert.ok(R.scoreBand(d, 2).label.startsWith('Class III'));
  assert.ok(R.scoreBand(d, 5).label.startsWith('Class IV'));
});
test('ARISCAT', () => {
  const d = R.score('ariscat');
  eq(R.scoreMax(d), 16 + 24 + 17 + 11 + 24 + 23 + 8);
  eq(R.scoreTotal(d, sel([], { age: '> 80', spo2: '≤ 90%', incision: 'Intrathoracic' })), 64);
  eq(R.scoreBand(d, 64).tone, 'high');
  eq(R.scoreTotal(d, sel(['emergency'], { age: '51–80', incision: 'Upper abdominal' })), 26);
  eq(R.scoreBand(d, 26).tone, 'moderate');
  eq(R.scoreBand(d, 25).tone, 'low');
});
test('STOP-BANG and Apfel', () => {
  eq(R.scoreMax(R.score('stopbang')), 8);
  eq(R.scoreTotal(R.score('stopbang'), sel(['snoring', 'tired', 'pressure', 'age', 'gender'])), 5);
  eq(R.scoreBand(R.score('stopbang'), 5).tone, 'high');
  eq(R.scoreBand(R.score('stopbang'), 3).tone, 'moderate');
  eq(R.scoreTotal(R.score('apfel'), sel(['female', 'nonsmoker', 'history', 'opioids'])), 4);
  assert.ok(R.scoreBand(R.score('apfel'), 4).label.includes('79%'));
});
test('Aldrete defaults to 10', () => {
  const d = R.score('aldrete');
  eq(R.scoreTotal(d, sel()), 10);
  eq(R.scoreBand(d, 10).tone, 'low');
  eq(R.scoreTotal(d, sel([], { respiration: 'Apneic' })), 8);
  eq(R.scoreBand(d, 8).tone, 'high');
});
test('every band range is covered', () => {
  for (const d of R.scores) for (let s = 0; s <= R.scoreMax(d); s++) assert.ok(R.scoreBand(d, s), d.id + ' ' + s);
});

// ---------- pediatric ----------
test('weight estimates', () => {
  eq(R.peds.estimatedWeight(5, 0), 18); eq(R.peds.estimatedWeight(0, 6), 7); eq(R.peds.estimatedWeight(10, 0), 37);
  eq(R.peds.estimatedWeight(0, 0), null); eq(R.peds.estimatedWeight(14, 0), null);
});
test('airway sizes', () => {
  const four = R.peds.ettSizes(4, 0);
  eq(four.uncuffed, '5'); eq(four.cuffed, '4.5');
  eq(R.peds.ettDepthOral(4, 0, 5), '14'); eq(R.peds.ettDepthNasal(4, 0), '17');
  eq(R.peds.ettSizes(0, 0).cuffed, '3.0');
  eq(R.peds.lmaSize(18), '2'); eq(R.peds.lmaSize(4), '1'); eq(R.peds.lmaSize(75), '5');
});
test('fluids and blood', () => {
  eq(R.peds.maintenance(25), 65); eq(R.peds.maintenance(8), 32);
  near(R.peds.mabl(1000, 40, 30), 250, 0.01);
  eq(R.peds.mabl(1000, 30, 30), null);
  const rows = [{ group: 'Infant', fromMonths: 1, toMonths: 12, mlPerKgLow: 75, mlPerKgHigh: 80 }, { group: 'Child', fromMonths: 12, toMonths: null, mlPerKgLow: 70, mlPerKgHigh: 75 }];
  const child = R.peds.bloodVolume(20, 60, rows);
  eq(child.row.group, 'Child'); eq(child.low, 1400);
});
test('doses and rounding', () => {
  const la = R.peds.localAnestheticMax(2.5, 20, 0.25); eq(la.mg, 50); eq(la.mL, 20);
  eq(R.fmt(0.123), '0.12'); eq(R.fmt(2.25), '2.3'); eq(R.fmt(12.6), '13'); eq(R.fmt(18), '18');
  const capped = R.peds.doseText(0.01, null, 'mg', 120, null, 1); eq(capped.text, '1 mg'); eq(capped.capped, true);
  const range = R.peds.doseText(2, 3, 'mg', 18, null, null); eq(range.text, '36–54 mg'); eq(range.capped, false);
  const floored = R.peds.doseText(20, null, 'mcg', 3, 100, 500); eq(floored.text, '100 mcg'); eq(floored.capped, true);
  eq(R.range(70, 70), '70'); eq(R.range(70, 75), '70–75');
});

test('an absurd weight never reaches a number (PedsCalc.fmt guard, 1.12)', () => {
  // The app traps on String(Int(1e20)); the page reads "—" and the dose lines read "Check the weight".
  eq(R.fmt(1e20), '—'); eq(R.fmt(Infinity), '—'); eq(R.fmt(-Infinity), '—'); eq(R.fmt(NaN), '—'); eq(R.fmt(1e9), '—');
  eq(R.fmt(999999999), '999999999'); eq(R.fmt(150), '150'); eq(R.fmt(0.123), '0.12');
  eq(R.peds.doseText(0.01, null, 'mg', 1e20, null, 1).text, 'Check the weight', 'not even a dose held at its maximum');
  eq(R.peds.doseText(0.01, null, 'mg', Infinity, null, 1).text, 'Check the weight');
  eq(R.peds.doseText(0.01, null, 'mg', NaN, null, null).text, 'Check the weight');
  eq(R.peds.doseText(2, 3, 'mg', 18, null, null).text, '36–54 mg');
  const norepi = { form: 'perKgPerMin', start: 0.05, startHigh: 0.1, unit: 'mcg' };
  eq(R.infusionLines(norepi, 1e20).equivalent, 'Check the weight'); eq(R.infusionLines(norepi, Infinity).equivalent, 'Check the weight');
  eq(R.infusionLines(norepi, 70).equivalent, '3.5–7 mcg/min at 70 kg');
  const ntg = { form: 'perMin', start: 5, unit: 'mcg' };
  eq(R.infusionLines(ntg, 1e-300).equivalent, 'Check the weight');
  for (const form of ['perKg', 'perKgPerHour']) eq(R.infusionLines({ form, start: 1, unit: 'mg' }, 1e20).equivalent, 'Check the weight', form);
});
test('pediatric weight check', () => {
  const ok = (w, y, m) => eq(R.peds.verdict(w, y, m).weightKg, w);
  const msg = (w, y, m) => R.peds.verdict(w, y, m).message;
  eq(R.peds.verdict(null, 0, 0).message, null); eq(R.peds.verdict(null, 0, 0).weightKg, null);
  // alone: 0.4 kg to 150 kg
  ok(0.4, 0, 0); ok(150, 0, 0); ok(18, 0, 0);
  eq(msg(0.39, 0, 0), 'Check the weight'); eq(msg(0, 0, 0), 'Check the weight'); eq(msg(-3, 0, 0), 'Check the weight');
  eq(msg(Infinity, 0, 0), 'Check the weight'); eq(msg(NaN, 0, 0), 'Check the weight');
  eq(msg(150.1, 0, 0), 'Check the weight');
  // with an age: over 150 kg and the ratio say "against the age"; under 0.4 kg is still the number itself
  eq(msg(150.1, 16, 0), 'Check the weight against the age'); ok(150, 16, 0);
  eq(msg(0.39, 5, 0), 'Check the weight');
  // 5 years: estimate 18 kg, so 6 to 54 kg
  ok(54, 5, 0); ok(6, 5, 0);
  eq(msg(54.01, 5, 0), 'Check the weight against the age'); eq(msg(5.99, 5, 0), 'Check the weight against the age');
  // 6 months: estimate 7 kg
  ok(21, 0, 6); eq(msg(21.01, 0, 6), 'Check the weight against the age'); ok(7 / 3 + 0.01, 0, 6); eq(msg(2.3, 0, 6), 'Check the weight against the age');
  // 14 years has no estimate: only the absolute limits apply
  ok(150, 14, 0); ok(30, 14, 0);
  eq(R.peds.newbornAirwayNote(2.5), 'Under 3 kg: choose tube size and depth by weight from your neonatal chart; the values shown are by age.');
  eq(R.peds.newbornAirwayNote(2.99) !== null, true); eq(R.peds.newbornAirwayNote(3), null); eq(R.peds.newbornAirwayNote(null), null);
});

// ---------- local anesthetics ----------
const lidocaine = { id: 'lidocaine', name: 'Lidocaine', maxMgPerKg: 4.5, concentrations: [1, 2], kind: 'amide', adultPlainMgPerKg: 4.5, adultPlainMaxMg: 300, adultEpiMgPerKg: 7, adultEpiMaxMg: 500, pedsEpiMgPerKg: 7 };
const bupivacaine = { id: 'bupivacaine', name: 'Bupivacaine', maxMgPerKg: 2.5, concentrations: [0.25, 0.5], kind: 'amide', adultPlainMgPerKg: 2.5, adultPlainMaxMg: 175, adultEpiMaxMg: 225, per24hMaxMg: 400 };
const exparel = { id: 'exparel', name: 'Exparel', maxMgPerKg: 4, concentrations: [1.33], kind: 'liposomal', adultPlainMaxMg: 266, pedsMinYears: 6, pedsMaxMg: 266 };
test('local anesthetic maxima', () => {
  eq(R.la.maxMg(lidocaine, 70, false, false, null), 300);
  eq(R.la.maxMg(lidocaine, 70, false, true, null), 490);
  eq(R.la.maxMg(bupivacaine, 70, false, true, null), 175);
  eq(R.la.maxMg(bupivacaine, 20, true, false, 5), 50);
  eq(R.la.maxMg(lidocaine, 20, true, true, 5), 140);
  eq(R.la.maxMg(lidocaine, 20, true, false, 5), 90);
  eq(R.la.maxMg(exparel, 20, true, false, 5), null);
  eq(R.la.maxMg(exparel, 20, true, false, 8), 80);
  eq(R.la.maxMg(exparel, 90, false, false, null), 266);
});
test('mixture adds fractions', () => {
  const agents = [lidocaine, bupivacaine, exparel];
  const r = R.la.evaluate([{ id: 'a', agentID: 'bupivacaine', percent: 0.5, mL: 20 }, { id: 'b', agentID: 'lidocaine', percent: 1, mL: 15 }], agents, 70, false, false, null);
  eq(r.agents[0].mg, 100); eq(r.agents[1].mg, 150);
  near(r.combined, 100 / 175 + 150 / 300, 0.0001);
  eq(r.percentUsed, 107);
  assert.ok(r.warnings.some((w) => w.includes('exceeds the combined maximum')));
  near(r.agents[0].maxMLAlone, 35, 0.001);
  near(r.agents[0].remainingML, 0, 0.001);
  const half = R.la.evaluate([{ id: 'c', agentID: 'lidocaine', percent: 1, mL: 15 }], agents, 70, false, false, null);
  near(half.agents[0].remainingML, 15, 0.001);
});
test('Exparel rules', () => {
  const agents = [lidocaine, bupivacaine, exparel];
  const ratio = R.la.evaluate([{ id: 'a', agentID: 'exparel', percent: 1.33, mL: 20 }, { id: 'b', agentID: 'bupivacaine', percent: 0.5, mL: 30 }], agents, 80, false, false, null);
  assert.ok(ratio.warnings.some((w) => w.includes('1:2')));
  const fine = R.la.evaluate([{ id: 'a', agentID: 'exparel', percent: 1.33, mL: 20 }, { id: 'b', agentID: 'bupivacaine', percent: 0.5, mL: 20 }], agents, 80, false, false, null);
  assert.ok(!fine.warnings.some((w) => w.includes('1:2')));
  const lido = R.la.evaluate([{ id: 'a', agentID: 'exparel', percent: 1.33, mL: 10 }, { id: 'b', agentID: 'lidocaine', percent: 1, mL: 10 }], agents, 80, false, false, null);
  assert.ok(lido.warnings.some((w) => w.includes('20 minutes')));
});

// ---------- infusions ----------
test('infusion lines', () => {
  const norepi = { form: 'perKgPerMin', start: 0.05, startHigh: 0.1, unit: 'mcg' };
  const a = R.infusionLines(norepi, 70); eq(a.dose, '0.05–0.1 mcg/kg/min'); eq(a.equivalent, '3.5–7 mcg/min at 70 kg');
  eq(R.infusionLines(norepi, null).equivalent, null);
  const b = R.infusionLines({ form: 'perMin', start: 5, unit: 'mcg' }, 100); eq(b.dose, '5 mcg/min'); eq(b.equivalent, '0.05 mcg/kg/min at 100 kg');
  const c = R.infusionLines({ form: 'perKg', start: 30, unit: 'mg' }, 70); eq(c.dose, '30 mg/kg'); eq(c.equivalent, '2.1 g at 70 kg');
  eq(R.total(1500, null, 'mcg'), '1.5 mg'); eq(R.total(250, 500, 'mg'), '250–500 mg');
  eq(R.infusionLines({ form: 'perKgPerMin', start: 50, startHigh: 150, unit: 'mcg' }, 70).equivalent, '3.5–11 mg/min at 70 kg');
  eq(R.infusionLines({ form: 'perKgPerMin', start: 20, unit: 'ng' }, 70).equivalent, '1.4 mcg/min at 70 kg');
  const vaso = R.infusionLines({ form: 'fixed', start: 0.03, unit: 'units/min' }, 70); eq(vaso.dose, '0.03 units/min'); eq(vaso.equivalent, null);
});
test('infusion tabs as reviewed', () => {
  const inf = bundle.infusions;
  const tabs = []; for (const g of inf.groups) { const t = g.tab || g.name; if (!tabs.includes(t)) tabs.push(t); }
  eq(tabs, ['Hemodynamic', 'Single-Dose', 'Anesthetic', 'Blood Products', 'Hematologic']);
  const all = inf.groups.flatMap((g) => g.drugs);
  const norepi = all.find((d) => d.id === 'norepinephrine');
  eq(R.infusionLines(norepi, 80).dose, '4–8 mcg/min');
  eq(R.infusionLines(norepi, 80).equivalent, '0.05–0.1 mcg/kg/min at 80 kg');
  const cryo = all.find((d) => d.id === 'cryoprecipitate');
  eq(R.infusionLines(cryo, 70).equivalent, '7–10 units at 70 kg');
  eq(R.nameParts(norepi.name), { main: 'Norepinephrine', alias: 'Levophed' });
  eq(R.nameParts(all.find((d) => d.id === 'dobutamine').name).alias, null);
  for (const d of all) { assert.ok(R.infusionLines(d, null).dose, d.id); assert.ok(R.infusionLines(d, 70).dose, d.id); }
});

// ---------- title case ----------
test('title case', () => {
  eq(R.titleCase('Blocks on anticoagulants'), 'Blocks on Anticoagulants');
  eq(R.titleCase('Recognize it'), 'Recognize It');
  eq(R.titleCase('Aortic stenosis: low-gradient states'), 'Aortic Stenosis: Low-Gradient States');
  eq(R.titleCase('Cardiac risk for non-cardiac surgery'), 'Cardiac Risk for Non-cardiac Surgery');
  eq(R.titleCase('Doses in mg/kg'), 'Doses in mg/kg');
  eq(R.titleCase('5-HT₃ antagonist'), '5-HT₃ Antagonist');
  eq(R.titleCase('STOP-BANG and the ASA'), 'STOP-BANG & the ASA');
  eq(R.titleCase('a plan for the airway'), 'A Plan for the Airway');
  eq(R.titleCase('Severe, high-gradient AS'), 'Severe, High-Gradient AS');
  eq(R.titleCase('Local Anesthetic Systemic Toxicity (LAST)'), 'Local Anesthetic Systemic Toxicity (LAST)');
});

// ---------- PONV ----------
test('PONV plan', () => {
  const p = bundle.ponv;
  eq(R.ponv.target(0, p.counts).agents, 2); eq(R.ponv.target(2, p.counts).agents, 2);
  eq(R.ponv.target(3, p.counts).agents, 3); eq(R.ponv.target(4, p.counts).agentsHigh, 4);
  eq(R.ponv.classes(new Set(['ondansetron', 'granisetron', 'dexamethasone']), p.agents), ['5-HT₃ antagonist', 'Corticosteroid']);
  const rescue = R.ponv.rescueOptions(new Set(['ondansetron', 'dexamethasone']), p.agents).map((a) => a.id);
  assert.ok(!rescue.includes('ondansetron')); assert.ok(!rescue.includes('granisetron'));
  assert.ok(rescue.includes('amisulpride')); assert.ok(rescue.includes('propofol'));
  eq(R.ponv.longActingGiven(new Set(['palonosetron', 'dexamethasone']), p.agents).map((a) => a.id), ['palonosetron']);
});

// ---------- neuraxial ----------
test('neuraxial timing', () => {
  const last = 1700000000 * 1000;
  const a = R.neuraxialAnswer({ holdHours: 72, restartHours: 24 }, null, false, last);
  eq(a.earliest, last + 72 * 3600000); eq(a.rule, '3 days after the last dose'); eq(a.avoid, false);
  const dabi = { holdHours: 72, renal: [{ label: 'CrCl 50 or more', hours: 72 }, { label: 'CrCl 30–49', hours: 120 }, { label: 'CrCl below 30', hours: null, text: 'Avoid' }] };
  eq(R.neuraxialAnswer(dabi, 1, false, last).hours, 120);
  eq(R.neuraxialAnswer(dabi, 1, false, last).rule, '5 days after the last dose (CrCl 30–49)');
  eq(R.softLower('Normal renal function'), 'normal renal function');
  const avoid = R.neuraxialAnswer(dabi, 2, false, last); eq(avoid.avoid, true); eq(avoid.earliest, null);
  const fonda = { holdHours: 36, renal: [{ label: 'Normal', hours: 36, elderlyHours: 42 }] };
  eq(R.neuraxialAnswer(fonda, 0, true, last).hours, 42); eq(R.neuraxialAnswer(fonda, 0, false, last).hours, 36);
  // The "avoid" flag wins when present; older data (no flag) falls back to the word "against" in the hold text.
  eq(R.neuraxialAnswer({ holdHours: null, holdText: 'Not on this one', avoid: true }, null, false, last).avoid, true);
  eq(R.neuraxialAnswer({ holdHours: null, holdText: 'ASRA suggests against it', avoid: false }, null, false, last).avoid, false);
  eq(R.neuraxialAnswer({ holdHours: null, holdText: 'ASRA suggests against it' }, null, false, last).avoid, true);
  eq(R.neuraxialAnswer({ holdHours: null, holdText: 'Not specified' }, null, false, last).avoid, false);
  eq(R.fmtHours(168), '7 days'); eq(R.fmtHours(36), '36 h');
  eq(R.countdown(last + (3600 * 26 + 300) * 1000, last), 'in 1 d 2 h');
  eq(R.countdown(last, last + 10000), 'now');
});

// ---------- website copy of the app's Nov 19 changes (PONV plan wording, Blocks on anticoagulants selection) ----------
test('PONV headline, progress word and band texts match the app', () => {
  const p = bundle.ponv;
  // Ben, Nov 19 (after an outside review): "interventions", not "antiemetics".
  eq(R.ponv.headline(R.ponv.target(0, p.counts)), '2 interventions from different classes');
  eq(R.ponv.headline(R.ponv.target(2, p.counts)), '2 interventions from different classes');
  eq(R.ponv.headline(R.ponv.target(3, p.counts)), '3 to 4 interventions from different classes');
  eq(R.ponv.headline(null), '2 interventions from different classes');
  eq(R.ponv.wanted(R.ponv.target(4, p.counts)), '3 to 4');
  eq(R.ponv.progressWord(R.ponv.target(1, p.counts)), 'chosen');
  eq(R.ponv.progressWord(R.ponv.target(3, p.counts)), 'chosen, up to 4');
  eq(R.ponv.progressWord(null), 'chosen');
  // A single-number row never reads "2 to 2".
  eq(R.ponv.wanted({ agents: 2, agentsHigh: 2 }), '2');
  // The band texts end with the wording of reference.json ponv.counts, so the two cannot drift.
  const apfel = R.score('apfel');
  for (let f = 0; f <= 4; f++) {
    const text = R.ponv.target(f, p.counts).text;
    assert.ok(R.scoreBand(apfel, f).detail.endsWith(text), 'band ' + f + ' detail');
  }
  // The counts note exists for the high-risk row and not for the first one.
  assert.ok(R.ponv.target(3, p.counts).note); assert.ok(!R.ponv.target(1, p.counts).note);
  assert.ok(p.riskReduction.length > 0);
});

test('anticoagulant timing: dose and kidney row start empty', () => {
  const all = bundle.neuraxial.groups.flatMap((g) => g.drugs), drug = (id) => all.find((d) => d.id === id);
  const S = R.neuraxialSel, last = 1700000000 * 1000;
  const sel = S.fresh();
  eq(S.stage(sel, null), 'chooseDrug'); eq(S.answer(sel, null, last), null);
  // More than one tier: nothing chosen, no time, the prompt says so.
  S.selectDrug(sel, drug('rivaroxaban'));
  eq(S.stage(sel, drug('rivaroxaban')), 'chooseDose'); eq(S.tier(sel, drug('rivaroxaban')), null);
  eq(S.answer(sel, drug('rivaroxaban'), last), null); eq(S.prompt('chooseDose'), 'Choose the dose');
  // Tier with kidney rows: still no time until a row is chosen.
  S.selectTier(sel, drug('rivaroxaban').tiers.find((t) => t.id === 'low'));
  eq(S.stage(sel, drug('rivaroxaban')), 'chooseKidney'); eq(S.answer(sel, drug('rivaroxaban'), last), null);
  eq(S.prompt('chooseKidney'), 'Choose kidney function');
  S.selectRenal(sel, 0);
  eq(S.stage(sel, drug('rivaroxaban')), 'ready');
  eq(S.answer(sel, drug('rivaroxaban'), last).hours, drug('rivaroxaban').tiers.find((t) => t.id === 'low').renal[0].hours);
  eq(S.prompt('ready'), null); eq(S.prompt('chooseDrug'), null);
  // A tier with no kidney rows is ready as soon as it is chosen.
  S.selectTier(sel, drug('rivaroxaban').tiers.find((t) => t.id === 'high'));
  eq(sel.renalIndex, null); eq(S.stage(sel, drug('rivaroxaban')), 'ready');
  eq(S.answer(sel, drug('rivaroxaban'), last).hours, 72);
  // Choosing another tier clears the kidney row.
  S.selectTier(sel, drug('dabigatran').tiers[0]); S.selectRenal(sel, 1);
  S.selectTier(sel, drug('dabigatran').tiers[1]); eq(sel.renalIndex, null);
  // Single-tier drugs behave as before: the tier is chosen for them.
  S.selectDrug(sel, drug('clopidogrel'));
  eq(S.stage(sel, drug('clopidogrel')), 'ready'); eq(S.answer(sel, drug('clopidogrel'), last).hours, 168);
  // Changing the drug clears the tier, the kidney row and the elderly toggle.
  S.selectDrug(sel, drug('fondaparinux')); S.selectTier(sel, drug('fondaparinux').tiers[0]); S.selectRenal(sel, 0); sel.elderly = true;
  S.selectDrug(sel, drug('dabigatran'));
  eq(sel.tierID, null); eq(sel.renalIndex, null); eq(sel.elderly, false);
  eq(S.stage(sel, drug('dabigatran')), 'chooseDose');
  // The elderly toggle still lengthens a row that has elderly hours (fondaparinux).
  const fx = drug('fondaparinux').tiers.find((t) => t.renal.some((r) => r.elderlyHours));
  S.selectDrug(sel, drug('fondaparinux')); S.selectTier(sel, fx);
  const ri = fx.renal.findIndex((r) => r.elderlyHours); S.selectRenal(sel, ri);
  const young = S.answer(sel, drug('fondaparinux'), last).hours; sel.elderly = true;
  eq(S.answer(sel, drug('fondaparinux'), last).hours, fx.renal[ri].elderlyHours); assert.ok(fx.renal[ri].elderlyHours > young);
  // A stale kidney index outside the tier's rows counts as no choice.
  sel.renalIndex = 99; eq(S.stage(sel, drug('fondaparinux')), 'chooseKidney');
});

test('anticoagulant timing: the avoid flag, with the old text check as the fallback', () => {
  const S = R.neuraxialSel, last = 1700000000 * 1000;
  const drugOf = (tier) => ({ id: 'x', name: 'X', tiers: [tier] });
  // The flag wins over the wording, both ways.
  const yes = drugOf({ id: 't', label: 'T', holdHours: null, holdText: 'Not on this one', avoid: true });
  const no = drugOf({ id: 't', label: 'T', holdHours: null, holdText: 'ASRA suggests against it', avoid: false });
  // No flag (older data): the word "against" in the hold text decides.
  const old = drugOf({ id: 't', label: 'T', holdHours: null, holdText: 'ASRA suggests against it' });
  const none = drugOf({ id: 't', label: 'T', holdHours: null, holdText: 'Not specified' });
  const sel = S.fresh();
  for (const [d, expected] of [[yes, true], [no, false], [old, true], [none, false]]) {
    S.selectDrug(sel, d); eq(S.answer(sel, d, last).avoid, expected);
  }
  // The shipped data: a drug whose tier carries the flag reads Avoid once chosen.
  const flagged = bundle.neuraxial.groups.flatMap((g) => g.drugs).filter((d) => d.tiers.some((t) => t.avoid === true));
  assert.ok(flagged.length > 0);
  for (const d of flagged) { S.selectDrug(sel, d); S.selectTier(sel, d.tiers.find((t) => t.avoid === true)); eq(S.answer(sel, d, last).avoid, true); }
});

// ---------- valves ----------
const valve = (l, n, s) => R.valveRead(l, { numbers: n || {}, signs: new Set(s || []) });
test('valve param bands', () => {
  const vc = R.valveParams('mr').find((p) => p.id === 'vc');
  eq(R.valveGrade(vc, 0.2), 1); eq(R.valveGrade(vc, 0.5), 2); eq(R.valveGrade(vc, 0.7), 3);
  const ava = R.valveParams('as').find((p) => p.id === 'ava');
  eq(R.valveGrade(ava, 1.6), 1); eq(R.valveGrade(ava, 1.2), 2); eq(R.valveGrade(ava, 0.8), 3);
  const jet = R.valveParams('tr').find((p) => p.id === 'jet');
  eq(R.valveGrade(jet, 6), null); eq(R.valveGrade(jet, 12), 3);
});
test('valve empty-state headlines are the short one-line forms', () => {
  eq(['as', 'ar', 'mr', 'ms', 'tr'].map((l) => R.titleCase(valve(l).headline)),
    ['Enter Measurements', 'Enter Signs & Measurements', 'Enter Signs & Measurements', 'Enter Measurements', 'Enter Signs & Measurements']);
  eq(R.titleCase(valve('as', { lvef: 55 }).headline), 'Enter Measurements', 'LVEF alone still asks for the gradient');
});
test('aortic stenosis pathways', () => {
  eq(valve('as').overall, null);
  eq(valve('as', { vmax: 4.2, mg: 45, ava: 0.8 }).overall, 3);
  eq(valve('as', { vmax: 4.1, ava: 1.3 }).overall, 3);
  assert.ok(valve('as', { vmax: 4.1, ava: 1.3 }).cautions.length > 0);
  eq(valve('as', { vmax: 3.4, mg: 28, ava: 1.2 }).overall, 2);
  eq(valve('as', { vmax: 2.8, mg: 15, ava: 1.7 }).overall, 1);
  eq(valve('as', { vmax: 2.3 }).headline, 'Aortic sclerosis');
  const lg = valve('as', { vmax: 3.2, mg: 25, ava: 0.9 }); eq(lg.overall, null); assert.ok(lg.explanation.includes('stroke volume index'));
  eq(valve('as', { mg: 25, ava: 0.9, svi: 40 }).overall, 2);
  assert.ok(valve('as', { mg: 25, ava: 0.9, svi: 30, lvef: 35 }).headline.includes('reduced EF'));
  assert.ok(valve('as', { mg: 25, ava: 0.9, svi: 30, lvef: 60 }).headline.includes('Paradoxical'));
});
test('mitral regurgitation integration', () => {
  eq(valve('mr').overall, null);
  eq(valve('mr', { vc: 0.8, pisa: 1.1 }, ['flail', 'pvrev']).headline, 'Definitely severe MR');
  eq(valve('mr', { vc: 0.2, pisa: 0.2 }, ['smalljet', 'awave']).headline, 'Definitely mild MR');
  eq(valve('mr', { eroa: 0.45 }).overall, 3);
  eq(valve('mr', { eroa: 0.25, rvol: 40 }).overall, 2);
  eq(valve('mr', { eroa: 0.15 }).overall, 1);
  eq(valve('mr', { eroa: 0.35 }).overall, 2);
  eq(valve('mr', { eroa: 0.35 }, ['secondary']).overall, 3);
  eq(valve('mr', { eroa: 0.35, vc: 0.8 }, ['flail', 'pvrev']).overall, 3);
  eq(valve('mr', { eroa: 0.45, vc: 0.2 }, ['smalljet']).overall, null);
  eq(valve('mr', {}, ['flail', 'bigjet']).overall, 3);
  assert.ok(valve('mr', {}, ['flail', 'bigjet']).headline.includes('quantify'));
  assert.ok(valve('mr', { eroa: 0.3 }, ['nonholo']).cautions.length > 0);
});
test('mitral stenosis', () => {
  eq(valve('ms', { mva: 1.2 }).overall, 3); eq(valve('ms', { pht: 160 }).overall, 3);
  eq(valve('ms', { mva: 2.0, pht: 120 }).overall, 2); eq(valve('ms', { mva: 2.8, pht: 80 }).overall, 1);
  eq(valve('ms', { mg: 12 }).overall, null);
  assert.ok(valve('ms', { mva: 2.0, mg: 12 }).cautions[0].includes('severe range'));
});
test('aortic and tricuspid regurgitation', () => {
  eq(valve('ar', { vc: 0.7 }, ['holo']).overall, 3);
  eq(valve('ar', { rvol: 65, rf: 55, eroa: 0.35 }).overall, 3);
  eq(valve('ar', { rvol: 40, pht: 350 }).overall, 2);
  eq(valve('ar', {}, ['faint']).overall, 1);
  eq(valve('ar', { pht: 600 }).overall, 1);
  eq(valve('ar', { rvol: 65, vc: 0.2 }).overall, null);
  eq(valve('tr', { vc: 0.8 }, ['hvrev']).overall, 3);
  eq(valve('tr', { eroa: 0.45 }).overall, 3);
  eq(valve('tr', { vc: 0.5, jet: 6 }).overall, 2);
  assert.ok(valve('tr', { jet: 6 }).lines.some((l) => l.id === 'jet' && l.grade === null));
  eq(valve('tr', {}, ['dilated']).overall, 2);
});

// ---------- valve intervention ----------
const vi = (l, a) => R.viEvaluate(l, a);
const ids = (r) => r.matched.map((x) => x.id);
test('intervention rules refer to real questions', () => {
  for (const l of R.viLesions.map((x) => x.id)) {
    const qs = R.viQuestions(l), qids = new Set(qs.map((q) => q.id));
    eq(qids.size, qs.length, l + ' question ids unique');
    const rules = R.viRules(l);
    eq(new Set(rules.map((r) => r.id)).size, rules.length, l + ' rule ids unique');
    for (const r of rules) for (const conj of r.when) for (const c of conj) {
      const q = qs.find((x) => x.id === c.question);
      assert.ok(q, l + ' ' + r.id + ' unknown question ' + c.question);
      for (const v of c.any) assert.ok(q.options.includes(v), l + ' ' + r.id + ': ' + v + ' not an option of ' + q.id);
    }
  }
});
test('intervention classes and levels of evidence', () => {
  const LOE = ['A', 'B-R', 'B-NR', 'C-LD', 'C-EO'];
  for (const l of R.viLesions.map((x) => x.id)) for (const r of R.viRules(l)) {
    assert.ok(LOE.includes(r.level), l + ' ' + r.id + ' level ' + r.level);
    assert.ok(R.viClassWord(r.cls), l + ' ' + r.id + ' class ' + r.cls);
  }
  const tavi = R.viRules('ar').find((r) => r.id === 'ar-tavi'), post = R.viRules('mrPrimary').find((r) => r.id === 'mr-posterior');
  eq([tavi.cls, tavi.level, R.viEvidence(tavi), R.viClassNumber(tavi.cls)], ['3: Harm', 'B-NR', '3: Harm, B-NR', '3']);
  eq([post.cls, post.level], ['3: Harm', 'B-NR']);
  eq(R.viClassWord('3: Harm'), 'Potentially harmful'); eq(R.viClassWord('3: No Benefit'), 'Not recommended');
  eq(R.viEvidence(R.viRules('as').find((r) => r.id === 'as-d1')), 'A');
  eq(R.viRules('as').find((r) => r.id === 'as-vs').level, 'B-R');
  const ex = R.viQuestions('as').find((q) => q.id === 'sx').hint;
  assert.ok(ex.includes('heart failure') && ex.includes('class 3: Harm, B-NR'), 'no exercise testing in symptomatic severe AS');
});
test('aortic stenosis intervention', () => {
  eq(vi('as', {}).fallback, null);
  assert.ok(vi('as', {}).needed.length > 0);
  const d1 = vi('as', { sev: 'Severe', sx: 'Yes' }); eq(d1.matched[0].id, 'as-d1'); assert.ok(d1.needed.includes('age'));
  eq(ids(vi('as', { sev: 'Severe', sx: 'Yes', age: '< 50', risk: 'Low', anticoag: 'Yes' })), ['as-d1', 'as-savr-age', 'pr-ao-young']);
  assert.ok(ids(vi('as', { sev: 'Severe', sx: 'Yes', age: '> 80', risk: 'Low', tf: 'Yes', surg: 'No' })).includes('as-tavi-age'));
  assert.ok(ids(vi('as', { sev: 'Severe', sx: 'Yes', age: '50–64', risk: 'High or prohibitive', survival: 'Yes' })).includes('as-tavi-risk'));
  assert.ok(!ids(vi('as', { sev: 'Severe', sx: 'Yes', age: '50–64', risk: 'High or prohibitive', survival: 'Yes' })).includes('as-savr-age'));
  assert.ok(ids(vi('as', { sev: 'Severe', sx: 'Yes', survival: 'No' })).includes('as-pall'));
  eq(vi('as', { sev: 'Severe', sx: 'No', ef: '< 50%' }).matched[0].id, 'as-c2');
  eq(vi('as', { sev: 'Low-flow, low-gradient', sx: 'Yes', ef: '< 50%' }).matched[0].id, 'as-d2');
  eq(vi('as', { sev: 'Low-flow, low-gradient', sx: 'Yes', ef: '≥ 60%' }).matched[0].id, 'as-d3');
  const vs = vi('as', { sev: 'Very severe', sx: 'No', risk: 'Low' }).matched[0];
  eq([vs.id, vs.cls, vs.level], ['as-vs', '2a', 'B-R']);
  eq(vi('as', { sev: 'Moderate', surg: 'Yes' }).matched[0].cls, '2b');
  const watch = vi('as', { sev: 'Moderate', sx: 'No', surg: 'No', ef: '≥ 60%', risk: 'Low', markers: 'No', effall: 'No' });
  eq(watch.matched.length, 0); assert.ok(watch.fallback && watch.fallback.includes('1–2 years'));
});
test('aortic stenosis: SAVR or TAVI for the patients the guideline names', () => {
  const sx70 = { sev: 'Severe', sx: 'Yes', age: '65–80', tf: 'Yes', risk: 'Low', surg: 'No' };
  assert.ok(ids(vi('as', sx70)).includes('as-either'));
  assert.ok(vi('as', Object.assign({}, sx70, { surg: undefined })).needed.includes('surg'), 'other cardiac surgery decides');
  assert.ok(!ids(vi('as', Object.assign({}, sx70, { surg: 'Yes' }))).includes('as-either'), 'not when operated for another indication');
  // asymptomatic: only recommendation 4 (LVEF < 50%, age ≤ 80), 1 B-NR
  const c2 = vi('as', { sev: 'Severe', sx: 'No', ef: '< 50%', age: '65–80', tf: 'Yes', risk: 'Low', surg: 'No' });
  assert.ok(!ids(c2).includes('as-either'));
  const r4 = c2.matched.find((r) => r.id === 'as-c2-either'); eq([r4.cls, r4.level, r4.group], ['1', 'B-NR', 'Which procedure']);
  const old = ids(vi('as', { sev: 'Severe', sx: 'No', ef: '< 50%', age: '> 80', tf: 'Yes', risk: 'Low', surg: 'No', survival: 'Yes' }));
  for (const x of ['as-tavi-age', 'as-tavi-risk', 'as-either', 'as-c2-either']) assert.ok(!old.includes(x), 'asymptomatic 84-year-old: no ' + x);
  const ex = ids(vi('as', { sev: 'Severe', sx: 'No', ef: '≥ 60%', markers: 'Yes', age: '65–80', tf: 'Yes', risk: 'Low', surg: 'No' }));
  assert.ok(ex.includes('as-savr-2a') && !ex.includes('as-either') && !ex.includes('as-c2-either'), 'a 2a indication: SAVR in preference to TAVI only');
  assert.ok(!ids(vi('as', { sev: 'Severe', sx: 'No', ef: '< 50%', markers: 'Yes', age: '65–80', tf: 'Yes', risk: 'Low', surg: 'No' })).includes('as-savr-2a'), 'LVEF < 50% is a class 1 indication');
  const hi = ids(vi('as', { sev: 'Very severe', sx: 'No', ef: '< 50%', risk: 'High or prohibitive', survival: 'Yes', surg: 'No' }));
  assert.ok(!hi.includes('as-tavi-risk') && !hi.includes('as-savr-2a'), 'asymptomatic at high risk: no TAVI 1 A');
  assert.ok(!ids(vi('as', { sev: 'Moderate', surg: 'Yes', sx: 'Yes', risk: 'High or prohibitive', survival: 'Yes' })).includes('as-tavi-risk'), 'moderate AS is not severe');
  // bicuspid valve with an aorta ≥ 4.5 cm (2a B-NR); complex coronary disease (2a C-LD)
  const bav = vi('as', { sev: 'Severe', sx: 'Yes', bicuspid: 'Yes', aorta: 'Yes', risk: 'Low', cad: 'Yes' });
  const ao = bav.matched.find((r) => r.id === 'as-aorta'), cabg = bav.matched.find((r) => r.id === 'as-cabg');
  eq([ao.cls, ao.level, cabg.cls, cabg.level], ['2a', 'B-NR', '2a', 'C-LD']);
  assert.ok(!ids(vi('as', { sev: 'Severe', sx: 'Yes', bicuspid: 'No', aorta: 'Yes', risk: 'Low' })).includes('as-aorta'));
  assert.ok(!ids(vi('as', { sev: 'Severe', sx: 'Yes', bicuspid: 'Yes', aorta: 'Yes', risk: 'High or prohibitive' })).includes('as-aorta'), 'with an indication for SAVR');
  assert.ok(!ids(vi('as', { sev: 'Moderate', surg: 'Yes', cad: 'Yes' })).includes('as-cabg'));
  // Review R4 and R15: surgical and AS-specific procedure rules keep the guideline's conditions.
  assert.ok(!ids(vi('as', { sev: 'Severe', sx: 'Yes', risk: 'High or prohibitive', survival: 'Yes', cad: 'Yes' })).includes('as-cabg'), 'not at high or prohibitive risk');
  assert.ok(!ids(vi('as', { sev: 'Severe', sx: 'No', ef: '< 50%', survival: 'No' })).includes('as-pall'), 'palliative care: symptomatic severe AS');
  assert.ok(!ids(vi('as', { sev: 'Moderate', surg: 'Yes', sx: 'Yes', bicuspid: 'Yes' })).includes('as-bav'), 'bicuspid TAVI: severe AS');
  assert.ok(!ids(vi('as', { sev: 'Moderate', surg: 'Yes', critical: 'Yes' })).includes('as-bav-crit'), 'balloon valvuloplasty: severe AS');
  assert.ok(ids(vi('as', { sev: 'Severe', sx: 'Yes', critical: 'Yes' })).includes('as-bav-crit'));
});
test('prosthesis choice', () => {
  const young = vi('as', { sev: 'Severe', sx: 'Yes', age: '< 50', risk: 'Low', anticoag: 'No' });
  assert.ok(ids(young).includes('pr-bio-any'));
  const ross = young.matched.find((r) => r.id === 'pr-ao-ross'); eq([ross.cls, ross.level], ['2b', 'B-NR']);
  assert.ok(!ids(vi('as', { sev: 'Severe', sx: 'Yes', age: '< 50', risk: 'Low', anticoag: 'Yes' })).includes('pr-ao-ross'), 'Ross: a bioprosthesis preferred');
  assert.ok(!R.viRules('as').find((r) => r.id === 'pr-ao-young').recommendation.includes('Ross'));
  assert.ok(ids(vi('ar', { sev: 'Severe', sx: 'Yes', age: '< 50', anticoag: 'No' })).includes('pr-ao-ross'));
  const old = vi('as', { sev: 'Severe', sx: 'Yes', age: '65–80', risk: 'Low', anticoag: 'Yes' }).matched.find((r) => r.id === 'pr-ao-old');
  assert.ok(old.note && old.note.includes('At age 65 the 50–65 band applies'));
  // mitral: only when repair is not possible
  const teer = vi('mrPrimary', { sev: 'Severe', sx: 'Yes', nyha: 'III–IV', risk: 'High or prohibitive', anatomy: 'Yes', rheumatic: 'No', age: '50–64', anticoag: 'Yes' });
  assert.ok(!ids(teer).some((x) => x.startsWith('pr-')) && !teer.needed.includes('replace'), 'no prosthesis choice beside TEER (e126)');
  assert.ok(!ids(vi('mrPrimary', { sev: 'Severe', sx: 'Yes', nyha: 'III–IV', risk: 'High or prohibitive', anatomy: 'Yes', rheumatic: 'No', age: '50–64', anticoag: 'Yes', replace: 'Yes' })).some((x) => x.startsWith('pr-')), 'not even with replacement answered');
  assert.ok(ids(vi('mrPrimary', { sev: 'Severe', sx: 'Yes', nyha: 'III–IV', risk: 'High or prohibitive', anatomy: 'No', rheumatic: 'No', age: '50–64', anticoag: 'Yes', replace: 'Yes' })).includes('pr-mi-young'), 'high risk without TEER anatomy still gets the prosthesis choice');
  const base = { sev: 'Severe', sx: 'Yes', rheumatic: 'No' };
  assert.ok(!ids(vi('mrPrimary', Object.assign({ age: '50–64', anticoag: 'Yes', replace: 'No' }, base))).some((x) => x.startsWith('pr-')));
  assert.ok(!ids(vi('mrPrimary', Object.assign({ age: '65–80', anticoag: 'No', replace: 'No' }, base))).some((x) => x.startsWith('pr-')));
  assert.ok(ids(vi('mrPrimary', Object.assign({ age: '50–64', anticoag: 'Yes', replace: 'Yes' }, base))).includes('pr-mi-young'));
  const mo = ids(vi('mrPrimary', Object.assign({ age: '65–80', anticoag: 'No', replace: 'Yes' }, base)));
  assert.ok(mo.includes('pr-mi-old') && mo.includes('pr-bio-any'));
});
test('regurgitation and stenosis intervention', () => {
  eq(vi('ar', { sev: 'Severe', sx: 'Yes' }).matched[0].id, 'ar-d');
  eq(vi('ar', { sev: 'Severe', sx: 'No', ef: '≤ 55%' }).matched[0].id, 'ar-c2');
  eq(vi('ar', { sev: 'Severe', sx: 'No', ef: '> 60%', lvesd: 'Yes' }).matched[0].id, 'ar-c2-dim');
  eq(vi('ar', { sev: 'Severe', sx: 'No', ef: '56–60%', lvesd: 'Yes' }).matched[0].id, 'ar-c2-dim');
  eq(R.viQuestions('ar').find((q) => q.id === 'ef').options, ['> 60%', '56–60%', '≤ 55%'], 'an LVEF of 55% has one answer');
  const arAo = vi('ar', { sev: 'Severe', sx: 'Yes', bicuspid: 'Yes', aorta: 'Yes' }).matched.find((r) => r.id === 'ar-aorta');
  eq([arAo.cls, arAo.level], ['2a', 'B-NR']);
  eq(vi('ar', { sev: 'Severe', sx: 'No', ef: '> 60%', lvesd: 'No', risk: 'Low', lvedd: 'Yes' }).matched[0].id, 'ar-2b');
  assert.ok(ids(vi('ar', { sev: 'Severe', sx: 'Yes', candidate: 'Yes' })).includes('ar-tavi'));
  assert.ok(!ids(vi('ar', { sev: 'Moderate', sx: 'No', surg: 'No', candidate: 'Yes' })).includes('ar-tavi'));
  eq(vi('mrPrimary', { sev: 'Severe', sx: 'Yes' }).matched[0].id, 'mr-d');
  eq(vi('mrPrimary', { sev: 'Severe', sx: 'No', lvesd: 'Yes' }).matched[0].id, 'mr-c2');
  eq(vi('mrPrimary', { sev: 'Severe', sx: 'No', ef: '> 60%', lvesd: 'No', durable: 'Yes' }).matched[0].id, 'mr-c1');
  const teer = vi('mrPrimary', { sev: 'Severe', sx: 'Yes', nyha: 'III–IV', risk: 'High or prohibitive', anatomy: 'Yes', rheumatic: 'No' });
  eq(ids(teer).slice(0, 2), ['mr-d', 'mr-teer']); assert.ok(ids(teer).includes('mr-repair'));
  assert.ok(ids(vi('mrPrimary', { sev: 'Severe', sx: 'Yes', posterior: 'Yes' })).includes('mr-posterior'));
  assert.ok(ids(vi('mrPrimary', { sev: 'Severe', sx: 'Yes', rheumatic: 'Yes' })).includes('mr-rheum'));
  assert.ok(!ids(vi('mrPrimary', { sev: 'Severe', sx: 'No', lvesd: 'Yes', rheumatic: 'Yes' })).includes('mr-rheum'), 'rheumatic repair is for symptomatic patients');
  assert.ok(R.viRules('mrPrimary').find((r) => r.id === 'mr-rheum').recommendation.includes('if a durable and successful repair is likely'));
  eq(vi('mrSecondary', { sev: 'Severe', hf: 'Yes' }).matched[0].id, 'smr-gdmt');
  const smr = vi('mrSecondary', { sev: 'Severe', hf: 'Yes', gdmt: 'Yes', nyha: 'III–IV', ef: '20–49%', lvesd70: 'Yes', pasp70: 'Yes', anatomy: 'Yes' });
  assert.ok(ids(smr).includes('smr-teer')); assert.ok(ids(smr).includes('smr-surg')); eq(ids(smr)[0], 'smr-gdmt');
  eq(vi('mrSecondary', { sev: 'Severe', hf: 'No', gdmt: 'Yes', nyha: 'III–IV', ef: '≥ 50%', af: 'Yes' }).matched[0].id, 'smr-atrial');
  const pmbcOK = { morph: 'Yes', mr: 'Yes', thrombus: 'No' };
  eq(vi('ms', Object.assign({ sev: 'Severe (MVA ≤ 1.5 cm²)', nyha: 'II', calcific: 'No' }, pmbcOK)).matched[0].id, 'ms-pmbc');
  eq(vi('ms', { sev: 'Severe (MVA ≤ 1.5 cm²)', nyha: 'II' }).needed.slice(0, 3), ['morph', 'mr', 'thrombus']);
  eq(vi('ms', { sev: 'Severe (MVA ≤ 1.5 cm²)', nyha: 'III–IV', morph: 'No', calcific: 'No', candidate: 'Yes' }).matched[0].id, 'ms-surg');
  eq(vi('ms', { sev: 'Severe (MVA ≤ 1.5 cm²)', nyha: 'III–IV', thrombus: 'Yes', calcific: 'No', candidate: 'Yes' }).matched[0].id, 'ms-surg');
  eq(vi('ms', { sev: 'Severe (MVA ≤ 1.5 cm²)', nyha: 'III–IV', morph: 'No', mr: 'Yes', thrombus: 'No', calcific: 'No', candidate: 'No' }).matched[0].id, 'ms-highrisk');
  eq(ids(vi('ms', { sev: 'Severe (MVA ≤ 1.5 cm²)', nyha: 'III–IV', morph: 'Yes', mr: 'No', thrombus: 'No', calcific: 'No', candidate: 'No' })), [], 'MR ≥ 2+ is not suboptimal anatomy');
  eq(ids(vi('ms', { sev: 'Severe (MVA ≤ 1.5 cm²)', nyha: 'III–IV', morph: 'No', mr: 'Yes', thrombus: 'Yes', calcific: 'No', candidate: 'No' })), ['ms-vka'], 'LA thrombus: anticoagulation, no PMBC');
  eq(vi('ms', Object.assign({ sev: 'Severe (MVA ≤ 1.5 cm²)', nyha: 'I', pasp: 'Yes', calcific: 'No' }, pmbcOK)).matched[0].id, 'ms-pasp');
  eq(vi('ms', { sev: 'Not severe (MVA > 1.5 cm²)', nyha: 'II', exercise: 'Yes', morph: 'Yes', mr: 'Yes', thrombus: 'No', calcific: 'No' }).matched[0].id, 'ms-ex');
  assert.ok(!ids(vi('ms', { sev: 'Not severe (MVA > 1.5 cm²)', nyha: 'II', exercise: 'Yes', morph: 'No', mr: 'Yes', thrombus: 'No', calcific: 'No' })).includes('ms-ex'), 'ms-ex: favorable morphology (Figure 7, e117)');
  assert.ok(!ids(vi('ms', { sev: 'Not severe (MVA > 1.5 cm²)', nyha: 'II', exercise: 'Yes', morph: 'Yes', mr: 'Yes', thrombus: 'No', calcific: 'Yes' })).includes('ms-ex'), 'calcific MS: no PMBC');
  eq(vi('ms', Object.assign({ calcific: 'Yes', nyha: 'III–IV', sev: 'Severe (MVA ≤ 1.5 cm²)' }, pmbcOK)).matched[0].id, 'ms-mac');
  assert.ok(!ids(vi('ms', { calcific: 'Yes', nyha: 'III–IV', sev: 'Not severe (MVA > 1.5 cm²)', exercise: 'No' })).includes('ms-mac'), 'MAC: severe MS only');
  assert.ok(R.viQuestions('ms').find((q) => q.id === 'thrombus').hint.includes('class 1, C-LD'), 'TEE before PMBC');
  eq(vi('tr', { sev: 'Severe', left: 'Yes' }).matched[0].id, 'tr-left');
  eq(vi('tr', { sev: 'Progressive (moderate)', left: 'Yes', annulus: 'Yes' }).matched[0].id, 'tr-prog');
  eq(vi('tr', { sev: 'Severe', cause: 'Primary (leaflet)', rhf: 'Yes', left: 'No' }).matched[0].id, 'tr-primary');
  eq(vi('tr', { sev: 'Severe', cause: 'Secondary (annular dilation)', rhf: 'Yes', left: 'No', ph: 'No', medical: 'Yes' }).matched[0].id, 'tr-secondary');
  eq(vi('tr', { sev: 'Severe', prior: 'Yes', rhf: 'Yes', severeph: 'No' }).matched[0].id, 'tr-redo');
  const trw = vi('tr', { sev: 'Progressive (moderate)', left: 'No', cause: 'Secondary (annular dilation)', rhf: 'No', prior: 'No' });
  eq(trw.matched.length, 0); assert.ok(trw.fallback);
});
test('mitral stenosis: anticoagulation with a VKA', () => {
  const ms = { sev: 'Severe (MVA ≤ 1.5 cm²)', nyha: 'II', calcific: 'No' };
  const th = vi('ms', Object.assign({ thrombus: 'Yes' }, ms));
  eq(th.matched.map((r) => [r.id, r.cls, r.level, r.group]), [['ms-vka', '1', 'C-LD', 'Medical therapy']], 'LA thrombus → VKA');
  for (const af of ['New onset', 'Longer standing']) assert.ok(ids(vi('ms', Object.assign({ af }, ms))).includes('ms-vka'), af + ' AF → VKA');
  assert.ok(ids(vi('ms', Object.assign({ embolic: 'Yes' }, ms))).includes('ms-vka'), 'prior embolism → VKA');
  const none = vi('ms', Object.assign({ thrombus: 'No', af: 'No', embolic: 'No' }, ms));
  assert.ok(!ids(none).includes('ms-vka') && !none.needed.includes('af'), 'no thrombus, no AF, no embolism → no VKA');
  assert.ok(!ids(vi('ms', { sev: 'Severe (MVA ≤ 1.5 cm²)', nyha: 'II', calcific: 'Yes', af: 'Longer standing', thrombus: 'Yes' })).includes('ms-vka'), 'for rheumatic MS');
  eq(ids(vi('ms', Object.assign({ morph: 'Yes', mr: 'Yes', thrombus: 'No', af: 'Longer standing' }, ms))), ['ms-pmbc', 'ms-vka'], 'the procedure leads');
  const asx = { sev: 'Severe (MVA ≤ 1.5 cm²)', nyha: 'I', morph: 'Yes', mr: 'Yes', thrombus: 'No', calcific: 'No' };
  assert.ok(ids(vi('ms', Object.assign({ af: 'New onset' }, asx))).includes('ms-af'));
  assert.ok(!ids(vi('ms', Object.assign({ af: 'Longer standing' }, asx))).includes('ms-af'), 'ms-af: new onset of AF only');
  // Review R5: medical therapy never heads the result and does not replace the surveillance answer.
  const alone = vi('ms', { sev: 'Not severe (MVA > 1.5 cm²)', nyha: 'I', calcific: 'No', af: 'Longer standing' });
  eq(ids(alone), ['ms-vka']); assert.ok(alone.fallback && alone.fallback.startsWith('No intervention criterion met'), 'surveillance stays, VKA listed under it');
  const both = vi('ms', Object.assign({ pasp: 'Yes', af: 'Longer standing' }, asx));
  eq(ids(both), ['ms-pasp', 'ms-vka']); eq(both.matched.find((r) => r.group === 'Intervention').id, 'ms-pasp', 'the 2a procedure leads');
});
test('surveillance only where Table 5 applies (asymptomatic; AS with a normal stroke volume)', () => {
  assert.ok(vi('as', { sev: 'Low-flow, low-gradient', sx: 'No' }).fallback.startsWith('No intervention criterion met yet: low-flow, low-gradient AS is graded'));
  assert.ok(vi('as', { sev: 'Moderate', sx: 'Yes', surg: 'No' }).fallback.startsWith('No intervention criterion met: moderate AS with symptoms.'));
  assert.ok(vi('as', { sev: 'Moderate', sx: 'No', surg: 'No' }).fallback.startsWith('No intervention criterion met: stage B.'));
  assert.ok(vi('ms', { sev: 'Severe (MVA ≤ 1.5 cm²)', nyha: 'II', calcific: 'No', morph: 'No' }).fallback.startsWith('No intervention criterion met for a patient with symptoms'));
  const msAsx = vi('ms', { sev: 'Not severe (MVA > 1.5 cm²)', nyha: 'I', calcific: 'No' }).fallback;
  assert.ok(msAsx.includes('yearly for MVA < 1.0 cm²') && !msAsx.includes('very severe'));
});
test('mitral stenosis: a left atrial thrombus never leads to PMBC', () => {
  let combos = [{}];
  for (const q of R.viQuestions('ms')) combos = combos.flatMap((c) => q.options.map((o) => Object.assign({}, c, { [q.id]: o })));
  eq(combos.length, 9216);
  let pmbcSeen = 0;
  for (const a of combos) {
    const m = ids(vi('ms', a)), pmbc = vi('ms', a).matched.filter((x) => /PMBC|balloon/.test(x.recommendation));
    pmbcSeen += pmbc.length ? 1 : 0;
    if (a.thrombus === 'Yes') assert.ok(!pmbc.length, 'thrombus led to ' + pmbc.map((x) => x.id) + ' for ' + JSON.stringify(a));
    if (a.thrombus === 'Yes' && a.calcific === 'No') assert.ok(m.includes('ms-vka'), 'thrombus without VKA for ' + JSON.stringify(a));
    if (a.mr === 'No') assert.ok(!m.includes('ms-highrisk'), 'MR ≥ 2+ led to ms-highrisk for ' + JSON.stringify(a));
    if (m.includes('ms-highrisk')) eq([a.morph, a.mr, a.thrombus], ['No', 'Yes', 'No'], 'ms-highrisk is for suboptimal anatomy only');
    if (a.calcific === 'Yes') assert.ok(!pmbc.length, 'calcific MS led to ' + pmbc.map((x) => x.id) + ' for ' + JSON.stringify(a));
  }
  assert.ok(pmbcSeen > 0);
});

// ---------- fasting ----------
test('fasting earliest start', () => {
  const t0 = Date.UTC(2026, 9, 29, 6, 0);
  const e = R.fasting.earliest({ clear: t0, light: t0 - 3600000 });
  eq(e.because.id, 'light'); eq(e.date, t0 - 3600000 + 6 * 3600000);
  eq(R.fasting.earliest({}), null);
});

// ---------- echo: grading rules on fixed examples, then the shipped values ----------
test('echo grading', () => {
  const lv = { dir: 'high', word: 'dilated', male: { normal: [42, 58.4], cuts: [58.4, 63, 68] } };
  eq([40, 50, 58.4, 58.5, 63, 63.1, 68, 70].map((v) => R.echo.grade(lv, 'male', v)), [-1, 0, 0, 1, 1, 2, 2, 3]);
  eq(R.echo.label(lv, 2), 'Moderately dilated');
  eq(R.echo.grade(lv, 'female', 60), null, 'no female values in this example');
  const ef = { dir: 'low', word: 'reduced', male: { normal: [52, 72], cuts: [52, 41, 30] } };
  eq([75, 60, 52, 51.5, 41, 40, 30, 29].map((v) => R.echo.grade(ef, 'male', v)), [-1, 0, 0, 1, 1, 2, 2, 3]);
  eq(R.echo.label(ef, -1), 'Above the normal range');
  const ta = { dir: 'high', edge: 'inclusive', word: 'dilated', all: { cuts: [40] } };
  eq([39.9, 40, 41].map((v) => R.echo.grade(ta, 'female', v)), [0, 4, 4]);
  eq(R.echo.label(ta, 4), 'Dilated');
  eq(R.echo.value({ index: 'bsa' }, '50', true, 2), 25);
  eq(R.echo.value({ index: 'bsa' }, '50', true, null), null);
  eq(R.echo.bands(ef, 'male').map((b) => b.grade), [3, 2, 1, 0, -1]);
  eq(R.echo.bands(lv, 'male').map((b) => b.grade), [-1, 0, 1, 2, 3]);
  near(R.bsa(175, 70), 1.848, 0.001); near(R.bsa(175, 70, 'mosteller'), 1.845, 0.001);
  const cp = { healthy: [0.5, 0.7], uncoupled: [0.3, 0.4] };
  eq([[2.4, 30], [2.4, 40], [1.98, 40], [1.8, 40], [1.6, 40], [1.2, 40], [1.0, 45]].map(([t, p]) => [R.echo.coupling(t, p, cp).ratio, R.echo.coupling(t, p, cp).grade]),
    [[0.8, 0], [0.6, 0], [0.5, 0], [0.45, null], [0.4, 4], [0.3, 4], [0.22, 4]], 'TAPSE/PASP: healthy 0.5–0.7, uncoupling 0.3–0.4 (ASE 2025), read at two decimals');
  eq(R.echo.coupling(1.0, 45, cp).label, 'Below the uncoupling range');
  eq(R.echo.coupling(2.4, 30, cp).label, 'Above the usual healthy range');
  eq(R.echo.coupling(null, 40, cp), null); eq(R.echo.coupling(2, 0, cp), null);
  eq(R.echo.rap(1.8, true).value, 3); eq(R.echo.rap(2.4, false).value, 15); eq(R.echo.rap(1.8, false).value, 8); eq(R.echo.rap(2.4, true).value, 8);
});
test('echo: per-cut edges, ranges, indexed rows, age tables, ventilated RAP', () => {
  // ASE 2025 RV basal diameter: normal < 4.1, mild ≥ 4.1 to ≤ 4.4, moderate > 4.4 to ≤ 4.9, severe > 4.9
  const rvb = { dir: 'high', word: 'dilated', all: { cuts: [4.1, 4.4, 4.9] }, edges: ['inclusive', 'exclusive', 'exclusive'],
    indexed: { unit: 'cm/m²', all: { cuts: [2.4, 2.6, 2.9] }, edges: ['inclusive', 'exclusive', 'exclusive'] } };
  eq([4.0, 4.1, 4.4, 4.41, 4.9, 4.91].map((v) => R.echo.grade(rvb, 'male', v)), [0, 1, 1, 2, 2, 3]);
  eq(R.echo.ranges(rvb, 'male').map((x) => x.text).join(' · '), 'Normal < 4.1 · mild ≤ 4.4 · moderate ≤ 4.9 · severe > 4.9');
  const ix = R.echo.indexed(rvb);
  eq([ix.unit, R.echo.grade(ix, 'female', 2.4), R.echo.grade(ix, 'female', 2.39)], ['cm/m²', 1, 0]);
  // TAPSE: normal > 1.7, mild ≤ 1.7 to > 1.3, moderate ≤ 1.3 to > 1.0, severe ≤ 1.0
  const tapse = { dir: 'low', word: 'reduced', all: { cuts: [1.7, 1.3, 1.0] }, edges: ['inclusive', 'inclusive', 'inclusive'] };
  eq([1.8, 1.7, 1.31, 1.3, 1.01, 1.0].map((v) => R.echo.grade(tapse, 'male', v)), [0, 1, 1, 2, 2, 3]);
  eq(R.echo.ranges(tapse, 'male').map((x) => x.text).join(' · '), 'Normal > 1.7 · mild > 1.3 · moderate > 1 · severe ≤ 1');
  // 3D RVEF: moderate ≤ 39 to ≥ 32, severe < 32
  const rvef = { dir: 'low', word: 'reduced', all: { cuts: [45, 39, 32] }, edges: ['inclusive', 'inclusive', 'exclusive'] };
  eq([46, 45, 39, 32, 31.9].map((v) => R.echo.grade(rvef, 'male', v)), [0, 1, 2, 2, 3]);
  eq(R.echo.ranges(rvef, 'male').map((x) => x.text).join(' · '), 'Normal > 45 · mild > 39 · moderate ≥ 32 · severe < 32');
  // Lang 2015 LVEF (printed integers): normal 52–72, mild 41–51, moderate 30–40, severe < 30
  const ef = { dir: 'low', word: 'reduced', male: { normal: [52, 72], cuts: [52, 41, 30] } };
  eq(R.echo.ranges(ef, 'male').map((x) => x.text).join(' · '), 'Normal 52–72 · mild ≥ 41 · moderate ≥ 30 · severe < 30');
  const lvidd = { dir: 'high', word: 'dilated', male: { normal: [42, 58.4], cuts: [58.4] } };
  eq(R.echo.ranges(lvidd, 'male').map((x) => x.text).join(' · '), 'Normal 42–58.4 · dilated > 58.4');
  const ta = { dir: 'high', edge: 'inclusive', word: 'dilated', all: { cuts: [40] }, indexed: { unit: 'mm/m²', all: { cuts: [21] } } };
  eq(R.echo.ranges(ta, 'male').map((x) => x.text).join(' · '), 'Normal < 40 · dilated ≥ 40');
  eq(R.echo.ranges(R.echo.indexed(ta), 'male').map((x) => x.text).join(' · '), 'Normal ≤ 21 · dilated > 21', 'the indexed cut keeps its own edge');
  eq(R.echo.bands(ta, 'male').map((b) => [b.from, b.to, b.grade]), [[30, 40, 0], [40, 50, 4]]);
  const bb = R.echo.bands(rvb, 'male');
  near(bb[0].from, 3.3, 1e-9); eq(bb.map((b) => b.grade), [0, 1, 2, 3]);
  const tb = R.echo.bands(tapse, 'male');
  near(tb[tb.length - 1].to, 2.4, 1e-9); eq(tb.map((b) => b.grade), [3, 2, 1, 0]);
  // strain is tabulated as magnitude
  eq(R.echo.value({ abs: true }, '-22', false, null), 22);
  eq(R.echo.value({}, '-22', false, null), null);
  // Goldstein 2015 aortic sinuses: men 50–59 4.0 cm at BSA 2.0, ± 0.5 mm per 0.1 m²; z ≥ 2 is dilated
  const sov = { dir: 'high', edge: 'inclusive', word: 'dilated', byAge: { perM2: 0.5,
    male: { refBsa: 2.0, rows: [{ from: 15, to: 29, uln: 3.7 }, { from: 50, to: 59, uln: 4.0 }, { from: 70, uln: 4.2 }] },
    female: { refBsa: 1.7, rows: [{ from: 50, to: 59, uln: 3.6 }] } } };
  eq(R.echo.ageLimit(sov, 'male', { age: 55, bsa: 2.2 }).value, 4.1);
  eq(R.echo.ageLimit(sov, 'male', { age: 55 }).value, 4.0, 'no BSA: the reference-BSA limit');
  eq(R.echo.ageLimit(sov, 'female', { age: 59.9, bsa: 1.5 }).value, 3.5);
  eq(R.echo.ageLimit(sov, 'male', { age: 88, bsa: 2.0 }).value, 4.2, 'open-ended top band');
  eq(R.echo.ageLimit(sov, 'male', { age: 12, bsa: 2.0 }), null, 'the adult tables start at 15');
  eq([4.05, 4.1].map((v) => R.echo.grade(sov, 'male', v, { age: 55, bsa: 2.2 })), [0, 4]);
  eq(R.echo.grade(sov, 'male', 4.1), null, 'no age, no grade');
  // RA pressure from the IVC
  eq(R.echo.rap(2.4, null, 2.1, true).label, 'Not estimable');
  eq(R.echo.rap(1.9, null, 2.1, true, 1.2).label, 'Not estimable', 'ventilated: 1.2 cm (ASE 2010), not 2.1');
  eq(R.echo.rap(1.2, null, 2.1, true, 1.2).label, 'Likely below 10 mmHg');
  eq(R.echo.rap(1.1, null, 2.1, true).label, 'Likely below 10 mmHg', 'defaults to 1.2 cm');
  eq(R.echo.rap(1.9, null, 2.1, false), null, 'spontaneous breathing needs the sniff');
  eq(R.echo.fmt(58.4), '58.4'); eq(R.echo.fmt(3.85000001), '3.85'); eq(R.echo.fmt(145.26), '145.3');
});
test('echo values in reference.json', () => {
  const e = bundle.echo;
  if (!e) return;
  const ids = new Set();
  const ctx = { age: 50, bsa: 1.9 };
  const find = (id) => e.groups.flatMap((g) => g.measures).find((m) => m.id === id);
  for (const g of e.groups) for (const m of g.measures) {
    assert.ok(!ids.has(m.id), 'duplicate ' + m.id); ids.add(m.id);
    for (const row of [m, R.echo.indexed(m)].filter(Boolean)) for (const sex of ['male', 'female']) {
      const r = R.echo.ref(row, sex, ctx);
      assert.ok(r, m.id + ' has values for ' + sex);
      const b = R.echo.bands(row, sex, ctx);
      assert.ok(b.length >= 2, m.id + ' draws bands');
      for (let i = 1; i < b.length; i++) assert.ok(Math.abs(b[i].from - b[i - 1].to) < 1e-9, m.id + ' bands are contiguous');
      assert.ok(R.echo.ranges(row, sex, ctx).length >= 2, m.id + ' states its ranges');
    }
  }
  // spot checks against the printed tables
  const gr = (id, sex, v, c) => R.echo.grade(find(id), sex, v, c);
  eq([4.0, 4.1, 4.4, 4.45, 4.9, 4.95].map((v) => gr('rvb', 'male', v)), [0, 1, 1, 2, 2, 3], 'ASE 2025 RV basal diameter');
  eq([1.75, 1.7, 1.3, 1.0].map((v) => gr('tapse', 'female', v)), [0, 1, 2, 3], 'ASE 2025 TAPSE');
  eq([34, 34.5, 41, 48, 48.5].map((v) => gr('lavi', 'male', v)), [0, 1, 1, 2, 3], 'Lang 2015 LA volume index');
  eq([54, 53, 41, 40, 29].map((v) => gr('lvef', 'female', v)), [0, 1, 1, 2, 3], 'Lang 2015 LVEF, women');
  eq([39, 40].map((v) => gr('ta', 'male', v)), [0, 4], 'tricuspid annulus ≥ 40 mm');
  eq([21, 21.5].map((v) => R.echo.grade(R.echo.indexed(find('ta')), 'male', v)), [0, 4], 'tricuspid annulus > 21 mm/m²');
  eq([35, 35.5].map((v) => gr('ma', 'female', v)), [0, 4], 'mitral annulus > 35 mm (EACVI 2013)');
  eq([1.3, 1.35].map((v) => gr('maratio', 'male', v)), [0, 4], 'annulus to anterior leaflet > 1.3');
  eq(R.echo.indexed(find('ma')), null, 'no society cutoff indexes the mitral annulus');
  eq(e.groups.find((g) => g.id === 'annuli').measures.map((m) => m.id), ['ma', 'maratio', 'ta'], 'both annuli on one tab');
  eq(R.echo.ageLimit(find('sov'), 'female', { age: 45, bsa: 1.7 }).value, 3.6, 'Goldstein 2015 women 40–49');
  // Lang 2015 Supplemental Table 3: mild, moderate and severe for LV size, wall thickness and mass
  eq([58.4, 58.5, 63, 64, 68, 69].map((v) => gr('lvidd', 'male', v)), [0, 1, 1, 2, 2, 3], 'LV end-diastolic diameter, men (mm)');
  eq([52.2, 53, 56, 57, 61, 62].map((v) => gr('lvidd', 'female', v)), [0, 1, 1, 2, 2, 3], 'LV end-diastolic diameter, women (mm)');
  eq([1.0, 1.05, 1.3, 1.4, 1.6, 1.7].map((v) => gr('ivsd', 'male', v)), [0, 1, 1, 2, 2, 3], 'septum, men');
  eq([0.9, 1.0, 1.2, 1.3, 1.5, 1.6].map((v) => gr('pwd', 'female', v)), [0, 1, 1, 2, 2, 3], 'posterior wall, women');
  eq([115, 116, 131, 132, 148, 149].map((v) => gr('lvmi', 'male', v)), [0, 1, 1, 2, 2, 3], 'LV mass index (linear), men');
  eq([88, 89, 100, 101, 112, 113].map((v) => gr('lvmi2d', 'female', v)), [0, 1, 1, 2, 2, 3], 'LV mass index (2D), women');
  eq([74, 75, 89, 90, 100, 101].map((v) => gr('lvedvi', 'male', v)), [0, 1, 1, 2, 2, 3], 'LV end-diastolic volume index, men');
  eq(R.echo.ranges(find('lvids'), 'female').map((x) => x.text).join(' · '), 'Normal 21.6–34.8 · mild ≤ 38 · moderate ≤ 41 · severe > 41');
  // RV free-wall strain: normal limit by sex (2025 strain consensus); the limit itself is normal
  eq([20, 19.9, 15, 14.9, 11, 10.9].map((v) => gr('rvfws', 'male', v)), [0, 1, 1, 2, 2, 3], 'free-wall strain, men');
  eq([21, 20.5, 15, 11, 10.9].map((v) => gr('rvfws', 'female', v)), [0, 1, 1, 2, 3], 'free-wall strain, women');
  // main PA diameter (ASE 2025 Table 1, May 2025 file)
  eq([2.5, 2.6, 3.0, 3.1, 3.5, 3.6].map((v) => gr('pa', 'male', v)), [0, 1, 1, 2, 2, 3], 'PA diameter');
});

// ---------- ASE 2025 diastolic function ----------
const dd = (i) => R.diastolic(i);
test('diastolic: empty headline and the e′ cutoff captions', () => {
  eq(dd({}).headline, 'Enter Measurements');
  eq(R.diastolicAgeBands.map((b) => b.label), ['Any age', '20–39 years', '40–65 years', 'Over 65']);
  eq(R.diastolicCutoffCaption(null), 'Figure 3: reduced when septal ≤ 6, lateral ≤ 7, average ≤ 6.5 cm/s');
  eq(R.diastolicCutoffCaption('40-65'), 'Table 6, 40–65 years: below 6 / 8 / 7 cm/s (septal / lateral / average)');
  eq(R.diastolicCutoffCaption('20-39'), 'Table 6, 20–39 years: below 7 / 10 / 9 cm/s (septal / lateral / average)');
  eq(R.diastolicCutoffCaption('>65'), 'Table 6, over 65: below 6 / 7 / 6.5 cm/s (septal / lateral / average)');
  eq(R.diastolicAgeBands.filter((b) => b.id).map((b) => b.id), Object.keys(R.diastolicCutoffs.ageE), 'every Table 6 band has an option');
});
test('diastolic: the main algorithm (Figure 3)', () => {
  // all normal
  let r = dd({ E: 80, A: 60, eSeptal: 9, eLateral: 12, tr: 2.3 });
  eq([r.lap, r.grade], ['normal', 0]);
  // all abnormal: grade by E/A
  r = dd({ E: 100, A: 80, eSeptal: 5, eLateral: 6, tr: 3.0 });
  eq([r.lap, r.grade], ['increased', 2], 'E/A 1.25 → Grade 2');
  r = dd({ E: 120, A: 50, eSeptal: 5, eLateral: 6, tr: 3.0 });
  eq([r.lap, r.grade], ['increased', 3], 'E/A 2.4 → Grade 3');
  // e′ only, E/A ≤ 0.8 → Grade 1
  r = dd({ E: 50, A: 80, eSeptal: 5, eLateral: 6.5, tr: 2.2 });
  eq([r.lap, r.grade], ['normal', 1]);
  // e′ only, E/A > 0.8 → supplemental; none present → normal LAP without grade
  r = dd({ E: 70, A: 70, eSeptal: 5, eLateral: 6.5, tr: 2.2, lars: 30, lavi: 28 });
  eq([r.lap, r.grade], ['normal', null]);
  assert.ok(r.explanation.includes('no grade'));
  // e′ only, E/A > 0.8, LARS ≤ 18 → increased LAP, grade by E/A
  r = dd({ E: 70, A: 70, eSeptal: 5, eLateral: 6.5, tr: 2.2, lars: 16 });
  eq([r.lap, r.grade], ['increased', 2]);
  // TR only abnormal → supplemental; LAVi 40 → increased
  r = dd({ E: 80, A: 60, eSeptal: 9, eLateral: 12, tr: 3.0, lavi: 40 });
  eq([r.lap, r.grade], ['increased', 2]);
  // two abnormal, supplemental negative → normal LAP
  r = dd({ E: 90, A: 70, eSeptal: 5, eLateral: 6, tr: 2.2, pvsd: 1.2, lars: 25 });
  eq(r.lap, 'normal', 'e′ and E/e′ abnormal, S/D and LARS normal');
  // PASP is preferred over TR when entered
  r = dd({ E: 80, A: 60, eSeptal: 9, eLateral: 12, tr: 3.0, pasp: 30 });
  eq([r.lap, r.grade], ['normal', 0], 'PASP 30 overrides TR 3.0');
  // lung disease: TR/PASP set aside → read both ways; normal function vs not determined → not determined
  r = dd({ E: 80, A: 60, eSeptal: 9, eLateral: 12, tr: 3.0, lungDisease: true });
  eq(r.lap, 'unknown');
  assert.ok(r.cautions.length > 0);
  // review finding: TR missing, e′ and E/e′ normal, LAVi 40 must not read as Grade 2
  r = dd({ E: 80, A: 60, eSeptal: 9, eLateral: 12, lavi: 40 });
  eq([r.lap, r.grade], ['unknown', null], 'depends on TR');
  // TR missing but every way gives Grade 2: e′ and E/e′ abnormal with LARS ≤ 18%
  r = dd({ E: 100, A: 80, eSeptal: 5, eLateral: 6, lars: 15 });
  eq([r.lap, r.grade], ['increased', 2]);
  assert.ok(r.explanation.includes('whichever way'));
  // TR missing, e′ and E/e′ normal, supplemental normal: normal LAP either way, but no grade
  r = dd({ E: 80, A: 60, eSeptal: 9, eLateral: 12, lars: 30 });
  eq([r.lap, r.grade, r.headline], ['normal', null, 'Normal LAP']);
  // a pulmonary vein S/D above 0.67 does not settle it (normal LVEF)
  r = dd({ E: 90, A: 70, eSeptal: 5, eLateral: 6, tr: 2.2, pvsd: 1.0 });
  eq(r.lap, 'unknown', 'S/D above 0.67 alone is not evidence of normal LAP');
  r = dd({ E: 90, A: 70, eSeptal: 5, eLateral: 6, tr: 2.2, pvsd: 0.5 });
  eq(r.lap, 'increased', 'S/D 0.67 or less still counts');
  // with a reduced LVEF an S/D above 0.67 is an absent sign; with 50% or more it still settles nothing
  r = dd({ E: 90, A: 70, eSeptal: 5, eLateral: 6, tr: 2.2, pvsd: 1.0, lvef: 35 });
  eq([r.lap, r.grade], ['normal', null], 'S/D 1.0 with LVEF 35%');
  assert.ok(r.steps.find((s) => s.id === 'pvsd').text.includes('counts as normal'));
  eq(dd({ E: 90, A: 70, eSeptal: 5, eLateral: 6, tr: 2.2, pvsd: 1.0, lvef: 50 }).lap, 'unknown', 'LVEF 50% is not reduced');
  eq(dd({ E: 90, A: 70, eSeptal: 5, eLateral: 6, tr: 2.2, pvsd: 0.6, lvef: 35 }).lap, 'increased');
  // second-line signs when the supplemental four are missing
  r = dd({ E: 80, A: 60, eSeptal: 9, eLateral: 12, tr: 3.0, ara: 40 });
  eq(r.lap, 'lvedp', 'Ar − A alone is an LVEDP marker');
  r = dd({ E: 80, A: 60, eSeptal: 9, eLateral: 12, tr: 3.0, padp: 18 });
  eq([r.lap, r.grade], ['increased', 2]);
  // signed second-line inputs: Ar shorter than A, or no fall in E/A, are absent signs rather than missing ones
  eq([R.numSigned('−20'), R.numSigned('-5.5'), R.numSigned('0'), R.numSigned(''), R.numSigned('12a'), R.numSigned('-')], [-20, -5.5, 0, null, null, null]);
  r = dd({ E: 80, A: 60, eSeptal: 9, eLateral: 12, tr: 3.0, ara: -20 });
  eq([r.lap, r.grade], ['normal', null], 'Ar − A of −20 ms is an absent sign');
  r = dd({ E: 80, A: 60, eSeptal: 9, eLateral: 12, tr: 3.0, valsalva: 0 });
  eq(r.lap, 'normal', 'no fall with Valsalva is an absent sign');
  // cutoffs: ≤ for e′, ≥ for E/e′ and TR
  eq(R.diastolicPrimaries({ eSeptal: 6 }).v1, true, 'septal 6 alone is reduced');
  eq(R.diastolicPrimaries({ eLateral: 7 }).v1, true, 'lateral 7 alone is reduced');
  eq(R.diastolicPrimaries({ eSeptal: 6.1, eLateral: 7.1 }).v1, false);
  // both sites measured: the average decides (septal 6 with lateral 8 averages 7)
  eq(R.diastolicPrimaries({ eSeptal: 6, eLateral: 8 }).v1, false, 'average 7 is not reduced');
  eq(R.diastolicPrimaries({ eSeptal: 5, eLateral: 8 }).v1, true, 'average 6.5 is reduced');
  eq(R.diastolicPrimaries({ E: 100, eSeptal: 6.5, eLateral: 9 }).v2, false, 'septal E/e′ 15.4 but average 12.9');
  eq(R.diastolicPrimaries({ E: 100, eSeptal: 6.5 }).v2, true, 'septal E/e′ 15.4 alone counts');
  assert.ok(dd({ E: 100, A: 80, eSeptal: 6, eLateral: 8, tr: 2.2 }).steps[0].text.endsWith('by the average'));
  eq(R.diastolicPrimaries({ E: 98, eSeptal: 7, eLateral: 7 }).v2, true, 'average E/e′ 14 counts (Figure 3: ≥ 14)');
  eq(R.diastolicPrimaries({ tr: 2.8 }).v3, true, 'TR 2.8 counts');
  // age-specific e′ (Table 6, strict <)
  eq(R.diastolicPrimaries({ eSeptal: 6.5, eLateral: 9.5, ageBand: '20-39' }).v1, true, 'average 8 < 9 at 20–39 y');
  eq(R.diastolicPrimaries({ eSeptal: 6.5, ageBand: '20-39' }).v1, true, 'septal 6.5 < 7 at 20–39 y');
  eq(R.diastolicPrimaries({ eSeptal: 6, eLateral: 7, ageBand: '>65' }).v1, false, 'strict < at > 65 y');
});
test('diastolic: the shipped content carries the intraoperative warning', () => {
  assert.ok(/intraoperative/.test(bundle.diastolic.readingWarning || ''));
});
test('diastolic: presence (Figure 2), MAC (Figure 4) and transplant', () => {
  let pr = R.diastolicPresence({ E: 50, A: 80, eSeptal: 5, eLateral: 6 });
  eq(pr.state, true, 'reduced e′ with E/A ≤ 0.8');
  pr = R.diastolicPresence({ E: 80, A: 60, eSeptal: 9, eLateral: 12, lavi: 40 });
  eq(pr.state, false, 'normal e′ needs two markers');
  pr = R.diastolicPresence({ E: 80, A: 60, eSeptal: 9, eLateral: 12, lavi: 40, lars: 15 });
  eq(pr.state, true);
  eq(R.diastolicMAC({ E: 50, A: 80 }).lap, 'normal');
  eq(R.diastolicMAC({ E: 120, A: 60 }).lap, 'increased');
  eq(R.diastolicMAC({ E: 80, A: 80, ivrt: 90 }).lap, 'normal');
  eq(R.diastolicMAC({ E: 80, A: 80, ivrt: 70 }).lap, 'increased');
  eq(R.diastolicMAC({ E: 80, A: 80 }).lap, 'unknown');
  eq(R.diastolicTransplant({ E: 60, eSeptal: 10, eLateral: 12 }).lap, 'normal', 'E/e′ 5.5');
  eq(R.diastolicTransplant({ E: 120, eSeptal: 7, eLateral: 8 }).lap, 'increased', 'E/e′ 16');
  eq(R.diastolicTransplant({ E: 100, eSeptal: 9, eLateral: 11, esr: 250 }).lap, 'increased', 'E/e′ 10, E/SRIVR 250');
  eq(R.diastolicTransplant({ E: 100, eSeptal: 9, eLateral: 11, tr: 2.5 }).lap, 'normal', 'E/e′ 10, no SRIVR, TR 2.5');
});

// ---------- ACLS code timer ----------
const ACLS = {
  cycleSec: 120,
  actions: {
    vf: { label: 'VF / pVT', kind: 'rhythm', rhythm: 'shockable', cycleReset: true, log: 'Rhythm: VF/pVT' },
    nonsh: { label: 'Asystole / PEA', kind: 'rhythm', rhythm: 'nonshockable', cycleReset: true, log: 'Rhythm: asystole/PEA' },
    rosc: { label: 'ROSC', kind: 'rhythm', rhythm: 'rosc', log: 'ROSC', goto: 'rosc' },
    shock: { label: 'Shock', kind: 'shock', adult: { text: 'device dose' }, child: { perKgSeq: [2, 4], thenPerKg: 4, thenAtLeast: true, maxPerKg: 10 } },
    epi: { label: 'Epinephrine', kind: 'drug', adult: { dose: 1, unit: 'mg', route: 'IV/IO' }, child: { perKg: 0.01, unit: 'mg', max: 1, route: 'IV/IO', conc: { value: 0.1, unit: 'mg/mL' } }, repeat: { min: 180, max: 300 } },
    amio: { label: 'Amiodarone', kind: 'drug', adult: { unit: 'mg', route: 'IV/IO', doses: [{ dose: 300 }, { dose: 150 }], maxDoses: 2 }, child: { perKg: 5, unit: 'mg', max: 300, route: 'IV/IO', maxDoses: 3 } },
    cpr: { label: 'CPR started', kind: 'event', cycleReset: true, log: 'CPR started' },
    reopen: { label: 'Resternotomy', kind: 'event' },
  },
  modes: [
    { id: 'arrest', name: 'Cardiac arrest', short: 'Arrest', cycle: true, prompts: [
      { id: 'shock-now', level: 'now', alert: true, action: 'shock', text: 'Shock now: {energy:shock}', when: [{ rhythm: 'shockable' }, { countSince: ['shock', 'vf', '==', 0] }] },
      { id: 'epi-ns', level: 'now', alert: true, action: 'epi', text: 'Epi {dose:epi}', when: [{ rhythm: 'nonshockable' }, { count: ['epi', '==', 0] }] },
      { id: 'epi-s', level: 'now', alert: true, action: 'epi', text: 'Epi after shock 2: {dose:epi}', when: [{ rhythm: 'shockable' }, { count: ['shock', '>=', 2] }, { count: ['epi', '==', 0] }] },
      { id: 'epi-due', level: 'now', alert: true, action: 'epi', text: 'Epi due', when: [{ count: ['epi', '>=', 1] }, { since: ['epi', '>=', 180] }] },
      { id: 'anti', level: 'now', action: 'amio', text: 'Amio {dose:amio}', when: [{ rhythm: 'shockable' }, { count: ['shock', '>=', 3] }, { notAny: ['amio'] }] },
      { id: 'child-only', patient: 'child', level: 'info', text: 'Child note', when: [] },
    ] },
    { id: 'cals', name: 'After cardiac surgery', short: 'CALS', deadlines: [{ id: 'reopen', label: 'Resternotomy', sec: 300, until: 'reopen' }] },
    { id: 'brady', name: 'Bradycardia', short: 'Brady', tree: { adult: { start: 'q', nodes: { q: { q: 'Poor perfusion?', options: [{ label: 'Yes', next: 'y' }, { label: 'No', next: 'n' }] }, y: { text: 'Atropine', actions: ['epi'] }, n: { text: 'Observe' } } } } },
  ],
};
test('acls: clock, log, counts and doses', () => {
  const A = R.acls;
  eq([A.clock(0), A.clock(75000), A.clock(3725000), A.clock(-5000)], ['0:00', '1:15', '1:02:05', '-0:05']);
  const s = A.session(1000, 'arrest', 'adult');
  A.add(s, 30000, 'epi', 'Epinephrine 1 mg');
  A.add(s, 10000, 'cpr', 'CPR started');
  eq(s.log.map((e) => e.id), ['cpr', 'epi'], 'kept in time order');
  eq([A.count(s, 'epi'), A.last(s, 'epi'), A.last(s, 'amio')], [1, 30000, null]);
  eq(A.dose(ACLS.actions.epi, s, 0).text, '1 mg IV/IO');
  eq(A.dose(ACLS.actions.amio, s, 0).text, '300 mg IV/IO');
  eq(A.dose(ACLS.actions.amio, s, 1).text, '150 mg IV/IO', 'second amiodarone dose');
  eq(A.maxDoses(ACLS.actions.amio, s), 2);
  const c = A.session(0, 'arrest', 'child');
  eq(A.dose(ACLS.actions.epi, c, 0).text, '0.01 mg/kg IV/IO (max 1 mg)', 'no weight yet');
  c.weight = 18;
  eq(A.dose(ACLS.actions.epi, c, 0).text, '0.18 mg IV/IO · 1.8 mL of 0.1 mg/mL (0.01 mg/kg)');
  c.weight = 120;
  eq(A.dose(ACLS.actions.epi, c, 0).text, '1 mg IV/IO · 10 mL of 0.1 mg/mL (the maximum)', 'capped at 1 mg');
  c.weight = 18;
  eq(A.dose(ACLS.actions.amio, c, 0).text, '90 mg IV/IO (5 mg/kg)');
  eq([0, 1, 2].map((n) => A.energy(ACLS.actions.shock, c, n).text), ['36 J (2 J/kg)', '72 J (4 J/kg)', '≥ 72 J (4 J/kg), up to 180 J']);
  eq(A.entryText(ACLS.actions.shock, c, 1), 'Shock 2: 72 J');
  eq(A.entryText(ACLS.actions.shock, s, 0, 200), 'Shock 1: 200 J', 'the typed energy is logged');
  eq(A.entryText(ACLS.actions.epi, c, 1), 'Epinephrine 0.18 mg IV/IO (dose 2)');
  eq(A.round(0.1834), 0.18); eq(A.round(4.56), 4.6); eq(A.round(72.4), 72);
});
test('acls: cycle, prompts and timers follow the log', () => {
  const A = R.acls, s = A.session(0, 'arrest', 'adult'), ids = (t) => A.prompts(s, ACLS, t).map((p) => p.id);
  eq(A.cycle(s, ACLS, 90000).elapsed, 90, 'the first cycle runs from the start');
  A.add(s, 20000, 'cpr', 'CPR started');
  eq(A.cycle(s, ACLS, 90000).elapsed, 70, 'CPR started resets it');
  A.add(s, 140000, 'vf', 'Rhythm: VF/pVT');
  eq(ids(141000), ['shock-now']);
  A.add(s, 150000, 'shock', 'Shock 1');
  eq(ids(151000), [], 'shock given: nothing due');
  A.add(s, 260000, 'vf', 'Rhythm: VF/pVT');
  A.add(s, 265000, 'shock', 'Shock 2');
  eq(ids(266000), ['epi-s'], 'epinephrine after the second shock');
  A.add(s, 280000, 'epi', 'Epinephrine 1 mg');
  eq(A.timer(ACLS.actions.epi, s, 'epi', 400000).state, 'wait');
  near(A.timer(ACLS.actions.epi, s, 'epi', 400000).remaining, 60, 1e-9);
  eq(ids(460000), ['epi-due'], 'due 3 minutes after the last dose');
  eq(A.timer(ACLS.actions.epi, s, 'epi', 580000).state, 'overdue');
  A.add(s, 380000, 'vf', 'Rhythm: VF/pVT');
  A.add(s, 385000, 'shock', 'Shock 3');
  eq(ids(390000), ['anti']);
  eq(A.prompts(s, ACLS, 390000)[0].text, 'Amio 300 mg IV/IO');
  A.add(s, 395000, 'amio', 'Amiodarone 300 mg');
  eq(A.prompts(s, ACLS, 396000).length, 0);
  // removing the mistaken amiodarone brings the prompt back
  A.remove(s, s.log.find((e) => e.id === 'amio'));
  eq(ids(396000), ['anti']);
  // non-shockable: epinephrine as soon as possible, once
  const n = A.session(0, 'arrest', 'adult');
  A.add(n, 5000, 'nonsh', 'Rhythm: asystole/PEA');
  eq(A.prompts(n, ACLS, 6000).map((p) => [p.id, p.text]), [['epi-ns', 'Epi 1 mg IV/IO']]);
  eq(A.rhythm(n, ACLS), 'nonshockable');
  const c = A.session(0, 'arrest', 'child');
  eq(A.prompts(c, ACLS, 1000).map((p) => p.id), ['child-only'], 'a child prompt shows only for a child');
});
test('acls: deadlines, trees and the copied log', () => {
  const A = R.acls, s = A.session(0, 'cals', 'adult');
  eq(A.deadlines(s, ACLS, 60000).map((d) => [d.id, d.remaining]), [['reopen', 240]]);
  eq(A.deadlines(s, ACLS, 330000)[0].remaining, -30, 'negative once passed');
  A.add(s, 200000, 'reopen', 'Resternotomy');
  eq(A.deadlines(s, ACLS, 330000), [], 'done before the deadline: gone');
  const b = A.session(0, 'brady', 'adult');
  let tr = A.tree(b, ACLS);
  eq([tr.nodeId, tr.node.q], ['q', 'Poor perfusion?']);
  A.choose(b, ACLS, 5000, 'y', 'Yes');
  tr = A.tree(b, ACLS);
  eq([tr.nodeId, tr.path], ['y', ['y']]);
  eq(b.log.at(-1).text, 'Brady: Poor perfusion? Yes');
  A.back(b, ACLS);
  eq(A.tree(b, ACLS).nodeId, 'q');
  eq(A.tree(A.session(0, 'brady', 'child'), ACLS), null, 'no child tree in this example');
  const l = A.session(Date.UTC(2026, 9, 29, 12, 0, 0), 'arrest', 'child');
  l.weight = 18;
  A.add(l, 0, 'start', 'Code clock started');
  A.add(l, 75000, 'epi', 'Epinephrine 0.18 mg IV/IO');
  const wall = (ms) => new Date(ms).toISOString().slice(11, 19);
  eq(A.logText(l, wall), 'Code log (child, 18 kg), started 12:00:00\n12:00:00  +0:00  Code clock started\n12:01:15  +1:15  Epinephrine 0.18 mg IV/IO');
});

// ---------- ACLS content in reference.json: a walk through each mode ----------
test('acls content: an adult VF code prompts the printed sequence', () => {
  const A = R.acls, d = bundle.acls;
  assert.ok(d && d.modes.length === 6, 'six modes');
  const ids = (ps) => ps.map((p) => p.id);
  const s = A.session(0, 'arrest', 'adult');
  eq(ids(A.prompts(s, d, 0)), ['first-adult'], 'before the first rhythm');
  A.add(s, 10000, 'vf', 'Rhythm: VF/pVT');
  let ps = A.prompts(s, d, 11000);
  eq(ids(ps), ['shock-now']);
  eq(ps[0].text, 'Shock now: the device’s recommended biphasic dose (e.g. 120–200 J), or its maximum if unknown; later shocks equal or higher; monophasic 360 J. Resume compressions straight after; the next rhythm check is in 2 minutes.');
  A.add(s, 12000, 'shock', A.entryText(d.actions.shock, s, 0, 200));
  eq(s.log.at(-1).text, 'Shock 1: 200 J');
  eq(ids(A.prompts(s, d, 20000)), [], 'nothing between shocks');
  A.add(s, 130000, 'vf', 'Rhythm: VF/pVT'); A.add(s, 131000, 'shock', 'Shock 2: 200 J');
  ps = A.prompts(s, d, 132000);
  eq(ids(ps), ['epi-s', 'airway']);
  eq(ps[0].text, 'Two shocks have not worked: epinephrine 1 mg IV/IO.');
  A.add(s, 140000, 'epi', A.entryText(d.actions.epi, s, 0));
  eq(s.log.at(-1).text, 'Epinephrine 1 mg IV/IO');
  A.add(s, 250000, 'vf', 'Rhythm: VF/pVT'); A.add(s, 251000, 'shock', 'Shock 3: 200 J');
  ps = A.prompts(s, d, 252000);
  eq(ids(ps), ['anti', 'airway', 'causes']);
  eq(ps[0].text, 'Three shocks have not worked: amiodarone 300 mg IV/IO, or lidocaine 1–1.5 mg/kg.');
  A.add(s, 260000, 'amio', A.entryText(d.actions.amio, s, 0));
  eq(ids(A.prompts(s, d, 330000)), ['epi-due', 'airway', 'causes'], 'epinephrine due 3 min after the first dose');
  A.add(s, 331000, 'epi', A.entryText(d.actions.epi, s, 1));
  eq(s.log.at(-1).text, 'Epinephrine 1 mg IV/IO (dose 2)');
  A.add(s, 370000, 'vf', 'Rhythm: VF/pVT'); A.add(s, 371000, 'shock', 'Shock 4: 200 J');
  ps = A.prompts(s, d, 372000);
  eq(ids(ps), ['anti-2a', 'airway', 'causes']);
  eq(ps[0].text, 'If VF/pVT persists, a second amiodarone dose: 150 mg IV/IO. The algorithm prints no interval for it.');
  A.add(s, 380000, 'airway', 'Advanced airway placed');
  eq(ids(A.prompts(s, d, 381000)), ['anti-2a', 'vent-adult', 'causes']);
  // lidocaine first: the second lidocaine dose is offered, not a switch to amiodarone
  const l = A.session(0, 'arrest', 'adult');
  for (const [t0, id] of [[1000, 'vf'], [2000, 'shock'], [125000, 'vf'], [126000, 'shock'], [130000, 'epi'], [250000, 'vf'], [251000, 'shock'], [255000, 'lido'], [370000, 'vf'], [371000, 'shock']]) A.add(l, t0, id, id);
  ps = A.prompts(l, d, 372000);
  eq(ids(ps).filter((x) => x.startsWith('anti')), ['anti-2b']);
  eq(ps.find((p) => p.id === 'anti-2b').text, 'If VF/pVT persists, a second lidocaine dose: 0.5–0.75 mg/kg. The algorithm prints no interval for it.');
  // the cycle clock resets at each rhythm check
  eq(A.cycle(s, d, 400000).from, 370000);
  // ROSC switches to post-arrest care
  eq(d.actions.rosc.goto, 'rosc');
  const rosc = d.modes.find((m) => m.id === 'rosc');
  eq(rosc.lists.map((l) => [l.patient, l.items.length]), [['adult', 12], ['child', 12]]);
});
test('acls content: a child code, asystole first, with weight-based doses', () => {
  const A = R.acls, d = bundle.acls;
  const s = A.session(0, 'arrest', 'child');
  s.weight = 18;
  eq(A.prompts(s, d, 0).map((p) => p.id), ['first-child']);
  A.add(s, 5000, 'nonsh', 'Rhythm: asystole/PEA');
  const ps = A.prompts(s, d, 6000);
  eq(ps.map((p) => p.id), ['epi-ns']);
  eq(ps[0].text, 'Epinephrine as soon as possible: 0.18 mg IV/IO · 1.8 mL of 0.1 mg/mL = 100 mcg/mL (0.01 mg/kg).');
  eq(A.energy(d.actions.shock, s, 0).text, '36 J (2 J/kg)');
  eq(A.energy(d.actions.shock, s, 1).text, '72 J (4 J/kg)');
  eq(A.energy(d.actions.shock, s, 2).text, '≥ 72 J (4 J/kg), up to 180 J');
  eq(A.dose(d.actions.amio, s, 0).text, '90 mg IV/IO (5 mg/kg)');
  eq(A.dose(d.actions.amio, s, 1).text, '90 mg IV/IO (5 mg/kg)');
  eq(A.maxDoses(d.actions.amio, s), 3);
  const big = A.session(0, 'arrest', 'child'); big.weight = 70;
  eq(A.dose(d.actions.amio, big, 0).text, '300 mg IV/IO (the maximum)');
  eq(A.dose(d.actions.amio, big, 1).text, '150 mg IV/IO (the maximum)', 'later doses are capped at 150 mg');
  eq(A.dose(d.actions.epi, big, 0).text, '0.7 mg IV/IO · 7 mL of 0.1 mg/mL = 100 mcg/mL (0.01 mg/kg)');
  // a large child's shocks stop at the adult dose (10 J/kg or the adult dose, whichever is lower)
  eq([0, 1, 2].map((n) => A.energy(d.actions.shock, big, n).text), ['140 J (2 J/kg)', '200 J, the adult dose (4 J/kg would be 280 J)', '200 J, the adult dose (4 J/kg would be 280 J)']);
  const forty = A.session(0, 'arrest', 'child'); forty.weight = 40;
  eq(A.energy(d.actions.shock, forty, 2).text, '≥ 160 J (4 J/kg), up to 200 J (the adult dose)');
  eq(A.energy(d.actions.shock, forty, 2).joules, 160);
  eq(A.energy(d.actions.shock, A.session(0, 'arrest', 'child'), 2).text, '≥ 4 J/kg (up to 10 J/kg or the adult dose, whichever is lower)');
  eq(A.dose(d.actions.lido, s, 0).text, '18 mg IV/IO (1 mg/kg)');
  // the child lists carry hypoglycemia
  const arrest = d.modes.find((m) => m.id === 'arrest');
  eq(arrest.lists.find((l) => l.patient === 'child').items.map((x) => x.id).includes('hypoglycemia'), true);
  // bradycardia: atropine floor and ceiling
  const b = A.session(0, 'brady', 'child'); b.weight = 3;
  eq(A.dose(d.actions.atropine, b, 0).text, '0.1 mg IV/IO (the minimum)');
  b.weight = 40;
  eq(A.dose(d.actions.atropine, b, 0).text, '0.5 mg IV/IO (the maximum)');
  eq(A.maxDoses(d.actions.atropine, b), 2);
  // a child's atropine "may repeat once" with no printed interval: no countdown; an adult's runs every 3–5 min
  A.add(b, 1000, 'atropine', 'Atropine');
  eq(A.timer(d.actions.atropine, b, 'atropine', 400000), null);
  const ba = A.session(0, 'brady', 'adult'); A.add(ba, 1000, 'atropine', 'Atropine');
  eq(A.timer(d.actions.atropine, ba, 'atropine', 200000).state, 'due');
  // tachyarrhythmia: adenosine by weight, cardioversion as text
  const t = A.session(0, 'tachy', 'child'); t.weight = 18;
  eq(A.dose(d.actions['adenosine-child'], t, 0).text, '1.8 mg IV/IO rapid push, then flush (0.1 mg/kg)');
  eq(A.dose(d.actions['adenosine-child'], t, 1).text, '3.6 mg IV/IO rapid push, then flush (0.2 mg/kg)');
  eq(A.energy(d.actions['cardiovert-child'], t, 0).text, '0.5–1 J/kg; if not effective, 2 J/kg. Sedate if needed, but do not delay');
  // anaphylaxis: child doses
  const an = A.session(0, 'anaphylaxis', 'child'); an.weight = 18;
  eq(A.dose(d.actions['ana-epi-2'], an, 0).text, '20 mcg IV · 1 mL of 20 mcg/mL (the maximum)', 'capped at the adult grade II dose');
  eq(A.dose(d.actions['ana-epi-2'], an, 1).text, '36 mcg IV · 1.8 mL of 20 mcg/mL (2 mcg/kg)');
  eq(A.dose(d.actions['ana-epi-3'], an, 0).text, '50 mcg IV · 2.5 mL of 20 mcg/mL (the maximum)');
  eq(A.dose(d.actions['ana-epi-3'], an, 1).text, '180 mcg IV · 9 mL of 20 mcg/mL (10 mcg/kg)', 'escalates: ANZAAG 4–10 mcg/kg');
  const small = A.session(0, 'anaphylaxis', 'child'); small.weight = 8;
  eq(A.dose(d.actions['ana-epi-2'], small, 0).text, '16 mcg IV · 0.8 mL of 20 mcg/mL (2 mcg/kg)');
  eq(A.dose(d.actions['ana-epi-3'], small, 0).text, '32 mcg IV · 1.6 mL of 20 mcg/mL (4 mcg/kg)');
  const teen = A.session(0, 'anaphylaxis', 'child'); teen.weight = 70;
  eq([A.dose(d.actions['ana-epi-2'], teen, 0).amount, A.dose(d.actions['ana-epi-3'], teen, 1).amount, A.dose(d.actions['ana-fluid'], teen, 0).amount], [20, 200, 1000], 'never above the adult doses');
  eq(A.dose(d.actions['ana-epi-im'], an, 0).text, '180 mcg IM, lateral thigh (10 mcg/kg)');
  eq(A.dose(d.actions['ana-fluid'], an, 0).text, '360 mL IV/IO rapid bolus, repeat as needed (20 mL/kg)');
  eq(A.dose(d.actions['ana-glucagon'], an, 0).text, '0.72 mg IV (0.04 mg/kg)');
});
test('acls content: CALS deadlines, the trees and the anaphylaxis grades', () => {
  const A = R.acls, d = bundle.acls;
  const s = A.session(0, 'cals', 'adult');
  eq(A.deadlines(s, d, 0).map((x) => [x.id, x.remaining]), [['ecm', 60], ['reopen', 300]]);
  eq(A.prompts(s, d, 0).map((p) => p.id), ['start', 'airway']);
  A.add(s, 5000, 'vf', 'Rhythm: VF/pVT');
  eq(A.prompts(s, d, 6000).map((p) => p.id), ['vf-shock', 'airway']);
  A.add(s, 10000, 'cshock', 'Shock 1'); A.add(s, 20000, 'cshock', 'Shock 2'); A.add(s, 30000, 'cshock', 'Shock 3');
  let ps = A.prompts(s, d, 40000);
  eq(ps.map((p) => p.id), ['vf-fail', 'airway', 'infusions']);
  assert.ok(ps[0].text.includes('Amiodarone 300 mg IV/IO'), ps[0].text);
  ps = A.prompts(s, d, 61000);
  eq(ps.map((p) => p.id), ['vf-fail', 'ecm-rule', 'airway', 'infusions'], 'one minute: compressions');
  A.add(s, 62000, 'ecm', 'External compressions started');
  eq(A.deadlines(s, d, 62000).map((x) => x.id), ['reopen']);
  ps = A.prompts(s, d, 301000);
  eq(ps.map((p) => p.id), ['vf-fail', 'under-60', 'reopen-rule', 'airway', 'infusions'], 'five minutes: reopen');
  A.add(s, 302000, 'reopen', 'Emergency resternotomy');
  eq(A.deadlines(s, d, 303000), []);
  eq(A.prompts(s, d, 303000).map((p) => p.id), ['open', 'airway', 'infusions']);
  // asystole path
  const a = A.session(0, 'cals', 'adult');
  A.add(a, 5000, 'asys', 'Rhythm: asystole');
  eq(A.prompts(a, d, 6000).map((p) => p.id), ['asys-pace', 'airway']);
  // no CALS tree; the brady and tachy trees exist per patient; anaphylaxis for all
  eq(A.tree(a, d), null);
  for (const [mode, who, start] of [['brady', 'adult', 'q1'], ['brady', 'child', 'q1'], ['tachy', 'adult', 'q1'], ['tachy', 'child', 'q1'], ['anaphylaxis', 'adult', 'grade'], ['anaphylaxis', 'child', 'grade']]) {
    const t = A.session(0, mode, who);
    eq(A.tree(t, d).nodeId, start, mode + ' ' + who);
  }
  // every tree node is reachable from its start and every option leads somewhere
  for (const m of d.modes) for (const [who, tr] of Object.entries(m.tree || {})) {
    const seen = new Set([tr.start]); const todo = [tr.start];
    while (todo.length) { const n = tr.nodes[todo.pop()]; for (const o of n.options || []) { assert.ok(tr.nodes[o.next], `${m.id}/${who}: ${o.next}`); if (!seen.has(o.next)) { seen.add(o.next); todo.push(o.next); } } }
    eq([...seen].sort(), Object.keys(tr.nodes).sort(), `${m.id}/${who}: every node reachable`);
  }
  // walking the adult tachy tree logs the choices
  const t = A.session(0, 'tachy', 'adult');
  A.choose(t, d, 1000, 'q2', 'No: stable');
  A.choose(t, d, 2000, 'wide', 'Wide');
  eq(A.tree(t, d).node.title, 'Stable, wide complex');
  eq(t.log.map((e) => e.text), ['Tachy: Heart rate typically 150/min or more. Oxygen if hypoxemic, IV access, a 12-lead ECG if available. Is the tachyarrhythmia causing hypotension, acutely altered mental status, signs of shock, ischemic chest discomfort or acute heart failure? No: stable', 'Tachy: Wide QRS (0.12 s or more)? Wide']);
  // anaphylaxis prompts
  const an = A.session(0, 'anaphylaxis', 'adult');
  eq(A.prompts(an, d, 0).map((p) => p.id), ['start']);
  A.add(an, 1000, 'ana-help', 'Help called');
  A.add(an, 2000, 'ana-epi-3', A.entryText(d.actions['ana-epi-3'], an, 0));
  eq(an.log.at(-1).text, 'Epinephrine IV · grade III 50 mcg IV');
  ps = A.prompts(an, d, 123000);
  eq(ps.map((p) => p.id), ['epi3-due']);
  eq(ps[0].text, 'Two minutes: if the response is inadequate, repeat epinephrine 200 mcg IV · 2 mL of 100 mcg/mL.');
  for (const t0 of [130000, 260000, 390000]) A.add(an, t0, 'ana-epi-3', 'Epinephrine');
  eq(A.prompts(an, d, 391000).map((p) => p.id), ['infusion']);
  eq(A.prompts(an, d, 700000).map((p) => p.id), ['epi3-due', 'infusion', 'refractory']);
  eq(A.prompts(an, d, 3400000).map((p) => p.id), ['epi3-due', 'infusion', 'refractory', 'tryptase']);
  // boluses of both grades count together towards the infusion
  const mix = A.session(0, 'anaphylaxis', 'adult');
  for (const [t0, id] of [[1000, 'ana-help'], [2000, 'ana-epi-2'], [60000, 'ana-epi-2'], [120000, 'ana-epi-3'], [180000, 'ana-epi-3']]) A.add(mix, t0, id, id);
  eq(A.prompts(mix, d, 181000).map((p) => p.id), ['infusion']);
  // a child sees the ANZAAG escalation
  const ch = A.session(0, 'anaphylaxis', 'child'); ch.weight = 18;
  A.add(ch, 1000, 'ana-help', 'Help called'); A.add(ch, 2000, 'ana-epi-3', 'Epinephrine');
  ps = A.prompts(ch, d, 123000);
  eq(ps.map((p) => p.id), ['child-doses', 'epi3-due-child'], 'the age limit for the child doses stays on screen');
  eq(ps[1].text, 'Two minutes: if the response is inadequate, increase the dose: 180 mcg IV · 9 mL of 20 mcg/mL (10 mcg/kg) (ANZAAG: 4–10 mcg/kg).');
});

// ---------- ABG: acid–base and compensation ----------
// A fixture with the textbook rules; the shipped coefficients are checked against reference.json below.
const ABG = {
  normal: { ph: [7.35, 7.45], paco2: [35, 45], hco3: [22, 26] }, mid: { ph: 7.4, paco2: 40, hco3: 24 },
  check: { pk: 6.1, solubility: 0.0307, tol: 0.03 }, plausible: { ph: [6.8, 7.8], paco2: [10, 150], hco3: [3, 60] },
  rules: {
    metAcid: { slope: 1.5, intercept: 8, tol: 2, label: 'Winters’ formula' }, metAlk: { slope: 0.7, intercept: 23.2, tol: 2 },
    respAcidAcute: { slope: 0.1, intercept: 20, tol: 2 }, respAcidChronic: { slope: 0.35, intercept: 10, tol: 2 },
    respAlkAcute: { slope: 0.2, intercept: 16, tol: 2 }, respAlkChronic: { slope: 0.5, intercept: 4, tol: 2 },
  },
};
const abg = (ph, paco2, hco3) => R.abg.read({ ph, paco2, hco3 }, ABG);
test('abg: primary disorder, compensation and mixed disorders', () => {
  eq([abg(null, null, null).state, abg(null, null, null).headline], ['empty', 'Enter Blood Gas']);
  let r = abg(7.28, 30, 14);
  eq([r.headline, r.primary, r.second, r.check.ok], ['Metabolic Acidosis', 'metAcid', null, true]);
  eq(r.visual.bands.map((b) => [R.abg.f1(b.lo), R.abg.f1(b.hi)]), [['27', '31']], 'Winters’ formula: 1.5 × 14 + 8 ± 2');
  eq(r.explanation, 'pH 7.28: acidemia. HCO₃ 14 mEq/L (below 22) makes it metabolic. Winters’ formula expects PaCO₂ 27–31 mmHg; 30 sits in it: the respiratory compensation is appropriate.');
  r = abg(7.19, 40, 15);
  eq([r.headline, r.second], ['Metabolic and Respiratory Acidosis', 'respAcid'], 'PaCO₂ above Winters’ band');
  r = abg(7.38, 30, 17.5);
  eq([r.status, r.headline], ['normal', 'Metabolic Acidosis and Respiratory Alkalosis'], 'normal pH, mixed');
  r = abg(7.25, 60, 26);
  eq([r.headline, r.phase], ['Acute Respiratory Acidosis', 'acute']);
  r = abg(7.33, 60, 31.5);
  eq(r.headline, 'Chronic Respiratory Acidosis');
  r = abg(7.29, 60, 28.5);
  eq([r.headline, r.phase], ['Respiratory Acidosis, Partly Compensated', 'between']);
  r = abg(7.39, 60, 36);
  eq(r.headline, 'Respiratory Acidosis and Metabolic Alkalosis', 'HCO₃ above the chronic band');
  r = abg(7.4, 60, 36);
  eq(r.headline, 'Respiratory Acidosis and Metabolic Alkalosis', 'pH at 7.40 with both abnormal');
  r = abg(7.49, 48, 36);
  eq([r.headline, r.second], ['Metabolic Alkalosis', null]);
  r = abg(7.55, 25, 21.5);
  eq(r.headline, 'Acute Respiratory Alkalosis');
  r = abg(7.1, 55, 17);
  eq([r.headline, r.disorders], ['Respiratory and Metabolic Acidosis', ['respAcid', 'metAcid']]);
  r = abg(7.4, 40, 24);
  eq(r.headline, 'Normal Acid–Base Status');
  // two values: the third from Henderson–Hasselbalch
  r = abg(7.28, 30, null);
  eq([r.derived, R.abg.f1(r.values.hco3), r.headline], ['hco3', '13.9', 'Metabolic Acidosis']);
  eq(abg(null, 30, 14).derived, 'ph');
  eq(R.abg.fph(abg(null, 30, 14).values.ph), '7.28');
  eq(abg(7.28, null, 14).derived, 'paco2');
  eq(abg(7.28, null, null).state, 'empty');
  // values that do not agree
  r = abg(7.4, 30, 14);
  eq(r.check.ok, false);
  assert.ok(r.cautions.some((c) => c.includes('do not agree')));
  // copy text
  assert.ok(R.abg.summary(abg(7.28, 30, 14)).startsWith('ABG: pH 7.28, PaCO₂ 30 mmHg, HCO₃ 14 mEq/L. Metabolic Acidosis.'));
});

test('abg: the shipped rules (reference.json)', () => {
  const d = bundle.abg;
  assert.ok(d, 'abg section present');
  const r = (ph, pc, hc) => R.abg.read({ ph, paco2: pc, hco3: hc }, d);
  // Winters' formula at HCO3 14: 29 ± 2
  let x = r(7.28, 30, 14);
  eq([x.headline, R.abg.band(x.visual.bands[0] && { lo: x.visual.bands[0].lo, hi: x.visual.bands[0].hi })], ['Metabolic Acidosis', '27–31']);
  // metabolic alkalosis: 40 + 0.7 × 10 = 47 ± 5
  x = r(7.5, 47, 34);
  eq([x.headline, R.abg.band(x.visual.bands[0])], ['Metabolic Alkalosis', '42–52']);
  // chronic respiratory acidosis, 2018 rule: PaCO2 60 → 34 ± 2; acute 26 ± 3
  x = r(7.37, 60, 34);
  eq([x.headline, x.visual.bands.map((b) => R.abg.band(b))], ['Chronic Respiratory Acidosis', ['23–29', '32–36']]);
  eq(x.status, 'normal', 'a normal pH in compensated chronic hypercapnia is not called mixed');
  x = r(7.27, 60, 27);
  eq(x.headline, 'Acute Respiratory Acidosis');
  x = r(7.31, 60, 30.5);
  eq(x.headline, 'Respiratory Acidosis, Partly Compensated');
  assert.ok(r(7.2, 80, 32).cautions.some((c) => c.includes('derived up to PaCO₂ 70')), 'above the chronic rule\'s range');
  // respiratory alkalosis: PaCO2 30 → acute 22 ± 3, chronic 20 ± 3 (bands overlap: either)
  x = r(7.47, 30, 21.5);
  eq([x.phase, x.headline], ['either', 'Respiratory Alkalosis']);
  x = r(7.55, 25, 21.5);
  eq(x.headline, 'Acute Respiratory Alkalosis');
  // a normal third-trimester gas reads as a compensated respiratory alkalosis
  x = r(7.44, 30, 20);
  eq([x.headline, x.second], ['Respiratory Alkalosis', null]);
  // agreement within 0.05
  eq([r(7.3, 30, 14).check.ok, r(7.36, 30, 14).check.ok], [true, false]);
  // every rule passes through 24/40 except Winters' formula (44 at 24)
  for (const [k, rule] of Object.entries(d.rules)) {
    const at = k.startsWith('resp') ? rule.slope * 40 + rule.intercept : rule.slope * 24 + rule.intercept;
    if (k === 'metAcid') eq(at, 44); else eq(Math.round(at * 1000) / 1000, k.startsWith('resp') ? 24 : 40, k);
  }
});

// ---------- Regional technique finder ----------
const RG = {
  figure: { regions: [{ id: 'chest', name: 'Anterior chest and breast' }, { id: 'lower-abdomen', name: 'Lower abdomen' }, { id: 'hip', name: 'Hip' }, { id: 'knee', name: 'Knee' }] },
  blocks: [{ id: 'acb', name: 'Adductor canal' }, { id: 'ipack', name: 'IPACK' }, { id: 'peng', name: 'PENG' }, { id: 'tap', name: 'TAP' }],
  map: {
    knee: { neuraxial: { level: 'T10', technique: 'spinal' }, blocks: [{ id: 'acb' }, { id: 'ipack' }, { id: 'missing' }] },
    hip: { neuraxial: { level: 'T10', technique: 'spinal' }, blocks: [{ id: 'peng' }] },
    'lower-abdomen': { neuraxial: { level: 'T6', technique: 'spinal or epidural' }, blocks: [{ id: 'tap', role: 'alternative' }] },
    chest: { neuraxial: null, blocks: [] },
  },
};
test('regional: sides, labels, levels and the recommendation', () => {
  const G = R.regional;
  eq([G.side('front', 0, 2), G.side('front', 1, 2), G.side('back', 0, 2), G.side('back', 1, 2), G.side('front', 0, 1)], ['R', 'L', 'L', 'R', 'M']);
  eq([G.rank('T4'), G.rank('T10'), G.rank('S2–S5'), G.rank('x')], [10, 16, 25, -1]);
  eq([G.label('Knee', ['R']), G.label('Hip', ['L', 'R']), G.label('Perineum and anus', ['M'])], ['Right knee', 'Both sides: hip', 'Perineum and anus']);
  const r = G.recommend(['knee:R', 'hip:L', 'lower-abdomen:M', 'knee:R', 'nowhere:M'], RG);
  eq(r.items.map((x) => [x.id, x.label]), [['lower-abdomen', 'Lower abdomen'], ['hip', 'Left hip'], ['knee', 'Right knee']], 'head to foot, duplicates merged');
  eq(r.items[2].blocks.map((b) => b.id), ['acb', 'ipack'], 'unknown blocks dropped');
  eq(r.items[0].blocks[0].role, 'alternative');
  eq(r.top, { level: 'T6', region: 'Lower abdomen' });
  eq(G.recommend(['chest:M'], RG).top, null);
});

test('regional content: the shipped figure, map, blocks and guide', () => {
  const G = R.regional, d = bundle.regional;
  const ids = new Set(d.blocks.map((x) => x.id));
  eq(ids.size, d.blocks.length, 'block ids are unique');
  for (const r of d.figure.regions) assert.ok(d.map[r.id], r.id + ' has options');
  for (const [rid, m] of Object.entries(d.map)) for (const x of m.blocks || []) assert.ok(ids.has(x.id), rid + ' → ' + x.id);
  let r = G.recommend(['knee:R'], d);
  eq(r.items[0].blocks.map((x) => x.id), ['adductor-canal', 'ipack', 'femoral']);
  eq(r.items[0].neuraxial.level, 'T10');
  r = G.recommend(['foot:L', 'knee:R', 'lower-abdomen:M'], d);
  eq(r.items.map((x) => x.label), ['Lower abdomen', 'Right knee', 'Left ankle & foot']);
  eq(r.top, { level: 'T6', region: 'Lower abdomen' }, 'the highest level wins');
  eq(G.recommend(['shoulder:R', 'chest:M'], d).top, null, 'no lumbar-type level above the waist');
  eq(G.recommend(['perineum:M'], d).items[0].neuraxial.level, 'S2–S5');
  for (const p of d.neuraxial.procedures) assert.ok(G.rank(p.level) >= 0, p.id + ' level');
  for (const b of d.blocks) assert.ok(/^https:\/\/(www\.)?nysora\.com\//.test(b.url) || (!b.url && b.source && b.source.label && /^https:\/\/www\.ncbi\.nlm\.nih\.gov\/books\/NBK\d+\/$/.test(b.source.url)), b.id + ' links to NYSORA, or has a labeled NCBI Bookshelf source instead');
  // The pecto-intercostal fascial plane block: StatPearls (NBK603717), in the chest group and the chest finder.
  const pifb = d.blocks.find((b) => b.id === 'pifb');
  assert.ok(pifb && pifb.group === 'chest' && !pifb.url && pifb.source.label === 'StatPearls chapter' && pifb.source.url.endsWith('/NBK603717/'));
  assert.ok(d.map.chest.blocks.some((b) => b.id === 'pifb'), 'the chest finder offers the PIFB');
});

test('OB emergencies: shipped checklists, clock and doses', () => {
  const d = bundle.obEmergency, src = new Set(d.sources.map((x) => x.id));
  eq(d.events.length, 13);
  eq(d.events[0].id, 'arrest', 'the arrest opens first');
  eq(d.events[0].timer.marks.map((m) => m.sec), [240, 300], 'hysterotomy by 4, delivery by 5 minutes');
  for (const e of d.events) {
    assert.ok(e.sections.some((s) => s.kind === 'steps' && s.items.length), e.id + ' has a checklist');
    for (const id of e.sources) assert.ok(src.has(id), e.id + ' → ' + id);
  }
  const ev = (id) => d.events.find((e) => e.id === id), dose = (id, label) => ev(id).weightDoses.find((x) => x.label.startsWith(label));
  const nb = ev('newborn');
  eq(nb.weightFor.key, 'newborn', 'the newborn has its own weight');
  assert.ok(nb.weightFor.maxKg > 0 && nb.weightFor.maxKg <= 10, 'an adult weight is refused');
  for (const e of d.events) if (e.id !== 'newborn') assert.ok(!e.weightFor, e.id + ' uses the mother\'s weight');
  const epi = dose('newborn', 'Epinephrine IV');
  eq(R.peds.doseText(epi.perKg, epi.perKgHigh, epi.unit, 3, null, null).text, '0.03–0.09 mg');
  const bolus = dose('last', 'Lipid 20% bolus');
  eq(R.peds.doseText(bolus.perKg, null, bolus.unit, 60, null, null).text, '90 mL');
  eq([bolus.aboveKg, bolus.aboveText], [70, 'About 100 mL (over 70 kg)']);
  const lev = dose('hypertension', 'Levetiracetam');
  eq(R.peds.doseText(lev.perKg, null, lev.unit, 90, null, lev.max).text, '4500 mg', 'held at the maximum');
  assert.ok(d.manual && /^https:\/\//.test(d.manual.url), 'the Stanford manual is linked');
});

// ---------- sections, small fixes ----------
test('a section without a reviewed date is never shown', () => {
  for (const s of ['mtp', 'mcs', 'tee', 'prophylaxis']) {
    assert.ok(R.sectionReady(bundle, s), s + ' is signed off');
    eq(R.sectionReady({ [s]: Object.assign({}, bundle[s], { reviewed: undefined }) }, s), false, s);
    eq(R.sectionReady({ [s]: Object.assign({}, bundle[s], { reviewed: null }) }, s), false, s);
    eq(R.sectionReady({ [s]: Object.assign({}, bundle[s], { reviewed: '' }) }, s), false, s);
    eq(R.sectionReady({}, s), false, s);
  }
  eq(R.sectionReady(null, 'mtp'), false);
});
test('printf rounding, as the app formats numbers', () => {
  eq(R.fixed(0.125, 2), '0.12'); eq(R.fixed(0.375, 2), '0.38'); eq(R.fixed(1.05, 2), '1.05'); eq(R.fixed(2.5, 0), '2'); eq(R.fixed(3.5, 0), '4'); eq(R.fixed(0.85, 1), '0.8');
});
test('Apfel points to the PONV tool', () => {
  const d = R.score('apfel');
  eq(d.next, { label: 'Prophylaxis plan', tool: 'ponv' });
  assert.ok(d.notes[0].includes('PONV tool'), d.notes[0]);
});
test('vial counts never show for a weight that cannot be one', () => {
  const v = { perKg: 2.5, vialSize: 20, vialName: 'vial' };
  eq(R.vialText(v, 70), '9 × vial'); eq(R.vialText(v, null), null); eq(R.vialText(v, 1e20), null);
  eq(R.vialText({ perKg: 2.5, vialSize: 20, max: 100 }, 70), '5 × vial'); eq(R.vialText({ perKg: 2.5 }, 70), null);
});
test('acls: a child shock for an implausible weight says to check it', () => {
  const A = R.acls, d = bundle.acls, s = A.session(0, 'arrest', 'child');
  const shocks = Object.values(d.actions).filter((a) => a.child && a.child.perKgSeq);
  assert.ok(shocks.length > 0, 'a per-kg shock is in the data');
  for (const a of shocks) {
    s.weight = 20;
    assert.ok(/^\d+ J \(/.test(A.energy(a, s, 0).text), A.energy(a, s, 0).text);
    s.weight = 1e20;
    const e = A.energy(a, s, 0);
    eq([e.text, e.joules, !!e.needsWeight], ['Check the weight', null, true]);
  }
});

// ---------- aortic stenosis: calculated values ----------
const asCalc = (typed, occupied, context) => R.valveCalculate('as', typed, occupied || [], context || {});
const BSA17 = { bsa: 1.7 };
test('AS asks for the four optional inputs, never graded on their own', () => {
  const p = R.valveParams('as');
  eq(p.map((x) => x.id).slice(-4), ['lvotd', 'lvotv', 'lvotvti', 'avvti']);
  const unit = Object.fromEntries(p.map((x) => [x.id, x.unit]));
  eq([unit.lvotd, unit.lvotv, unit.lvotvti, unit.avvti], ['cm', 'm/s', 'cm', 'cm']);
  for (const id of R.valveCalcInputs) eq(R.valveGrade(p.find((x) => x.id === id), 2) ?? null, null, id);
  for (const l of ['ar', 'mr', 'ms', 'tr']) assert.ok(!R.valveParams(l).some((x) => R.valveCalcInputs.includes(x.id)), l);
  eq(R.valveParams('ms').map((x) => x.id), ['mva', 'pht', 'mg', 'pasp']);
});
test('AS velocity ratio', () => {
  const c = asCalc({ lvotv: 0.9, vmax: 3 });
  eq([c.values.ratio.value, c.values.ratio.caption], [0.3, 'calculated · LVOT velocity ÷ peak velocity']);
  eq(asCalc({ lvotv: 0.9, vmax: 3, lvotvti: 20, avvti: 100 }).values.ratio.value, 0.3, 'the velocities win');
  const v = asCalc({ lvotvti: 22, avvti: 58 });
  eq([v.values.ratio.value, v.values.ratio.caption], [0.38, 'calculated · LVOT VTI ÷ aortic VTI']);
  eq(asCalc({ lvotv: 0.9, lvotvti: 22, avvti: 58 }).values.ratio.value, 0.38);
  eq(asCalc({ lvotv: 0.9 }).values.ratio, undefined); eq(asCalc({ lvotvti: 22 }).values.ratio, undefined);
});
test('AS valve area, indexed area and stroke volume index', () => {
  const c = asCalc({ lvotd: 2, lvotvti: 20, avvti: 60 });
  eq([c.values.ava.value, c.values.ava.text], [1, '1']);
  eq(asCalc({ lvotd: 2, lvotvti: 18, avvti: 80 }).values.ava.value, 0.71);
  eq(asCalc({ lvotd: 2, lvotvti: 20 }).values.ava, undefined); eq(asCalc({ lvotvti: 20, avvti: 60 }).values.ava, undefined);
  const t = { lvotd: 2, lvotvti: 22, avvti: 58 }, b = asCalc(t, [], BSA17);
  eq([b.values.svi.value, b.values.svi.caption], [41, 'calculated · stroke volume ÷ BSA']);
  eq(b.values.ava.value, 1.2);
  eq([b.values.avai.value, b.values.avai.caption], [0.71, 'calculated · valve area ÷ BSA']);
  const no = asCalc(t);
  assert.ok(no.values.ava && no.values.ratio); eq(no.values.svi, undefined); eq(no.values.avai, undefined);
  eq(asCalc(t, [], { bsa: 0 }).values.svi, undefined);
  const typed = asCalc(Object.assign({ ava: 0.85 }, t), [], BSA17);
  eq(typed.values.ava, undefined); eq(typed.values.avai.value, 0.5);
  eq(asCalc({ ava: 1.19 }, [], BSA17).values.avai.value, 0.7);
});
test('AS: a typed value is never replaced, clearing brings the calculated one back', () => {
  const inputs = { lvotd: 2, lvotvti: 22, avvti: 58, lvotv: 1, vmax: 3 };
  for (const id of ['ratio', 'ava', 'avai', 'svi']) {
    const c = asCalc(Object.assign({}, inputs, { [id]: 0.77 }), [], BSA17);
    eq(c.values[id], undefined, id); assert.ok(Object.keys(c.values).length > 0);
  }
  eq(asCalc(inputs, ['ava'], BSA17).values.ava, undefined, 'text that is not a number yet is not empty');
  eq(asCalc(inputs, [], BSA17).values.ava.value, 1.2);
  for (const v of [2.5, 3.3, 4, 5]) {
    eq(asCalc({ vmax: v }, [], BSA17).values.mg, undefined, 'the mean gradient is never derived');
    eq(asCalc({ vmax: v, lvotv: 1, lvotd: 2, lvotvti: 20, avvti: 60 }, [], BSA17).values.mg, undefined);
  }
});
test('AS: LVEF passes through unrounded, mm is not cm, other lesions calculate nothing', () => {
  const c = asCalc({}, [], { bsa: 1.7, lvef: 49.6 });
  eq([c.values.lvef.value, c.values.lvef.text, c.values.lvef.caption], [49.6, '49.6', "from My Patient's echo"]);
  eq(asCalc({ lvef: 60 }, [], { lvef: 49.6 }).values.lvef, undefined);
  const mm = asCalc({ lvotd: 20, lvotvti: 22, avvti: 58 }, [], BSA17);
  eq([mm.values.ava, mm.values.svi, mm.notes.length].map((v) => v ?? null), [null, null, 1]); assert.ok(mm.values.ratio); assert.ok(mm.notes[0].includes('cm'));
  eq(asCalc({ lvotd: 2, lvotvti: 22, avvti: 58 }).notes, []);
  for (const l of ['ar', 'mr', 'ms', 'tr']) eq(R.valveCalculate(l, { lvotd: 2, lvotvti: 22, avvti: 58, vc: 0.5, eroa: 0.3, mva: 1.2, pht: 200 }, [], BSA17).values, {}, l);
});
test('AS: grading uses the value shown, typed or calculated', () => {
  const typed = { numbers: { vmax: 3.3, lvotd: 2, lvotvti: 18, avvti: 80 }, signs: new Set() };
  const g = R.valveGraded(typed, asCalc(typed.numbers, [], { bsa: 1.7, lvef: 55 }));
  eq([g.numbers.ava, g.numbers.svi, g.numbers.lvef, g.numbers.vmax], [0.71, 33, 55, 3.3]);
  eq([...g.calculated].sort(), ['ava', 'avai', 'ratio', 'svi']); eq([...g.fromPatient], ['lvef']);
  const r = R.valveRead('as', g), line = (id) => r.lines.find((l) => l.id === id);
  assert.ok(r.headline.includes('Paradoxical'), r.headline);
  eq(R.valveRead('as', typed).headline, 'Moderate AS');
  assert.ok(line('ava').text.includes('calculated')); assert.ok(!line('vmax').text.includes('calculated'));
  for (const id of R.valveCalcInputs) eq(line(id), undefined, id);
  eq(line('lvef').text, '55 % · from My Patient');
  const t2 = { numbers: { vmax: 3.3, ava: 1.3, lvotd: 2, lvotvti: 18, avvti: 80 }, signs: new Set() }, g2 = R.valveGraded(t2, asCalc(t2.numbers));
  eq(g2.numbers.ava, 1.3); assert.ok(!g2.calculated.has('ava')); eq(R.valveRead('as', g2).headline, 'Moderate AS');
  const alone = R.valveRead('as', R.valveGraded({ numbers: {}, signs: new Set() }, asCalc({}, [], { bsa: 1.7, lvef: 55 })));
  eq([R.titleCase(alone.headline), alone.overall], ['Enter Measurements', null]);
});

// ---------- mechanical support and TEE ----------
test('TEE: Reeves\' basic eleven, required conditions, sourced practice points', () => {
  const t = bundle.tee;
  eq([t.views.length, t.views.filter((v) => v.basic).length], [28, 11]);
  assert.ok(R.tee.surgery(t, 'all')); assert.ok(t.required.length > 0);
  const av = R.tee.surgery(t, 'avRepair');
  assert.ok(av.post.some((x) => x.startsWith('Effective height ≥9 mm'))); assert.ok(!av.post.some((x) => x.includes('4 mm')));
  eq(t.practice.length, 10); for (const p of t.practice) assert.ok(p.source, p.q);
  const all = R.tee.surgery(t, 'all');
  eq(R.tee.items(t, 'avRepair', 'post'), all.post.concat(av.post)); eq(R.tee.items(t, 'all', 'pre'), all.pre);
});
test('MCS: five devices with questions and flagged numbers', () => {
  const m = bundle.mcs;
  eq(m.devices.map((d) => d.id).sort(), ['ecmo', 'iabp', 'impella', 'lvad', 'protekduo']);
  for (const d of m.devices) { assert.ok(d.questions.length > 0, d.id); for (const r of d.rows) eq(r.length, 3, d.id); }
  eq(R.mcs.cautionLines(m), m.cautions.map((c) => c.trim()).filter(Boolean));
  eq(R.mcs.footerCautions(m), [], 'the footer has its legend and sources, so the cautions are said once');
  eq(R.mcs.footerCautions({ cautions: ['a', ' '] }), ['a']);
});

// ---------- surgical antibiotic prophylaxis ----------
const PX = R.proph, pd = bundle.prophylaxis, pt = bundle.caseTimers;
const NOT_NAMED = (() => { const n = {}; for (const g of pd.groups) for (const p of g.procedures) for (const v of p.variants) for (const r of [v.recommended, v.allergy]) if (r && r.flag) n[r.flag] = 1; return Object.keys(n); })();
const adult = (kg) => ({ weightKg: kg === undefined ? 90 : kg, ageYears: 67, ibw: 50 + 2.3 * (178 - 152.4) / 2.54 });   // a 178 cm man, as in the app's tests
const px = (g, p, v, o) => { const i = PX.input(); PX.chooseGroup(i, g, pd); PX.chooseProcedure(i, p, pd); if (v) PX.chooseVariant(i, v, pd); return Object.assign(i, o || {}); };
const ans = (g, p, v, o, rec) => PX.answer(px(g, p, v, o), rec || adult(), pd, pt);
const ALL = { betaLactamAllergy: true }, agents = (a) => PX.allLines(a).map((l) => l.agent), pl = (a, id) => { const l = PX.allLines(a).find((x) => x.agent === id); assert.ok(l, id); return l; };
const eachVariant = (fn) => { for (const g of pd.groups) for (const p of g.procedures) for (const v of p.variants) fn(g, p, v); };
const grp = (id) => pd.groups.find((g) => g.id === id), prc = (g, p) => grp(g).procedures.find((x) => x.id === p);

test('prophylaxis data: groups, operations, words', () => {
  eq([pd.groups.length, pd.groups.flatMap((g) => g.procedures).length], [14, 157]);
  eq([pd.mrsaAgent, pd.info.noDose, pd.info.none, pd.source.id], ['vancomycin', 'Dose not in this app', 'No prophylaxis recommended', 'bratzler']);
  assert.ok(pd.info.about.length > 0); assert.ok(PX.usable(pd)); eq(PX.usable({ groups: [] }), false); eq(PX.usable(null), false);
});
test('prophylaxis: every variant equals its row of the guideline table, and every row is reached', () => {
  const card = bundle.quickrefs.find((q) => q.id === pd.quickref), reached = new Set();
  eq(pd.quickref, 'ashp-surgical-prophylaxis');
  eachVariant((g, p, v) => {
    if (!v.table) return;
    const s = card.sections.find((x) => x.heading === v.table.section && x.kind === 'table'), row = s.rows.find((r) => r[0] === v.table.row);
    eq([v.recommended.text, v.allergy.text], [row[1], row[2]], p.id);
    if (p.id === 'carotid' && v.id === 'patch') eq(v.evidence, undefined); else eq(v.evidence, row[3], p.id);
    reached.add(v.table.section + '|' + v.table.row);
  });
  for (const s of card.sections) if (s.kind === 'table') for (const r of s.rows) assert.ok(reached.has(s.heading + '|' + r[0]), r[0]);
});
test('prophylaxis: every token resolves; questions have labels', () => {
  const ids = new Set(pt.antibiotics.map((a) => a.id)), named = new Set(pd.agents.map((a) => a.id)); let seen = 0, asking = 0;
  for (const c of pd.classes) { assert.ok(c.agents.length); for (const a of c.agents) assert.ok(ids.has(a), a); }
  assert.ok(ids.has(pd.mrsaAgent)); for (const a of named) assert.ok(!ids.has(a), a);
  eachVariant((g, p, v) => { for (const r of [v.recommended, v.allergy]) for (const reg of (r && r.regimens) || []) for (const s of reg.slots) { assert.ok(s.any.length); for (const t of s.any) { seen++; assert.ok(t.startsWith('class:') ? pd.classes.some((c) => c.id === t.slice(6)) : ids.has(t) || named.has(t), t); } } });
  assert.ok(seen > 50);
  for (const g of pd.groups) for (const p of g.procedures) if (p.variants.length > 1) { asking++; assert.ok(p.question, p.id); for (const v of p.variants) assert.ok(v.label, p.id); } else eq(p.question ?? null, null, p.id);
  assert.ok(asking >= 4);
});
test('prophylaxis inputs', () => {
  const dd = Object.assign({}, pd, { groups: pd.groups.concat([{ id: 'solo', name: 'Ophthalmic', procedures: [{ id: 'ophthalmic', name: 'Ophthalmic', variants: [{ id: 'only', outside: 'No row.' }] }] }]) });
  const i = PX.input(); PX.chooseGroup(i, 'ophthalmic', dd); eq(i.procedure, null, 'several rows: the user picks');
  PX.chooseGroup(i, 'solo', dd); eq(i.procedure, 'ophthalmic'); eq(PX.summary(i, dd), 'Ophthalmic');
  PX.chooseGroup(i, 'cardiac', dd); eq(i.procedure, null); PX.chooseProcedure(i, 'cabg', dd); eq(PX.summary(i, dd), 'Cardiac · Coronary artery bypass (CABG)');
  eq(PX.summary(px('lowergi', 'colorectal'), pd), 'Bowel & Hernia · Colon or rectal surgery (colectomy, rectal resection)');
  PX.chooseGroup(i, 'biliary', dd); PX.chooseProcedure(i, 'lap', dd); PX.chooseVariant(i, 'high', dd); eq(i.variant, 'high');
  PX.chooseProcedure(i, 'open', dd); eq(i.variant, null); PX.chooseProcedure(i, 'nope', dd); eq(i.procedure, 'open'); PX.chooseGroup(i, 'biliary', dd); eq(i.procedure, 'open');
});
test('prophylaxis: nothing chosen, then the question, then an answer', () => {
  const n = PX.answer(PX.input(), adult(), pd, pt); eq([n.state, PX.allLines(n).length], ['noProcedure', 0]);
  const q = ans('biliary', 'lap'); eq([q.state, q.question, PX.allLines(q).length], ['question', prc('biliary', 'lap').question, 0]);
});
test('prophylaxis: CABG at 90 and 125 kg', () => {
  const a = ans('cardiac', 'cabg');
  eq([a.state, a.title, a.evidence, a.alternative, a.regimens.length, a.regimens.every(PX.isSingle)], ['regimens', 'Recommended', 'Evidence A', false, 2, true]);
  eq([pl(a, 'cefazolin').dose, pl(a, 'cefazolin').redose, pl(a, 'cefuroxime').dose, pl(a, 'cefuroxime').redose], ['2 g', 'Redose every 4 h', '1.5 g', 'Redose every 4 h']);
  eq([a.timing, a.mrsa, a.childLine], [pd.info.timing, null, null]);
  eq([119, 120, 125].map((kg) => pl(ans('cardiac', 'cabg', null, null, adult(kg)), 'cefazolin').dose), ['2 g', '3 g', '3 g']);
  eq([4, 2, 6, 1.5, null].map(PX.redoseText), ['Redose every 4 h', 'Redose every 2 h', 'Redose every 6 h', 'Redose every 1.5 h', 'No routine redose']);
});
test('prophylaxis: the allergy alternative', () => {
  const a = ans('cardiac', 'cabg', null, ALL);
  eq([a.title, a.alternative, a.allergyHint], ['Alternative for β-lactam allergy', true, 'Penicillin allergy only? A cephalosporin may still be allowed.']);
  eq([pl(a, 'clindamycin').dose, pl(a, 'clindamycin').redose], ['900 mg', 'Redose every 6 h']);
  const v = pl(a, 'vancomycin'); eq([v.dose, v.redose, v.note], ['1,350 mg (15 mg/kg × 90 kg)', 'No routine redose', 'Start within 120 min of incision.']);
  for (const s of pd.info.star) assert.ok(a.info.includes(s)); assert.ok(!ans('cardiac', 'cabg').info.includes(pd.info.star[0]));
  assert.ok(!agents(a).includes('cefazolin')); eq(ans('cardiac', 'cabg').allergyHint, null); eq(ans('ophthalmic', 'ophthalmic', null, ALL).allergyHint, null);
});
test('prophylaxis: known MRSA adds one dose of vancomycin, never twice', () => {
  const a = ans('cardiac', 'cabg', null, { mrsa: true });
  eq([a.mrsaTitle, a.mrsa.agent, a.mrsa.redose, a.mrsa.dose, a.mrsaNote], ['Known MRSA colonization', 'vancomycin', 'Single preoperative dose', '1,350 mg (15 mg/kg × 90 kg)', null]);
  const b = ans('cardiac', 'cabg', null, { betaLactamAllergy: true, mrsa: true });
  eq([b.mrsa, b.mrsaTitle, b.mrsaNote], [null, 'Known MRSA colonization', 'Vancomycin is among the choices above. ' + pd.info.mrsa]); eq(agents(b).filter((x) => x === 'vancomycin').length, 1);
});
test('prophylaxis: combinations and optional slots', () => {
  const a = ans('lowergi', 'colorectal', null, ALL), want = prc('lowergi', 'colorectal').variants[0].allergy, s = (r, k) => a.regimens[r].slots[k].lines;
  eq(a.regimens.map((r) => r.slots.length), want.regimens.map((r) => r.slots.length)); eq(a.regimens.some(PX.isSingle), false);
  eq(s(0, 0).map((l) => l.agent), ['clindamycin']); eq(s(0, 1).map((l) => l.agent), ['gentamicin', 'aztreonam', 'ciprofloxacin', 'levofloxacin']);
  eq(s(0, 1).map((l) => l.caption), ['Aminoglycoside', null, 'Fluoroquinolone', 'Fluoroquinolone']);
  eq(s(1, 0).map((l) => l.agent), ['metronidazole']); eq(s(1, 1).map((l) => l.agent), ['gentamicin', 'ciprofloxacin', 'levofloxacin']);
  eq(pl(a, 'gentamicin').redose, 'No routine redose'); eq(a.notes, want.notes); eq(a.info.slice(0, a.notes.length), want.notes);
  const u = ans('urologic', 'prosthesis'); eq(u.regimens.length, 2); eq(u.regimens[0].slots.map((x) => x.optional), [false, true]); eq(u.regimens[0].slots[1].lines.map((l) => l.agent), ['gentamicin', 'aztreonam']); eq(PX.isSingle(u.regimens[1]), true);
  eq([[false, 1, true], [false, 2, true], [false, 1, false], [false, 4, false], [true, 1, false], [true, 2, false], [true, 1, true]].map((x) => PX.joinerWord(...x)), [null, 'one of', 'plus', 'plus one of', 'with or without', 'with or without one of', 'with or without']);
});
test('prophylaxis: none, outside and text results', () => {
  const a = ans('biliary', 'lap', 'low', { mrsa: true }); eq([a.state, a.body, a.mrsa, a.timing, agents(a)], ['none', 'No prophylaxis recommended', null, null, []]); assert.ok(a.notes.length);
  const h = ans('biliary', 'lap', 'high', { mrsa: true }); eq([h.state, h.regimens.length], ['regimens', 5]); assert.ok(h.mrsa);
  const o = ans('gastroduodenal', 'no-entry', 'not-high', { mrsa: true }), vs = prc('gastroduodenal', 'no-entry').variants;
  eq([o.state, o.title, o.body, o.mrsa, o.evidence, agents(o)], ['outside', "Not in the guideline's table", vs[vs.length - 1].outside, null, null, []]); eq(ans('gastroduodenal', 'no-entry', 'high').state, 'regimens');
  const rec = prc('ophthalmic', 'ophthalmic').variants[0].recommended.text, t = ans('ophthalmic', 'ophthalmic'); eq([t.state, t.body, agents(t)], ['text', rec, []]);
  const n = ans('ophthalmic', 'ophthalmic', null, ALL); eq([n.state, n.body, n.notes.length], ['text', 'No alternative agent listed', 1]);
  assert.ok(n.notes[0].startsWith("The guideline's table lists no alternative agent for ophthalmic procedures.") && n.notes[0].includes(rec)); assert.ok(n.info.some((x) => x.endsWith('None')));
  eq(ans('ophthalmic', 'ophthalmic', null, { betaLactamAllergy: true, mrsa: true }).mrsa, null);
  eq(ans('lowergi', 'appendectomy').state, 'question'); eq(ans('lowergi', 'appendectomy', 'uncomplicated').regimens.length, 3);
  const c = ans('lowergi', 'appendectomy', 'complicated'); eq(c.state, 'outside'); assert.ok(c.body.includes('uncomplicated appendicitis'));
});
test('prophylaxis: an agent without a dose here says so', () => {
  const a = ans('transplant', 'liver'), c = pl(a, 'cefotaxime');
  eq([c.name, c.noDose, c.dose, c.redose], ['Cefotaxime', 'Dose not in this app', null, null]); assert.ok(pl(a, 'piperacillin-tazobactam').dose);
});
test('prophylaxis: without a weight the doses read as the written rule', () => {
  const a = ans('cardiac', 'cabg', null, ALL, adult(null)); eq([pl(a, 'vancomycin').dose, pl(a, 'vancomycin').needs], ['15 mg/kg', 'Weight needed']);
  eq(pl(ans('cardiac', 'cabg', null, null, adult(null)), 'cefazolin').dose, '2 g; 3 g if ≥120 kg');
});
test('prophylaxis: a weight outside 35–200 kg works out no number', () => {
  const w = (kg, o) => ans('cardiac', 'cabg', null, o, { weightKg: kg });
  eq(pt.weightFlag, [35, 200]);
  const slip = w(9, ALL); eq([pl(slip, 'vancomycin').dose, pl(slip, 'vancomycin').needs], ['15 mg/kg', 'Check the weight']);
  eq(slip.weightLine, '9 kg is outside 35–200 kg: check the weight. Doses are shown as written, not worked out for this weight.');
  eq(pl(w(9), 'cefazolin').dose, '2 g; 3 g if ≥120 kg'); assert.ok(w(28).weightLine);
  assert.ok(w(400, ALL).weightLine.startsWith('400 kg is outside 35–200 kg'));
  for (const kg of [35, 90, 200]) { const a = w(kg, ALL), v = pl(a, 'vancomycin'); eq([a.weightLine, v.needs], [null, null]); assert.ok(v.dose.endsWith(`(15 mg/kg × ${kg} kg)`), v.dose); }
  eq(pl(w(125), 'cefazolin').dose, '3 g'); eq(w(null, ALL).weightLine, null);
  for (const kg of [1e20, Number.MAX_VALUE, 100000]) { eq(pl(w(kg, ALL), 'vancomycin').dose, '15 mg/kg'); assert.ok(w(kg, ALL).weightLine.includes('check the weight')); }
  assert.ok(w(1e20, ALL).weightLine.startsWith('This weight is outside 35–200 kg')); assert.ok(w(99999, ALL).weightLine.startsWith('99,999 kg is outside'));
});
test('prophylaxis: every line has exactly the dose of the antibiotic list', () => {
  let checked = 0;
  eachVariant((g, p, v) => { for (const al of [false, true]) for (const kg of [62, 90, 125, null]) {
    const rec = adult(kg), a = PX.answer(px(g.id, p.id, v.id, { betaLactamAllergy: al, mrsa: true }), rec, pd, pt);
    for (const l of PX.allLines(a)) { const def = pt.antibiotics.find((x) => x.id === l.agent); if (def) { const want = PX.dose(def, rec); eq([l.dose, l.needs, l.note], [want.text, want.needs, def.note ?? null], p.id + ' ' + l.agent); checked++; } else eq(l.dose, null); }
  } });
  assert.ok(checked > 500);
});
test('prophylaxis: a child gets no dose and no redose', () => {
  const a = ans('cardiac', 'cabg', null, { betaLactamAllergy: true, mrsa: true }, { weightKg: 28, ageYears: 8 });
  eq([a.childLine, a.weightLine], ['Adult doses only: no dose is shown for a patient under 18.', null]);
  for (const l of PX.allLines(a)) eq([l.dose, l.redose], [null, null], l.agent); eq(pl(a, 'clindamycin').name, 'Clindamycin');
});
test('prophylaxis: the explanations of a result, each once', () => {
  const s = ans('cardiac', 'cabg', null, ALL); eq(s.info[0], pd.info.evidence); assert.ok(s.info.includes("As the guideline's table writes it: Clindamycin*, vancomycin*")); assert.ok(s.info.includes(pd.info.star[1]));
  const f = ans('lowergi', 'colorectal', null, ALL); for (const x of [pd.info.classes, pd.classes.find((c) => c.id === 'aminoglycoside').note, ...pd.info.fluoroquinolone]) assert.ok(f.info.includes(x), x); assert.ok(!f.info.includes(pd.info.star[0]));
  const m = ans('thoracic', 'open'); assert.ok(m.info.includes(pd.info.ampicillinSulbactam[0])); assert.ok(!m.info.includes(pd.info.classes));
  assert.ok(ans('vascular', 'vascular').info.includes(grp('vascular').note)); assert.ok(!ans('cardiac', 'cabg').info.some((x) => x.startsWith('Prophylaxis is not routinely')));
  const both = { text: 'x', kind: 'regimens', regimens: [{ slots: [{ any: ['ampicillin-sulbactam'] }] }, { slots: [{ any: ['class:fluoroquinolone'] }] }] };
  const dd = Object.assign({}, pd, { groups: [{ id: 'g', name: 'G', procedures: [{ id: 'p', name: 'P', variants: [{ id: 'only', recommended: both, allergy: both }] }] }] }), i = PX.input(); PX.chooseGroup(i, 'g', dd);
  eq(pd.info.fluoroquinolone[0], pd.info.ampicillinSulbactam[0]); eq(PX.answer(i, adult(), dd, pt).info.filter((x) => x === pd.info.fluoroquinolone[0]).length, 1);
});
test('prophylaxis: the not-named flag is the caution line, the other notes come first behind the info button', () => {
  eq(NOT_NAMED.length, 1); let flagged = 0, plainRows = 0, checked = 0;
  eachVariant((g, p, v) => { for (const al of [false, true]) { const r = al ? v.allergy : v.recommended; if (!r) continue; const notes = r.notes || [];
    eq(!!r.flag, notes[0] === NOT_NAMED[0], p.id); if (r.flag) flagged++; else { plainRows++; assert.ok(!notes.includes(NOT_NAMED[0])); }
    if (v.outside) continue; const a = ans(g.id, p.id, v.id, { betaLactamAllergy: al }), moved = notes.filter((n) => n !== r.flag);
    eq([a.flag, a.notes, a.info.slice(0, moved.length)], [r.flag ?? null, moved, moved], p.id); eq(new Set(a.info).size, a.info.length); if (r.flag) assert.ok(!a.info.includes(r.flag)); checked++; } });
  assert.ok(flagged > 100 && plainRows > 50 && checked > 200, [flagged, plainRows, checked].join());
  const val = ans('cardiac', 'x-valve-replacement-surgical-avr-mvr-t'); eq([val.flag, val.evidence, agents(val), val.notes], [NOT_NAMED[0], 'Evidence A', agents(ans('cardiac', 'cabg')), []]);
  eq([ans('cardiac', 'cabg').flag, ans('cardiac', 'valve-repair').flag], [null, null]); eq([1, 2, 5].map(PX.notesLink), ['1 guideline note', '2 guideline notes', '5 guideline notes']);
  const nn = ans('orthopedic', 'x-ganglion-foot-neuroma-plantar-fascia'); eq([nn.state, nn.notes.length], ['none', 2]); const hr = ans('transplant', 'x-heart-retransplant'); eq([hr.state, hr.notes.length], ['regimens', 2]);
});
test('prophylaxis: every group ends with "Operation not listed"', () => {
  for (const g of pd.groups) { const l = g.procedures[g.procedures.length - 1]; eq([l.id, l.name, l.variants.length, l.variants[0].recommended ?? null], ['not-listed', 'Operation not listed', 1, null], g.id);
    for (const al of [false, true]) { const a = ans(g.id, 'not-listed', null, { betaLactamAllergy: al, mrsa: true }); eq([a.state, a.body, agents(a), a.mrsa, a.flag, a.evidence], ['outside', l.variants[0].outside, [], null, null, null]); } }
});
test('prophylaxis: named operations share the row they follow', () => {
  const byRow = {}, without = [], display = [];
  eachVariant((g, p, v) => { for (const r of [v.recommended, v.allergy]) if (r) { if (r.display) display.push(g.id + '/' + p.id); if (r.kind === 'none') eq([r.text, v.recommended.kind], ['None', 'none'], p.id); }
    if (!v.table || !v.recommended) return; if (!v.evidence) return void without.push(`${g.id}/${p.id}/${v.id}`); const k = v.table.section + ' / ' + v.table.row; (byRow[k] = byRow[k] || new Set()).add([v.recommended.text, v.allergy && v.allergy.text, v.evidence].join(' | ')); });
  for (const k of Object.keys(byRow)) eq(byRow[k].size, 1, k); assert.ok(Object.keys(byRow).length > 30);
  eq(without, ['vascular/carotid/patch']); eq(display.sort(), ['ophthalmic/ophthalmic', 'ophthalmic/x-silicone-oil-removal']);
  eq(agents(ans('cardiac', 'valve-repair')), agents(ans('cardiac', 'cabg'))); eq(ans('headneck', 'thyroid').state, 'none'); eq(ans('plastic', 'breast-cancer').state, 'regimens');
  for (const [g, p, words] of [['cardiac', 'cath-tee', 'not routinely recommended for cardiac catheterization or transesophageal echocardiogram'], ['thoracic', 'chest-tube', 'not routinely recommended for chest tube insertion'], ['headneck', 'tonsil-fess', 'has not been shown to benefit'], ['cardiac', 'x-tavr-and-other-transcatheter-valve-p', 'Periop Signal note: the 2013 guideline does not address transcatheter valve procedures.']]) { const a = ans(g, p, null, { betaLactamAllergy: true, mrsa: true }); eq([a.state, agents(a), a.mrsa], ['outside', [], null], p); assert.ok(a.body.includes(words), a.body); }
  const b = ans('gastroduodenal', 'bariatric'); assert.ok(b.notes.some((n) => n.includes('morbidly obese patients undergoing bariatric procedures'))); assert.ok(!b.notes.some((n) => n.includes('Pancreaticoduodenectomy')));
});
test('prophylaxis: carotid endarterectomy asks about a patch or graft', () => {
  const p = prc('vascular', 'carotid'); eq([p.question, p.variants.map((v) => v.label)], ['Prosthetic patch or graft?', ['Patch or graft', 'No patch or graft']]); eq(ans('vascular', 'carotid').state, 'question');
  const a = ans('vascular', 'carotid', 'patch'); eq([a.state, a.evidence, a.flag, agents(a), a.notes.length], ['regimens', null, null, ['cefazolin'], 1]); assert.ok(a.notes[0].includes('Periop Signal note: no evidence grade is shown for that reason.'));
  eq(agents(ans('vascular', 'carotid', 'patch', ALL)).sort(), ['clindamycin', 'vancomycin']); const n = ans('vascular', 'carotid', 'none', { mrsa: true }); eq([n.state, n.mrsa], ['outside', null]); assert.ok(n.body.startsWith("The guideline's table has no antibiotic row for this"));
});
test('prophylaxis: an unanswered allergy is asked only when it changes the result', () => {
  const un = { allergyUnanswered: true }; let asked = 0, passedRows = 0; const a = ans('cardiac', 'cabg', null, { allergyUnanswered: true, mrsa: true });
  eq([a.state, a.title, a.body, agents(a), a.mrsa, a.mrsaNote, a.timing, a.evidence], ['allergyQuestion', 'Check the allergy first', PX.ALLERGY_BODY, [], null, null, null, null]); eq(ans('lowergi', 'appendectomy', null, un).state, 'question');
  eachVariant((g, p, v) => { const no = ans(g.id, p.id, v.id), yes = ans(g.id, p.id, v.id, ALL), q = ans(g.id, p.id, v.id, un); if (no.state === 'regimens' || yes.state === 'regimens') { eq(q.state, 'allergyQuestion', p.id); asked++; } else { eq(q, no, p.id); passedRows++; } });
  assert.ok(asked > 40 && passedRows > 5); const i = px('cardiac', 'cabg', null, un); PX.setAllergy(i, false); eq(PX.answer(i, adult(), pd, pt).title, 'Recommended');
});

// ---------- massive transfusion ----------
const MT = R.mtp, md = bundle.mtp, T0 = 1800000000000, at = (s) => T0 + s * 1000;
const mtpWith = (...taps) => { const s = MT.state(T0, md); for (const [p, sec, qty, detail] of taps) MT.add(s, p, qty ?? 1, detail ?? null, at(sec)); return s; };
const prod = (id) => md.products.find((p) => p.id === id);
test('MTP data and defaults', () => {
  eq([md.reviewed, md.cryoPool.default, MT.state(T0, md).cryoPool, MT.state(T0, md).plateletUnits], ['2026-11-03', 5, 5, md.plateletUnits.default]);
  eq([!!prod('fibrinogen').citrated, !!prod('cryo').citrated, !!prod('cellSaver').citrated], [false, true, false]);
});
test('MTP: a platelet dose reads 1:1:1', () => {
  const s = mtpWith(...[0, 1, 2, 3, 4, 5].flatMap((i) => [['prbc', i], ['plasma', i]]), ['platelets', 10]);
  eq(MT.ratio(s, md).text, '1 : 1 : 1'); s.plateletUnits = 4; eq(MT.ratio(s, md).text, '1 : 1 : 0.7'); eq(MT.ratio(MT.state(T0, md), md).text, null);
  const w = mtpWith(['wholeBlood', 0], ['prbc', 0]), r = MT.ratio(w, md); eq([r.rbc, r.plasma], [2, 1]);
});
test('MTP: calcium with the first unit, then every four', () => {
  const s = MT.state(T0, md), due = () => MT.calcium(s, md, null).due, add = (p, t, q, x) => MT.add(s, p, q ?? 1, x ?? null, at(t));
  eq(due(), false); add('prbc', 1); eq(due(), true); add('calcium', 2, 1, 'chloride'); eq(due(), false);
  add('plasma', 3); add('cryo', 4); add('fibrinogen', 5, 4); add('platelets', 6); eq([MT.calcium(s, md, null).since, due()], [3, false]);
  const wb = add('wholeBlood', 7); eq(due(), true); MT.remove(s, wb.id); eq(due(), false);
});
test('MTP: a measured iCa decides', () => {
  eq([1.05, 1.15, 0.85, null].map((v) => MT.ica(v, md)), ['give', 'normal', 'urgent', null]); eq([1.1, 0.9].map((v) => MT.ica(v, md)), ['normal', md.calcium.icaUrgent > 0.9 ? 'urgent' : 'give']);
  const s = mtpWith(['prbc', 1], ['calcium', 2, 1, 'chloride'], ['plasma', 3], ['plasma', 4], ['plasma', 5], ['plasma', 6]), act = (v, t) => MT.calcium(s, md, v ? { value: v, time: at(t) } : null).action;
  eq(act(), 'give'); eq(act(1.18, 6.5), 'none'); for (const i of [7, 8, 9, 10]) MT.add(s, 'prbc', 1, null, at(i));
  eq([act(1.18, 6.5), act(1.02, 11), act(0.85, 11), act(1.25, 1.5)], ['check', 'give', 'urgent', 'give']);
  const clock = () => '14:02'; eq(MT.calciumHeading(MT.calcium(s, md, { value: 0.85, time: at(11) }), clock), 'iCa 0.85 at 14:02: urgent'); eq(MT.calciumHeading(MT.calcium(mtpWith(['prbc', 1]), md, null), clock), 'Calcium with the first unit');
  s.ica = 1; eq(MT.measured(s), null); s.icaTime = at(60); eq(MT.measured(s), { value: 1, time: at(60) });
});
test('MTP: viscoelastic prompts', () => {
  const s = MT.state(T0, md), ids = (x) => MT.vhaPrompts(x, md).map((p) => p.id).sort(); eq(ids(s), []);
  s.extemCa5 = 38; s.fibtem = 12; eq(ids(s), ['coagulopathy', 'platelets']); s.extemCa5 = 50; s.fibtem = 15; s.extemLi30 = 80; eq(ids(s), ['fibrinolysis']);
  const t = MT.state(T0, md); t.vha = 'teg'; t.rtegMa = 60; t.tegFF = 18; t.rtegLy30 = 12; eq(ids(t), ['coagulopathy', 'fibrinolysis', 'platelets']); eq(MT.fibrinogenLow(t, md), true); eq(MT.fibrinogenLow(MT.state(T0, md), md), false);
});
test('MTP: labs after four RBC or thirty minutes', () => {
  const s = mtpWith(['prbc', 0], ['prbc', 1], ['prbc', 2]), due = (t) => MT.labs(s, md, at(t)).due;
  eq(due(600), false); MT.add(s, 'prbc', 1, null, at(4)); eq(due(600), true); MT.add(s, 'labs', 1, null, at(700)); eq([due(800), due(700 + 1800)], [false, true]); eq(MT.labsDueAt(s, md), at(700 + 1800));
});
test('a source label is not cut inside a bracket', () => {
  eq(['JTS Damage Control Resuscitation CPG (2019, calcium update 2023)', 'Kcentra (4F-PCC), FDA label', 'Bratzler 2013, ASHP'].map(R.shortLabel), ['JTS Damage Control Resuscitation CPG', 'Kcentra (4F-PCC)', 'Bratzler 2013']);
});
test('MTP: cryo, 4F-PCC and TXA', () => {
  const s = mtpWith(['cryo', 0]); near(MT.cryoFibrinogenGrams(s, md), 0.75, 0.001); s.cryoPool = 10; near(MT.cryoFibrinogenGrams(s, md), 1.5, 0.001); eq([MT.cryoUnits(3, md), MT.cryoUnits(4, md)], [20, 27]); eq([0.75, 1.5, 3].map(MT.grams), ['0.75', '1.5', '3']);
  eq(MT.pcc(1.8, 80, md), null); eq(MT.pcc(3, null, md), null); eq(MT.pcc(3, 80, md).iu, 2000); eq(MT.pcc(6, 80, md).iuPerKg, 35); eq([MT.pcc(7, 120, md).iu, MT.pcc(7, 120, md).capped], [5000, true]);
  s.injury = T0; eq([MT.txaLate(s, md, at(2 * 3600)), MT.txaLate(s, md, at(3.5 * 3600))], [false, true]); s.txaContext = 'obstetric'; eq(MT.txaLate(s, md, at(3.5 * 3600)), false);
});
test('MTP: a stored tally reads back the same; a damaged one keeps what it can', () => {
  const s = mtpWith(['prbc', 0], ['calcium', 1, 1, 'chloride']); s.ica = 1.05; s.icaTime = at(2);
  const back = MT.decode(JSON.parse(JSON.stringify(s)), at(9)), bare = (x) => Object.assign({}, x, { entries: x.entries.map((e) => [e.time, e.product, e.qty, e.detail]) }); eq(bare(back), bare(s));
  for (const x of [null, undefined, 'x', 3, []]) eq(MT.decode(x, 5), null);
  const d = MT.decode({ started: 'no', entries: [{ product: 'prbc', time: 4 }, { time: 1 }, null], ica: 'x', cryoPool: null }, 9); eq([d.started, d.entries.length, d.entries[0].qty, d.ica, d.cryoPool], [9, 1, 1, null, 5]);
});


console.log(`${passed} passed, ${failed} failed`);
process.exit(failed ? 1 : 0);
