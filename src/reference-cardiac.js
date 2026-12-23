/* Periop Signal TEE Companion and Mechanical Support for the website's Reference tab: the app's TeeCompanionView.swift and
   McsView.swift. Display only: every number, word and caution is reference.json "tee" and "mcs" as written. The app's draft for
   My Patient's echo notes is left out (no patient record on the website). Ticks are never stored and clear on leaving the tool,
   except for a visit to one of the grading tools it links to. */
(function () {
  'use strict';
  const freshTee = () => ({ surgery: 'cabg', post: false, checked: new Set(), found: new Set(), views: false, basic: false, practice: false, shown: new Set(), info: new Set() });
  let teeKept = null;   // the ticks while a grading tool opened from here is in view
  const url = (list, id) => { const s = list.find((x) => x.id === id); return s ? s.url : null; };

  // ---------- Mechanical Support ----------
  function mountMcs(host, c) {
    const { R, I, esc, eyebrow, chips, caution, flagTable, sourceChips, ghostLink } = c, st = { device: null, open: new Set(), table: false };
    const data = () => c.bundle().mcs;

    function card(dev, d) {
      const src = R.sourcesFor(d, dev.sources), first = src[0];
      let h = `<section class="r-sec"><div class="r-sechead">${eyebrow(dev.detail || dev.name)}<span>${dev.questions.length} questions</span></div><div class="r-card flush r-qlist">`;
      h += dev.questions.map((q, i) => {
        const open = st.open.has(i);
        return `<button type="button" class="r-qa" data-a="question" data-k="${i}" aria-expanded="${open}"><span class="qn">${i + 1}</span><span class="qt"><strong>${esc(q.q)}</strong>${open ? `<span>${esc(q.look)}</span>` : ''}</span><span class="qc">${I.chevD}</span></button>`;
      }).join('');
      h += `</div>${dev.call ? `<p class="r-call">${I.phone}<span>${esc(dev.call)}</span></p>` : ''}`;
      h += `<div class="r-btns"><button type="button" class="r-ghost" data-a="table" aria-expanded="${st.table}">${I.table}Device numbers</button>${first ? ghostLink(first.url, I.doc, 'Guideline ↗', true) : ''}</div>`;
      if (st.table) h += `<div class="r-panel" data-key="mcs-table"><div class="r-sechead"><h3>${esc(dev.name)}</h3><button type="button" class="r-link" data-a="table">Done</button></div>${flagTable(dev.rows)}<p class="r-small">${esc(d.legend)}</p>${sourceChips(src)}</div>`;
      return h + `</section>`;
    }

    const update = c.view(host, () => {
      const gate = c.sectionGate();
      if (gate) return gate;
      const d = data(), dev = d.devices.find((x) => x.id === st.device) || null, cautions = R.mcs.cautionLines(d), again = R.mcs.footerCautions(d);
      let h = `<div class="r-stack"><p class="r-lede">Pick the device: a few questions to run through, with the numbers behind each.</p>`;
      h += `<section class="r-sec"><div class="r-sechead"><h3>Which device?</h3></div>${chips('device', d.devices.map((x) => [x.id, x.name]), st.device, 'Device')}${cautions.length ? `<div class="r-cautions">${cautions.map(caution).join('')}</div>` : ''}</section>`;
      if (dev) h += card(dev, d);
      if (R.mcs.footerHasContent(d) || again.length) h += `<footer class="r-footer">${again.map((t) => `<p class="r-foot">• ${esc(t)}</p>`).join('')}${d.legend ? `<p class="r-foot">${esc(d.legend)}</p>` : ''}${sourceChips(dev ? R.sourcesFor(d, dev.sources) : d.sources)}</footer>`;
      return h + `</div>`;
    }, {
      device(el) { st.device = el.dataset.v; st.open = new Set(); },
      question(el) { c.toggleIn(st.open, Number(el.dataset.k)); },
      table() { st.table = !st.table; },
    });
    c.whenBundle(update);
  }

  // ---------- TEE Companion ----------
  function mountTee(host, c) {
    const { R, I, esc, eyebrow, chips, seg, infoBtn, infoBox, evTag, sourceChips, ghostLink } = c, st = teeKept || freshTee();
    teeKept = null;
    const data = () => c.bundle().tee;
    const key = (item) => `${st.surgery}:${st.post}:${item}`;

    function checklist(d) {
      const list = R.tee.items(d, st.surgery, st.post ? 'post' : 'pre'), done = list.filter((i) => st.checked.has(key(i))).length;
      return `<section class="r-sec"><div class="r-sechead">${eyebrow(st.post ? 'Check and report after bypass' : 'Check and report before bypass')}<span class="${done === list.length ? 'ok' : ''}">${done} of ${list.length}</span></div><div class="r-card flush r-ticks">${list.map((item) => {
        const on = st.checked.has(key(item));
        return `<button type="button" class="r-tick" role="checkbox" aria-checked="${on}" data-a="check" data-k="${esc(item)}"><i aria-hidden="true">${on ? I.check : ''}</i><span>${esc(item)}</span>${(d.required || []).includes(item) && !on ? evTag('Required') : ''}</button>`;
      }).join('')}</div></section>`;
    }

    function changes(d) {
      const names = d.flags.map((f) => f[0]).filter((n) => st.found.has(n));
      return `<section class="r-sec"><div class="r-sechead"><h3>What changed from before bypass?</h3>${infoBtn(st.info, 'changes', 'About these findings')}</div>${infoBox(st.info, 'changes', ['Tap a finding to mark it: anything marked belongs in the report and with the surgeon.'])}<div class="r-card flush r-ticks">${d.flags.map((f) => {
        const on = st.found.has(f[0]);
        return `<button type="button" class="r-tick flag" role="checkbox" aria-checked="${on}" data-a="flag" data-k="${esc(f[0])}"><i aria-hidden="true">${on ? '!' : ''}</i><span><strong>${esc(f[0])}</strong>${f[1] ? `<small>${esc(f[1])}</small>` : ''}</span></button>`;
      }).join('')}</div>${names.length ? `<p class="r-tell">Tell the surgeon: ${esc(names.join(', '))}.</p>` : ''}</section>`;
    }

    function views(d) {
      const list = d.views.filter((v) => !st.basic || v.basic);
      return `<div class="r-panel" data-key="tee-views"><div class="r-sechead"><h3>TEE Views</h3><button type="button" class="r-link" data-a="views">Done</button></div>${seg('basic', [['0', 'Comprehensive (28)'], ['1', 'Basic (11)']], st.basic ? '1' : '0', 'Set of views')}${st.basic ? `<p class="r-basic">${esc(d.basicNote)}</p>` : ''}<div class="r-card flush r-views">${list.map((v) => `<div class="vr"><span class="vn">${v.n}</span><span class="vt"><strong>${esc(v.name)}</strong><small>${esc(v.level + (v.depth ? ' · ' + v.depth : ''))}</small></span><span class="va">${esc(v.angle)}${v.basic && !st.basic ? evTag('Basic') : ''}</span></div>`).join('')}</div><p class="r-small">${esc(d.viewsNote)}</p>${sourceChips(d.sources.filter((s) => s.id === 'hahn2013' || s.id === 'reeves2013'))}</div>`;
    }

    function practice(d) {
      return `<div class="r-panel" data-key="tee-practice"><div class="r-sechead"><h3>TEE Practice</h3><button type="button" class="r-link" data-a="practice">Done</button></div><p class="r-small">Tap a question to see the answer.</p><div class="r-card flush r-qlist">${d.practice.map((p, i) => {
        const open = st.shown.has(i);
        return `<button type="button" class="r-qa" data-a="answer" data-k="${i}" aria-expanded="${open}"><span class="qn">${i + 1}</span><span class="qt"><strong>${esc(p.q)}</strong>${open ? `<span class="ans">${esc(p.a)}</span><small>${esc(p.source)}</small>` : ''}</span><span class="qc">${I.chevD}</span></button>`;
      }).join('')}</div></div>`;
    }

    const update = c.view(host, () => {
      const gate = c.sectionGate();
      if (gate) return gate;
      const d = data(), guideline = url(d.sources, 'hahn2013');
      let h = `<div class="r-stack"><p class="r-lede">Pick the surgery and the phase: what to check and report, and after bypass, what to compare with before.</p>`;
      h += `<section class="r-sec"><div class="r-sechead"><h3>Which surgery?</h3>${st.checked.size || st.found.size ? `<button type="button" class="r-link" data-a="reset">${I.reset} Reset</button>` : ''}</div>${chips('surgery', d.surgeries.filter((s) => s.id !== 'all').map((s) => [s.id, s.name]).concat([['all', 'Other']]), st.surgery, 'Surgery')}${seg('phase', [['0', 'Before bypass'], ['1', 'After bypass']], st.post ? '1' : '0', 'Phase')}</section>`;
      h += checklist(d);
      if (st.surgery === 'avRepair' && d.avRepairNote) h += `<section class="r-sec"><p class="r-small">${esc(d.avRepairNote)}</p>${sourceChips(d.sources.filter((s) => s.id === 'bierbach2010' || s.id === 'lepolain2009'))}</section>`;
      if (st.post) h += changes(d);
      h += `<p class="r-detail">${esc(d.rv)}</p>`;
      if (st.views) h += views(d);
      if (st.practice && (d.practice || []).length) h += practice(d);
      h += `<footer class="r-footer"><div class="r-btns"><button type="button" class="r-ghost" data-a="views" aria-expanded="${st.views}">${I.table}Views</button>${(d.practice || []).length ? `<button type="button" class="r-ghost" data-a="practice" aria-expanded="${st.practice}">${I.info}Practice</button>` : ''}${guideline ? ghostLink(guideline, I.doc, 'Guideline ↗', true) : ''}${ghostLink('#tool-valves', I.valve, 'Valve grading')}${ghostLink('#tool-chamber', I.ruler, 'Chambers')}${ghostLink('#tool-diastolic', I.inflow, 'Diastolic (pre-op TTE)')}</div>`;
      h += `<p class="r-foot">${esc([d.report, d.diastolic, d.basicNote].join(' '))}</p>${sourceChips(d.sources)}</footer>`;
      return h + `</div>`;
    }, {
      surgery(el) { st.surgery = el.dataset.v; },
      phase(el) { st.post = el.dataset.v === '1'; },
      check(el) { c.toggleIn(st.checked, key(el.dataset.k)); },
      flag(el) { c.toggleIn(st.found, el.dataset.k); },
      info(el) { c.toggleIn(st.info, el.dataset.k); },
      basic(el) { st.basic = el.dataset.v === '1'; },
      answer(el) { c.toggleIn(st.shown, Number(el.dataset.k)); },
      views() { st.views = !st.views; if (st.views) reveal('tee-views'); },
      practice() { st.practice = !st.practice; if (st.practice) reveal('tee-practice'); },
      reset() { st.checked = new Set(); st.found = new Set(); },
    });
    /** The panel opens above the buttons that open it: bring its top into view. */
    function reveal(k) { requestAnimationFrame(() => { const p = host.querySelector(`[data-key="${k}"]`); if (p) p.scrollIntoView({ block: 'start' }); }); }
    c.whenBundle(update);
    return () => { teeKept = ['#tool-tee', '#tool-valves', '#tool-chamber', '#tool-diastolic'].includes(location.hash) ? st : null; };
  }

  window.PSCardiac = { mountMcs, mountTee };
})();
