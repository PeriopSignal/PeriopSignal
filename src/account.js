/* Sign-in and sync (1.14): saved papers, read marks, starred tools and paper notes follow the reader between this site and
   the app. Nothing about a patient is part of it. Off, with no button and no request to anyone, until reference.json's
   "account" section is filled in (docs/ACCOUNTS.md). The app does the same in ios/Shared/AccountSync.swift; both pass the
   cases in tools/account-sync-cases.json. */
(function (root) {
  'use strict';
  // An item is "<kind>:<id>" → [value, time]. Kinds: s saved, r read, f starred tool (1 or 0), n paper note (text or "").
  const KEEP_REMOVED = 180 * 86400000;
  const none = (k) => (k[0] === 'n' ? '' : 0);
  const newer = (a, b) => (a[1] !== b[1] ? a[1] > b[1] : String(a[0]) >= String(b[0]));

  /** What changed here since the last sync gets the time `now`; what is gone is kept as removed. */
  function stamp(known, here, now) {
    const out = Object.assign({}, known);
    for (const k of Object.keys(here)) if (!out[k] || out[k][0] !== here[k]) out[k] = [here[k], now];
    for (const k of Object.keys(out)) if (!(k in here) && out[k][0]) out[k] = [none(k), now];
    return out;
  }
  /** The later of the two for each item. */
  function merge(a, b, now) {
    const out = {};
    for (const k of new Set([...Object.keys(a), ...Object.keys(b)])) {
      const v = !a[k] ? b[k] : !b[k] ? a[k] : newer(a[k], b[k]) ? a[k] : b[k];
      if (v[0] || now - v[1] < KEEP_REMOVED) out[k] = v;
    }
    return out;
  }
  /** The first sync of a device: nothing on either side is lost; two different notes on a paper are both kept. */
  function join(remote, here, now) {
    const out = Object.assign({}, remote);
    for (const k of Object.keys(here)) {
      const r = out[k];
      if (!r || !r[0]) out[k] = [here[k], now];
      else if (k[0] === 'n' && r[0] !== here[k] && !r[0].split(' · ').includes(here[k])) out[k] = [(r[0] + ' · ' + here[k]).slice(0, 280), now];
    }
    return out;
  }
  function present(items) { const o = {}; for (const k of Object.keys(items)) if (items[k][0]) o[k] = items[k][0]; return o; }
  /** Only well-formed items are taken from the server. */
  function clean(x) {
    const o = {};
    if (x && typeof x === 'object' && !Array.isArray(x)) for (const k of Object.keys(x)) {
      const v = x[k];
      if (!/^[srfn]:.{1,200}$/.test(k) || !Array.isArray(v) || typeof v[1] !== 'number') continue;
      if (k[0] === 'n' ? typeof v[0] === 'string' : v[0] === 0 || v[0] === 1) o[k] = [v[0], v[1]];
    }
    return o;
  }

  // The site's name for a tool → the app's.
  const SCORES = ['rcri', 'ariscat', 'stopbang', 'apfel', 'aldrete'];
  function toApp(id) {
    if (id.startsWith('card-')) return 'quickref:' + id.slice(5);
    const t = id.replace(/^tool-/, '');
    return SCORES.includes(t) ? 'score:' + t : t;
  }
  const toSite = (k) => (k.startsWith('quickref:') ? 'card-' + k.slice(9) : 'tool-' + k.replace(/^score:/, ''));

  /** What was changed here while a sync was under way, put on top of its result. */
  function during(items, before, after, now) {
    const known = {}; for (const k of Object.keys(before)) known[k] = [before[k], 0];
    const s = stamp(known, after, now), out = Object.assign({}, items);
    for (const k of Object.keys(s)) if (s[k][1] === now) out[k] = s[k];
    return out;
  }

  const Sync = { stamp, merge, join, present, clean, during, toApp, toSite };
  if (typeof module !== 'undefined' && module.exports) { module.exports = Sync; return; }

  const F = root.PSFeed, C = (root.PSConfig || {}).account;
  if (!F || !C || !C.apiKey || !C.projectId || !C.authDomain) return;
  const LS = F.LS, SDK = 'https://www.gstatic.com/firebasejs/13.5.1/';
  const btn = document.querySelector('#btn-account');
  let auth = null, lib = null, user = null, busy = false, again = false, last = '';

  async function load() {
    if (auth) return auth;
    const [app, a] = await Promise.all([import(SDK + 'firebase-app.js'), import(SDK + 'firebase-auth.js')]);
    lib = a;
    auth = a.getAuth(app.initializeApp({ apiKey: C.apiKey, authDomain: C.authDomain, projectId: C.projectId }));
    a.onAuthStateChanged(auth, (u) => { user = u; paint(); if (u) sync(); });
    return auth;
  }

  // ---------- this browser's lists ----------
  function here() {
    const o = {};
    F.savedIds().forEach((i) => { o['s:' + i] = 1; });
    F.readIds().forEach((i) => { o['r:' + i] = 1; });
    LS.get('ps.ref.favorites', []).forEach((i) => { o['f:' + toApp(i)] = 1; });
    const n = LS.get('ps.paperNotes', {}); Object.keys(n).forEach((i) => { o['n:' + i] = n[i]; });
    return o;
  }
  function put(items) {
    const p = present(items), of = (c) => Object.keys(p).filter((k) => k[0] === c);
    F.setSaved(of('s').map((k) => k.slice(2)));
    F.setRead(of('r').map((k) => k.slice(2)));
    const fav = of('f').sort((a, b) => items[a][1] - items[b][1]).map((k) => toSite(k.slice(2)));
    const now = LS.get('ps.ref.favorites', []), kept = now.filter((i) => fav.includes(i));
    F.setFavorites(kept.concat(fav.filter((i) => !kept.includes(i))));
    const n = {}; of('n').forEach((k) => { n[k.slice(2)] = p[k]; }); F.setNotes(n);
  }

  // ---------- one document per reader ----------
  const doc = () => `https://firestore.googleapis.com/v1/projects/${encodeURIComponent(C.projectId)}/databases/(default)/documents/users/${encodeURIComponent(user.uid)}`;
  async function call(url, opt) {
    const r = await fetch(url, Object.assign({}, opt, { headers: { Authorization: 'Bearer ' + await user.getIdToken(), 'Content-Type': 'application/json' } }));
    if (r.status === 404 && !(opt && opt.method)) return null;
    if (!r.ok) { const e = new Error('HTTP ' + r.status); e.status = r.status; throw e; }
    return r.status === 204 ? null : r.json();
  }
  async function pass() {
    const d = await call(doc());
    let remote = {};
    try { remote = clean(JSON.parse(d.fields.items.stringValue)); } catch (e) {}
    const k = LS.get('ps.sync.known', null), now = Date.now(), before = here();
    let mine = k && k.uid === user.uid ? merge(stamp(k.items, before, now), remote, now) : join(remote, before, now);
    if (JSON.stringify(present(mine)) !== JSON.stringify(present(remote)) || Object.keys(mine).some((x) => !remote[x] || remote[x][1] !== mine[x][1])) {
      const pre = d ? 'currentDocument.updateTime=' + encodeURIComponent(d.updateTime) : 'currentDocument.exists=false';
      await call(doc() + '?' + pre, { method: 'PATCH', body: JSON.stringify({ fields: { items: { stringValue: JSON.stringify(mine) } } }) });
    }
    const after = here();
    LS.set('ps.sync.known', { uid: user.uid, items: mine });
    if (JSON.stringify(after) !== JSON.stringify(before)) { mine = during(mine, before, after, Date.now()); again = true; }
    put(mine);
  }
  async function sync() {
    if (!user) return;
    if (busy) { again = true; return; }
    busy = true;
    try {
      // Another device wrote in between: read again and add this one's changes to it.
      for (let i = 0; ; i++) { try { await pass(); break; } catch (e) { if (i < 2 && (e.status === 409 || e.status === 400 || e.status === 412)) continue; throw e; } }
      last = 'Up to date';
    } catch (e) { last = 'Could not sync just now. It will try again.'; }
    busy = false; paint();
    if (again) { again = false; sync(); }
  }
  let timer; const soon = () => { clearTimeout(timer); timer = setTimeout(sync, 2500); };

  // ---------- the panel ----------
  const MARK = {
    apple: '<svg viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><path d="M16.4 12.6c0-2.3 1.9-3.4 2-3.5-1.1-1.6-2.8-1.8-3.4-1.8-1.4-.1-2.8.9-3.5.9s-1.8-.8-3-.8c-1.5 0-3 .9-3.8 2.3-1.6 2.8-.4 7 1.2 9.3.8 1.1 1.7 2.4 2.9 2.3 1.2 0 1.6-.7 3-.7s1.8.7 3 .7c1.3 0 2-1.1 2.8-2.2.9-1.3 1.3-2.5 1.3-2.6-.1 0-2.5-.9-2.5-3.9zM14.1 5.8c.6-.8 1.1-1.9 1-3-.9 0-2.1.6-2.7 1.4-.6.7-1.1 1.8-1 2.9 1 .1 2.1-.5 2.7-1.3z"/></svg>',
    google: '<svg viewBox="0 0 24 24" aria-hidden="true"><path fill="#4285F4" d="M22.5 12.2c0-.7-.1-1.4-.2-2.1H12v4h5.9a5 5 0 0 1-2.2 3.3v2.7h3.5c2.1-1.9 3.3-4.7 3.3-7.9z"/><path fill="#34A853" d="M12 23c3 0 5.4-1 7.2-2.7l-3.5-2.7c-1 .7-2.2 1-3.7 1-2.9 0-5.3-1.9-6.2-4.5H2.2v2.8A11 11 0 0 0 12 23z"/><path fill="#FBBC05" d="M5.8 14.1a6.6 6.6 0 0 1 0-4.2V7.1H2.2a11 11 0 0 0 0 9.8z"/><path fill="#EA4335" d="M12 5.4c1.6 0 3.1.6 4.2 1.6l3.1-3.1A11 11 0 0 0 2.2 7.1l3.6 2.8C6.7 7.3 9.1 5.4 12 5.4z"/></svg>',
  };
  function paint() {
    btn.hidden = false;
    btn.setAttribute('aria-pressed', String(!!user));
    const el = document.querySelector('#account'); if (!el) return;
    if (user) {
      const by = (user.providerData[0] || {}).providerId === 'apple.com' ? 'Apple' : 'Google';
      el.innerHTML = `<p>Signed in with ${by}. Saved papers, notes, read marks and starred tools match the app.</p><p class="authors-basis" role="status">${F.esc(last)}</p>
        <div class="sheet-actions"><button class="btn" data-acc="sync">Sync now</button><button class="btn" data-acc="out">Sign out</button><button class="btn" data-acc="delete">Delete account</button></div>`;
    } else {
      el.innerHTML = `<p>Your saved papers, notes, read marks and starred tools, on this site and in the app. Use the same button on both.</p>
        <div class="acc-btns">${C.appleSignIn ? `<button class="btn acc apple" data-acc="apple.com">${MARK.apple} Sign in with Apple</button>` : ''}<button class="btn acc" data-acc="google.com">${MARK.google} Sign in with Google</button></div>
        <p class="authors-basis" role="status">${F.esc(last)}</p>`;
    }
  }
  function open() {
    F.openPanel('Account', `<h2 id="sheet-title">Your account</h2><div class="about" id="account"></div><p class="note">Patients you enter in the app stay on your phone. They are never part of this account.</p>`);
    paint(); load().catch(() => { last = 'Sign-in could not load. Check your connection.'; paint(); });
  }
  const provider = (id) => (id === 'apple.com' ? new lib.OAuthProvider(id) : new lib.GoogleAuthProvider());
  function say(e) {
    const c = (e && e.code) || '';
    if (/popup-closed|cancelled-popup|user-cancelled/.test(c)) return '';
    if (/popup-blocked/.test(c)) return 'The browser blocked the sign-in window. Allow pop-ups for this site and try again.';
    if (/account-exists/.test(c)) return 'You first signed in with the other button. Use that one.';
    return 'That did not work. Try again in a moment.';
  }
  document.addEventListener('click', async (e) => {
    const b = e.target.closest('[data-acc]'); if (!b) return;
    const a = b.dataset.acc;
    if (a === 'sync') { sync(); return; }
    // The window has to open in the click itself, so the library is loaded when the panel opens.
    if (!auth) { last = 'Still loading. Try again.'; paint(); return; }
    try {
      if (a === 'out') { await lib.signOut(auth); LS.set('ps.sync.known', null); last = ''; }
      else if (a === 'delete') {
        if (!root.confirm('Delete your account and everything synced to it? What is in this browser and on your phone stays there.')) return;
        await lib.reauthenticateWithPopup(user, provider((user.providerData[0] || {}).providerId));
        await call(doc(), { method: 'DELETE' });
        await user.delete(); LS.set('ps.sync.known', null); last = 'Account deleted.';
      } else { last = ''; await lib.signInWithPopup(auth, provider(a)); }
    } catch (err) { last = say(err); }
    paint();
  });
  btn.addEventListener('click', open);
  F.onChange(soon);
  document.addEventListener('visibilitychange', () => { if (document.visibilityState === 'visible') sync(); });
  paint();
  // Signed in here before: the library is only fetched then, or when the panel opens.
  if (LS.get('ps.sync.known', null)) load().catch(() => {});
})(typeof window === 'undefined' ? globalThis : window);
