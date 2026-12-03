// node --test extension/test  — potrivirea site-urilor (cine primește parola)
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { baseDomain, matches, siteTitle, accountSite } from '../lib/domain.js';

test('domeniul de bază', () => {
  assert.equal(baseDomain('https://www.emag.ro/login'), 'emag.ro');
  assert.equal(baseDomain('https://login.bt.ro/x'), 'bt.ro');
  assert.equal(baseDomain('emag.ro'), 'emag.ro');
  assert.equal(baseDomain('https://shop.exemplu.com.ro'), 'exemplu.com.ro');
  assert.equal(baseDomain('https://accounts.google.com'), 'google.com');
});

test('parola merge doar spre site-ul ei', () => {
  const emag = { url: 'https://www.emag.ro', title: 'eMAG' };
  assert.ok(matches(emag, 'https://auth.emag.ro/user/login'));
  // site-uri false
  assert.ok(!matches(emag, 'https://emag-login.xyz'));
  assert.ok(!matches(emag, 'https://emag.ro.evil.com/login'));
  assert.ok(!matches(emag, 'https://notemag.ro'));
  // fără adresă: după titlu, exact
  assert.ok(matches({ url: '', title: 'Netflix' }, 'https://www.netflix.com'));
  assert.ok(!matches({ url: '', title: 'Ne' }, 'https://ne.com'));
  assert.ok(!matches({ url: '', title: 'Netflix' }, 'https://netflix-ro.com'));
});

test('titlu', () => {
  assert.equal(siteTitle('https://www.emag.ro/x'), 'Emag');
});

test('Apple ID @icloud.com pe apple.com (și nimic altceva)', () => {
  const icloud = { url: 'https://www.icloud.com', title: 'iCloud' };
  assert.equal(matches(icloud, 'https://idmsa.apple.com/IDMSWebAuth/signin'), true);
  assert.equal(matches({ url: 'appleid.apple.com' }, 'https://www.icloud.com'), true);
  assert.equal(matches(icloud, 'https://apple.com.exemplu.ro/login'), false);
  assert.equal(matches(icloud, 'https://icloud-com.ro/login'), false);
});

test('găzduiri comune: fiecare subdomeniu e alt site', () => {
  const afm = { url: 'https://afmb2cprod.b2clogin.com/x' };
  assert.equal(baseDomain('https://afmb2cprod.b2clogin.com/a/b'), 'afmb2cprod.b2clogin.com');
  assert.ok(matches(afm, 'https://afmb2cprod.b2clogin.com/login'));
  assert.ok(!matches(afm, 'https://altafirma.b2clogin.com/login'));
  assert.ok(!matches({ url: 'https://a.github.io' }, 'https://b.github.io'));
});

test('alte site-uri ale contului', () => {
  const i = { url: 'https://www.afm.ro', sites: ['https://afmb2cprod.b2clogin.com'] };
  assert.ok(matches(i, 'https://afm.ro/login'));
  assert.ok(matches(i, 'https://afmb2cprod.b2clogin.com/login'));
  assert.ok(!matches(i, 'https://alta.b2clogin.com/login'));
});

test('formularul Apple încastrat în icloud.com = același cont', () => {
  assert.equal(accountSite('https://www.icloud.com/'), accountSite('https://idmsa.apple.com/appleauth'));
  assert.notEqual(accountSite('https://ads.exemplu.com/'), accountSite('https://www.icloud.com/'));
});

test('MEGA: contul de pe mega.io merge pe mega.nz', () => {
  assert.ok(matches({ url: 'https://mega.io' }, 'https://mega.nz/login'));
});
