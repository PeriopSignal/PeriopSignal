/* Periop Signal Massive Transfusion for the website's Reference tab: the app's MtpView.swift. One tap per product; the ratio, the
   calcium and lab prompts, fibrinogen, 4F-PCC and TXA are read from the tally by R.mtp in reference-logic.js and reference.json "mtp".
   The tally is kept in this browser (localStorage "ps.ref.mtp") until End, with no patient details, so a reload does not lose it.
   The app's link to a My Patient case is left out. */
(function () {
  'use strict';
  const KEY = 'ps.ref.mtp';

  function mount(host, c) {
    const { R, F, I, esc, eyebrow, chips, seg, infoBtn, infoBox, caution, evTag, flagTable, sourceChips, ghostLink, fmtClock, toLocalInput, fromLocalInput } = c, M = R.mtp;
    let s = M.decode(F.LS.get(KEY, null), Date.now());
    const st = { info: new Set(), log: false, table: false, ending: false, pccWeight: null, unsaved: false, future: false };
    const texts = {}, dirty = new Set();   // number fields as typed; one is read when it is left or after a pause, not at each key
    const data = () => c.bundle() && c.bundle().mtp;
    const one = M.one, plural = (n) => n === 1 ? '' : 's';

    function save() {
      if (s) F.LS.set(KEY, s); else { try { localStorage.removeItem(KEY); } catch (e) { /* nothing was kept */ } }
      st.unsaved = !!s && !F.LS.get(KEY, null);
    }
    const log = (product, qty, detail) => { M.add(s, product, qty, detail, Date.now()); save(); };

    // ---------- pieces ----------
    const field = (k, label, unit, ph) => `<div class="mt-field"><label for="mtp-${k}">${esc(label)}</label><input class="r-in" id="mtp-${k}" data-a="field" data-k="${k}" type="text" inputmode="decimal" autocomplete="off" placeholder="${esc(ph || '—')}" value="${esc(shown(k))}"><span class="mu">${esc(unit)}</span></div>`;
    const shown = (k) => { if (texts[k] !== undefined) return texts[k]; const v = k === 'pccWeight' ? st.pccWeight : s[k]; return v === null || v === undefined ? '' : String(v); };
    const cta = (a, label, opts) => `<button type="button" class="${opts && opts.quiet ? 'r-ghost' : 'r-cta mt-act'}${opts && opts.danger ? ' red' : ''}" data-a="${a}"${opts && opts.v ? ` data-v="${esc(opts.v)}"` : ''}>${esc(label)}</button>`;
    const say = (tone, text) => `<p class="mt-say ${tone}">${esc(text)}</p>`;

    function summary(d, now) {
      const r = M.ratio(s, d), plt = M.total(s, 'platelets'), cryo = M.total(s, 'cryo'), wb = M.total(s, 'wholeBlood');
      const more = [cryo > 0 ? `cryo ${one(cryo)} pool${plural(cryo)} (≥${M.grams(M.cryoFibrinogenGrams(s, d))} g fibrinogen)` : '', wb > 0 ? `whole blood ${one(wb)} (in the ratio as RBC + plasma)` : ''].filter(Boolean).join(' · ');
      return `<section class="r-card mt-sum"><div class="r-rowtop">${eyebrow('MTP since ' + fmtClock(s.started), 'var(--accent)')}<span class="mt-top"><b>${M.elapsed(s.started, now)}</b><button type="button" class="r-link" data-a="end" aria-expanded="${st.ending}">End</button></span></div>
        <p class="mt-ratio">${esc(r.text || '—')}</p><p class="r-detail">RBC : plasma : platelets · target ${esc(d.ratio.target)}</p>
        <p class="r-detail">RBC ${one(r.rbc)} · plasma ${one(r.plasma)} · platelets ${one(plt)} dose${plural(plt)} (${one(r.plateletUnits)} units)</p>${more ? `<p class="r-detail">${esc(more)}</p>` : ''}
        ${st.unsaved ? caution('This browser is not keeping the tally: a reload would lose it.') : ''}</section>`;
    }
    const confirmEnd = () => `<section class="r-warnbox" data-key="mtp-end" role="alertdialog" aria-label="End this MTP?"><strong>End this MTP?</strong><p class="r-detail">The tally is removed from this browser.</p><div class="r-btns">${cta('endYes', 'End and clear the tally', { danger: true })}${cta('endNo', 'Cancel', { quiet: true })}</div></section>`;

    function tallyTile(p, big) {
      const n = M.total(s, p.id), step = p.step ?? 1, unit = p.unit + (n === 1 || ['g', 'IU', 'mg', 'mL'].includes(p.unit) ? '' : 's');
      return `<div class="mt-tile${big ? ' big' : ''}"><button type="button" class="mt-add" data-a="add" data-k="${esc(p.id)}" aria-label="${esc(`${p.name}, ${one(n)} ${unit}. Adds ${one(step)} ${p.unit}`)}"><span class="mn">${esc(p.name)}</span><span class="mv"><b>${one(n)}</b> ${esc(unit)}</span>${I.plus}</button>${n > 0 ? `<button type="button" class="mt-back" data-a="back" data-k="${esc(p.id)}" aria-label="${esc('Take one back: ' + p.name)}">${I.minus}</button>` : ''}</div>`;
    }
    function tally(d) {
      const notes = d.products.filter((p) => p.note).map((p) => `${p.name}: ${p.note}`);
      return `<section class="r-sec"><div class="r-sechead mt-taps">${eyebrow('Tap as it goes up · − takes one back')}${infoBtn(st.info, 'products', 'About the products')}</div>${infoBox(st.info, 'products', notes)}<div class="mt-grid">${d.products.filter((p) => p.citrated).map((p) => tallyTile(p, true)).join('')}</div><div class="mt-grid">${d.products.filter((p) => !p.citrated).map((p) => tallyTile(p, false)).join('')}</div></section>`;
    }

    function icaRow(d) {
      const m = M.measured(s), level = M.ica(m ? m.value : null, d);
      return field('ica', 'iCa', 'mmol/L') + (level === 'urgent' ? say('red', `Below ${one(d.calcium.icaUrgent)}: urgent.`) : level === 'give' ? say('act', `Below ${one(d.calcium.icaGive)}: give calcium.`) : '');
    }
    function calciumCard(d, ca) {
      const check = ca.action === 'check';
      return `<section class="r-card mt-ca${check ? '' : ' due'}" data-key="mtp-calcium" aria-live="polite">${eyebrow(M.calciumHeading(ca, fmtClock), 'var(--accent)')}${check
        ? `<p class="mt-dose">Send an iCa: ${one(d.calcium.everyUnits)} citrated units since the last one was at target.</p>`
        : `<p class="mt-dose">${esc(d.calcium.dose)}</p>${say('act', d.calcium.chloride)}<div class="r-btns">${cta('calcium', 'CaCl₂ given', { v: 'chloride' })}${cta('calcium', 'Gluconate given', { v: 'gluconate', quiet: true })}</div>`}${icaRow(d)}</section>`;
    }
    function calciumLine(d, ca) {
      const left = `${one(ca.untilNext)} more unit${plural(ca.untilNext)}.`;
      const text = ca.reading ? `${M.calciumHeading(ca, fmtClock)}; send another after ${left}` : ca.firstDose ? 'Calcium comes with the first citrated unit.' : 'Calcium after ' + left;
      return `<p class="mt-line">${I.drop}<span>${esc(text)}</span><button type="button" class="r-link" data-a="calcium">Given</button></p>`;
    }

    function labs(d, ca, now) {
      const l = M.labs(s, d, now), v = d.viscoelastic, tactic = d.sources.find((x) => x.id === 'tactic'), units = M.cryoUnits(3, d);
      let h = `<section class="r-sec"><div class="r-sechead"><h3>Labs</h3>${infoBtn(st.info, 'labs', 'About the labs')}</div>${infoBox(st.info, 'labs', [d.labs.text, d.fibrinogen.note, v ? v.note : ''])}<div class="r-card${l.due ? ' mt-due' : ''}">`;
      h += `<div class="mt-row"><span><strong class="${l.due ? 'act' : ''}">${l.due ? 'Send labs' : 'Next labs ' + esc(M.relative(M.labsDueAt(s, d), now))}</strong><small>${one(l.rbcSince)} RBC since the last set</small></span>${cta('labs', 'Sent', { quiet: !l.due })}</div>`;
      if (!ca.due && ca.action !== 'check') h += icaRow(d);
      h += field('fibrinogen', 'Fibrinogen (Clauss)', 'g/L');
      h += seg('vha', [['rotem', 'ROTEM'], ['teg', 'TEG']], s.vha === 'teg' ? 'teg' : 'rotem', 'Viscoelastic test');
      h += s.vha === 'teg' ? field('rtegMa', 'rTEG MA', 'mm') + field('tegFF', 'TEG FF MA', 'mm') + field('rtegLy30', 'rTEG LY30', '%') : field('extemCa5', 'EXTEM CA5', 'mm') + field('fibtem', 'FIBTEM CA5', 'mm') + field('extemLi30', 'EXTEM LI30', '%');
      h += M.vhaPrompts(s, d).map((p) => `<p class="mt-say act">${esc(p.text)} ${evTag('G', tactic && tactic.url)}</p>`).join('');
      if (M.fibrinogenLow(s, d)) h += say('act', `${d.fibrinogen.text} At least ${one(units)} single-donor units for 3 g (${one(Math.ceil(units / s.cryoPool))} of your ${one(s.cryoPool)}-unit pools).`);
      h += field('potassium', 'Potassium', 'mmol/L');
      if (M.potassiumHigh(s, d)) h += say('red', `K⁺ above ${one(d.labs.kHigh)}.`);
      h += field('inr', 'INR (warfarin reversal)', '');
      if (s.inr !== null && s.inr >= 2) {
        h += field('pccWeight', 'Weight for 4F-PCC', 'kg', 'kg');
        const p = M.pcc(s.inr, st.pccWeight, d);
        if (p) h += `<p class="mt-pcc">4F-PCC ${M.grouped(p.iu)} IU (${one(p.iuPerKg)} IU/kg × ${one(p.dosingKg)} kg${p.capped ? `, capped at ${one(d.pcc.capKg)} kg` : ''})</p><p class="r-small">${esc(d.pcc.text)}</p>${say('act', d.pcc.boxed)}`;
      }
      return h + `</div></section>`;
    }

    function txa(d, now) {
      const x = d.txa.contexts.find((k) => k.id === s.txaContext) || d.txa.contexts[0], late = M.txaLate(s, d, now), given = s.entries.filter((e) => e.product === 'txa');
      let h = `<section class="r-sec">${eyebrow('Tranexamic acid')}<div class="r-card">${chips('context', d.txa.contexts.map((k) => [k.id, k.name]), s.txaContext, 'Context')}<p class="r-text">${esc(x.text)}</p>`;
      if (x.maxHoursFromInjury !== undefined && x.maxHoursFromInjury !== null) h += `<div class="mt-field when"><label for="mtp-injury">Injury</label><input class="r-in" id="mtp-injury" data-a="injury" type="datetime-local" max="${toLocalInput(now)}" value="${s.injury === null ? '' : toLocalInput(s.injury)}"></div>${st.future ? caution('That time is still to come: enter when the injury happened.') : ''}`;
      if (late && x.late) h += `<p class="mt-say red">${I.warn} ${esc(x.late)}</p>`;
      return h + `<div class="mt-row"><span><small>${given.length ? 'Given ' + esc(given.map((e) => fmtClock(e.time)).join(', ')) : ''}</small></span>${cta('txa', late ? 'Given anyway' : 'TXA given', { danger: late })}</div></div></section>`;
    }

    const stepper = (k, range, text, small) => `<div class="mt-row"><span>${esc(text)}${small ? `<small>${esc(small)}</small>` : ''}</span><span class="mt-step"><button type="button" data-a="step" data-k="${k}" data-v="-1" aria-label="Fewer: ${esc(text)}"${s[k] <= range.min ? ' disabled' : ''}>${I.minus}</button><button type="button" data-a="step" data-k="${k}" data-v="1" aria-label="More: ${esc(text)}"${s[k] >= range.max ? ' disabled' : ''}>${I.plus}</button></span></div>`;
    const bank = (d) => `<section class="r-sec"><div class="r-sechead"><h3>Your blood bank</h3>${infoBtn(st.info, 'bank', 'About these settings')}</div>${infoBox(st.info, 'bank', [d.plateletUnits.note, d.cryoPool.note])}<div class="r-card">${stepper('plateletUnits', d.plateletUnits, `A platelet dose counts as ${one(s.plateletUnits)} units`)}${stepper('cryoPool', d.cryoPool, `Cryo pool: ${one(s.cryoPool)} units`, `≥${M.grams(s.cryoPool * (d.cryoPool.mgPerUnit ?? 150) / 1000)} g fibrinogen per pool`)}</div></section>`;

    const entries = (d) => !s.entries.length ? '' : `<section class="r-sec"><button type="button" class="r-link" data-a="log" aria-expanded="${st.log}">${st.log ? I.chevD : I.chevR} Log (${s.entries.length})</button>${st.log ? `<div class="r-card flush mt-log">${s.entries.slice().reverse().map((e) => `<div data-key="${e.id}"><span>${fmtClock(e.time)}</span><span>${esc(M.entryName(e, d))}</span><button type="button" data-a="remove" data-k="${e.id}" aria-label="${esc('Remove ' + M.entryName(e, d))}">${I.x}</button></div>`).join('')}</div>` : ''}</section>`;

    const targets = (d) => `<div class="r-panel" data-key="mtp-table"><div class="r-sechead"><h3>MTP Targets</h3><button type="button" class="r-link" data-a="table">Done</button></div>${eyebrow('Lab targets')}${flagTable(d.targets)}${eyebrow('Calcium salts')}${flagTable(d.calcium.salts.map((r) => [r[0], r.slice(1).join(' · '), '']))}<p class="r-small">${esc(d.calcium.fastNote)}</p>${sourceChips(d.sources)}</div>`;

    // ---------- the page ----------
    const update = c.view(host, () => {
      const gate = c.sectionGate();
      if (gate) return gate;
      const d = data(), now = Date.now(), guide = d.sources.find((x) => x.id === 'rossaint2023');
      let h = `<div class="r-stack mt"><p class="r-lede">Tap each product as it goes up: the ratio, calcium and labs follow.</p>`;
      if (!s) h += `<button type="button" class="r-cta danger mt-start" data-a="start">${I.drop}Start MTP</button>`;
      else {
        const ca = M.calcium(s, d, M.measured(s)), asks = ca.due || ca.action === 'check';
        h += summary(d, now) + (st.ending ? confirmEnd() : '') + (asks ? calciumCard(d, ca) : '') + tally(d) + (asks ? '' : calciumLine(d, ca)) + labs(d, ca, now) + txa(d, now) + bank(d) + entries(d);
      }
      if (st.table) h += targets(d);
      h += `<footer class="r-footer"><div class="r-btns"><button type="button" class="r-ghost" data-a="table" aria-expanded="${st.table}">${I.table}Targets &amp; calcium salts</button>${guide ? ghostLink(guide.url, I.doc, 'Guideline ↗', true) : ''}</div><ul class="px-about">${d.cautions.map((t) => `<li>${esc(t)}</li>`).join('')}</ul><p class="r-foot">${esc([d.calcium.rule, d.calcium.icaNote, d.ratio.note].join(' '))}</p>${sourceChips(d.sources)}</footer>`;
      return h + `</div>`;
    }, {
      start() { s = M.state(Date.now(), data()); save(); wake(); },
      end() { st.ending = !st.ending; },
      endNo() { st.ending = false; },
      endYes() { s = null; st.ending = false; st.log = false; st.future = false; st.pccWeight = null; dirty.clear(); for (const k of Object.keys(texts)) delete texts[k]; save(); sleep(); },
      add(el) { const p = data().products.find((x) => x.id === el.dataset.k); log(p.id, p.step ?? 1); },
      back(el) { const e = M.last(s, el.dataset.k); if (e) M.remove(s, e.id); save(); },
      remove(el) { M.remove(s, el.dataset.k); save(); },
      calcium(el) { log('calcium', 1, el.dataset.v || null); },
      labs() { log('labs'); },
      txa() { log('txa', 1, s.txaContext); },
      context(el) { s.txaContext = el.dataset.v; save(); },
      injury(el) { const t = fromLocalInput(el.value); st.future = t !== null && t > Date.now(); if (!st.future) { s.injury = t; save(); } },
      vha(el) { s.vha = el.dataset.v; save(); },
      step(el) { const k = el.dataset.k, r = data()[k]; s[k] = Math.min(r.max, Math.max(r.min, s[k] + Number(el.dataset.v))); save(); },
      log() { st.log = !st.log; },
      table() { st.table = !st.table; if (st.table) requestAnimationFrame(() => { const p = host.querySelector('[data-key="mtp-table"]'); if (p) p.scrollIntoView({ block: 'start' }); }); },
      info(el) { c.toggleIn(st.info, el.dataset.k); },
      field(el) { texts[el.dataset.k] = el.value; dirty.add(el.dataset.k); clearTimeout(pause); pause = setTimeout(() => { if (read()) redraw(); }, 1200); return false; },
    });

    // ---------- number fields ----------
    let pause = null;
    /** Reads the fields typed in since the last time. A new iCa is stamped with the time it was entered. */
    function read() {
      if (!dirty.size) return false;
      for (const k of dirty) {
        const v = R.numSigned(texts[k]);
        if (k === 'pccWeight') st.pccWeight = v;
        else if (s) { s[k] = v; if (k === 'ica') s.icaTime = v === null ? null : Date.now(); }
      }
      dirty.clear();
      save();
      return true;
    }
    /** The iCa field moves between the calcium and the labs card: the cursor goes with it. */
    function redraw() {
      const a = document.activeElement, id = a && host.contains(a) ? a.id : '', at = id && a.type === 'text' ? a.selectionStart : null;
      update();
      const b = id && document.getElementById(id);
      if (b && b !== document.activeElement) { b.focus({ preventScroll: true }); if (at !== null) b.setSelectionRange(at, at); }
    }
    // Leaving a field reads it at once; the page redraws a moment later, so a tap on a button is not lost to a shifting page.
    host.addEventListener('focusout', (e) => { if (e.target.dataset && e.target.dataset.a === 'field') { clearTimeout(pause); if (read()) setTimeout(() => { if (host.isConnected) redraw(); }, 250); } });
    host.addEventListener('keydown', (e) => { if (e.key === 'Enter' && e.target.dataset && e.target.dataset.a === 'field') e.target.blur(); });
    window.addEventListener('pagehide', read);
    // Another tab of the site changed the tally.
    const onStorage = (e) => { if (e.key !== KEY && e.key !== null) return; s = M.decode(F.LS.get(KEY, null), Date.now()); dirty.clear(); for (const k of Object.keys(texts)) delete texts[k]; if (host.isConnected) update(); };
    window.addEventListener('storage', onStorage);

    // ---------- the screen stays awake while a tally runs (where the browser allows it) ----------
    let lock = null;
    async function wake() { try { if (s && 'wakeLock' in navigator && document.visibilityState === 'visible') lock = await navigator.wakeLock.request('screen'); } catch (e) { lock = null; } }
    function sleep() { try { if (lock) lock.release(); } catch (e) { /* already released */ } lock = null; }
    const onVis = () => { if (document.visibilityState === 'visible') { wake(); if (host.isConnected) update(); } };
    document.addEventListener('visibilitychange', onVis);
    wake();

    const tick = setInterval(() => { if (s && host.isConnected) redraw(); }, 10000);
    c.whenBundle(update);
    return () => { read(); clearInterval(tick); clearTimeout(pause); sleep(); window.removeEventListener('pagehide', read); window.removeEventListener('storage', onStorage); document.removeEventListener('visibilitychange', onVis); };
  }

  window.PSMtp = { mount };
})();
