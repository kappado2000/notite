// Alegerea căsuțelor în care se scrie parola generată (din content.js).
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const src = readFileSync(new URL('../content.js', import.meta.url), 'utf8')
  .replaceAll('\r\n', '\n');
const cut = (start, end) => {
  const a = src.indexOf(start);
  const b = src.indexOf(end, a);
  assert.ok(a >= 0 && b > a, start);
  return src.slice(a, b);
};
const generatorTargets = new Function(
  `const hints = (el) => (el.name + ' ' + (el.autocomplete || '')).toLowerCase();
   ${cut('const isNewPassword =', '/// Căsuțele în care merge')}
   ${cut('function generatorTargets', 'const passwordFields =')}
   return generatorTargets;`,
)();

const field = (name, extra = {}) => ({ name, value: '', autocomplete: '', ...extra });
const names = (list) => generatorTargets(list).map((f) => f.name);

// doar confirmarea e recunoscută (cazul raportat)
assert.deepEqual(names([field('password'), field('confirm_password')]), ['password', 'confirm_password']);
assert.deepEqual(
  names([field('parola_actuala'), field('password'), field('confirma parola')]),
  ['password', 'confirma parola'],
);
assert.deepEqual(names([field('p1'), field('p2'), field('confirm')]), ['p2', 'confirm']);
assert.deepEqual(names([field('p1'), field('p2'), field('p3')]), ['p2', 'p3']);
assert.deepEqual(names([field('current'), field('new'), field('confirm new')]), ['new', 'confirm new']);
assert.deepEqual(names([field('x', { value: 'veche' }), field('new_password')]), ['new_password']);
assert.deepEqual(names([field('password')]), ['password']);
console.log('ok');
