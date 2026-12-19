import assert from 'node:assert/strict';
import { generatedTargets } from '../lib/targets.js';

const logins = [{ id: 'a' }, { id: 'b' }];
const ids = (o) => generatedTargets({ logins, ...o }).map((i) => i.id);

// utilizator cunoscut: doar contul lui
assert.deepEqual(ids({ existing: logins[1], username: 'b' }), ['b']);
// adresă nouă (încă fără cont): cont nou, nu la cele vechi
assert.deepEqual(ids({ username: 'nou@gmail.com' }), []);
// pagină de înregistrare fără email vizibil: tot cont nou
assert.deepEqual(ids({ username: '', signup: true }), []);
// schimbare de parolă fără email: rămâne la toate conturile site-ului
assert.deepEqual(ids({ username: '' }), ['a', 'b']);
