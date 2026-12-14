import assert from 'node:assert/strict';
import { newCompromised } from '../lib/health.js';

const list = [{ id: 'a' }, { id: 'b' }, { id: 'c' }];
const hashes = new Map([['a', 'h1'], ['b', 'h2'], ['c', 'h3']]);

// prima dată: toate cele compromise sunt noi
let r = newCompromised(list, hashes, { h1: true, h2: false, h3: true }, []);
assert.deepEqual(r.fresh.map((i) => i.id), ['a', 'c']);
// a doua oară nu mai anunță
r = newCompromised(list, hashes, { h1: true, h2: false, h3: true }, r.alerted);
assert.equal(r.fresh.length, 0);
// neverificat (fără internet): rămâne anunțat
r = newCompromised(list, hashes, { h1: true }, ['a', 'c']);
assert.deepEqual(r.alerted, ['a', 'c']);
// parola schimbată (curată): iese din listă, iar dacă se compromite, se anunță iar
r = newCompromised(list, hashes, { h1: false, h3: true }, ['a', 'c']);
assert.deepEqual(r.alerted, ['c']);
console.log('ok');
