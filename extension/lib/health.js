// Starea unei parole, ca în aplicație: 🔴 compromisă (apare în scurgeri de
// date publice), 🟡 slabă sau folosită și la alt cont, 🟢 în regulă.
//
// Verificarea scurgerilor folosește Have I Been Pwned prin „k-anonimitate”:
// pleacă doar primele 5 caractere din amprenta SHA-1 a parolei, nu parola.

const COMMON = [
  'parola', 'password', 'qwerty', 'azerty', '123456', 'abc123',
  'iloveyou', 'admin', 'welcome', 'romania',
];

/// Aceeași regulă ca în aplicație (passwordStrength = weak).
export function isWeak(p) {
  if (!p) return true;
  const lower = p.toLowerCase();
  const obvious =
    COMMON.some((c) => lower.includes(c)) || /(.)\1{3,}/.test(p) || /^\d+$/.test(p);
  return p.length < 8 || obvious;
}

/// „Foarte bună” din aplicație (passwordStrength = strong): ca una generată.
export function isStrong(p) {
  if (!p || isWeak(p) || p.length < 15) return false;
  const classes = [/[a-z]/, /[A-Z]/, /\d/, /[^a-zA-Z\d]/].filter((r) => r.test(p)).length;
  return classes === 4;
}

/// Aceeași parolă pe mai multe conturi nu e problemă dacă e complexă și
/// FIECARE cont are 2FA cu autentificator (ca în aplicație).
export function sharedPasswordIsSafe(group) {
  return (
    group.length > 0 &&
    isStrong(group[0].password) &&
    group.every((i) => !!(i.totp || '').trim())
  );
}

export async function sha1Hex(text) {
  const d = await crypto.subtle.digest('SHA-1', new TextEncoder().encode(text));
  return [...new Uint8Array(d)].map((b) => b.toString(16).padStart(2, '0')).join('').toUpperCase();
}

/// true = apare în scurgeri; null = nu s-a putut verifica.
export async function pwned(hash) {
  try {
    const r = await fetch(`https://api.pwnedpasswords.com/range/${hash.slice(0, 5)}`, {
      headers: { 'Add-Padding': 'true' },
    });
    if (!r.ok) return null;
    const rest = hash.slice(5);
    for (const line of (await r.text()).split('\n')) {
      const [suffix, count] = line.trim().split(':');
      if (suffix === rest) return Number(count) > 0;
    }
    return false;
  } catch {
    return null;
  }
}

/// Ce conturi compromise sunt NOI față de cele deja anunțate. [hashes]: id →
/// amprentă; o parolă încă neverificată își păstrează starea de dinainte.
export function newCompromised(list, hashes, breaches, alerted) {
  const known = new Set(alerted);
  const bad = list.filter((i) => breaches[hashes.get(i.id)] === true);
  const unchecked = list.filter(
    (i) => !(hashes.get(i.id) in breaches) && known.has(i.id),
  );
  return {
    fresh: bad.filter((i) => !known.has(i.id)),
    alerted: [...bad, ...unchecked].map((i) => i.id),
  };
}

/// 'red' | 'yellow' | 'green' pentru fiecare parolă dintr-o listă.
export function healthOf(item, reuseCount, breaches, hash) {
  if (!item.password) return '';
  // „Ignoră” din aplicație: nu mai e semnalat ca problemă
  if (item.ignoreHealth) return 'ignored';
  if (hash && breaches[hash] === true) return 'red';
  if (isWeak(item.password) || (reuseCount.get(item.password) ?? 0) > 1) return 'yellow';
  return 'green';
}
