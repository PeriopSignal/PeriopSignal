// node tools/test_account_sync.js: the website's sync rules against the cases the app's tests read too.
const assert = require('assert'), path = require('path');
const S = require(path.join(__dirname, '../src/account.js')), C = require('./account-sync-cases.json');
let n = 0;
const eq = (a, b, name) => { assert.deepStrictEqual(a, b, name); n++; };
for (const c of C.stamp) eq(S.stamp(c.known, c.here, C.now), c.out, c.name);
for (const c of C.merge) { eq(S.merge(c.a, c.b, C.now), c.out, c.name); eq(S.merge(c.b, c.a, C.now), c.out, c.name + ' (either way round)'); }
for (const c of C.join) eq(S.join(c.remote, c.here, C.now), c.out, c.name);
for (const c of C.during) eq(S.during(c.items, c.before, c.after, C.now), c.out, c.name);
for (const [site, app] of C.keys) { eq(S.toApp(site), app, site); eq(S.toSite(app), site, app); }
eq(S.clean({ 's:a': [1, 5], 's:b': ['x', 5], 'z:q': [1, 5], 'n:a': [3, 5], 'n:b': ['t', 5], 'r:c': 1 }), { 's:a': [1, 5], 'n:b': ['t', 5] }, 'only well-formed items');
eq(S.clean([1]), {}, 'a list is not a set of items');
console.log(n + ' passed');
