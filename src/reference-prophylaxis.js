/* Periop Signal Surgical Antibiotic Prophylaxis for the website's Reference tab: the app's SurgicalProphylaxisView.swift as it opens
   from Reference (no case: the weight is typed, nothing is prefilled and nothing can be started). Surgery and allergy in; agent, dose
   and redose out. Every rule is R.proph in reference-logic.js, every sentence reference.json "prophylaxis", every dose the one in
   "caseTimers". Nothing is stored: the choices and the weight clear on leaving, except for a look at the full guideline table. */
(function () {
  'use strict';
  const TABLE = '#card-ashp-surgical-prophylaxis';
  let kept = null;

  function mount(host, c) {
    const { R, I, esc, eyebrow, chips, seg, infoBtn, infoBox, caution, compactWeight, sourceChips, ghostLink, footnote, monthYear } = c, P = R.proph;
    const st = kept || { input: P.input(), changing: false, weight: '', info: new Set() };
    kept = null;
    const data = () => c.bundle().prophylaxis;
    const nb = (s) => s.replace(/-/g, '\u2011');   // the hyphen of "β-lactam" does not break the line

    // ---------- inputs ----------
    function surgery(d) {
      const i = st.input;
      if (i.procedure && !st.changing) return `<div class="px-block">${eyebrow('Surgery')}<button type="button" class="px-summary" data-a="change"><span>${esc(P.summary(i, d))}</span><em>Change</em></button></div>`;
      let h = `<div class="px-block"><div class="r-sechead">${eyebrow('Surgery')}${st.changing && i.procedure ? '<button type="button" class="r-link" data-a="doneChanging">Done</button>' : ''}</div>${chips('group', d.groups.map((g) => [g.id, P.chip(g)]), i.group, 'Surgery')}`;
      const g = P.group(i, d);
      if (g) {
        h += `<div class="px-list" data-key="px-list-${esc(g.id)}"><p class="px-group"><span>${esc(g.name)}</span>${g.note ? infoBtn(st.info, 'group', 'About ' + g.name) : ''}</p>${g.note ? infoBox(st.info, 'group', [g.note]) : ''}${g.procedures.map((p) => {
          const on = i.procedure === p.id;
          return `<button type="button" class="px-row" data-a="procedure" data-v="${esc(p.id)}" aria-pressed="${on}"><span>${esc(p.name)}</span>${on ? I.check : ''}</button>`;
        }).join('')}</div>`;
      }
      return h + `</div>`;
    }
    const yesNo = (k, title, on, paragraphs) => `<div class="px-block"><div class="px-yn"><span class="px-t">${esc(title)}${infoBtn(st.info, k, 'About ' + title)}</span>${seg(k, [['0', 'No'], ['1', 'Yes']], on ? '1' : '0', title)}</div>${infoBox(st.info, k, paragraphs)}</div>`;
    function inputs(d) {
      const i = st.input, p = P.procedure(i, d);
      let h = `<section class="r-card flush px-in">${surgery(d)}`;
      if (p && p.variants.length > 1 && !st.changing) h += `<div class="px-block" data-key="px-question"><p class="px-t">${esc(p.question || '')}${p.questionInfo ? infoBtn(st.info, 'question', 'About: ' + (p.question || p.name)) : ''}</p>${p.questionInfo ? infoBox(st.info, 'question', [p.questionInfo]) : ''}${chips('variant', p.variants.map((v) => [v.id, v.label || v.id]), i.variant, p.question || '')}</div>`;
      h += yesNo('allergy', 'β-lactam allergy', i.betaLactamAllergy, [d.info.allergy, d.info.allergyNote]);
      h += yesNo('mrsa', 'Known MRSA colonization', i.mrsa, [d.info.mrsa]);
      return h + `</section>`;
    }

    // ---------- result ----------
    function agent(l) {
      const parts = l.dose ? l.dose.split(' (') : [], working = parts.length > 1 ? '(' + parts.slice(1).join(' (') : '';
      return `<div class="px-agent"><div class="pa"><strong>${esc(l.name)}</strong>${l.caption ? `<small>${esc(l.caption)}</small>` : ''}${l.redose ? `<span>${esc(l.redose)}</span>` : ''}${l.noDose ? `<span>${esc(l.noDose)}</span>` : ''}${l.note ? `<small>${esc(l.note)}</small>` : ''}</div>${l.dose ? `<div class="pd"><b>${esc(parts[0])}</b>${working ? `<small>${esc(working)}</small>` : ''}${l.needs ? `<span>${esc(l.needs)}</span>` : ''}</div>` : ''}</div>`;
    }
    const joiner = (word, why) => `<div class="px-join"><span>${esc(word)}</span></div>${why ? `<p class="px-why">${esc(why)}</p>` : ''}`;
    function regimens(a) {
      const single = a.regimens.every(P.isSingle);
      return `<div class="px-regs">${a.regimens.map((g, i) => {
        const lead = i > 0 ? joiner('or') : '';
        if (single) return lead + agent(g.slots[0].lines[0]);
        return `${lead}<div class="px-opt">${a.regimens.length > 1 ? eyebrow('Option ' + (i + 1)) : ''}${g.slots.map((s, si) => {
          const word = P.joinerWord(s.optional, s.lines.length, si === 0), lines = s.lines.map(agent).join('');
          return (word ? joiner(word, s.optional ? s.why : null) : '') + (s.lines.length > 1 ? `<div class="px-any">${lines}</div>` : lines);
        }).join('')}</div>`;
      }).join('')}</div>`;
    }
    function result(a, d) {
      if (a.state === 'noProcedure') return `<section class="r-card"><p class="r-muted">Choose the surgery to see the agents.</p></section>`;
      if (a.state === 'question') return `<section class="r-card"><p class="r-muted">Answer the question above to see the agents.</p></section>`;
      const title = a.state === 'none' ? a.body : a.title, n = a.notes.length;
      const info = st.info.has('result') ? `<div class="r-infobox" data-key="info-result">${n ? `<strong>Guideline notes</strong>${a.info.slice(0, n).map((t) => `<p>${esc(t)}</p>`).join('')}${a.info.length > n ? '<strong>About this result</strong>' : ''}` : ''}${a.info.slice(n).map((t) => `<p>${esc(t)}</p>`).join('')}</div>` : '';
      let h = `<section class="r-card px-res">${a.flag ? `<div class="px-flag">${caution(a.flag)}</div>` : ''}<div class="px-head"><h3>${esc(nb(title))}</h3><span class="pe">${a.evidence ? `<em>${esc(a.evidence)}</em>` : ''}${a.info.length ? infoBtn(st.info, 'result', 'About this result') : ''}</span></div>${info}`;
      const notes = n ? `<button type="button" class="r-link" data-a="info" data-k="result" aria-expanded="${st.info.has('result')}">${I.info} ${esc(P.notesLink(n))}</button>` : '';
      if (a.state !== 'regimens') return h + (a.state === 'none' ? '' : `<p class="px-body">${esc(a.body)}</p>`) + notes + `</section>`;
      for (const line of [a.weightLine, a.childLine]) if (line) h += `<p class="px-lead">${I.warn}<span>${esc(line)}</span></p>`;
      if (a.allergyHint) h += `<p class="px-hint">${esc(a.allergyHint)}${infoBtn(st.info, 'hint', 'About β-lactam allergy')}</p>${infoBox(st.info, 'hint', [d.info.allergy, d.info.allergyNote])}`;
      h += regimens(a) + notes;
      if (a.mrsa || a.mrsaNote) h += `<div class="px-mrsa">${eyebrow(a.mrsaTitle)}${a.mrsa ? agent(a.mrsa) : ''}${a.mrsaNote ? `<p class="r-detail">${esc(a.mrsaNote)}</p>` : ''}</div>`;
      if (a.timing) h += `<p class="px-timing">${I.clock}<span>${esc(a.timing)}</span></p>`;
      return h + `</section>`;
    }

    const update = c.view(host, () => {
      const gate = c.sectionGate();
      if (gate) return gate;
      const d = data(), timers = c.bundle().caseTimers;
      if (!timers) return `<p class="r-muted">This tool is not in this copy of the reference file yet.</p>`;
      const a = P.answer(st.input, { weightKg: R.num(st.weight) }, d, timers);
      let h = `<div class="r-stack tight">${inputs(d)}${compactWeight('px-weight', st.weight, 'For doses')}${result(a, d)}`;
      h += `<footer class="r-footer"><div class="r-btns">${ghostLink(TABLE, I.table, 'Full guideline table')}</div>${eyebrow('About this calculator')}<ul class="px-about">${d.info.about.map((t) => `<li>${esc(t)}</li>`).join('')}</ul>${d.source.url ? sourceChips([d.source]) : ''}${d.reviewed ? footnote('Content reviewed ' + monthYear(d.reviewed) + '.') : ''}</footer>`;
      return h + `</div>`;
    }, {
      group(el) {
        const before = st.input.group;
        P.chooseGroup(st.input, el.dataset.v, data());
        if (st.input.group !== before) forget(['group', 'question', 'result']);
        if (st.input.procedure) st.changing = false;
      },
      procedure(el) { P.chooseProcedure(st.input, el.dataset.v, data()); st.changing = false; forget(['question', 'result']); },
      variant(el) { P.chooseVariant(st.input, el.dataset.v, data()); forget(['result']); },
      allergy(el) { P.setAllergy(st.input, el.dataset.v === '1'); forget(['result', 'hint']); },
      mrsa(el) { st.input.mrsa = el.dataset.v === '1'; },
      change() { st.changing = true; },
      doneChanging() { st.changing = false; },
      weight(el) { st.weight = el.value; },
      info(el) { c.toggleIn(st.info, el.dataset.k); },
    });
    /** An explanation that belonged to the last choice closes with it. */
    function forget(keys) { keys.forEach((k) => st.info.delete(k)); }
    c.whenBundle(update);
    // Also kept when the page is only drawn again: Back can route to it twice.
    return () => { kept = [TABLE, '#tool-prophylaxis'].includes(location.hash) ? st : null; };
  }

  window.PSProphylaxis = { mount };
})();
