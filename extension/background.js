// Partea centrală a extensiei: conectarea, seiful deblocat, salvarea și
// furnizarea parolelor.
//
// Siguranță:
// - cheia de date și parolele decriptate stau DOAR în chrome.storage.session
//   (în memorie, șterse la închiderea browserului) și sunt accesibile doar
//   paginilor extensiei, nu și paginilor web;
// - seiful rămâne deschis până la închiderea browserului; opțional se
//   blochează singur după N minute fără folosire (Setări);
// - pe disc rămâne doar conectarea la cont (uid + jetonul de reîmprospătare,
//   ca aplicația de pe telefon), ca după repornirea browserului să ceară
//   doar parola Notițe; fără parolă nu se poate decripta nimic;
// - o pagină web primește o parolă doar pentru propriul ei site, doar în
//   cadrul principal și doar prin HTTPS (sau localhost);
// - nimic din toate acestea nu ajunge în cloud necriptat.

import { generatedTargets } from './lib/targets.js';
import {
  unwrapDataKey,
  importDataKey,
  decryptMap,
  encryptMap,
  b64encode,
  b64decode,
  uuid,
} from './lib/crypto.js';
import * as fb from './lib/firebase.js';
import {
  matches,
  siteTitle,
  hostOf,
  baseDomain,
  accountSite,
  ownTitle,
} from './lib/domain.js';
import { totpCode as rawTotpCode } from './lib/totp.js';

// --------------------------------------------- ora exactă (coduri 2FA)
// Codurile 2FA depind de oră: dacă ceasul calculatorului e decalat (ex. cu
// un minut), codurile ies greșite și site-urile le resping. Aflăm ora
// serverului Google (Firestore, la care vorbim oricum) și o folosim.
const SKEW_TTL = 30 * 60 * 1000;

async function clockSkew() {
  const { skew = 0, skewAt = 0 } = await chrome.storage.session.get(['skew', 'skewAt']);
  if (Date.now() - skewAt < SKEW_TTL) return skew;
  try {
    const t0 = Date.now();
    const r = await fetch('https://firestore.googleapis.com/', { method: 'HEAD', cache: 'no-store' });
    const t1 = Date.now();
    const server = Date.parse(r.headers.get('date') || '');
    if (!Number.isFinite(server)) return skew;
    // ora serverului are secunde întregi: +500 ms = mijlocul secundei
    const s = server + 500 - (t0 + t1) / 2;
    const value = Math.abs(s) < 1500 ? 0 : Math.round(s);
    await chrome.storage.session.set({ skew: value, skewAt: Date.now() });
    return value;
  } catch {
    return skew;
  }
}

/// Codul 2FA după ora exactă (corectată cu decalajul ceasului).
async function totpCode(text) {
  return rawTotpCode(text, Date.now() + (await clockSkew()));
}
import { newCompromised, healthOf, sha1Hex, pwned, isWeak, isStrong, sharedPasswordIsSafe } from './lib/health.js';

/// Blocare automată după atâtea minute fără folosire; 0 = niciodată
/// (doar la închiderea browserului).
/// -1 = rămâne deblocat și după repornirea browserului (cheia ținută pe
/// acest calculator, în profilul Chrome); 0 = până se închide browserul.
const LOCK_CHOICES = [-1, 0, 15, 60, 240];
const KEEP_UNLOCKED = -1;

async function lockAfterMs() {
  const { lockMinutes = KEEP_UNLOCKED } = await L.get('lockMinutes');
  return lockMinutes > 0 ? lockMinutes * 60 * 1000 : Infinity;
}
const CLIPBOARD_CLEAR_MS = 30 * 1000;
const LOGIN_TYPES = new Set(['login', 'subscription']);
/// Ce decriptează extensia: conturile (completare) + cardurile, conturile
/// bancare și Wi-Fi (copiere; cardurile și la plăți). Actele și notele
/// securizate rămân doar în aplicație.
const VAULT_TYPES = new Set([...LOGIN_TYPES, 'card', 'bank', 'wifi']);
/// Versiunea copiei din memorie: alta = recitire completă (ex. după ce au
/// intrat cardurile în extensie).
const ITEMS_VER = 2;

/// Procesatorii de plăți care primesc cardul în ferestre încorporate
/// (Stripe, Adyen…): acolo extensia completează DOAR carduri.
const PAYMENT_HOSTS = [
  'stripe.com', 'stripecdn.com', 'adyen.com', 'adyenpayments.com',
  'braintreegateway.com', 'braintree-api.com', 'checkout.com',
  'payu.ro', 'payu.com', 'secure.payu.ro', 'netopia-payments.com',
  'mobilpay.ro', 'euplatesc.ro', 'paypal.com', 'paypalobjects.com',
  'worldpay.com', 'globalpay.com', 'mollie.com', 'klarna.com',
  'squareup.com', 'paddle.com', 'recurly.com', 'chargebee.com',
  'bt.ro', 'libra.ro', 'ing.ro', 'raiffeisen.ro', 'twispay.com',
  'gpwebpay.com', 'payten.com', 'revolut.com',
];
function isPaymentHost(url) {
  let h = '';
  try {
    h = new URL(url).hostname;
  } catch {
    return false;
  }
  return PAYMENT_HOSTS.some((p) => h === p || h.endsWith(`.${p}`));
}

chrome.storage.session.setAccessLevel?.({
  accessLevel: 'TRUSTED_CONTEXTS',
});

// ------------------------------------------------------------- stare

const S = chrome.storage.session;
const L = chrome.storage.local;

async function getS(...keys) {
  return S.get(keys);
}

async function touch() {
  await S.set({ lastUsed: Date.now() });
}

async function settings() {
  const {
    email = '',
    autoSave = false,
    lockMinutes = KEEP_UNLOCKED,
  } = await L.get(['email', 'autoSave', 'lockMinutes']);
  return { email, autoSave, lockMinutes };
}

/// Conectarea ținută minte pe disc: doar uid și jetonul de reîmprospătare.
async function savedAccount() {
  const { account } = await L.get('account');
  return account?.uid && account?.refreshToken ? account : null;
}

async function rememberAccount(session) {
  await L.set({
    account: { uid: session.uid, refreshToken: session.refreshToken },
  });
}

async function authSession({ force = false } = {}) {
  let { session } = await getS('session');
  if (!session) {
    const account = await savedAccount();
    if (!account) throw new fb.AuthError('Nu ești conectat.');
    session = { ...account, idToken: '', expiresAt: 0 };
  }
  if (force || Date.now() > session.expiresAt) {
    try {
      session = await fb.refresh(session);
    } catch (e) {
      // jeton revocat (parolă schimbată, 2FA resetat…): conectare de la zero
      if (e instanceof fb.AuthError) {
        await S.remove('session');
        await L.remove('account');
      }
      throw e;
    }
    await S.set({ session });
    await rememberAccount(session);
  }
  return session;
}

/// „Rămâne deblocat pe acest calculator”: după repornirea browserului
/// cheia se ia din profilul Chrome, fără parolă.
async function restoreKey() {
  const { dataKey: k } = await getS('dataKey');
  if (k) return;
  const { lockMinutes = KEEP_UNLOCKED, savedKey } = await L.get([
    'lockMinutes',
    'savedKey',
  ]);
  if (lockMinutes !== KEEP_UNLOCKED || !savedKey) return;
  await S.set({ dataKey: savedKey, lastUsed: Date.now() });
  await updateBadge();
}

async function dataKey() {
  await restoreKey();
  const { dataKey: k, lastUsed = 0 } = await getS('dataKey', 'lastUsed');
  if (!k) return null;
  if (Date.now() - lastUsed > (await lockAfterMs())) {
    await lock();
    return null;
  }
  return importDataKey(b64decode(k));
}

async function lock() {
  await S.remove(['dataKey', 'items']);
  // blocat de tine: la repornire se cere iar parola
  await L.remove('savedKey');
  await updateBadge();
}

async function status() {
  await restoreKey();
  const { session, dataKey: k, lastUsed = 0 } = await getS(
    'session',
    'dataKey',
    'lastUsed',
  );
  const unlocked = !!k && Date.now() - lastUsed <= (await lockAfterMs());
  if (k && !unlocked) await lock();
  const { email, autoSave, lockMinutes } = await settings();
  const pending = await pendingLogin();
  return {
    loggedIn: !!session || !!(await savedAccount()),
    unlocked,
    email,
    autoSave,
    lockMinutes,
    awaitingCode: pending ? pending.email : null,
  };
}

/// Conectare oprită la codul 2FA. Pe iPhone fereastra extensiei se închide
/// cât copiezi codul din aplicația de autentificare, așa că ținem minte (doar
/// în memorie, max. 3 minute) emailul și parola până vine codul.
const PENDING_LOGIN_MS = 3 * 60 * 1000;

async function pendingLogin() {
  const { pendingLogin: p } = await getS('pendingLogin');
  if (!p) return null;
  if (Date.now() - p.at > PENDING_LOGIN_MS) {
    await S.remove('pendingLogin');
    return null;
  }
  return p;
}

async function updateBadge() {
  const { dataKey: k, pending = [] } = await getS('dataKey', 'pending');
  const text = pending.length ? String(pending.length) : k ? '' : '🔒';
  await chrome.action.setBadgeText({ text: pending.length ? text : '' });
  await chrome.action.setBadgeBackgroundColor({ color: '#3F8F6B' });
  await chrome.action.setTitle({
    title: k ? 'Notițe – Parole (deblocat)' : 'Notițe – Parole (blocat)',
  });
}

// ------------------------------------------- conectare și deblocare

/// Documentul criptat → cont (doar tipurile cu parolă), sau null.
async function openDoc(key, d) {
  if (d.data.deleted || !d.data.enc) return null;
  try {
    const m = await decryptMap(key, d.data.enc, `secrets/${d.id}`);
    return VAULT_TYPES.has(m.type) ? m : null;
  } catch {
    return null; // document stricat sau al altei chei
  }
}

/// Recitire completă (la deblocare, la 6 ore sau după multe schimbări).
async function loadItems(key, session) {
  const changes = await fb.getChanges(session).catch(() => null);
  const docs = await fb.listSecrets(session);
  const items = [];
  for (const d of docs) {
    const m = await openDoc(key, d);
    if (m) items.push(m);
  }
  await S.set({
    items,
    itemsAt: Date.now(),
    itemsVer: ITEMS_VER,
    seenChanges: changes,
    checkedAt: Date.now(),
  });
  return items;
}

/// Cel mult atâtea conturi schimbate citite unul câte unul; peste, recitim tot.
const MAX_DELTA = 50;

async function openVault(password, session) {
  let keys;
  try {
    keys = await fb.getKeysDoc(session);
  } catch (e) {
    if (!/\(401\)/.test(e.message)) throw e;
    // acces expirat/respins: îl reîmprospătăm o dată și reîncercăm
    session = await authSession({ force: true });
    keys = await fb.getKeysDoc(session);
  }
  if (!keys?.password) {
    throw new Error(
      'Contul nu are încă seiful creat. Deschide o dată aplicația Notițe.',
    );
  }
  const bytes = await unwrapDataKey(keys.password, password);
  if (!bytes) {
    throw new Error(
      'Parola nu deschide seiful (a fost schimbată?). Folosește parola din aplicație.',
    );
  }
  await S.set({
    dataKey: b64encode(bytes),
    wrapped: keys.password,
    lastUsed: Date.now(),
  });
  if ((await settings()).lockMinutes === KEEP_UNLOCKED) {
    await L.set({ savedKey: b64encode(bytes) });
  }
  await loadItems(await importDataKey(bytes), session);
  await savePending();
  await updateBadge();
}

async function login(email, password, code) {
  const session = await fb.signIn(email.trim(), password, code);
  await S.set({ session });
  await rememberAccount(session);
  await L.set({ email: email.trim() });
  await openVault(password, session);
}

async function unlock(password) {
  const session = await authSession();
  await openVault(password, session);
}

async function logout() {
  await S.clear();
  await L.remove(['account', 'savedKey']);
  await updateBadge();
}

/// Conturile active: cele din coș (șterse, recuperabile 30 de zile în
/// aplicație) nu se completează și nu apar nicăieri în extensie.
/// Conturile (cu parolă) — completare, salvare, starea parolelor.
async function items(opts) {
  const all = await allItems(opts);
  return all && all.filter((i) => !i.deletedAt && LOGIN_TYPES.has(i.type));
}

/// Cardurile, conturile bancare și Wi-Fi (copiere; cardurile și la plăți).
async function extras(opts) {
  const all = await allItems(opts);
  return all && all.filter((i) => !i.deletedAt && !LOGIN_TYPES.has(i.type));
}

async function allItems({ fresh = false } = {}) {
  const key = await dataKey();
  if (!key) return null;
  // Cota zilnică Firebase (50.000 de citiri): cel mult o dată pe minut
  // citim jurnalul schimbărilor (1 citire) și apoi DOAR conturile schimbate.
  const {
    items = [],
    seenChanges = null,
    checkedAt = 0,
    itemsAt = 0,
    itemsVer = 1,
  } = await getS('items', 'seenChanges', 'checkedAt', 'itemsAt', 'itemsVer');
  const stale = itemsVer !== ITEMS_VER;
  if (!fresh && !stale && Date.now() - checkedAt < 60 * 1000) return items;
  try {
    const session = await authSession();
    // recitire completă la 6 ore (schimbări din versiuni vechi ale
    // aplicației, care nu completează jurnalul) și după o versiune nouă
    // a extensiei care citește și alte tipuri
    if (stale || !seenChanges || Date.now() - itemsAt > 6 * 60 * 60 * 1000) {
      return await loadItems(key, session);
    }
    const now = await fb.getChanges(session);
    const changed = Object.keys(now).filter(
      (id) => now[id] !== seenChanges[id],
    );
    if (!changed.length) {
      await S.set({ checkedAt: Date.now() });
      return items;
    }
    if (changed.length > MAX_DELTA) return await loadItems(key, session);
    const docs = await fb.getSecrets(session, changed);
    const byId = new Map(items.map((i) => [i.id, i]));
    for (const d of docs) {
      const m = await openDoc(key, d);
      if (m) byId.set(d.id, m);
      else byId.delete(d.id);
    }
    const list = [...byId.values()];
    await S.set({ items: list, seenChanges: now, checkedAt: Date.now() });
    return list;
  } catch {
    return items; // fără internet / cotă depășită: ce avem
  }
}

// -------------------------------------------------- salvare și anulare

async function writeItem(key, session, m) {
  await fb.putSecret(session, m.id, await encryptMap(key, m, `secrets/${m.id}`));
  const { items = [] } = await getS('items');
  await S.set({ items: [...items.filter((i) => i.id !== m.id), m] });
  await bumpVersion(session, m.id);
}

/// După o scriere: o notează în jurnal (aplicația și celelalte browsere o
/// află) și în copia noastră, ca să nu o recitim noi înșine.
async function bumpVersion(session, id) {
  const at = await fb.markChanged(session, id).catch(() => 0);
  if (!at) return;
  const { seenChanges } = await getS('seenChanges');
  if (seenChanges) {
    await S.set({ seenChanges: { ...seenChanges, [id]: at } });
  }
}

function newLogin(url, username, password) {
  const now = Date.now();
  let origin = '';
  try {
    origin = new URL(url).origin;
  } catch {}
  return {
    id: uuid(),
    type: 'login',
    title: siteTitle(url),
    url: origin,
    username,
    password,
    totp: '',
    notes: 'Salvat din browser de extensia Notițe.',
    custom: [],
    passwordHistory: [],
    favorite: false,
    createdAt: now,
    updatedAt: now,
    passwordChangedAt: now,
  };
}

/// Contul existent pentru site + utilizator (dacă există).
/// Dubluri (același utilizator pe același site, ex. un import vechi + unul
/// salvat din browser): pe pagină arătăm doar contul cu parola cea mai nouă,
/// ca să nu alegi din greșeală parola veche. Cele mai noi primele.
function newestPerUser(list) {
  const when = (i) => i.passwordChangedAt || i.updatedAt || i.createdAt || 0;
  // o parolă pusă de tine (schimbată sau salvată din browser) bate una doar
  // importată, care are data importului deși poate fi veche
  const mine = (i) =>
    (i.passwordChangedAt || 0) > (i.createdAt || 0) ||
    (i.notes || '').includes('extensia Notițe');
  const newer = (a, b) => mine(a) - mine(b) || when(a) - when(b);
  const user = (i) => (i.username || '').trim().toLowerCase();
  // același utilizator cu nume diferite puse de tine = conturi separate
  const names = new Map();
  for (const i of list) {
    const n = ownTitle(i);
    if (n) names.set(user(i), (names.get(user(i)) ?? new Set()).add(n));
  }
  const best = new Map();
  for (const i of list) {
    const k =
      names.get(user(i))?.size > 1 ? `${user(i)}|${ownTitle(i)}` : user(i);
    const b = best.get(k);
    if (!b || newer(i, b) > 0) best.set(k, i);
  }
  return [...best.values()].sort((a, b) => when(b) - when(a));
}

/// Contul ales de tine pe site (din panoul Notițe sau „Completează”):
/// parola generată / schimbată se salvează PE EL, nu pe alt cont al
/// aceluiași site. Ținut minte 30 de minute, în memorie.
const CHOSEN_MS = 30 * 60 * 1000;

async function choose(url, id) {
  const { chosen = {} } = await getS('chosen');
  chosen[hostOf(url)] = { id, at: Date.now() };
  await S.set({ chosen });
}

/// Codul 2FA se completează singur doar după ce ai pus parola din Notițe
/// pe ACELAȘI site, în ACEEAȘI filă, în ultimele câteva minute.
const AUTO_TOTP_MS = 5 * 60 * 1000;

async function markFilled(tabId, url, id) {
  if (tabId == null) return;
  await S.set({ [`filled_${tabId}`]: { id, base: baseDomain(url), at: Date.now() } });
}

async function chosenFor(url) {
  const { chosen = {} } = await getS('chosen');
  const c = chosen[hostOf(url)];
  return c && Date.now() - c.at < CHOSEN_MS ? c.id : null;
}

async function existingLogin(url, username, { change = false } = {}) {
  const all = (await items()) ?? [];
  const user = (username || '').trim().toLowerCase();
  const site = all.filter((i) => i.type === 'login' && matches(i, url));
  const cid = await chosenFor(url);
  const pick = cid && site.find((i) => i.id === cid);
  if (pick && (!user || (pick.username || '').trim().toLowerCase() === user)) {
    return pick;
  }
  const same = site.filter(
    (i) => (i.username || '').trim().toLowerCase() === user,
  );
  // mai multe (cds.exemplu.ro și exemplu.ro): întâi cel de pe aceeași adresă
  const exact = same.find((i) => hostOf(i.url) === hostOf(url)) ?? same[0];
  if (exact) return exact;
  // formular de schimbare a parolei: utilizatorul nu apare pe pagină
  if (change && site.length === 1) return site[0];
  return undefined;
}

/// Parolă generată de Notițe pe o pagină: o ținem minte ÎNAINTE de
/// trimitere, în contul site-ului (ca „schimbare neterminată” — aplicația o
/// arată și o poate confirma). Nu se mai pierde dacă site-ul se blochează,
/// dai de două ori clic sau închizi fila.
async function rememberGenerated(tabUrl, username, password, signup = false) {
  const key = await dataKey();
  if (!key) return { result: 'locked' };
  const session = await authSession();
  const user = (username || '').trim();
  const old =
    signup && !user
      ? undefined
      : await existingLogin(tabUrl, user, { change: !user });
  // Nu știm sigur contul (mai multe conturi pe site): o ținem minte la
  // TOATE — e doar „neconfirmată”, nu înlocuiește nimic; o confirmi la cel
  // corect. Niciun cont pe site: cont nou cu parola generată.
  const all = (await items()) ?? [];
  let targets = generatedTargets({
    existing: old,
    logins: all.filter((i) => i.type === 'login' && matches(i, tabUrl)),
    username: user,
    signup,
  });
  if (!targets.length && !user && !signup) {
    // același nume de site pe alt domeniu (aliexpress.us ↔ aliexpress.com):
    // doar pentru a ține minte parola, nu pentru completare
    const label = baseDomain(tabUrl).split('.')[0];
    const nameOf = (i) =>
      i.url
        ? baseDomain(i.url).split('.')[0]
        : (i.title || '').toLowerCase().replace(/[^a-z0-9]/g, '');
    targets = all.filter(
      (i) => i.type === 'login' && label.length >= 3 && nameOf(i) === label,
    );
  }
  if (!targets.length) {
    const m = {
      ...newLogin(tabUrl, (username || '').trim(), password),
      pendingPassword: password,
      notes:
        'Parolă generată de extensia Notițe. Dacă site-ul a acceptat-o, ' +
        'confirm-o; altfel șterge contul.',
    };
    await writeItem(key, session, m);
    return { result: 'kept', id: m.id, count: 1 };
  }
  for (const t of targets) {
    if (t.pendingPassword === password) continue;
    await writeItem(key, session, {
      ...t,
      pendingPassword: password,
      updatedAt: Date.now(),
    });
  }
  return { result: 'kept', count: targets.length };
}

/// Parola generată și neconfirmată devine cea actuală (cea veche → istoric).
async function applyPending(id, keep) {
  const key = await dataKey();
  if (!key) return { error: 'Seiful e blocat.' };
  const all = (await items()) ?? [];
  const i = all.find((x) => x.id === id);
  if (!i?.pendingPassword) return { error: 'Nu mai există parola generată.' };
  const now = Date.now();
  const p = i.pendingPassword;
  const updated = keep
    ? {
        ...i,
        password: p,
        pendingPassword: '',
        updatedAt: now,
        passwordChangedAt: now,
        passwordHistory: [
          ...(i.password ? [{ password: i.password, until: now }] : []),
          ...(i.passwordHistory ?? []).filter((h) => h.password !== p),
        ].slice(0, 10),
      }
    : { ...i, pendingPassword: '', updatedAt: now };
  await writeItem(key, await authSession(), updated);
  await dropAsked(p);
  // aceeași parolă ținută minte și la alte conturi ale site-ului: o scoatem
  if (keep) {
    for (const o of all) {
      if (o.id !== id && o.pendingPassword === p) {
        await writeItem(key, await authSession(), {
          ...o,
          pendingPassword: '',
          updatedAt: now,
        });
      }
    }
  }
  await touch();
  return { ok: true };
}

/// Parolele prinse și nesalvate expiră după 30 de minute.
const PENDING_TTL_MS = 30 * 60 * 1000;
async function freshPending() {
  const { pending = [] } = await getS('pending');
  // parola e deja cea actuală a contului (confirmată între timp, din
  // extensie sau din aplicație): nu mai avem ce întreba
  const all = (await status()).unlocked ? (await items()) ?? [] : [];
  const keep = pending.filter(
    (p) => Date.now() - p.at < PENDING_TTL_MS && !alreadySaved(all, p),
  );
  if (keep.length !== pending.length) {
    await S.set({ pending: keep });
    await updateBadge();
  }
  return keep;
}

function alreadySaved(all, p) {
  const user = (p.username || '').trim().toLowerCase();
  return all.some(
    (i) =>
      i.type === 'login' &&
      i.password === p.password &&
      matches(i, p.url) &&
      (!user || !i.username || i.username.trim().toLowerCase() === user),
  );
}

/// Ai hotărât deja la cont („Folosește-o” / „Renunță”): scoatem întrebarea
/// pentru aceeași parolă din lista de sus și mesajele de pe pagini.
async function dropAsked(password) {
  const { pending = [] } = await getS('pending');
  const keep = pending.filter((p) => p.password !== password);
  if (keep.length !== pending.length) {
    await S.set({ pending: keep });
    await updateBadge();
  }
}

/// Conturile la care [password] e parola generată încă neconfirmată (ex.
/// pagina de schimbare a parolei nu arată emailul): parola trimisă e a lor,
/// NU un cont nou.
async function pendingOwners(password) {
  if (!password) return [];
  const all = (await items()) ?? [];
  return all.filter((i) => i.type === 'login' && i.pendingPassword === password);
}

/// Salvează (sau actualizează) o parolă folosită pe [url].
/// → { result: 'new'|'updated'|'same'|'generatedKept', id, undo }
async function saveCredential(url, username, password) {
  const key = await dataKey();
  if (!key) return null;
  const session = await authSession();
  const user = (username || '').trim();
  const mine = user ? [] : await pendingOwners(password);
  let existing =
    mine.length === 1
      ? mine[0]
      : await existingLogin(url, user, { change: !user });
  if (!existing) {
    const owners = await pendingOwners(password);
    if (owners.length === 1) existing = owners[0];
    // mai multe conturi posibile: nu ghicim și nu facem cont nou
    else if (owners.length > 1) {
      return { result: 'generatedKept', count: owners.length };
    }
  }
  if (existing) {
    if (existing.password === password) {
      return { result: 'same', id: existing.id };
    }
    const now = Date.now();
    const before = structuredClone(existing);
    const updated = {
      ...existing,
      password,
      pendingPassword:
        existing.pendingPassword === password ? '' : existing.pendingPassword ?? '',
      updatedAt: now,
      passwordChangedAt: now,
      passwordHistory: [
        ...(existing.password
          ? [{ password: existing.password, until: now }]
          : []),
        ...(existing.passwordHistory ?? []).filter(
          (p) => p.password !== password,
        ),
      ].slice(0, 10),
    };
    await writeItem(key, session, updated);
    // aceeași parolă generată ținută minte și la alte conturi: o scoatem
    for (const o of await pendingOwners(password)) {
      if (o.id !== updated.id) {
        await writeItem(key, session, { ...o, pendingPassword: '', updatedAt: now });
      }
    }
    return { result: 'updated', id: updated.id, undo: { restore: before } };
  }
  const m = newLogin(url, user, password);
  await writeItem(key, session, m);
  return { result: 'new', id: m.id, undo: { remove: m.id } };
}

async function undo(u) {
  const key = await dataKey();
  if (!key || !u) return;
  const session = await authSession();
  if (u.remove) {
    await fb.deleteSecret(session, u.remove);
    const { items = [] } = await getS('items');
    await S.set({ items: items.filter((i) => i.id !== u.remove) });
    await bumpVersion(session, u.remove);
  } else if (u.restore) {
    await writeItem(key, session, { ...u.restore, updatedAt: Date.now() });
  }
}

/// Parole prinse cât timp seiful era blocat: se salvează la deblocare.
async function savePending() {
  const pending = await freshPending();
  if (!pending.length) return;
  const { autoSave } = await settings();
  if (!autoSave) return; // le confirmă userul din fereastra extensiei
  const keep = [];
  for (const p of pending) {
    try {
      // conturile noi se salvează; schimbările de parolă le confirmă userul
      const old = await existingLogin(p.url, p.username);
      if (old && old.password !== p.password) keep.push(p);
      else if (!old) await saveCredential(p.url, p.username, p.password);
    } catch {
      keep.push(p);
    }
  }
  await S.set({ pending: keep });
}

// ----------------------------------------------- reguli de siguranță

/// Adresă din rețeaua locală: localhost, 10.x, 172.16–31.x, 192.168.x,
/// 169.254.x sau un nume .local / .lan / .home.
function isLocalHost(h) {
  if (h === 'localhost' || h === '127.0.0.1') return true;
  if (/\.(local|lan|home|internal)$/i.test(h)) return true;
  const m = h.match(/^(\d+)\.(\d+)\.\d+\.\d+$/);
  if (!m) return false;
  const [a, b] = [Number(m[1]), Number(m[2])];
  return (
    a === 10 ||
    (a === 172 && b >= 16 && b <= 31) ||
    (a === 192 && b === 168) ||
    (a === 169 && b === 254)
  );
}

/// Cadrul care cere e pagina principală SAU un cadru încastrat de pe
/// ACELAȘI site cu adresa din bară (ex. formularul Apple de pe
/// idmsa.apple.com în developer.apple.com). Cadrele altor site-uri (reclame,
/// pagini străine) nu primesc nimic.
function frameOk(sender, tabUrl) {
  if (sender.frameId === 0) return true;
  const url = sender.url || '';
  if (!/^https:/.test(url) || !tabUrl) return false;
  const a = baseDomain(url);
  // același cont pe domenii înrudite: formularul Apple (idmsa.apple.com)
  // încastrat în icloud.com
  return !!a && (a === baseDomain(tabUrl) || accountSite(url) === accountSite(tabUrl));
}

/// Cadrul poate primi carduri: ca la parole, plus cadrele procesatorilor
/// de plăți cunoscuți (prin HTTPS); pagina principală trebuie să fie HTTPS.
function cardFrameOk(sender, tabUrl) {
  if (!pageAllowed(tabUrl) || !/^https:/.test(tabUrl)) return false;
  if (frameOk(sender, tabUrl)) return true;
  const url = sender.url || '';
  return /^https:/.test(url) && isPaymentHost(url);
}

function cardDigits(i) {
  return String(i.cardNumber || '').replace(/\D/g, '');
}

function cardBrand(d) {
  if (/^4/.test(d)) return 'Visa';
  if (/^(5[1-5]|2(2[2-9][1-9]|[3-6]\d\d|7[01]\d|720))/.test(d)) return 'Mastercard';
  if (/^3[47]/.test(d)) return 'Amex';
  if (/^(50|5[6-9]|6[0-9])/.test(d)) return 'Maestro';
  return 'Card';
}

/// „08/29”, „8/2029”, „08-29” → { month: '08', year: '2029' }.
function parseExpiry(s) {
  const m = String(s || '').match(/(\d{1,2})\s*[/.\-\s]\s*(\d{2,4})/);
  if (!m) return { month: '', year: '' };
  const month = m[1].padStart(2, '0');
  const year = m[2].length === 2 ? `20${m[2]}` : m[2];
  return { month, year };
}

/// Ce vede fereastra extensiei / meniul de plată (fără numere întregi).
/// Imaginea cardului doar dacă e un JPEG în text, de mărime rezonabilă.
function safeArt(a) {
  return typeof a === 'string' && a.length <= 60000 && /^data:image\/jpeg;base64,[A-Za-z0-9+/=]+$/.test(a)
    ? a
    : '';
}

function publicExtra(i) {
  const base = { id: i.id, type: i.type, title: i.title || '' };
  if (i.type === 'card') {
    const d = cardDigits(i);
    return {
      ...base,
      title: base.title || cardBrand(d),
      brand: cardBrand(d),
      art: safeArt(i.cardArt),
      last4: d.slice(-4),
      holder: i.cardHolder || '',
      expiry: i.cardExpiry || '',
      cancelled: !!i.cancelled,
      hasCvv: !!i.cardCvv,
      hasPin: !!i.cardPin,
    };
  }
  if (i.type === 'bank') {
    const iban = String(i.iban || '').replace(/\s/g, '');
    return {
      ...base,
      title: base.title || i.bankName || 'Cont bancar',
      bankName: i.bankName || '',
      holder: i.holder || '',
      ibanShort: iban ? `${iban.slice(0, 4)} •••• ${iban.slice(-4)}` : '',
      hasSwift: !!i.swift,
    };
  }
  return {
    ...base,
    title: base.title || i.username || 'Wi-Fi',
    ssid: i.username || '',
    security: i.wifiSecurity || '',
    hasPassword: !!i.password,
  };
}

function pageAllowed(url) {
  try {
    const u = new URL(url);
    if (u.protocol === 'https:') return true;
    // fără HTTPS doar în rețeaua de acasă: ruterul, imprimanta, NAS-ul
    // (adrese private, care nu ies pe internet)
    return u.protocol === 'http:' && isLocalHost(u.hostname);
  } catch {
    return false;
  }
}

/// Mesajul vine dintr-o pagină a extensiei (fereastra ei), nu de pe un
/// site: doar acolo se pot cere parolele pentru copiere.
function fromExtension(sender) {
  return (
    sender.id === chrome.runtime.id &&
    typeof sender.url === 'string' &&
    sender.url.startsWith(chrome.runtime.getURL(''))
  );
}

// ------------------------------------------- starea parolelor (punct)

/// id → 'red' | 'yellow' | 'green'. Se calculează din parola ACTUALĂ: după
/// ce o înlocuiești cu una generată, avertizarea dispare singură.
async function healthMap(list) {
  // ca în aplicație: aparatele din casă (router, NAS) nu sunt pe internet,
  // deci nu se numără la riscuri
  const local = (i) => isLocalHost(hostOf(i.url || i.title || ''));
  const groups = new Map();
  for (const i of list) {
    if (!i.password || i.ignoreHealth || local(i)) continue;
    if (!groups.has(i.password)) groups.set(i.password, []);
    groups.get(i.password).push(i);
  }
  // Grupurile „sigure” (parolă complexă + 2FA pe toate) nu contează ca repetate.
  const reuse = new Map();
  for (const [p, g] of groups) reuse.set(p, sharedPasswordIsSafe(g) ? 1 : g.length);
  const { breaches = {} } = await getS('breaches');
  const out = new Map();
  for (const i of list) {
    const h = i.password ? await sha1Hex(i.password) : '';
    out.set(i.id, local(i) && !i.ignoreHealth ? '' : healthOf(i, reuse, breaches, h));
  }
  return out;
}

/// De ce e galbenă parola: slabă, sau la ce alte conturi e aceeași parolă
/// (id → text, doar pentru cele galbene).
function yellowWhy(list, hm) {
  const byPw = new Map();
  for (const i of list) {
    if (!i.password) continue;
    if (!byPw.has(i.password)) byPw.set(i.password, []);
    byPw.get(i.password).push(i);
  }
  const out = new Map();
  for (const i of list) {
    if (hm.get(i.id) !== 'yellow') continue;
    const others = (byPw.get(i.password) ?? []).filter((o) => o.id !== i.id);
    const names = others
      .slice(0, 4)
      .map((o) => `${o.title || hostOf(o.url) || 'fără nume'}${o.username ? ` (${o.username})` : ''}`);
    const more = others.length > 4 ? ` și încă ${others.length - 4}` : '';
    const parts = [];
    if (isWeak(i.password)) parts.push('Slabă: prea scurtă sau ușor de ghicit');
    if (others.length) {
      parts.push(`Aceeași parolă ca la: ${names.join(', ')}${more}`);
      // De ce nu se aplică excepția „parolă complexă + 2FA pe toate”
      if (!isWeak(i.password) && !isStrong(i.password)) {
        parts.push(
          'Nu e destul de complexă pentru excepție: trebuie min. 15 caractere, cu litere mici, mari, cifre și simboluri',
        );
      }
      const no2fa = [i, ...others].filter((o) => !(o.totp || '').trim());
      if (no2fa.length) {
        const n = no2fa
          .slice(0, 4)
          .map((o) => `${o.title || hostOf(o.url) || 'fără nume'}${o.username ? ` (${o.username})` : ''}`);
        parts.push(`Fără autentificator 2FA la: ${n.join(', ')}${no2fa.length > 4 ? ' …' : ''}`);
      }
    }
    out.set(i.id, parts.join('. '));
  }
  return out;
}

/// Verifică (în fundal, câte 8) parolele neverificate sau verificate acum
/// mai bine de o zi: una „curată” ieri poate apărea azi într-o scurgere.
/// Rezultatele (doar amprente SHA-1 → da/nu) stau în memorie, ca și seiful.
const RECHECK_MS = 24 * 60 * 60 * 1000;
let checking = null;
function checkBreaches(list) {
  if (checking) return checking;
  checking = (async () => {
    const { breaches = {}, breachAt = {} } = await getS('breaches', 'breachAt');
    const all = await Promise.all(
      list.filter((i) => i.password).map((i) => sha1Hex(i.password)),
    );
    // o parolă deja găsită în scurgeri rămâne roșie: nu mai întrebăm
    const todo = [...new Set(all)].filter(
      (h) => breaches[h] !== true && !(Date.now() - (breachAt[h] ?? 0) < RECHECK_MS),
    );
    for (let k = 0; k < todo.length; k += 8) {
      const part = todo.slice(k, k + 8);
      const res = await Promise.all(part.map(pwned));
      part.forEach((h, j) => {
        if (res[j] !== null) {
          breaches[h] = res[j];
          breachAt[h] = Date.now();
        }
      });
      await S.set({ breaches, breachAt });
    }
    await notifyCompromised(list);
  })()
    .catch(() => {})
    .finally(() => (checking = null));
  return checking;
}

/// Notificare Windows doar pentru conturile NOU compromise (numele
/// contului, niciodată parola). Ținem minte pe disc doar id-urile anunțate.
async function notifyCompromised(list) {
  if (!chrome.notifications) return; // Safari nu are notificări de extensie
  const mine = list.filter(
    (i) =>
      i.password &&
      !i.ignoreHealth &&
      !isLocalHost(hostOf(i.url || i.title || '')),
  );
  const hashes = new Map();
  for (const i of mine) hashes.set(i.id, await sha1Hex(i.password));
  const { breaches = {} } = await getS('breaches');
  const { alerted = [] } = await L.get('alerted');
  const r = newCompromised(mine, hashes, breaches, alerted);
  await L.set({ alerted: r.alerted });
  if (!r.fresh.length) return;
  const names = r.fresh.slice(0, 5).map((i) => i.title || hostOf(i.url || '') || 'cont');
  const more = r.fresh.length > 5 ? ` și încă ${r.fresh.length - 5}` : '';
  chrome.notifications.create('breach', {
    type: 'basic',
    iconUrl: 'icons/128.png',
    title: r.fresh.length === 1 ? 'Parolă compromisă' : `${r.fresh.length} parole compromise`,
    message: `${names.join(', ')}${more}. Schimbă parola.`,
    requireInteraction: true,
  });
}

chrome.notifications?.onClicked.addListener((id) => {
  if (id !== 'breach') return;
  chrome.tabs.create({ url: 'https://notite-kappado.web.app/' });
  chrome.notifications.clear(id);
});

/// Cât seiful e deblocat: cel mult o dată pe oră verificăm ce e nou.
/// Nu prelungește deblocarea (nu apelează touch).
async function periodicBreachCheck() {
  const { alertAt = 0 } = await getS('alertAt');
  if (Date.now() - alertAt < 60 * 60 * 1000) return;
  const all = await items();
  if (!all) return;
  await S.set({ alertAt: Date.now() });
  await checkBreaches(all);
}

function publicItem(i, url, health = '') {
  return {
    health,
    pending: !!i.pendingPassword,
    id: i.id,
    title: i.title || hostOf(i.url) || 'Fără titlu',
    username: i.username || '',
    url: i.url || '',
    hasPassword: !!i.password,
    hasTotp: !!(i.totp || '').trim(),
    match: url ? matches(i, url) : false,
  };
}

// --------------------------------------------- clipboard (30 secunde)

async function scheduleClipboardClear() {
  await chrome.alarms.create('clearClipboard', {
    when: Date.now() + CLIPBOARD_CLEAR_MS,
  });
}

async function clearClipboard() {
  try {
    if (!(await chrome.offscreen.hasDocument?.())) {
      await chrome.offscreen.createDocument({
        url: 'offscreen.html',
        reasons: ['CLIPBOARD'],
        justification: 'Șterge parola copiată din clipboard după 30 s.',
      });
    }
    await chrome.runtime.sendMessage({ type: 'offscreen-clear' });
  } catch {}
}

/// Toate operațiile de salvare, una după alta (fără dubluri, fără
/// scrieri amestecate).
let chain = Promise.resolve();
function serial(fn) {
  const p = chain.then(fn, fn);
  chain = p.catch(() => {});
  return p;
}

async function captured(msg, tabUrl, tabId) {
    let username = (msg.username || '').trim();
    const hint = usernameHint.get(tabId);
    if (!username && hint && matches({ url: hint.url }, tabUrl)) {
      username = hint.username;
    }
    // aceeași trimitere prinsă de două ori (click + submit)
    const sig = `${hostOf(tabUrl)}|${username}|${msg.password}`;
    const prev = recent.get(tabId);
    if (prev && prev.sig === sig && Date.now() - prev.at < 15000) {
      return prev.reply;
    }
    // un cod 2FA (6–10 cifre) valid acum la vreun cont din Notițe nu e o
    // parolă: nu-l salvăm și nu întrebăm nimic
    if (/^\d{6,10}$/.test(msg.password || '')) {
      try {
        const all = (await items()) || [];
        const now = Date.now() + (await clockSkew());
        for (const i of all) {
          if (!i.totp) continue;
          for (const d of [0, -30000, 30000]) {
            const r = await rawTotpCode(i.totp, now + d);
            if (r?.code === msg.password) {
              const { pending = [] } = await getS('pending');
              await S.set({ pending: pending.filter((x) => x.password !== msg.password) });
              await updateBadge();
              return { result: 'same' };
            }
          }
        }
      } catch {
        /* seif blocat: rămâne verificarea din pagină */
      }
    }
    const st = await status();
    let reply;
    // Cont existent cu altă parolă: poate fi o parolă greșită tastată la
    // logare, deci NU o schimbăm singuri — întrebăm.
    let old = null;
    if (st.unlocked) {
      const mine = username ? [] : await pendingOwners(msg.password);
      old =
        mine.length === 1
          ? mine[0]
          : await existingLogin(tabUrl, username, { change: !!msg.change });
    }
    // parola generată de Notițe pentru un cont (pagina de schimbare nu
    // arată emailul): e a acelui cont, nu un cont nou
    let owners = [];
    if (st.unlocked && !old) {
      owners = await pendingOwners(msg.password);
      if (owners.length === 1) old = owners[0];
    }
    if (old && !username) username = old.username || '';
    const changed = !!old && old.password !== msg.password;
    if (!st.loggedIn) {
      reply = { result: 'loggedOut' };
    } else if (owners.length > 1) {
      // mai multe conturi au parola generată: o confirmi la cel corect
      reply = { result: 'generatedKept', count: owners.length };
    } else if (old && !changed) {
      reply = { result: 'same', id: old.id };
    } else if (!st.unlocked || !st.autoSave || changed) {
      // o păstrăm (în memorie) până o confirmă/deblochează userul
      const { pending = [] } = await getS('pending');
      const p = { url: tabUrl, username, password: msg.password, at: Date.now() };
      await S.set({
        pending: [
          ...pending.filter(
            (x) => !(matches({ url: x.url }, tabUrl) && x.username === username),
          ),
          p,
        ].slice(-20),
      });
      await updateBadge();
      reply = {
        result: !st.unlocked ? 'locked' : changed ? 'askUpdate' : 'ask',
      };
    } else {
      await touch();
      reply = await saveCredential(tabUrl, username, msg.password);
    }
    const info = { ...reply, username, site: siteTitle(tabUrl) };
    recent.set(tabId, { sig, at: Date.now(), reply: info });
    // mesajul se arată și pe pagina următoare (logarea navighează)
    if (tabId != null && reply?.result && reply.result !== 'same') {
      await S.set({ [`toast_${tabId}`]: { ...info, at: Date.now() } });
    }
    return info;
}

// ------------------------------------------------------------- mesaje

const recent = new Map(); // tabId → ultima captură (anti-dublură)
const usernameHint = new Map(); // tabId → utilizatorul din pasul anterior

async function handle(msg, sender) {
  const tabUrl = sender.tab?.url ?? '';
  const tabId = sender.tab?.id;

  switch (msg.type) {
    // ---- fereastra extensiei (popup)
    case 'status':
      return status();
    case 'login': {
      if (!fromExtension(sender)) return null;
      // doar codul: continuăm conectarea începută (fereastra s-a închis)
      const p = !msg.password && msg.code ? await pendingLogin() : null;
      const email = p ? p.email : msg.email;
      const password = p ? p.password : msg.password;
      try {
        await login(email, password, msg.code);
      } catch (e) {
        if (e instanceof fb.MfaRequired) {
          await S.set({ pendingLogin: { email, password, at: Date.now() } });
          return { needCode: true };
        }
        throw e;
      }
      await S.remove('pendingLogin');
      return status();
    }
    case 'cancelLogin':
      if (!fromExtension(sender)) return null;
      await S.remove('pendingLogin');
      return status();
    case 'unlock':
      if (!fromExtension(sender)) return null;
      await unlock(msg.password);
      return status();
    case 'lock':
      await lock();
      return status();
    case 'logout':
      if (!fromExtension(sender)) return null;
      await logout();
      return status();
    case 'setAutoSave':
      if (!fromExtension(sender)) return null;
      await L.set({ autoSave: !!msg.value });
      return status();
    case 'setLockMinutes':
      if (!fromExtension(sender)) return null;
      if (LOCK_CHOICES.includes(Number(msg.value))) {
        const v = Number(msg.value);
        await S.set({ lastUsed: Date.now() });
        await L.set({ lockMinutes: v });
        const { dataKey: k } = await getS('dataKey');
        if (v === KEEP_UNLOCKED && k) await L.set({ savedKey: k });
        if (v !== KEEP_UNLOCKED) await L.remove('savedKey');
      }
      return status();
    case 'list': {
      if (!fromExtension(sender)) return null;
      const all = await items({ fresh: !!msg.fresh });
      if (!all) return null;
      await touch();
      checkBreaches(all);
      const hm = await healthMap(all);
      const why = yellowWhy(all, hm);
      return all
        .map((i) => ({
          ...publicItem(i, msg.url, hm.get(i.id)),
          why: why.get(i.id) ?? '',
        }))
        .sort(
          (a, b) =>
            Number(b.match) - Number(a.match) ||
            a.title.localeCompare(b.title, 'ro'),
        );
    }
    case 'getItem': {
      // editare din fereastra extensiei
      if (!fromExtension(sender)) return null;
      const all = await items();
      const i = all?.find((x) => x.id === msg.id);
      if (!i) return null;
      await touch();
      return {
        id: i.id,
        title: i.title || '',
        username: i.username || '',
        password: i.password || '',
        url: i.url || '',
        notes: i.notes || '',
        recoveryCodes: i.recoveryCodes || '',
        totp: i.totp || '',
        history: i.passwordHistory ?? [],
      };
    }
    case 'clearLater': {
      // o parolă copiată din fereastra extensiei: se șterge din clipboard
      if (!fromExtension(sender)) return null;
      await scheduleClipboardClear();
      return { ok: true };
    }
    case 'createItem': {
      // cont nou făcut de mână din fereastra extensiei
      if (!fromExtension(sender)) return null;
      const key = await dataKey();
      if (!key) return { error: 'Seiful e blocat.' };
      const title = String(msg.title ?? '').trim();
      const username = String(msg.username ?? '').trim();
      const password = String(msg.password ?? '');
      const url = String(msg.url ?? '').trim();
      if (!title && !url) return { error: 'Scrie măcar numele sau site-ul.' };
      const now = Date.now();
      const m = {
        id: uuid(),
        type: 'login',
        title: title || siteTitle(url),
        url,
        username,
        password,
        totp: String(msg.totp ?? '').trim(),
        notes: String(msg.notes ?? '').trim(),
        recoveryCodes: String(msg.recoveryCodes ?? '').trim(),
        custom: [],
        passwordHistory: [],
        favorite: false,
        createdAt: now,
        updatedAt: now,
        passwordChangedAt: now,
      };
      await writeItem(key, await authSession(), m);
      await touch();
      return { ok: true, id: m.id };
    }
    case 'updateItem': {
      if (!fromExtension(sender)) return null;
      const key = await dataKey();
      if (!key) return { error: 'Seiful e blocat.' };
      const all = (await items()) ?? [];
      const i = all.find((x) => x.id === msg.id);
      if (!i) return { error: 'Nu am găsit contul.' };
      const now = Date.now();
      const password = String(msg.password ?? '');
      const changed = password !== (i.password || '');
      const updated = {
        ...i,
        title: String(msg.title ?? '').trim(),
        username: String(msg.username ?? '').trim(),
        url: String(msg.url ?? '').trim(),
        // notițele (ex. codurile de rezervă 2FA): doar dacă au fost trimise
        ...(typeof msg.notes === 'string' ? { notes: msg.notes.trim() } : {}),
        ...(typeof msg.recoveryCodes === 'string'
          ? { recoveryCodes: msg.recoveryCodes.trim() }
          : {}),
        ...(typeof msg.totp === 'string' ? { totp: msg.totp.trim() } : {}),
        password,
        updatedAt: now,
        ...(changed
          ? {
              passwordChangedAt: now,
              pendingPassword:
                i.pendingPassword === password ? '' : i.pendingPassword ?? '',
              passwordHistory: [
                ...(i.password ? [{ password: i.password, until: now }] : []),
                ...(i.passwordHistory ?? []).filter(
                  (p) => p.password !== password,
                ),
              ].slice(0, 10),
            }
          : {}),
      };
      await writeItem(key, await authSession(), updated);
      await touch();
      return { ok: true };
    }
    case 'getPending': {
      if (!fromExtension(sender)) return null;
      const all = await items();
      const i = all?.find((x) => x.id === msg.id);
      if (!i?.pendingPassword) return null;
      await touch();
      await scheduleClipboardClear();
      return i.pendingPassword;
    }
    case 'applyPending':
      if (!fromExtension(sender)) return null;
      return applyPending(msg.id, !!msg.keep);
    case 'deleteItem': {
      if (!fromExtension(sender)) return null;
      const key = await dataKey();
      if (!key) return { error: 'Seiful e blocat.' };
      // în coș, nu definitiv: se recuperează din aplicație 30 de zile
      const all = (await items()) ?? [];
      const i = all.find((x) => x.id === msg.id);
      if (!i) return { error: 'Nu am găsit contul.' };
      const now = Date.now();
      await writeItem(key, await authSession(), {
        ...i,
        deletedAt: now,
        deletedFrom: `extensia ${navigator.userAgent.includes('Edg/') ? 'Edge' : 'Chrome'} (PC)`,
        deletedWhy: 'Șters din extensie',
        updatedAt: now,
      });
      await touch();
      return { ok: true };
    }
    case 'clockSkew':
      // fereastra extensiei: decalajul ceasului, pentru codul 2FA din editare
      if (!fromExtension(sender)) return 0;
      return clockSkew();
    case 'extras': {
      // cardurile, conturile bancare și Wi-Fi pentru fereastra extensiei
      // (fără numere întregi: doar ce se vede în listă)
      if (!fromExtension(sender)) return null;
      const all = await extras({ fresh: !!msg.fresh });
      if (!all) return null;
      await touch();
      const order = { card: 0, bank: 1, wifi: 2 };
      return all
        .map(publicExtra)
        .sort(
          (a, b) =>
            (order[a.type] ?? 9) - (order[b.type] ?? 9) ||
            a.title.localeCompare(b.title, 'ro'),
        );
    }
    case 'revealExtra': {
      // un câmp de card / IBAN / Wi-Fi, la copiere sau „Arată”
      if (!fromExtension(sender)) return null;
      const all = await extras();
      const i = all?.find((x) => x.id === msg.id);
      if (!i) return null;
      const fields = {
        card: {
          number: [i.cardNumber, true],
          holder: [i.cardHolder, false],
          expiry: [i.cardExpiry, false],
          cvv: [i.cardCvv, true],
          pin: [i.cardPin, true],
        },
        bank: {
          iban: [i.iban, false],
          holder: [i.holder, false],
          swift: [i.swift, false],
        },
        wifi: { ssid: [i.username, false], password: [i.password, true] },
      }[i.type];
      const f = fields?.[msg.field];
      if (!f) return null;
      await touch();
      if (f[1] && msg.copy) await scheduleClipboardClear();
      return f[0] || '';
    }
    case 'pageCards': {
      // cardurile pentru o pagină de plată: doar emblema, ultimele 4 cifre,
      // titularul și expirarea (fără număr); pagina principală, un cadru al
      // aceluiași site sau al unui procesator de plăți cunoscut, prin HTTPS
      if (!cardFrameOk(sender, tabUrl)) return null;
      const st = await status();
      if (!st.unlocked) return { locked: true, loggedIn: st.loggedIn, items: [] };
      const all = (await extras()) ?? [];
      return {
        locked: false,
        items: all.filter((i) => i.type === 'card' && cardDigits(i)).map(publicExtra),
      };
    }
    case 'fillCard': {
      // cardul ales (clic real pe pagină): numărul, titularul și expirarea
      // merg la cadrele paginii care au căsuțele cardului (Stripe pune
      // fiecare căsuță în alt cadru); CVV-ul NU se completează — îl arătăm
      // în pagina principală, ca să-l scrii tu
      if (tabId == null || !cardFrameOk(sender, tabUrl)) return null;
      const all = (await extras()) ?? [];
      const i = all.find((x) => x.id === msg.id && x.type === 'card');
      if (!i) return null;
      await touch();
      const exp = parseExpiry(i.cardExpiry);
      await chrome.tabs
        .sendMessage(tabId, {
          type: 'doCardFill',
          number: cardDigits(i),
          holder: i.cardHolder || '',
          month: exp.month,
          year: exp.year,
        })
        .catch(() => {});
      await chrome.tabs
        .sendMessage(
          tabId,
          {
            type: 'cardFilled',
            label: `${cardBrand(cardDigits(i))} •••• ${cardDigits(i).slice(-4)}`,
            cvv: i.cardCvv || '',
          },
          { frameId: 0 },
        )
        .catch(() => {});
      return { ok: true };
    }
    case 'reveal': {
      // doar pentru copiere din fereastra extensiei
      if (!fromExtension(sender)) return null;
      const all = await items();
      const i = all?.find((x) => x.id === msg.id);
      if (!i) return null;
      await touch();
      if (msg.field === 'totp') {
        await scheduleClipboardClear();
        return (await totpCode(i.totp))?.code ?? null;
      }
      if (msg.field === 'password') await scheduleClipboardClear();
      return msg.field === 'password' ? i.password : i.username;
    }
    case 'fillTab': {
      // „Completează” din fereastra extensiei, pe pagina deschisă
      if (!fromExtension(sender)) return null;
      const [tab] = await chrome.tabs.query({
        active: true,
        currentWindow: true,
      });
      const all = await items();
      const i = all?.find((x) => x.id === msg.id);
      if (!tab || !i) return { error: 'Nu am găsit intrarea.' };
      if (!pageAllowed(tab.url)) {
        return { error: 'Pagina nu e securizată (HTTPS); nu completez.' };
      }
      if (!matches(i, tab.url)) {
        return { error: 'Contul nu e pentru site-ul deschis.' };
      }
      await touch();
      await choose(tab.url, i.id);
      await markFilled(tab.id, tab.url, i.id);
      await chrome.tabs.sendMessage(
        tab.id,
        { type: 'doFill', username: i.username, password: i.password },
        { frameId: 0 },
      );
      return { ok: true };
    }
    case 'pending': {
      if (!fromExtension(sender)) return null;
      const pending = await freshPending();
      const out = [];
      for (const p of pending) {
        const old = (await status()).unlocked
          ? await existingLogin(p.url, p.username)
          : null;
        // fără parole spre fereastră: doar site și utilizator
        out.push({
          site: siteTitle(p.url),
          username: p.username,
          update: !!old,
        });
      }
      return out;
    }
    case 'savePending': {
      if (!fromExtension(sender)) return null;
      const pending = await freshPending();
      const keep = [];
      for (const [n, p] of pending.entries()) {
        if (n === msg.index) {
          if (msg.save) {
            await saveCredential(p.url, p.username, p.password);
          }
        } else keep.push(p);
      }
      await S.set({ pending: keep });
      await updateBadge();
      return keep;
    }

    // ---- paginile web (content.js)
    case 'pageLogins': {
      if (!tabUrl || !frameOk(sender, tabUrl)) return null;
      const st = await status();
      if (!st.unlocked) return { locked: true, loggedIn: st.loggedIn, items: [] };
      const all = (await items()) ?? [];
      checkBreaches(all);
      const hm = await healthMap(all);
      return {
        locked: false,
        secure: pageAllowed(tabUrl),
        items: newestPerUser(
          all.filter((i) => i.type === 'login' && matches(i, tabUrl)),
        ).map((i) => publicItem(i, tabUrl, hm.get(i.id))),
      };
    }
    case 'pageTotp': {
      // codul 2FA doar pentru site-ul lui, prin HTTPS, cadrul principal
      if (!frameOk(sender, tabUrl) || !pageAllowed(tabUrl)) return null;
      const st = await status();
      if (!st.unlocked) return { locked: true, loggedIn: st.loggedIn, items: [] };
      const all = (await items()) ?? [];
      const out = [];
      for (const i of all) {
        if (!(i.totp || '').trim() || !matches(i, tabUrl)) continue;
        const r = await totpCode(i.totp);
        if (r) out.push({ id: i.id, title: i.title, username: i.username, ...r });
      }
      if (out.length) await touch();
      return { locked: false, items: out };
    }
    case 'autoTotp': {
      // codul 2FA pus singur pe pagină: doar după o parolă completată din
      // Notițe în aceeași filă, pe același site, prin HTTPS, de curând;
      // contul folosit (sau singurul cont cu 2FA al site-ului). O singură
      // dată: altfel rămâne meniul obișnuit.
      if (tabId == null || !frameOk(sender, tabUrl) || !pageAllowed(tabUrl)) return null;
      const k = `filled_${tabId}`;
      const { [k]: f } = await S.get(k);
      if (!f || Date.now() - f.at > AUTO_TOTP_MS || f.base !== baseDomain(tabUrl)) return null;
      const st = await status();
      if (!st.unlocked) return null;
      const all = (await items()) ?? [];
      const has = (i) => !!(i.totp || '').trim();
      const used = all.find((i) => i.id === f.id && has(i));
      // DOAR contul completat: dacă el n-are 2FA, nu punem codul altui cont
      const pick = used;
      if (!pick) return null;
      let r = await totpCode(pick.totp);
      // codul e pe terminate: îl dăm pe următorul, să nu expire până trimiți
      if (r && r.remaining < 4) {
        await new Promise((ok) => setTimeout(ok, r.remaining * 1000 + 300));
        r = await totpCode(pick.totp);
      }
      if (!r) return null;
      await S.remove(k);
      await touch();
      return { code: r.code, username: pick.username || pick.title };
    }
    case 'fill': {
      // parola merge DOAR spre site-ul ei, prin HTTPS, cadrul principal
      if (!frameOk(sender, tabUrl) || !pageAllowed(tabUrl)) return null;
      const all = await items();
      const i = all?.find((x) => x.id === msg.id);
      if (!i || !matches(i, tabUrl)) return null;
      await touch();
      await choose(tabUrl, i.id);
      await markFilled(tabId, tabUrl, i.id);
      return { username: i.username, password: i.password };
    }
    case 'searchLogins': {
      // „Alt cont din Notițe…” din panoul de pe pagină: doar nume și site
      // (fără parole), doar prin HTTPS, cu seiful deschis
      if (!frameOk(sender, tabUrl) || !pageAllowed(tabUrl)) return null;
      if (!(await status()).unlocked) return { locked: true, items: [] };
      const q = String(msg.q ?? '').trim().toLowerCase();
      const all = (await items()) ?? [];
      const list = all.filter(
        (i) =>
          i.type === 'login' &&
          i.password &&
          !matches(i, tabUrl) &&
          (!q ||
            [i.title, i.url, i.username, ...(i.sites ?? [])]
              .join(' ')
              .toLowerCase()
              .includes(q)),
      );
      list.sort((a, b) =>
        (a.title || a.url || '').localeCompare(b.title || b.url || '', 'ro'),
      );
      return {
        locked: false,
        total: list.length,
        items: list.slice(0, 30).map((i) => ({
          id: i.id,
          title: i.title || hostOf(i.url) || 'Fără titlu',
          username: i.username || '',
          site: hostOf(i.url) || '',
        })),
      };
    }
    case 'fillOther': {
      // cont salvat pentru alt site, ales și confirmat de tine pe pagină;
      // cu remember: site-ul paginii se adaugă la „Alte site-uri” ale lui
      if (!frameOk(sender, tabUrl) || !pageAllowed(tabUrl)) return null;
      const key = await dataKey();
      if (!key) return null;
      const all = (await items()) ?? [];
      const i = all.find((x) => x.id === msg.id && x.type === 'login');
      if (!i) return null;
      if (msg.remember && !matches(i, tabUrl)) {
        let origin = '';
        try {
          origin = new URL(tabUrl).origin;
        } catch {}
        if (origin) {
          const updated = {
            ...i,
            sites: [...(i.sites ?? []), origin],
            updatedAt: Date.now(),
          };
          await writeItem(key, await authSession(), updated);
        }
      }
      await touch();
      await choose(tabUrl, i.id);
      await markFilled(tabId, tabUrl, i.id);
      return { username: i.username, password: i.password };
    }
    case 'generatedInPopup': {
      // „Copiază” din generatorul ferestrei extensiei: o ținem minte pentru
      // site-ul din fila deschisă
      if (!fromExtension(sender) || !msg.password) return null;
      if (!/^https?:/.test(msg.url || '')) return null;
      return serial(() => rememberGenerated(msg.url, '', msg.password));
    }
    case 'generated':
      if (!tabUrl || !frameOk(sender, tabUrl) || !msg.password) return null;
      return serial(() => {
        const hint = usernameHint.get(tabId);
        const username =
          msg.username ||
          (hint && matches({ url: hint.url }, tabUrl) ? hint.username : '');
        return rememberGenerated(tabUrl, username, msg.password, !!msg.signup);
      });
    case 'usernameStep':
      if (tabId != null && msg.username) {
        usernameHint.set(tabId, { url: tabUrl, username: msg.username });
      }
      return null;
    case 'captured': {
      if (!tabUrl || !frameOk(sender, tabUrl) || !msg.password) return null;
      // pe rând: clicul pe buton și trimiterea formularului sosesc deodată
      return serial(() => captured(msg, tabUrl, tabId));
    }
    case 'takeToast': {

      if (tabId == null) return null;
      const k = `toast_${tabId}`;
      const t = (await S.get(k))[k];
      await S.remove(k);
      return t && Date.now() - t.at < 20000 ? t : null;
    }
    case 'undo': {
      if (tabId == null) return null;
      const prev = recent.get(tabId);
      if (prev?.reply?.undo) {
        await undo(prev.reply.undo);
        recent.delete(tabId);
        return { ok: true };
      }
      return null;
    }
    case 'savePendingFromPage': {
      // butonul „Salvează” din mesajul de pe pagină (salvare cu întrebare)
      if (tabId == null) return null;
      const pending = await freshPending();
      const idx = pending.findIndex((p) => matches({ url: p.url }, tabUrl));
      if (idx < 0) return null;
      const p = pending[idx];
      const r = await saveCredential(p.url, p.username, p.password);
      pending.splice(idx, 1);
      await S.set({ pending });
      await updateBadge();
      return r;
    }
  }
  return null;
}

chrome.runtime.onMessage.addListener((msg, sender, reply) => {
  if (msg?.type?.startsWith('offscreen')) return false;
  handle(msg, sender).then(
    (r) => reply({ ok: true, data: r }),
    (e) => reply({ ok: false, error: e?.message ?? String(e) }),
  );
  return true;
});

chrome.alarms.create('lockCheck', { periodInMinutes: 1 });
chrome.alarms.onAlarm.addListener(async (a) => {
  if (a.name === 'lockCheck') {
    const { unlocked } = await status();
    if (unlocked) await periodicBreachCheck().catch(() => {});
  }
  if (a.name === 'clearClipboard') await clearClipboard();
});

chrome.tabs.onRemoved.addListener((tabId) => {
  recent.delete(tabId);
  usernameHint.delete(tabId);
  S.remove([`toast_${tabId}`, `filled_${tabId}`]);
});

// ------------------------- completare în programele Windows (MEGA Desktop…)
// Programul „notite_autotype” (instalat cu windows_autotype/install.py)
// ascultă Ctrl+Alt+P / Ctrl+Alt+O și ne întreabă conturile. Browserul
// permite legătura DOAR acestei extensii. Răspundem doar cu seiful deschis.

const NATIVE = 'ro.kappado.notite';
let nativePort = null;

/// Contul se potrivește cu fereastra (titlu / program), ex. „MEGA” în
/// MEGAsync.exe: numele site-ului sau un cuvânt din titlul contului.
function windowMatches(i, title, exe) {
  const hay = `${title} ${exe}`.toLowerCase();
  const labels = new Set();
  for (const u of [i.url, ...(i.sites ?? [])]) {
    const b = baseDomain(u || '');
    if (b) labels.add(b.split('.')[0]);
  }
  for (const w of String(i.title || '').toLowerCase().split(/[^a-z0-9ăâîșț]+/)) {
    if (w.length >= 3) labels.add(w);
  }
  return [...labels].some((l) => l.length >= 3 && hay.includes(l));
}

async function onNative(msg) {
  const reply = (o) => nativePort?.postMessage({ rid: msg.rid, ...o });
  const st = await status();
  if (!st.unlocked) return reply({ locked: true });
  const all = (await items()) ?? [];
  if (msg.type === 'find') {
    const pool = all.filter((i) =>
      msg.kind === 'totp' ? (i.totp || '').trim() : i.password,
    );
    const hits = pool.filter((i) => windowMatches(i, msg.title || '', msg.exe || ''));
    const list = (hits.length ? hits : pool)
      .map((i) => ({ id: i.id, title: i.title || hostOf(i.url), username: i.username || '' }))
      .sort((a, b) => a.title.localeCompare(b.title, 'ro'));
    return reply({ items: list, matched: hits.length > 0 });
  }
  const i = all.find((x) => x.id === msg.id);
  if (!i) return reply({ error: 'Nu am găsit contul.' });
  await touch();
  if (msg.type === 'creds') {
    return reply({ username: i.username || '', password: i.password || '' });
  }
  if (msg.type === 'totp') {
    const r = await totpCode(i.totp);
    return reply(r ? { code: r.code } : { error: 'Cheie 2FA invalidă.' });
  }
  return reply({ error: 'Cerere necunoscută.' });
}

function connectNative() {
  if (nativePort || !chrome.runtime.connectNative) return;
  try {
    nativePort = chrome.runtime.connectNative(NATIVE);
  } catch {
    nativePort = null;
    return;
  }
  nativePort.onMessage.addListener((m) => onNative(m).catch(() => {}));
  nativePort.onDisconnect.addListener(() => {
    void chrome.runtime.lastError; // programul nu e instalat: nimic de făcut
    nativePort = null;
  });
}

connectNative();
chrome.runtime.onStartup.addListener(connectNative);

chrome.runtime.onStartup.addListener(updateBadge);
chrome.runtime.onInstalled.addListener(updateBadge);
