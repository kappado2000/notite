// Pe fiecare pagină: recunoaște formularele de logare / înregistrare,
// propune contul salvat, generează parole și trimite spre salvare
// parola folosită. Nu păstrează nimic: parolele vin de la extensie doar
// la cerere, pentru site-ul curent.
(() => {
  if (window.__notiteExt) return;
  // Cadre încastrate: doar cele de pe același site cu pagina (ex.
  // formularul Apple de pe idmsa.apple.com); reclamele și paginile străine
  // sunt ignorate (extensia verifică oricum din nou).
  const isTop = window.top === window;
  // Cadrul unui procesator de plăți (Stripe, Adyen…) încastrat în magazin:
  // acolo extensia face DOAR carduri (nici parole, nici salvări).
  const PAY = [
    'stripe.com', 'stripecdn.com', 'adyen.com', 'adyenpayments.com',
    'braintreegateway.com', 'braintree-api.com', 'checkout.com',
    'payu.ro', 'payu.com', 'netopia-payments.com', 'mobilpay.ro',
    'euplatesc.ro', 'paypal.com', 'paypalobjects.com', 'worldpay.com',
    'globalpay.com', 'mollie.com', 'klarna.com', 'squareup.com',
    'paddle.com', 'recurly.com', 'chargebee.com', 'bt.ro', 'libra.ro',
    'ing.ro', 'raiffeisen.ro', 'twispay.com', 'gpwebpay.com', 'payten.com',
    'revolut.com',
  ];
  const payHost = (h) => PAY.some((p) => h === p || h.endsWith(`.${p}`));
  let cardOnly = false;
  if (!isTop) {
    // același cont pe domenii înrudite (formularul Apple din icloud.com)
    const ALIAS = { 'icloud.com': 'apple.com', 'me.com': 'apple.com', 'appleid.com': 'apple.com' };
    const site = (h) => {
      const b = h.split('.').slice(-2).join('.');
      return ALIAS[b] ?? b;
    };
    const anc = location.ancestorOrigins;
    const topOrigin = anc && anc.length ? anc[anc.length - 1] : '';
    let topHost = '';
    try {
      topHost = new URL(topOrigin).hostname;
    } catch {
      return;
    }
    if (location.protocol !== 'https:') return;
    if (site(topHost) !== site(location.hostname)) {
      if (!payHost(location.hostname)) return;
      cardOnly = true;
    }
  }
  window.__notiteExt = true;

  /// Iconița 2FA din aplicație (lacăt-scut cu un om), aceeași peste tot.
  const AUTH_SVG = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100" width="16" height="16" class="auth"> <defs> <linearGradient id="authg" x1="0" y1="0" x2="0" y2="1"> <stop offset="0" stop-color="#2C644B"/> <stop offset="0.5" stop-color="#3F8F6B"/> <stop offset="1" stop-color="#62B791"/> </linearGradient> <clipPath id="authc"> <path d="M50 34 C70 34 86 36 88 40 C92 62 80 86 50 98 C20 86 8 62 12 40 C14 36 30 34 50 34 Z"/> </clipPath> </defs> <path d="M28 42 V30 A22 20 0 0 1 72 30 V42" fill="none" stroke="#2C644B" stroke-width="11"/> <path d="M50 34 C70 34 86 36 88 40 C92 62 80 86 50 98 C20 86 8 62 12 40 C14 36 30 34 50 34 Z" fill="url(#authg)"/> <g clip-path="url(#authc)" fill="#9BD1B6"> <circle cx="50" cy="55" r="11"/> <ellipse cx="50" cy="92" rx="26" ry="19"/> </g> </svg>';

  const send = (msg) =>
    new Promise((resolve) => {
      try {
        chrome.runtime.sendMessage(msg, (r) => {
          void chrome.runtime.lastError;
          resolve(r?.ok ? r.data : null);
        });
      } catch {
        resolve(null);
      }
    });

  // ------------------------------------------------------ câmpuri

  // Unele site-uri (ex. HBO Max) pun căsuțele în „shadow DOM”, pe care
  // querySelector nu îl vede: căutăm și acolo.
  function deepAll(root, selector) {
    const out = [];
    const walk = (node) => {
      for (const el of node.querySelectorAll('*')) {
        if (el.matches(selector)) out.push(el);
        if (el.shadowRoot) walk(el.shadowRoot);
      }
    };
    if (root.shadowRoot) walk(root.shadowRoot);
    walk(root);
    return out;
  }
  /// Elementul real atins (în afara shadow DOM se vede doar „gazda” lui).
  const realTarget = (e) => e.composedPath()[0] ?? e.target;
  const deepActive = () => {
    let a = document.activeElement;
    while (a?.shadowRoot?.activeElement) a = a.shadowRoot.activeElement;
    return a;
  };

  // „vizibil” = un om îl poate vedea și folosi. Google (și alții) pun pe
  // pagina cu emailul și un câmp de parolă ascuns (aria-hidden, în afara
  // ecranului, transparent) — acela nu contează.
  const visible = (el) => {
    if (!el || el.disabled || el.readOnly) return false;
    // tabindex negativ = câmp ascuns de pagină; excepție: câmpurile create de
    // Flutter (flt-text-editing, tot cu tabindex -1) și orice câmp selectat
    // chiar acum de utilizator
    if (el.closest('[aria-hidden="true"]')) return false;
    if (
      el.tabIndex < 0 &&
      !el.classList.contains('flt-text-editing') &&
      deepActive() !== el
    ) {
      return false;
    }
    const r = el.getBoundingClientRect();
    const st = getComputedStyle(el);
    if (r.width <= 4 || r.height <= 4) return false;
    if (st.visibility === 'hidden' || st.display === 'none') return false;
    if (Number(st.opacity) === 0) return false;
    if (r.right < 0 || r.bottom < 0 || r.left > innerWidth + 50) return false;
    return true;
  };

  /// Textul care descrie un câmp: name, id, autocomplete, placeholder,
  /// aria-label și eticheta (<label>) lui.
  function hints(el) {
    const labels = [...(el.labels ?? [])].map((l) => l.textContent).join(' ');
    // lista derulantă: prima opțiune e de obicei „Luna” / „An”
    const first = el instanceof HTMLSelectElement ? (el.options[0]?.textContent || '') : '';
    return `${el.name} ${el.id} ${el.autocomplete} ${el.placeholder} ${el.getAttribute('aria-label') || ''} ${labels} ${first}`.toLowerCase();
  }

  /// Câmp de parolă — și când e afișat în clar (butonul „Arată”/„Ascunde” îl
  /// face type=text), recunoscut după nume / etichetă.
  function isPasswordField(el) {
    if (!(el instanceof HTMLInputElement)) return false;
    if (el.type === 'password') return true;
    if (!['text', ''].includes(el.getAttribute('type') ?? '')) return false;
    return /pass|parol|pwd|passwd|mot de passe|kennwort/.test(hints(el));
  }

  /// Schimbare de parolă: un câmp cu parola actuală + unul cu cea nouă.
  const isChangeForm = (pws) =>
    pws.some(isNewPassword) && pws.some((p) => !isNewPassword(p));

  /// Un câmp care e sigur utilizatorul / emailul (după nume sau tip).
  function clearUserField(scope) {
    return deepAll(scope ?? document, USER_SEL).find(
      (el) =>
        visible(el) &&
        el.value &&
        !isPasswordField(el) &&
        (el.type === 'email' || /user|mail|login|identifier|account|acct|signin/.test(hints(el))),
    ) ?? null;
  }

  /// Parola NOUĂ (sau confirmarea ei) dintr-un formular de schimbare.
  const isNewPassword = (el) =>
    el.autocomplete === 'new-password' ||
    /\bnew|nou[aă]?\b|noua|confirm|repet|again|retype|din nou|verify/.test(hints(el));

  /// Căsuțele în care merge o parolă generată: cea nouă ȘI confirmarea, nu
  /// cea actuală. Pe multe site-uri doar „Confirmă parola” spune ce e;
  /// căsuța dinaintea ei se numește simplu „Parolă”.
  function generatorTargets(pws) {
    const isCurrent = (p) =>
      p.autocomplete === 'current-password' ||
      /current|actual|curent|\bold|vech|existing/.test(hints(p));
    const isConfirm = (p) =>
      /confirm|repet|again|retype|re-?enter|din nou|reintrod|verify/.test(hints(p));
    const free = pws.filter((p) => !isCurrent(p));
    // parola actuală e recunoscută: toate celelalte sunt „noi”
    if (free.length && free.length < pws.length) return free;
    const fresh = pws.filter(isNewPassword);
    if (fresh.length) {
      let from = pws.indexOf(fresh[0]);
      // doar confirmarea e recunoscută: și căsuța de dinaintea ei
      if (fresh.every(isConfirm) && from > 0) from -= 1;
      return pws.slice(from);
    }
    // trei căsuțe fără nume: actuală, nouă, confirmare
    if (pws.length >= 3) return pws.slice(1);
    return pws.filter((p) => !p.value || pws.length === 1);
  }

  /// Lungimea maximă scrisă în pagină („8-16 caractere”, „maxim 20 de
  /// caractere”) când câmpul n-are atributul maxlength; 0 = nu scrie nimic.
  function limitFromText(el) {
    const RANGE = /(\d{1,2})\s*(?:-|–|—|până la|pana la|to)\s*(\d{2,3})\s*(?:de\s+)?(?:caractere|characters|chars)/i;
    const MAXIM = /(?:maxim(?:um)?|max\.?|cel mult|nu mai mult de|up to)\s*(\d{2,3})\s*(?:de\s+)?(?:caractere|characters|chars)/i;
    // regula paginii: pattern="...{8,16}$"
    const pm = (el.getAttribute('pattern') || '').match(/\{\d*,(\d+)\}\)*\$?\s*$/);
    if (pm && +pm[1] >= 8) return +pm[1];
    let n = el;
    for (let i = 0; i < 6 && n; i++, n = n.parentElement) {
      const t = `${n.innerText || ''} ${n.textContent || ''}`.slice(0, 4000);
      const m = t.match(RANGE);
      const v = m ? +m[2] : (t.match(MAXIM) || [])[1];
      if (v && +v >= 8) return +v;
    }
    return 0;
  }

  const passwordFields = (root = document) =>
    deepAll(root, 'input').filter(
      (el) => isPasswordField(el) && visible(el),
    );

  const USER_SEL =
    'input[type="email"],input[type="text"],input[type="tel"],input:not([type])';

  /// Câmpul de utilizator dinaintea parolei (în același formular).
  function userFieldFor(pw) {
    const scope = pw.form ?? pw.closest('form,div,section,main') ?? document;
    let all = deepAll(scope, `${USER_SEL},input[type="password"]`);
    // utilizatorul și parola în componente separate: căutăm în toată pagina
    if (all.length < 2) {
      all = deepAll(document, `${USER_SEL},input[type="password"]`);
    }
    const idx = all.indexOf(pw);
    for (let i = idx - 1; i >= 0; i--) {
      const el = all[i];
      if (!isPasswordField(el) && visible(el)) return el;
    }
    const ac = deepAll(
      scope,
      'input[autocomplete="username"],input[autocomplete="email"],input[name*="user" i],input[name*="mail" i],input[id*="user" i],input[id*="mail" i]',
    )[0];
    return ac && visible(ac) ? ac : null;
  }

  /// Câmpul pentru codul 2FA (6–8 cifre)?
  function isOtpField(el) {
    if (!(el instanceof HTMLInputElement) || isPasswordField(el)) return false;
    if (el.autocomplete === 'one-time-code') return true;
    const hint = `${el.name} ${el.id} ${el.placeholder} ${el.getAttribute('aria-label') || ''}`.toLowerCase();
    const max = Number(el.maxLength);
    return (
      /otp|2fa|mfa|totp|one.?time|verification|verificare|authenticat|security.?code|cod(ul)? de|token|pin/.test(hint) &&
      (!max || max < 0 || (max >= 6 && max <= 10))
    );
  }

  async function showOtpMenu(field) {
    if (sentCodeField(field)) return;
    const r = await send({ type: 'pageTotp' });
    if (!r || r.locked || !r.items.length) return;
    menu.innerHTML =
      `<div class="head">${AUTH_SVG} Notițe · cod 2FA</div>` +
      r.items
        .map(
          (i) =>
            `<div class="item" tabindex="0" data-otp="${esc(i.code)}"><span class="t">${esc(i.code.replace(/(\d{3})(?=\d)/g, '$1 '))}</span><span class="s">${esc(i.username || i.title)} · încă ${i.remaining} s</span></div>`,
        )
        .join('');
    place(field);
    attach();
    menu.hidden = false;
    menuFor = field;
  }

  /// Înregistrare / schimbare de parolă (nu logare)?
  function isSignup(pw) {
    if (pw.autocomplete === 'new-password' || isNewPassword(pw)) return true;
    const scope = pw.form ?? document;
    if (passwordFields(scope).length >= 2) return true;
    const re =
      /înregistr|inregistr|creează cont|creeaza cont|cont nou|sign ?up|register|create (an )?account|new password|parol[ăa] nou[ăa]|nou[ăa] parol[ăa]|crea[țt]i o parol|creea?z[ăa] (o )?parol|alege[țt]?i? o parol|create (a )?password|choose (a )?password|change (your )?password/;
    // textul din jurul căsuței: fereastra / secțiunea în care stă (pe unele
    // site-uri, ex. Yahoo, căsuța nu e într-un formular)
    let near = '';
    for (let el = pw.parentElement, up = 0; el && up < 8; el = el.parentElement, up++) {
      near = (el.innerText || '').slice(0, 1500);
      if (near.length > 200 || el.matches('form,[role="dialog"],dialog')) break;
    }
    const text = `${near} ${(scope.innerText || '').slice(0, 3000)}`.toLowerCase();
    return re.test(text);
  }

  function setValue(el, value) {
    if (!el) return;
    const proto = Object.getPrototypeOf(el);
    const setter = Object.getOwnPropertyDescriptor(proto, 'value')?.set;
    el.focus();
    if (setter) setter.call(el, value);
    else el.value = value;
    el.dispatchEvent(new Event('input', { bubbles: true, composed: true }));
    el.dispatchEvent(new Event('change', { bubbles: true, composed: true }));
  }

  /// [target] = câmpul în care ai dat clic (dacă e unul de utilizator, emailul
  /// merge sigur acolo).
  function fill(username, password, target = null) {
    const all = passwordFields();
    const current = all.filter((p) => !isNewPassword(p));
    const pws = current.length ? current : all.slice(0, 1);
    const pw =
      pws.find((p) => p === target || p === deepActive()) ?? pws[0];
    const userTarget =
      target && !isPasswordField(target) && visible(target) ? target : null;
    if (pw) {
      const u = userTarget ?? userFieldFor(pw);
      if (u && username) setValue(u, username);
      setValue(pw, password);
    } else if (userTarget) {
      if (username) setValue(userTarget, username);
    } else {
      // pasul cu utilizatorul (ex. Google, Microsoft)
      const u = deepAll(document, USER_SEL).find(visible);
      if (u && username) setValue(u, username);
    }
  }

  // ------------------------------------------------- generator de parole

  function generate(len = 18) {
    const sets = [
      'ABCDEFGHJKLMNPQRSTUVWXYZ',
      'abcdefghijkmnopqrstuvwxyz',
      '23456789',
      '@#$%&*-_', // simboluri acceptate aproape peste tot (fără „!”, respins de unele site-uri)
    ];
    const all = sets.join('');
    const rnd = (n) => {
      const a = new Uint32Array(1);
      const max = Math.floor(0xffffffff / n) * n;
      do crypto.getRandomValues(a);
      while (a[0] >= max);
      return a[0] % n;
    };
    const chars = sets.map((s) => s[rnd(s.length)]);
    while (chars.length < len) chars.push(all[rnd(all.length)]);
    for (let i = chars.length - 1; i > 0; i--) {
      const j = rnd(i + 1);
      [chars[i], chars[j]] = [chars[j], chars[i]];
    }
    return chars.join('');
  }

  // -------------------------------------------------- interfața (Shadow DOM)

  const host = document.createElement('notite-ext');
  host.style.cssText = 'all:initial;position:fixed;z-index:2147483647;top:0;left:0;';
  const shadow = host.attachShadow({ mode: 'closed' });
  shadow.innerHTML = `
    <style>
      :host { all: initial; }
      * { box-sizing: border-box; font-family: system-ui, -apple-system, "Segoe UI", sans-serif; }
      .menu { position: fixed; min-width: 320px; max-width: 470px; background: #fff; color: #22261F;
        border: 1px solid #b9c7bd; border-radius: 12px; box-shadow: 0 8px 28px rgba(0,0,0,.18);
        padding: 6px; font-size: 14px; overflow-y: auto; overscroll-behavior: contain; }
      .head { position: sticky; top: -6px; background: inherit; z-index: 1;
        display:flex; align-items:center; gap:6px; padding: 6px 8px 8px; font-size: 12px;
        font-weight: 600; color: #3F8F6B; letter-spacing: .3px;
        -webkit-text-stroke: 0.35px #0f3b27; paint-order: stroke fill; }
      .item { display:flex; flex-direction:column; padding: 8px 10px; border-radius: 8px; cursor: pointer; }
      .item:hover, .item:focus { background: #E7F2EC; outline: none; }
      .t { font-weight: 500; }
      .dot { display:inline-block; width:9px; height:9px; border-radius:50%; margin-right:7px; vertical-align:1px; }
      .dot.red { background:#D93025; } .dot.yellow { background:#E8A200; } .dot.green { background:#2E9E5B; } .dot.ignored { background:#9AA0A6; } .s { font-size: 12px; color: #5E6559; }
      .note { padding: 8px 10px; font-size: 13px; color: #5E6559; }
      .item.acc { flex-direction: row; align-items: center; gap: 10px; }
      .acc .txt { flex: 1; min-width: 0; display: flex; flex-direction: column; }
      .acc .t, .acc .s { white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
      .acc .t { font-weight: 500; font-size: 15px; }
      .acc .s { font-weight: 400; font-size: 12px; }
      .acc .dot { margin: 0 2px 0 6px; flex: none; }
      .acc .tfa { flex: none; margin-left: 6px; display: inline-flex; }
      svg.auth { vertical-align: -3px; flex: none; }
      .acc .tfa svg.auth { width: 18px; height: 18px; }
      .acc .t.n { font-weight: 500; }
      /* „Caută alt cont”: ca la Google — sub o linie, scris mic și subțire,
         fix jos în meniu (se vede întreg și când lista se derulează) */
      .item.foot { position: sticky; bottom: -6px; background: inherit; border-radius: 0 0 8px 8px;
        border-top: 1px solid #e3e8e1; margin: 4px -6px -6px; padding: 10px 16px; }
      .item.foot .t.n { font-weight: 400; font-size: 13px; }
      .item.foot .fav.srch { width: 20px; height: 20px; font-size: 13px; }
      .item.foot:hover, .item.foot:focus { background: #E7F2EC; }
      :host(.dark) .item.foot { border-top-color: #3a4237; }
      :host(.dark) .item.foot:hover, :host(.dark) .item.foot:focus { background: #2b3a31; }
      .fav.srch { background: transparent; font-size: 15px; }
      .fav.card { background: transparent; font-size: 18px; }
      .ccart { flex: none; position: relative; width: 54px; height: 34px; border-radius: 5px;
        box-shadow: 0 1px 3px rgba(0,0,0,.35), inset 0 0 0 1px rgba(255,255,255,.18); overflow: hidden; }
      .ccart img.art, .ccart canvas.art { position: absolute; inset: 0; width: 100%; height: 100%; object-fit: cover; }
      .ccart .bk { position: absolute; left: 4px; top: 3px; font-size: 7.5px; font-weight: 800; letter-spacing: .2px; }
      .ccart .vs { position: absolute; right: 4px; bottom: 2px; font-size: 10px; font-weight: 900; font-style: italic; letter-spacing: .3px; }
      .ccart .mc { position: absolute; right: 4px; bottom: 4px; width: 20px; height: 12px; }
      .ccart .mc i { position: absolute; top: 0; width: 12px; height: 12px; border-radius: 50%; }
      .ccart .mc .r { left: 0; background: #eb001b; }
      .ccart .mc .o { right: 0; background: #f79e1b; opacity: .9; }
      .item.expired { opacity: .55; }
      .item.expired .exp { color: #d93025; font-weight: 700; }
      :host(.dark) .fav.srch { background: transparent; }
      .fav { flex: none; width: 24px; height: 24px; border-radius: 50%; display: inline-flex; align-items: center;
        justify-content: center; overflow: hidden; background: #E7F2EC; color: #3F8F6B; font-weight: 700; font-size: 12px; }
      .fav img { width: 20px; height: 20px; }
      .q { width: 100%; margin: 2px 0 6px; padding: 8px 10px; border: 1px solid #b9c7bd; border-radius: 9px;
        font-size: 14px; background: transparent; color: inherit; outline: none; }
      .q:focus { border-color: #3F8F6B; }
      .sep { border-top: 1px solid #e3e8e1; margin: 4px 2px; }
      .toast { position: fixed; top: 16px; right: 16px; width: 340px; background: #fff; color: #22261F;
        border: 1px solid #3F8F6B; border-radius: 14px; box-shadow: 0 10px 30px rgba(0,0,0,.2);
        padding: 12px 14px; font-size: 14px; }
      .toast b { color: #2b6e50; font-weight: 600; -webkit-text-stroke: 0.3px #0f3b27; }
      .row { display:flex; gap:8px; justify-content:flex-end; margin-top: 10px; }
      button { border: 0; border-radius: 9px; padding: 7px 12px; font-size: 13px; font-weight: 600; cursor: pointer; }
      .pri { background: #3F8F6B; color: #fff; } .sec { background: #EEF1EC; color: #22261F; }
      :host(.dark) .menu, :host(.dark) .toast { background: #1E221C; color: #E6E8E1; border-color: #4b5a50; }
      :host(.dark) .item:hover, :host(.dark) .item:focus { background: #2b3a31; }
      :host(.dark) .s, :host(.dark) .note { color: #B4BBAE; }
      :host(.dark) .q { border-color: #4b5a50; } :host(.dark) .sep { border-color: #3a4237; }
      :host(.dark) .sec { background: #30362D; color: #E6E8E1; } :host(.dark) .toast b { color: #8FCFAE; -webkit-text-stroke-color: #04140c; }
      :host(.dark) .head { -webkit-text-stroke-color: #04140c; }
      :host(.dark) .fav { background: #2b3a31; color: #8FCFAE; }
    </style>
    <div class="menu" hidden></div>
    <div class="toast" hidden></div>`;
  const menu = shadow.querySelector('.menu');
  const toastEl = shadow.querySelector('.toast');

  // tema aleasă în Setările extensiei: automată (ca sistemul), luminoasă,
  // închisă
  const darkMq = matchMedia('(prefers-color-scheme: dark)');
  let theme = 'auto';
  const applyTheme = () =>
    host.classList.toggle('dark', theme === 'dark' || (theme === 'auto' && darkMq.matches));
  applyTheme();
  darkMq.addEventListener?.('change', applyTheme);
  try {
    chrome.storage.local.get('theme', (r) => {
      void chrome.runtime.lastError;
      theme = r?.theme || 'auto';
      applyTheme();
    });
    chrome.storage.onChanged.addListener((ch, area) => {
      if (area === 'local' && ch.theme) {
        theme = ch.theme.newValue || 'auto';
        applyTheme();
      }
    });
  } catch {}
  const attach = () => {
    if (!host.isConnected) document.documentElement.appendChild(host);
  };

  const esc = (s) =>
    String(s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);

  let menuFor = null;

  /// Sub câmp (sau deasupra, dacă jos nu e loc), cât încape pe ecran;
  /// lista lungă se derulează în interiorul panoului.
  /// Meniul își ia înălțimea după conținut (toate conturile site-ului, la
  /// vedere). Întâi în fața căsuței (stânga) sau în dreapta ei, la aceeași
  /// înălțime; fără loc în lateral: deasupra căsuței, sub ea sau pe toată
  /// înălțimea ecranului. Derulare doar dacă nici așa nu încape.
  function place(field) {
    // în pagină ÎNAINTE de măsurare (altfel înălțimea iese 0 și meniul
    // rămâne mic, cu derulare); unele site-uri îl scot din pagină
    attach();
    const rect = field.getBoundingClientRect();
    const wasHidden = menu.hidden;
    // măsurăm înălțimea naturală, nevăzut
    menu.style.visibility = 'hidden';
    menu.hidden = false;
    menu.style.maxHeight = 'none';
    menu.style.top = '0px';
    menu.style.bottom = '';
    const need = menu.scrollHeight + 2;
    const width = menu.offsetWidth;
    menu.hidden = wasHidden;
    menu.style.visibility = '';
    const gap = 6;
    // în fața căsuței (stânga), altfel în dreapta: meniul de parole al
    // browserului (Chrome) apare sub / deasupra căsuței și l-ar acoperi
    const side =
      rect.left - gap - 8 >= width
        ? rect.left - gap - width
        : innerWidth - rect.right - gap - 8 >= width
          ? rect.right + gap
          : null;
    if (side != null) {
      const h = Math.min(need, innerHeight - 16);
      menu.style.left = `${side}px`;
      menu.style.bottom = '';
      menu.style.top = `${Math.max(8, Math.min(rect.top, innerHeight - 8 - h))}px`;
      menu.style.maxHeight = `${innerHeight - 16}px`;
      return;
    }
    menu.style.left = `${Math.max(8, Math.min(rect.left, innerWidth - width - 8))}px`;
    const below = innerHeight - rect.bottom - gap - 8;
    const above = rect.top - gap - 8;
    // fără loc în lateral: întâi DEASUPRA căsuței — meniul de parole al
    // browserului se pune de regulă dedesubt și l-ar acoperi pe al nostru
    if (need <= above) {
      menu.style.top = '';
      menu.style.bottom = `${innerHeight - rect.top + gap}px`;
      menu.style.maxHeight = `${above}px`;
    } else if (need <= below) {
      menu.style.top = `${rect.bottom + gap}px`;
      menu.style.maxHeight = `${below}px`;
    } else {
      // pe tot ecranul: centrat pe verticală, cât e nevoie
      const h = Math.min(need, innerHeight - 16);
      menu.style.top = `${Math.max(8, (innerHeight - h) / 2)}px`;
      menu.style.maxHeight = `${innerHeight - 16}px`;
    }
  }

  function hideMenu() {
    menu.hidden = true;
    menuFor = null;
  }

  // panoul nu rămâne „agățat”: dispare când câmpul pierde focusul, nu mai e
  // vizibil (pagina s-a schimbat după logare) sau la Esc
  setInterval(() => {
    if (menu.hidden || !menuFor) return;
    if (!menuFor.isConnected || !visible(menuFor)) {
      const replaced = !menuFor.isConnected;
      hideMenu();
      // pagina a înlocuit căsuța și cea nouă e deja selectată
      if (replaced) maybeShow(deepActive());
    }
  }, 400);
  document.addEventListener(
    'focusout',
    (e) => {
      const f = realTarget(e);
      setTimeout(() => {
        const a = deepActive();
        if (menuFor === f && a !== f && a !== host && !host.contains(a)) hideMenu();
      }, 150);
    },
    true,
  );
  document.addEventListener(
    'keydown',
    (e) => {
      if (e.key === 'Escape' && !menu.hidden) hideMenu();
    },
    true,
  );

const HEALTH_TIP = {
  red: 'Compromisă: apare în scurgeri de date — schimb-o',
  yellow: 'Slabă sau folosită și la alt cont',
  green: 'În regulă',
  ignored: 'Ignorat în aplicație (nu mai e verificat)',
};

  let lastGenerated = '';

  /// Iconița paginii (cea din fila browserului), pentru meniul de conturi.
  function pageIcon() {
    const link = document.querySelector(
      'link[rel~="icon"][href], link[rel="shortcut icon"][href], link[rel="apple-touch-icon"][href]',
    );
    try {
      return new URL(link?.href || '/favicon.ico', location.href).href;
    } catch {
      return '';
    }
  }

  async function showMenu(field) {
    const pw = isPasswordField(field) ? field : passwordFields()[0];
    const signup = pw ? isSignup(pw) : false;
    const r = await send({ type: 'pageLogins' });
    if (!r) return;
    const parts = [];
    if (r.locked) {
      if (r.loggedIn === false) return; // extensia nu e conectată: nu deranjăm
      parts.push(`<div class="note">🔒 Notițe e blocat. Deschide iconița extensiei ca să-l deblochezi.</div>`);
    } else {
      // pagină fără HTTPS (în afara rețelei de acasă): nu completăm și nici
      // nu afișăm nimic — un avertisment care stă pe ecran doar încurcă
      if (!r.secure) return hideMenu();
      {
        // iconița site-ului în față, utilizatorul, numele contului dedesubt,
        // starea parolei la final; telefoanele, apoi adresele de email
        const kind = (u) =>
          /^\+?[\d\s().-]{7,}$/.test((u || '').trim()) ? 0 : (u || '').includes('@') ? 1 : 2;
        const sorted = [...r.items].sort(
          (a, b) =>
            kind(a.username) - kind(b.username) ||
            (a.username || a.title).localeCompare(b.username || b.title, 'ro'),
        );
        const icon = pageIcon();
        for (const i of sorted) {
          parts.push(
            `<div class="item acc" tabindex="0" data-id="${esc(i.id)}"><span class="fav" data-l="${esc((i.title || '?').charAt(0).toUpperCase())}">${icon ? `<img src="${esc(icon)}" alt="">` : esc((i.title || '?').charAt(0).toUpperCase())}</span><span class="txt"><span class="t">${esc(i.title || i.username)}</span>${i.username && i.title ? `<span class="s">${esc(i.username)}</span>` : ''}</span>${i.hasTotp ? `<span class="tfa" title="Are 2FA în Notițe: codul se completează după parolă">${AUTH_SVG}</span>` : ''}${i.health ? `<span class="dot ${esc(i.health)}" title="${esc(HEALTH_TIP[i.health] ?? '')}"></span>` : ''}</div>`,
          );
        }
      }
      parts.push(
        // în listă, ca un rând obișnuit (ca la Google): iconița în locul
        // emblemei site-ului, textul de aceeași mărime
        `<div class="item acc foot" tabindex="0" data-search="1" title="Caută printre toate conturile tale din Notițe"><span class="fav srch">🔍</span><span class="txt"><span class="t n">Caută alt cont</span></span></div>`,
      );
      // o parolă generată e deja în câmpuri: NU mai oferim alta (ar înlocui-o
      // pe cea pe care poate site-ul a acceptat-o deja)
      const already =
        lastGenerated &&
        passwordFields().some((p) => p.value === lastGenerated);
      // pe paginile de parolă nouă: generatorul PRIMUL, deasupra conturilor
      if (signup && pw && already) {
        parts.unshift(
          `<div class="note">✓ Parola generată e deja pusă în câmp și ținută minte în Notițe. Apasă „Salvează” pe site.</div>`,
        );
      } else if (signup && pw) {
        parts.unshift(
          `<div class="item" tabindex="0" data-gen="1"><span class="t">🎲 Generează o parolă puternică</span><span class="s">O completez și o salvez în Notițe</span></div>`,
          '<div class="sep"></div>',
        );
      }
    }
    if (!parts.length) return hideMenu();
    menu.innerHTML = `<div class="head">🔑 Notițe</div>${parts.join('')}`;
    // iconița care nu se încarcă: inițiala contului
    for (const img of menu.querySelectorAll('.fav img')) {
      img.addEventListener('error', () => {
        const box = img.parentElement;
        box.textContent = box.dataset.l || '?';
      });
    }
    place(field);
    attach();
    menu.hidden = false;
    menuFor = field;
  }

  menu.addEventListener('mousedown', (e) => {
    if (!e.target.closest('.q')) e.preventDefault();
  });

  // ---- „Alt cont din Notițe…”: contul e salvat pentru alt site (ex. afm.ro,
  // iar logarea e pe afmb2cprod.b2clogin.com). Îl alegi tu și confirmi.
  let searchTimer = 0;
  function showSearch() {
    const field = menuFor;
    menu.innerHTML = `<div class="head">🔑 Notițe · alt cont</div><input class="q" type="search" placeholder="Caută: nume, site sau e-mail" autocomplete="off" spellcheck="false"><div class="res"></div>`;
    const q = menu.querySelector('.q');
    const res = menu.querySelector('.res');
    const run = async () => {
      const r = await send({ type: 'searchLogins', q: q.value });
      if (!r || menuFor !== field) return;
      if (r.locked) {
        res.innerHTML = `<div class="note">🔒 Notițe e blocat.</div>`;
        return;
      }
      res.innerHTML = r.items.length
        ? r.items
            .map(
              (i) =>
                `<div class="item" tabindex="0" data-other="${esc(i.id)}" data-site="${esc(i.site || i.title)}" data-user="${esc(i.username || i.title)}"><span class="t">${esc(i.username || i.title)}</span><span class="s">${esc(i.title)}${i.site && i.site.toLowerCase() !== i.title.toLowerCase() ? ` · ${esc(i.site)}` : ''}</span></div>`,
            )
            .join('') +
          (r.total > r.items.length
            ? `<div class="note">Încă ${r.total - r.items.length} — scrie mai mult ca să restrângi.</div>`
            : '')
        : `<div class="note">Niciun cont găsit.</div>`;
    };
    q.addEventListener('input', () => {
      clearTimeout(searchTimer);
      searchTimer = setTimeout(run, 150);
    });
    q.addEventListener('keydown', (e) => {
      e.stopPropagation();
      if (e.key === 'Escape') hideMenu();
      if (e.key === 'Enter' && e.isTrusted) {
        e.preventDefault();
        const first = menu.querySelector('[data-other]');
        if (first) showConfirm(first);
      }
    });
    run();
    q.focus();
  }

  function showConfirm(it) {
    const here = location.hostname.replace(/^www\./, '');
    menu.innerHTML = `<div class="head">🔑 Notițe · alt cont</div><div class="note"><b>${esc(it.dataset.user)}</b> e salvat pentru <b>${esc(it.dataset.site || 'alt site')}</b>.<br><br>Verifică adresa din bara browserului: ești pe <b>${esc(here)}</b>. Îl folosești și aici?</div><div class="item" tabindex="0" data-use="${esc(it.dataset.other)}" data-remember="1"><span class="t">✓ Da, și ține minte</span><span class="s">Data viitoare apare direct aici</span></div><div class="item" tabindex="0" data-use="${esc(it.dataset.other)}"><span class="t">Doar acum</span><span class="s">Nu-l leg de acest site</span></div>`;
  }

  menu.addEventListener('click', async (e) => {
    const it = e.target.closest('.item');
    if (!it) return;
    // doar clicuri reale: pagina nu poate apăsa în locul tău
    if (!e.isTrusted) return;
    if (it.dataset.search) return showSearch();
    if (it.dataset.other) return showConfirm(it);
    if (it.dataset.use) {
      const target = menuFor;
      const cred = await send({
        type: 'fillOther',
        id: it.dataset.use,
        remember: !!it.dataset.remember,
      });
      if (cred) {
        fill(cred.username, cred.password, target);
        armAutoOtp();
      }
      hideMenu();
      return;
    }
    if (it.dataset.otp) {
      // căsuțe separate (câte o cifră): toate, pe rând
      const group = menuFor && menuFor.maxLength === 1 ? splitOtp() : null;
      if (group && group.includes(menuFor)) {
        [...it.dataset.otp].forEach((c, i) => group[i] && setValue(group[i], c));
      } else if (menuFor) setValue(menuFor, it.dataset.otp);
      hideMenu();
      return;
    }
    if (it.dataset.card) {
      // numărul, titularul și expirarea vin de la extensie în toate
      // cadrele paginii cu căsuțe de card; CVV-ul îl arată pagina principală
      await send({ type: 'fillCard', id: it.dataset.card });
      hideMenu();
      return;
    }
    if (it.dataset.gen) {
      const pws = passwordFields(menuFor?.form ?? document);
      // schimbare de parolă: câmpurile „nouă” și „confirmă”, nu cea actuală
      const targets = generatorTargets(pws);
      // lungimea maximă cerută de site (altfel site-ul o taie pe tăcute)
      const max = Math.min(
        18,
        ...targets.map((p) => (p.maxLength >= 8 ? p.maxLength : 18)),
        ...targets.map((p) => limitFromText(p) || 18),
      );
      const pass = generate(max);
      lastGenerated = pass;
      for (const p of targets) setValue(p, pass);
      // ținută minte în Notițe imediat, înainte de „Salvează” pe site
      const u = clearUserField(menuFor?.form ?? document);
      // pagină de creare cont: parola nu e a unui cont deja salvat
      const signup = /sign-?up|register|registration|inregistr|înregistr|createaccount|create (an )?account|cre(a|ea)z[aă] (un )?cont|cont nou/i
        .test(`${location.pathname} ${document.title}`);
      send({ type: 'generated', password: pass, username: u?.value?.trim() ?? '', signup })
        .then((r) => {
          if (r?.result === 'kept') {
            showToast({ result: 'generatedKept', site: location.hostname, count: r.count });
          }
        })
        .catch(() => {});
      hideMenu();
      return;
    }
    const cred = await send({ type: 'fill', id: it.dataset.id });
    if (cred) {
      fill(cred.username, cred.password, menuFor);
      armAutoOtp();
    }
    hideMenu();
  });

  // ------------------------------------------- cod 2FA pus automat
  // După ce ai completat parola din Notițe, pe pagina de cod (același site,
  // aceeași filă, câteva minute) codul se pune singur. Butonul de trimitere
  // îl apeși tu. Extensia decide dacă e voie; aici doar găsim câmpul.

  const autoTried = new WeakSet();
  let autoBusy = false;
  let autoUntil = cardOnly ? 0 : Date.now() + 3 * 60 * 1000;

  const usable = (el) =>
    el instanceof HTMLInputElement && visible(el) && !el.disabled && !el.readOnly && !el.value;

  /// Căsuțe separate pentru cifre (6 sau 8 câmpuri de câte un caracter).
  function splitOtp() {
    const boxes = deepAll(document, 'input').filter(
      (el) => el.maxLength === 1 && /^(text|tel|number|)$/.test(el.type) && usable(el),
    );
    if (boxes.length < 6) return null;
    let box = boxes[0].parentElement;
    for (let up = 0; box && up < 4; up++, box = box.parentElement) {
      const group = boxes.filter((b) => box.contains(b));
      if (group.length === 6 || group.length === 8) {
        const hint =
          group.some((b) => b.autocomplete === 'one-time-code' || b.inputMode === 'numeric') ||
          /cod|code|verif|2fa|autentific|authenticat/i.test((box.innerText || '').slice(0, 500) + document.title);
        return hint ? group : null;
      }
    }
    return null;
  }

  function otpTargets(focused) {
    if (focused && isOtpField(focused) && usable(focused)) return [focused];
    const one = deepAll(document, 'input').find((el) => isOtpField(el) && usable(el));
    return one ? [one] : splitOtp();
  }

  /// true dacă a pus codul (atunci nu mai arătăm meniul).
  /// Căsuța cere un cod trimis pe email / SMS / WhatsApp, nu codul din
  /// aplicația de autentificare: acolo nu punem și nu propunem cod 2FA.
  function sentCodeField(el) {
    const box =
      el.closest('form,[role="dialog"],dialog') ??
      el.parentElement?.parentElement?.parentElement ??
      document.body;
    const text = `${(box.innerText || '').slice(0, 2000)} ${el.placeholder || ''} ${el.getAttribute('aria-label') || ''}`.toLowerCase();
    if (/aplica[țt]i[ae] de autentificare|authenticat(or|ion) app|google authenticator/.test(text)) {
      return false;
    }
    return /am trimis|(ți|ti)-am trimis|trimis (un |prin |pe |la )|e-?mail|\bsms\b|whatsapp|mesaj text|we sent|sent (a |you |to )|text message|check your (email|phone)/.test(
      text,
    );
  }

  async function autoOtp(focused = null) {
    if (autoBusy || Date.now() > autoUntil) return false;
    const targets = otpTargets(focused);
    if (!targets || targets.some((t) => autoTried.has(t))) return false;
    if (sentCodeField(targets[0])) return false;
    targets.forEach((t) => autoTried.add(t));
    autoBusy = true;
    try {
      const r = await send({ type: 'autoTotp' });
      if (!r?.code || !targets.every((t) => t.isConnected && !t.value)) return false;
      if (targets.length === 1) setValue(targets[0], r.code);
      else [...r.code].forEach((c, i) => targets[i] && setValue(targets[i], c));
      autoUntil = 0; // o singură dată pe pagină
      hideMenu();
      showToast({ result: 'otpFilled', username: r.username });
      return true;
    } finally {
      autoBusy = false;
    }
  }

  // câmpul de cod apare adesea după logare, fără reîncărcarea paginii
  let autoTimer = 0;
  const autoObs = new MutationObserver(() => {
    if (Date.now() > autoUntil) return autoObs.disconnect();
    clearTimeout(autoTimer);
    autoTimer = setTimeout(() => autoOtp(), 400);
  });
  autoObs.observe(document.documentElement, { childList: true, subtree: true });
  setTimeout(() => autoOtp(), 600);
  /// După „Completează”: pagina de cod poate veni în aceeași pagină.
  function armAutoOtp() {
    autoUntil = Date.now() + 3 * 60 * 1000;
    try {
      autoObs.observe(document.documentElement, { childList: true, subtree: true });
    } catch {}
  }

  // ------------------------------------------------ carduri la plată

  /// Ce căsuță de card e: număr, titular, expirare (împreună sau lună / an)
  /// sau CVV (pe acesta nu-l completăm: îl scrii tu).
  function ccKind(el) {
    if (!(el instanceof HTMLInputElement || el instanceof HTMLSelectElement)) return '';
    const ac = (el.autocomplete || '').toLowerCase();
    if (ac.includes('cc-number')) return 'number';
    if (ac.includes('cc-name')) return 'name';
    if (ac.includes('cc-exp-month')) return 'month';
    if (ac.includes('cc-exp-year')) return 'year';
    if (ac.includes('cc-exp')) return 'exp';
    if (ac.includes('cc-csc')) return 'csc';
    const h = hints(el);
    if (/cvv|cvc|csc|security.?code|cod.?(de.?)?securitate|card.?code/.test(h)) return 'csc';
    if (/card.?num|cardnumber|cc.?num|num[aă]r(ul)?.?(de.?)?card|nr\.?.?card|credit.?card|\bpan\b/.test(h)) return 'number';
    if (/card.?holder|name.?on.?card|cardholder|titular|nume.?(de.?pe|pe).?card|holder.?name/.test(h)) return 'name';
    if (/exp.*month|month.*exp|luna.?expir|exp.?mm\b/.test(h)) return 'month';
    if (/exp.*year|year.*exp|anul.?expir|exp.?yy/.test(h)) return 'year';
    if (/expir|exp.?date|valabil|mm\s*\/\s*(yy|aa)|ll\s*\/\s*aa/.test(h)) return 'exp';
    // „Luna” / „An” simple: doar pe o pagină care are și numărul cardului
    // (altfel ar fi data nașterii etc.)
    if (/\b(month|luna|mm|ll)\b/.test(h) && pageHasCardNumber()) return 'month';
    if (/\b(year|an|anul|yy|yyyy|aa|aaaa)\b/.test(h) && pageHasCardNumber()) return 'year';
    return '';
  }

  function pageHasCardNumber() {
    return deepAll(document, 'input').some((el) => {
      const ac = (el.autocomplete || '').toLowerCase();
      return (
        ac.includes('cc-number') ||
        /card.?num|cardnumber|cc.?num|num[aă]r(ul)?.?(de.?)?card|nr\.?.?card|credit.?card/.test(hints(el))
      );
    });
  }

  /// Banca din numele cardului → culorile cardulețului (fundal, text).
  const BANKS = [
    [/\bbcr\b|comercial/i, 'BCR', '#1d3a7d', '#3f68bd', '#fff'],
    [/revolut/i, 'Revolut', '#1667d9', '#58a2ff', '#fff'],
    [/\bbt\b|transilvania/i, 'BT', '#2a2967', '#5352b0', '#fff'],
    [/\bing\b/i, 'ING', '#ff6200', '#ff9d52', '#fff'],
    [/raiffeisen/i, 'Raiffeisen', '#f2d200', '#fff27a', '#222'],
    [/\bbrd\b/i, 'BRD', '#b50e2a', '#e8455f', '#fff'],
    [/\bcec\b/i, 'CEC', '#0b6b3a', '#2f9d63', '#fff'],
    [/exim/i, 'Exim', '#16257a', '#3a52c8', '#fff'],
    [/unicredit/i, 'UniCredit', '#c4001a', '#ff4d5e', '#fff'],
    [/\botp\b/i, 'OTP', '#3f9a22', '#86d061', '#fff'],
    [/garanti/i, 'Garanti', '#0a7a5a', '#40b38f', '#fff'],
    [/libra/i, 'Libra', '#741d2a', '#ae3a4b', '#fff'],
    [/salt/i, 'Salt', '#151515', '#4a4a4a', '#fff'],
    [/wise/i, 'Wise', '#9fe870', '#cdf6b0', '#163300'],
    [/alpha/i, 'Alpha', '#16437e', '#3667b2', '#fff'],
    [/intesa/i, 'Intesa', '#0a5a3a', '#2f8a63', '#fff'],
    [/patria/i, 'Patria', '#7a0c2e', '#b83a5e', '#fff'],
    [/vista/i, 'Vista', '#003a70', '#2a6db0', '#fff'],
    [/first bank/i, 'First Bank', '#00205b', '#2b4f9a', '#fff'],
  ];

  /// Pune imaginea cardului pe un <canvas>. Un <img> cu data: e oprit de
  /// politica de securitate (CSP) a unor site-uri; createImageBitmap nu e.
  async function drawArt(el, dataUrl) {
    try {
      const bin = atob(dataUrl.split(',')[1] || '');
      const bytes = new Uint8Array(bin.length);
      for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
      const bmp = await createImageBitmap(new Blob([bytes], { type: 'image/jpeg' }));
      const cv = document.createElement('canvas');
      cv.className = 'art';
      cv.width = 160;
      cv.height = Math.round((160 * bmp.height) / bmp.width);
      cv.getContext('2d').drawImage(bmp, 0, 0, cv.width, cv.height);
      el.append(cv);
    } catch (_) {
      /* rămâne cardulețul desenat */
    }
  }

  /// Cardulețul desenat: culoarea băncii, numele ei sus, emblema jos.
  function cardArt(c) {
    const b = BANKS.find(([re]) => re.test(`${c.title} ${c.holder || ''}`));
    const [c1, c2, fg] = b
      ? [b[2], b[3], b[4]]
      : c.brand === 'Visa'
        ? ['#1a1f71', '#3a45b5', '#fff']
        : ['#2b2b2b', '#5a5a5a', '#fff'];
    const mark =
      c.brand === 'Visa'
        ? '<span class="vs">VISA</span>'
        : c.brand === 'Mastercard' || c.brand === 'Maestro'
          ? '<span class="mc"><i class="r"></i><i class="o"></i></span>'
          : c.brand === 'Amex'
            ? '<span class="vs">AMEX</span>'
            : '';
    return `<span class="ccart" data-art="${esc(c.art || '')}" style="background:linear-gradient(135deg,${c1},${c2});color:${fg}"><span class="bk">${esc(b ? b[1] : '')}</span>${mark}</span>`;
  }

  /// Expirat: după ultima zi a lunii de pe card.
  function cardExpired(exp) {
    const m = String(exp || '').match(/(\d{1,2})\s*[/.\-\s]\s*(\d{2,4})/);
    if (!m) return false;
    const y = m[2].length === 2 ? 2000 + Number(m[2]) : Number(m[2]);
    return new Date(y, Number(m[1]), 1) <= new Date();
  }

  /// Un card pe număr (cel cu expirarea cea mai nouă; la egalitate, cel cu
  /// nume), cele valabile primele.
  function sortCards(items) {
    const key = (c) => {
      const m = String(c.expiry || '').match(/(\d{1,2})\D+(\d{2,4})/);
      return m ? (m[2].length === 2 ? 2000 + Number(m[2]) : Number(m[2])) * 100 + Number(m[1]) : 0;
    };
    const best = new Map();
    for (const c of items) {
      const k = `${c.brand}|${c.last4}`;
      const o = best.get(k);
      const named = (x) => (x.title && x.title !== x.brand ? 1 : 0);
      if (!o || key(c) > key(o) || (key(c) === key(o) && named(c) > named(o))) best.set(k, c);
    }
    // la plată: doar cardurile bune; anulate / expirate nu se mai arată
    // (și cele cu „anulat” în nume, chiar dacă nu au bifa „anulat”)
    return [...best.values()].filter(
      (c) => !c.cancelled && !/anulat|cancel/i.test(c.title || '') && !cardExpired(c.expiry),
    );
  }

  async function showCardMenu(field) {
    const r = await send({ type: 'pageCards' });
    if (!r) return;
    if (r.locked) {
      if (r.loggedIn === false) return;
      menu.innerHTML = `<div class="head">💳 Notițe · carduri</div><div class="note">🔒 Notițe e blocat. Deschide iconița extensiei ca să-l deblochezi.</div>`;
    } else {
      const cards = sortCards(r.items);
      if (!cards.length) return hideMenu();
      // ca la Google: cardulețul băncii, numele cardului, apoi
      // „Mastercard ••0923 • 08/28”; cele expirate la final, estompate
      menu.innerHTML =
        '<div class="head">💳 Notițe · carduri</div>' +
        cards
          .map(
            (c) =>
              `<div class="item acc${c.expired ? ' expired' : ''}" tabindex="0" data-card="${esc(c.id)}">${cardArt(c)}<span class="txt"><span class="t">${esc(c.title)}</span><span class="s">${esc(`${c.brand} ••${c.last4}${c.expiry ? ` • ${c.expiry}` : ''}`)}${c.expired ? ` · <b class="exp">${c.cancelled ? 'anulat' : 'expirat'}</b>` : ''}</span></span></div>`,
          )
          .join('');
      // imaginea cardului, dacă pagina o lasă să se încarce (altfel rămâne
      // cardulețul desenat)
      for (const el of menu.querySelectorAll('.ccart[data-art]')) {
        if (!el.dataset.art) continue;
        drawArt(el, el.dataset.art);
      }
    }
    place(field);
    menu.hidden = false;
    menuFor = field;
  }

  /// Opțiunea dintr-o listă derulantă care se potrivește (ex. „08”, „8”,
  /// „2029”, „29”), sau căsuța completată direct.
  function setChoice(el, wanted) {
    if (el instanceof HTMLSelectElement) {
      // la fel de bun: „08 - August”, „8”, „2029”, „29” (număr de la început)
      const nums = new Set(wanted.filter((w) => /^\d+$/.test(w)).map(Number));
      const lead = (s) => {
        const m = String(s).trim().match(/^0*(\d{1,4})(?!\d)/);
        return m ? Number(m[1]) : NaN;
      };
      const opt =
        [...el.options].find((o) =>
          wanted.some((w) => o.value.trim() === w || o.textContent.trim() === w),
        ) ??
        [...el.options].find((o) => nums.has(lead(o.value)) || nums.has(lead(o.textContent)));
      if (!opt) return;
      el.value = opt.value;
      el.dispatchEvent(new Event('input', { bubbles: true, composed: true }));
      el.dispatchEvent(new Event('change', { bubbles: true, composed: true }));
      return;
    }
    setValue(el, wanted[0]);
  }

  const visibleTxt = (el) => (el.textContent || '').trim();

  /// Atingere ca de la mouse (pagina își deschide lista proprie).
  function clickLike(el) {
    for (const t of ['pointerdown', 'mousedown', 'pointerup', 'mouseup', 'click']) {
      el.dispatchEvent(new MouseEvent(t, { bubbles: true, composed: true, cancelable: true, view: window }));
    }
  }

  /// Listă derulantă făcută de pagină (nu <select>): o deschidem și
  /// alegem opțiunea cu numărul căutat („08”, „8 - August”, „2029”, „29”).
  function customPick(trigger, nums) {
    clickLike(trigger);
    setTimeout(() => {
      const lead = (s) => {
        const m = String(s).trim().match(/^0*(\d{1,4})(?!\d)/);
        return m ? Number(m[1]) : NaN;
      };
      const opt = deepAll(document, '[role="option"], li, [class*="option"], [class*="item"], [data-value]').find(
        (o) => visible(o) && visibleTxt(o).length <= 24 && nums.has(lead(visibleTxt(o))),
      );
      if (opt) clickLike(opt);
    }, 180);
  }

  /// Listele „Luna” / „An” care nu sunt <select> nici <input>.
  function fillCustomDropdowns(d) {
    if (!pageHasCardNumber()) return;
    const nums = {
      month: new Set([Number(d.month)]),
      year: new Set([Number(d.year), Number(d.year.slice(-2))]),
    };
    let delay = 0;
    for (const el of deepAll(document, 'div,span,button,a,p')) {
      if (!visible(el) || el.children.length > 2) continue;
      const t = visibleTxt(el).toLowerCase();
      const kind = /^(luna|ll|mm|month)$/.test(t) ? 'month' : /^(an|anul|aa|aaaa|yy|yyyy|year)$/.test(t) ? 'year' : '';
      if (!kind) continue;
      setTimeout(() => customPick(el, nums[kind]), delay);
      delay += 400;
    }
  }

  /// Cât completăm cardul, atingerea căsuțelor nu redeschide meniul.
  let fillingCard = false;

  /// Completează căsuțele cardului din acest document (fără CVV), apoi
  /// pune cursorul în căsuța CVV, ca să-l scrii tu.
  function fillCardFields(d) {
    fillingCard = true;
    try {
      fillCardInner(d);
    } finally {
      hideMenu();
      const csc = deepAll(document, 'input').find(
        (el) => ccKind(el) === 'csc' && visible(el) && !el.disabled,
      );
      csc?.focus();
      setTimeout(() => (fillingCard = false), 300);
    }
  }

  function fillCardInner(d) {
    const yy = d.year.slice(-2);
    const mm = d.month;
    for (const el of deepAll(document, 'input,select')) {
      if (el.disabled || !visible(el)) continue;
      const k = ccKind(el);
      if (el.readOnly) {
        // listă derulantă a paginii, cu căsuță doar-citire
        if (k === 'month') customPick(el, new Set([Number(mm)]));
        else if (k === 'year') customPick(el, new Set([Number(d.year), Number(yy)]));
        continue;
      }
      if (k === 'number') setValue(el, d.number);
      else if (k === 'name' && d.holder) setValue(el, d.holder);
      else if (k === 'month') setChoice(el, [mm, String(Number(mm))]);
      else if (k === 'year') {
        // căsuță de text: 2 sau 4 cifre, după cât lasă pagina
        const short = el instanceof HTMLInputElement &&
          (el.maxLength === 2 || (/yy|aa/.test(hints(el)) && !/yyyy|aaaa/.test(hints(el))));
        if (el instanceof HTMLInputElement) setValue(el, short ? yy : d.year);
        else setChoice(el, [d.year, yy]);
      }
      else if (k === 'exp' && mm) {
        const h = hints(el);
        const long = /yyyy|aaaa/.test(h) || el.maxLength >= 7;
        const sep = el.maxLength === 4 ? '' : '/';
        setValue(el, `${mm}${sep}${long ? d.year : yy}`);
      }
    }
    fillCustomDropdowns(d);
  }

  function maybeShow(el) {
    if (!(el instanceof HTMLInputElement)) return;
    // căsuțele cardului (fără CVV): meniul cu cardurile salvate
    const ck = ccKind(el);
    if (ck && fillingCard) return;
    if (ck && ck !== 'csc') {
      showCardMenu(el);
      return;
    }
    if (cardOnly) return;
    if (isOtpField(el)) {
      autoOtp(el).then((done) => {
        if (!done) showOtpMenu(el);
      });
      return;
    }
    // codul 2FA în căsuțe separate (câte o cifră): meniul cu codul, la clic
    if (el.maxLength === 1 && splitOtp()?.includes(el)) {
      autoOtp().then((done) => {
        if (!done) showOtpMenu(el);
      });
      return;
    }
    const isPw = isPasswordField(el);
    const isUser = !isPw && el.matches(USER_SEL) && (passwordFields().length > 0 || /user|mail|login|email|account|acct|signin/i.test(`${el.name} ${el.id} ${el.autocomplete}`));
    if (isPw || isUser) showMenu(el);
  }

  document.addEventListener('focusin', (e) => maybeShow(realTarget(e)), true);
  // căsuța selectată de pagină ÎNAINTE să pornească scriptul (ex. parola la
  // Google): n-a mai venit „focusin”, deci o verificăm noi
  for (const delay of [300, 1500]) {
    setTimeout(() => {
      const a = deepActive();
      if (menu.hidden && a instanceof HTMLInputElement) maybeShow(a);
    }, delay);
  }
  document.addEventListener('click', (e) => {
    if (host.contains(e.target) || e.target === host) return;
    const t = realTarget(e);
    // clic din nou în câmpul deja selectat: panoul reapare
    if (t instanceof HTMLInputElement && menu.hidden) {
      maybeShow(t);
      return;
    }
    // eticheta căsuței (la unele site-uri stă PESTE ea) nu închide panoul
    const around =
      t === menuFor ||
      [...(menuFor?.labels ?? [])].some((l) => l.contains(t)) ||
      (t instanceof Element &&
        t !== document.body &&
        t.contains(menuFor) &&
        t.getBoundingClientRect().height < 160);
    if (menuFor && !around) hideMenu();
  }, true);
  // la derulare panoul se mută odată cu căsuța (unele site-uri derulează
  // singure imediat ce o selectezi — nu are voie să dispară); se ascunde doar
  // dacă iese căsuța din ecran. Derularea ÎN panou (lista lungă) nu contează.
  let scrollFrame = 0;
  addEventListener(
    'scroll',
    (e) => {
      if (e.target === host || host.contains(e.target)) return;
      if (menu.hidden || !menuFor || scrollFrame) return;
      scrollFrame = requestAnimationFrame(() => {
        scrollFrame = 0;
        if (menu.hidden || !menuFor) return;
        const r = menuFor.getBoundingClientRect();
        if (r.bottom < 0 || r.top > innerHeight) hideMenu();
        else place(menuFor);
      });
    },
    true,
  );

  // ----------------------------------------------- prinderea parolei

  function capture(scope) {
    if (cardOnly) return; // cadrul procesatorului de plăți: doar carduri
    // un câmp de cod 2FA (chiar de tip parolă) nu e o parolă de salvat
    const looksLikeCode = (p) => {
      if (!/^\d{6,10}$/.test(p.value)) return false;
      const h = `${p.name} ${p.id} ${p.placeholder} ${p.getAttribute('aria-label') || ''}`.toLowerCase();
      return (
        p.autocomplete === 'one-time-code' ||
        /otp|2fa|mfa|totp|one.?time|verif|authenticat|security.?code|passcode|cod(ul)?\b|code|token|pin/.test(h)
      );
    };
    const pws = passwordFields(scope ?? document).filter((p) => p.value && !looksLikeCode(p));
    if (!pws.length && passwordFields(scope ?? document).some((p) => p.value && looksLikeCode(p))) return;
    if (!pws.length) {
      // pas intermediar: doar utilizatorul (ex. Google)
      const u = deepAll(scope ?? document, USER_SEL).find(
        (el) => visible(el) && el.value && /mail|user|login|identifier|phone|account|acct|signin/i.test(`${el.name} ${el.id} ${el.autocomplete} ${el.type}`),
      );
      if (u) send({ type: 'usernameStep', username: u.value.trim() });
      return;
    }
    // la înregistrare / schimbare: parola nouă (sau, altfel, ultima)
    const pw = pws.filter(isNewPassword).pop() ?? pws[pws.length - 1];
    const change = isChangeForm(pws);
    const user = change ? clearUserField(scope) : userFieldFor(pws[0]);
    send({
      type: 'captured',
      username: user?.value?.trim() ?? '',
      password: pw.value,
      change,
    }).then((info) => {
      showToast(info);
      // afișat deja aici: nu-l mai repetăm pe pagina următoare dacă nu
      // s-a navigat
      if (info && isTop) setTimeout(() => send({ type: 'takeToast' }), 4000);
    });
  }

  document.addEventListener('submit', (e) => capture(e.target), true);
  document.addEventListener(
    'click',
    (e) => {
      const b = e
        .composedPath()
        .find(
          (n) =>
            n instanceof Element &&
            n.matches('button,input[type="submit"],input[type="button"],[role="button"],a'),
        );
      if (!b) return;
      const label = `${b.innerText || b.value || ''} ${b.id} ${b.name || ''}`.toLowerCase();
      const isSubmit = b.type === 'submit' || /log ?in|sign ?in|sign ?up|conect|autentific|intr[ăa]|înregistr|inregistr|creeaz|register|continu|next|următor|urmator|salveaz|save|submit|trimite/.test(label);
      if (isSubmit) capture(b.closest('form') ?? document);
    },
    true,
  );
  document.addEventListener(
    'keydown',
    (e) => {
      const t = realTarget(e);
      if (e.key === 'Enter' && t instanceof HTMLInputElement) {
        capture(t.form ?? document);
      }
    },
    true,
  );

  // ----------------------------------------------------------- mesaje

  let toastTimer = 0;
  function showToast(info) {
    if (!info || !info.result || info.result === 'same' || info.result === 'loggedOut') return;
    const who = info.username ? ` (${esc(info.username)})` : '';
    let html;
    if (info.result === 'new') {
      html = `🔑 Parola pentru <b>${esc(info.site)}</b>${who} a fost salvată în Notițe.
        <div class="row"><button class="sec" data-a="undo">Anulează</button><button class="pri" data-a="ok">OK</button></div>`;
    } else if (info.result === 'updated') {
      html = `🔑 Parola nouă pentru <b>${esc(info.site)}</b>${who} a fost salvată în Notițe (cea veche rămâne în istoric).
        <div class="row"><button class="sec" data-a="undo">Anulează</button><button class="pri" data-a="ok">OK</button></div>`;
    } else if (info.result === 'ask') {
      html = `Salvezi parola pentru <b>${esc(info.site)}</b>${who} în Notițe?
        <div class="row"><button class="sec" data-a="ok">Nu acum</button><button class="pri" data-a="save">Salvează</button></div>`;
    } else if (info.result === 'askUpdate') {
      html = `Ai folosit altă parolă pentru <b>${esc(info.site)}</b>${who}. O actualizez în Notițe? <span style="opacity:.75">(Dacă logarea n-a reușit, alege „Nu”.)</span>
        <div class="row"><button class="sec" data-a="ok">Nu</button><button class="pri" data-a="save">Actualizează</button></div>`;
    } else if (info.result === 'generatedKept') {
      html = `🔑 Parola generată e ținută minte în Notițe (${info.count > 1 ? `la cele ${info.count} conturi` : 'la contul'} <b>${esc(info.site)}</b>). După ce o salvezi pe site, confirm-o din iconița Notițe („Folosește-o”) sau din aplicație.
        <div class="row"><button class="pri" data-a="ok">OK</button></div>`;
    } else if (info.result === 'cardFilled') {
      html = `💳 Am completat cardul <b>${esc(info.label)}</b>.${info.cvv ? `<div style="margin-top:8px">CVV: <b class="cvv" style="font-size:18px;letter-spacing:2px">${esc(info.cvv)}</b> — scrie-l tu în căsuța CVV.</div>` : ' Scrie tu CVV-ul.'}
        <div class="row">${info.cvv ? `<button class="sec" data-a="cvv" data-v="${esc(info.cvv)}">Copiază CVV</button>` : ''}<button class="pri" data-a="ok">OK</button></div>`;
    } else if (info.result === 'otpFilled') {
      html = `${AUTH_SVG} Codul 2FA din Notițe${who} a fost completat. Apasă tu butonul de confirmare de pe site.
        <div class="row"><button class="pri" data-a="ok">OK</button></div>`;
    } else if (info.result === 'locked') {
      html = `🔒 Notițe e blocat. Parola pentru <b>${esc(info.site)}</b>${who} va fi salvată când îl deblochezi din iconița extensiei.
        <div class="row"><button class="pri" data-a="ok">OK</button></div>`;
    } else return;
    toastEl.innerHTML = html;
    attach();
    toastEl.hidden = false;
    clearTimeout(toastTimer);
    toastTimer = setTimeout(
      () => (toastEl.hidden = true),
      info.result === 'cardFilled' ? 60000 : 12000,
    );
  }

  toastEl.addEventListener('click', async (e) => {
    const a = e.target.closest('button')?.dataset.a;
    if (!a) return;
    if (a === 'cvv') {
      if (!e.isTrusted) return;
      await navigator.clipboard.writeText(e.target.closest('button').dataset.v).catch(() => {});
      e.target.closest('button').textContent = 'Copiat ✓';
      // golit din clipboard după 30 de secunde
      setTimeout(() => navigator.clipboard.writeText('').catch(() => {}), 30000);
      return;
    }
    if (a === 'undo') {
      await send({ type: 'undo' });
      toastEl.innerHTML = 'Am anulat salvarea.';
      setTimeout(() => (toastEl.hidden = true), 2500);
      return;
    }
    if (a === 'save') {
      const r = await send({ type: 'savePendingFromPage' });
      if (r) return showToast({ ...r, site: location.hostname.replace(/^www\./, '') });
    }
    toastEl.hidden = true;
  });

  chrome.runtime.onMessage.addListener((msg) => {
    if (msg?.type === 'doFill' && !cardOnly) {
      fill(msg.username, msg.password);
      armAutoOtp();
    }
    if (msg?.type === 'doCardFill') fillCardFields(msg);
    if (msg?.type === 'cardFilled' && isTop) {
      showToast({ result: 'cardFilled', label: msg.label, cvv: msg.cvv });
    }
  });

  // mesajul rămas de la pagina anterioară (logarea a navigat)
  if (isTop) send({ type: 'takeToast' }).then(showToast);
})();
