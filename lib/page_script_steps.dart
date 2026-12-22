// Page script, part 2: the step functions (login, phone, date, slot, devotees...).
import 'page_script_helpers.dart';

const kJsSteps = r'''
  // ---------- public API ----------
  // Seva cards: a green "NNN Available" tile inside a card that also says "N Persons" / price.
  function sevaCardList() {
    const tiles = [...document.querySelectorAll('div,span,p')].filter(
      (e) => vis(e) && e.childElementCount <= 3 &&
        /^\d+\s*available$/i.test((e.innerText || '').replace(/\s+/g, ' ').trim())
    );
    const inner = tiles.filter((t) => !tiles.some((o) => o !== t && t.contains(o)));
    const out = [];
    for (const t of inner) {
      let c = t;
      for (let i = 0; i < 6 && c.parentElement; i++) {
        c = c.parentElement;
        if (/persons?/i.test(c.innerText || '') && (c.innerText || '').length < 300) break;
      }
      const text = (c.innerText || '').replace(/\s+/g, ' ').trim();
      const m = /(\d+)\s*available/i.exec(text);
      out.push({ card: c, text, avail: m ? parseInt(m[1], 10) : 0 });
    }
    return out;
  }

  window.__ttd = {
    v: 4,
    state,

    openLogin() {
      return run(async () => {
        // Already past the login (calendar page is open): carry on from "Pick date".
        if (!loginOpen() && calHeader()) {
          return done(true, 'Already on the booking page', { skip: true, jump: 4 });
        }
        if (loginOpen()) return done(true, 'Login box is open');
        window.scrollTo(0, 0);
        await sleep(300);
        if (present(['login', 'log in', 'sign in']) && clickText(['login', 'log in', 'sign in'], true)) {
          await sleep(1000);
          if (loginOpen()) return done(true, 'Opened login');
        }
        const t = loginTargets();
        if (!t.length) return done(false, 'Login icon not found (' + lastIconInfo + ')');
        if (iconKind(t[0]) === 'logout') return done(true, 'Already signed in', { skip: true });
        state.iconClicks++;
        const tried = [];
        for (const el of t.slice(0, 4)) {
          if (iconKind(el) === 'logout') continue;
          tried.push(descr(el));
          fireClick(el);
          await sleep(1000);
          if (loginOpen()) return done(true, 'Opened login');
        }
        done(false, 'Tapped ' + tried.join(', ') + ' but no login box appeared.');
      });
    },

    // Reports what the phone box looks like right now (for the log screen).
    probe() {
      return run(async () => {
        const el = phoneInput();
        const a = deepActive();
        const btn = getOtpButton();
        const inputs = deepAll('input,textarea')
          .map((e) => {
            const r = e.getBoundingClientRect();
            return (
              e.tagName.toLowerCase() + '[' + (e.type || '') +
              (e.readOnly ? ',readonly' : '') +
              (e.disabled ? ',disabled' : '') +
              (vis(e) ? '' : ',hidden') +
              ',w=' + Math.round(r.width) +
              ',v="' + e.value + '"' +
              (e.maxLength > 0 && e.maxLength < 100000 ? ',max=' + e.maxLength : '') +
              (e.inputMode ? ',mode=' + e.inputMode : '') + ']'
            );
          })
          .join(' ');
        const attrs = el
          ? [...el.attributes].filter((x) => x.name !== 'style').map((x) => x.name + '=' + x.value).join(' ')
          : '-';
        const pr = el ? reactPropsFor(el) : null;
        done(true, 'probe', {
          info:
            'box=' + (el ? '"' + el.value + '"' : 'none') +
            ' pageFocus=' + document.hasFocus() +
            ' active=' + (a ? a.tagName.toLowerCase() + (a === el ? '(the box)' : '(other)') : 'none') +
            ' fw=' + (el ? frameworkHint(el) : '-') +
            ' otpBtn=' + (btn ? (isDisabled(btn) ? 'disabled' : 'enabled') : 'none') +
            ' inputs=' + inputs +
            ' attrs=' + attrs +
            ' reactProps=' + (pr ? Object.keys(pr).join(',') : '-'),
        });
      });
    },

    // Gets the phone box ready (focused, old digits cleared) before the app types into it.
    prepPhone(p) {
      return run(async () => {
        let el = phoneInput();
        if (!el && getOtpButton()) el = await focusPhoneByTap();
        if (!el) return done(false, 'Waiting for the phone box...');
        bring(el);
        el.focus();
        try {
          el.click();
        } catch (e) {}
        await sleep(250);
        const val = el.value || '';
        const prefix = (val.match(/^\D*91\D*/) || [''])[0];
        let d = digits(val);
        if (/\(\s*\+?\s*91|\+\s*91/.test(val)) d = d.slice(2);
        if (d === p) return done(true, 'typed', { typed: true });
        if (d.length) {
          try {
            el.setSelectionRange(prefix.length, val.length);
            document.execCommand('delete');
          } catch (e) {}
          await sleep(300);
        }
        try {
          el.setSelectionRange(el.value.length, el.value.length);
        } catch (e) {}
        done(true, 'ready', { ready: true });
      });
    },

    // Finds the first OTP box so the app can tap it and type the code from the SMS.
    prepOtp() {
      return run(async () => {
        const boxes = [...document.querySelectorAll('input')].filter(
          (e) => vis(e) && e.maxLength === 1 && /^(tel|text|number)$/i.test(e.type || 'text'));
        if (boxes.length < 4) return done(false, 'OTP boxes not visible');
        const el = boxes[0];
        bring(el);
        await sleep(200);
        const rc = el.getBoundingClientRect();
        done(true, 'ready', {
          count: boxes.length,
          x: rc.left + rc.width / 2,
          y: rc.top + rc.height / 2,
          iw: window.innerWidth,
        });
      });
    },

    // ---------- Arjitha Seva ----------

    // Picks the wanted seva in the "Select Seva" dropdown.
    selectSeva(a) {
      return run(async () => {
        if (!a.seva || norm(a.seva) === 'all') return done(true, 'All sevas');
        const lab = labelEls(['select seva'])[0];
        if (!lab) return done(false, 'Waiting for the Select Seva box...');
        const ctl = controlFor(lab);
        const want = norm(a.seva);
        // Text shown in the box itself, without the open list that lives inside the same wrapper.
        const boxValue = (c) => {
          const k = c.cloneNode(true);
          k.querySelectorAll('li,ul,[role=listbox],[role=option],mat-option').forEach((n) => n.remove());
          return (k.textContent || '').trim();
        };
        // Only "selected" when the box itself shows just this seva (not an open list
        // or a big container that happens to contain the name).
        const boxTxt = norm(boxValue(ctl));
        const others = ['unjal seva', 'arjitha brahmotsavam', 'sahasra deepalankara seva', 'pushpayagam', 'float festival', 'kalyanotsavam']
          .filter((n) => n !== want);
        if (boxTxt.includes(want) && boxTxt.length <= want.length + 30 && !others.some((n) => boxTxt.includes(n)))
          return done(true, 'Seva already selected');
        // Native <select>: set the value directly.
        const sel = ctl.querySelector('select') || (lab.parentElement && lab.parentElement.querySelector('select'));
        if (sel) {
          const o = [...sel.options].find((x) => norm(x.textContent) === want) ||
            [...sel.options].find((x) => norm(x.textContent).includes(want));
          if (o) {
            sel.value = o.value;
            sel.dispatchEvent(new Event('input', { bubbles: true }));
            sel.dispatchEvent(new Event('change', { bubbles: true }));
            await sleep(500);
            return done(true, 'Seva: ' + a.seva);
          }
        }
        // The list only exists in the page while it is open. Never click the box from
        // here (that would close an open list); the app taps it for real instead.
        const letters = (x) => String(x || '').toLowerCase().replace(/[^a-z]/g, '');
        const wl = letters(a.seva);
        const optEls = () =>
          deepAll('li[class*=istItem],li[class*=ropdown],mat-option,[role=option],.mat-option,.mat-mdc-option,li')
            .filter((e) => vis(e) && (e.textContent || '').trim().length < 60);
        const listItems = () => optEls();
        const pick = () => {
          const it = optEls();
          return it.find((e) => letters(e.textContent) === wl) ||
            it.find((e) => wl.length >= 6 && letters(e.textContent).startsWith(wl.slice(0, 7))) ||
            it.find((e) => letters(e.textContent).includes(wl)) || null;
        };
        let opt = pick();
        if (!opt && (state.sevaTap || 0) < 3) {
          state.sevaTap = (state.sevaTap || 0) + 1;
          bring(ctl);
          await sleep(250);
          const r = ctl.getBoundingClientRect();
          return done(false, 'Opening the seva list...', {
            needTap: true,
            x: r.left + r.width * 0.5,
            y: r.top + r.height * 0.5,
            iw: window.innerWidth,
          });
        }
        if (!opt) {
          const seen = [...new Set(optEls().map((e) => (e.textContent || '').trim()))].slice(0, 14).join(' | ');
          const near = deepAll('*').filter((e) => vis(e) && e.childElementCount === 0 && /unjal|kalyan|pushpa/i.test(e.textContent || ''))
            .slice(0, 3).map((e) => e.tagName.toLowerCase() + '.' + String(e.className || '').split(' ')[0]).join(' ; ');
          post({ type: 'log', msg: 'seva options: ' + (seen || 'none') + ' | like: ' + (near || 'none') });
          state.sevaTap = 0;
          return done(false, seen ? 'Seva "' + a.seva + '" is not in the list now: ' + seen : 'Could not open the seva list');
        }
        bring(opt);
        await sleep(150);
        fireClick(opt);
        await sleep(700);
        const chosen = () => {
          const l2 = labelEls(['select seva'])[0];
          return !!l2 && letters(boxValue(controlFor(l2))).includes(wl.slice(0, 7));
        };
        if (chosen()) { state.sevaTap = 0; return done(true, 'Seva: ' + a.seva); }
        if (!state.optTap) {
          // The page ignored the script click: tap the option with a real finger.
          state.optTap = 1;
          const q = opt.getBoundingClientRect();
          return done(false, 'Choosing the seva...', { needTap: true, x: q.left + q.width / 2, y: q.top + q.height / 2, iw: window.innerWidth });
        }
        state.optTap = 0;
        done(false, 'Tapped "' + a.seva + '" but it was not selected');
      });
    },

    // The seva cards (with "449 Available") appear after the user taps a date.
    sevaCards() {
      return run(async () => {
        const n = sevaCardList().length;
        done(n > 0, n > 0 ? 'Seva slots shown' : 'Tap your date on the calendar');
      });
    },

    // Selects the wanted seva time (or the one with the most seats), then the ticket count.
    sevaPick(a) {
      return run(async () => {
        let cards = sevaCardList();
        if (!cards.length) {
          if (!state.sevaDiag || state.sevaDiag < 2) {
            state.sevaDiag = (state.sevaDiag || 0) + 1;
            const body = (document.body.innerText || '').replace(/\s+/g, ' ');
            const i = body.toLowerCase().indexOf('seva slots');
            post({ type: 'log', msg: 'page after date: ' + (i >= 0 ? body.slice(i, i + 700) : body.slice(0, 500)) });
            const av = deepAll('*').filter((e) => vis(e) && e.childElementCount <= 2 && /available/i.test(e.textContent || '') && (e.textContent || '').length < 40).slice(0, 4)
              .map((e) => e.tagName.toLowerCase() + '[' + (e.textContent || '').trim() + ']').join(' ; ');
            post({ type: 'log', msg: 'available-like: ' + (av || 'none') });
          }
          return done(false, 'Waiting for the seva list...');
        }
        if (a.seva && norm(a.seva) !== 'all') {
          const f = cards.filter((x) => norm(x.text).includes(norm(a.seva)));
          if (f.length) cards = f;
        }
        let pool = cards.filter((x) => x.avail > 0);
        if (!pool.length) return done(false, 'No seats available in the list');
        let note = '';
        const want = (a.slots || []).map(norm).filter(Boolean);
        if (want.length) {
          const m = pool.filter((x) => want.some((w) => norm(x.text).includes(w)));
          if (!m.length) return done(false, 'Time "' + a.slots[0] + '" is not in the list');
          pool = m;
        } else {
          note = ' (most seats)';
        }
        pool.sort((x, y) => y.avail - x.avail);
        const best = pool[0];
        const clickCard = () => {
          const radio = best.card.querySelector('input[type=radio]');
          bring(best.card);
          if (radio) {
            fireClick(radio);
          } else {
            fireClick(best.card);
          }
          return radio;
        };
        const radio = clickCard();
        await sleep(600);
        if (radio && !radio.checked) {
          fireClick(best.card);
          await sleep(500);
        }
        // Tickets: one ticket covers N persons (card says "2 Persons").
        const pm = /(\d+)\s*persons?/i.exec(best.text);
        const persons = pm ? parseInt(pm[1], 10) : 1;
        const tickets = Math.max(1, Math.ceil((a.count || 1) / persons));
        let tmsg = '';
        if (tickets > 1) {
          const two = String(tickets).padStart(2, '0');
          let r = await fillDropdown(['number of tickets'], two, 0);
          if (!r.ok) r = await fillDropdown(['number of tickets'], String(tickets), 0);
          tmsg = r.ok ? ', tickets ' + two : ', set tickets to ' + two + ' yourself';
          await sleep(500);
          // The list may refresh after the ticket count changes: keep our card selected.
          const again = sevaCardList().find((x) => x.text === best.text);
          if (again) {
            const rr = again.card.querySelector('input[type=radio]');
            if (rr && !rr.checked) fireClick(rr);
          }
        }
        const label = best.text.replace(/\d+\s*available/i, '').trim().slice(0, 50);
        done(true, 'Selected ' + label + ' - ' + best.avail + ' available' + note + tmsg);
      });
    },

    // Final page: presses "Pay Now".
    payNow() {
      return run(async () => {
        const dis = (e) => {
          const b = e.closest('button') || e;
          return !!b.disabled || b.getAttribute('aria-disabled') === 'true' || /disabled/i.test(String(b.className || ''));
        };
        const all = [...document.querySelectorAll('button,[role=button],a,input[type=button],input[type=submit]')].filter(
          (e) => vis(e) && ['pay now', 'make payment', 'proceed to pay'].includes(norm(e.innerText || e.value || ''))
        );
        if (!all.length) return done(false, 'Waiting for the Pay Now button...');
        const ok = all.filter((e) => !dis(e));
        if (!ok.length) return done(false, 'Pay Now is greyed out');
        const b = ok[ok.length - 1];
        bring(b);
        await sleep(300);
        fireClick(b);
        await sleep(900);
        done(true, 'Pay Now pressed');
      });
    },

    // Presses Continue (always), used after the pilgrim details are filled.
    goContinue() {
      return run(async () => {
        const isCont = (e) => ['continue', 'proceed', 'next'].includes(norm(e.innerText || e.textContent));
        const all = [...document.querySelectorAll('button,[role=button],a,input[type=button],input[type=submit],div,span')]
          .filter((e) => vis(e) && e.childElementCount <= 2 && isCont(e));
        const dis = (e) => {
          const b = e.closest('button') || e;
          return !!b.disabled || b.getAttribute('aria-disabled') === 'true' || /disabled/i.test(String(b.className || ''));
        };
        const btns = all.filter((e) => !dis(e));
        if (!btns.length) {
          if (all.length) {
            return done(false, 'Continue is greyed out - a required field is still empty. Fill it (or tap Skip).');
          }
          return done(false, 'Waiting for the Continue button...');
        }
        const b0 = btns[btns.length - 1];
        const b = b0.closest('button') || b0;
        bring(b);
        await sleep(300);
        b.click();
        await sleep(1200);
        done(true, 'Pressed Continue');
      });
    },

    // True while TTD shows its "virtual queue" / waiting-room page.
    inQueue() {
      return run(async () => {
        const t = ((document.body && document.body.innerText) || '').toLowerCase();
        const flat = t.replace(/\s+/g, ' ').trim();
        // The waiting screen shows only a countdown clock like "10:03".
        const clock = flat.length < 60 && /\b\d{1,2}:\d{2}(:\d{2})?\b/.test(flat);
        const q = t.includes('virtual queue') || t.includes('placed in a queue') || t.includes('waiting room') || clock;
        done(q, q ? 'TTD waiting screen: the site will let you in at the shown time' : '');
      });
    },

    // Presses the Login button on the OTP dialog once the code is typed.
    submitOtp() {
      return run(async () => {
        for (let i = 0; i < 12; i++) {
          const m = [...document.querySelectorAll('button,[role=button]')].filter(
            (e) => vis(e) && norm(e.innerText) === 'login');
          const b = m[m.length - 1];
          if (b && !isDisabled(b)) {
            fireClick(b);
            await sleep(600);
            return done(true, 'Login pressed');
          }
          await sleep(300);
        }
        done(false, 'Login button not ready');
      });
    },

    fillPhone(p) {
      return run(async () => {
        let el = phoneInput();
        if (!el && getOtpButton()) el = await focusPhoneByTap();
        if (!el) {
          return done(
            false,
            getOtpButton() ? 'Phone box not found. ' + phoneDiag() : 'Waiting for the phone box...'
          );
        }
        // Typing only works while the page really has focus (a real tap gives it).
        let have = digits(el.value || '');
        if (/\(\s*\+?\s*91|\+\s*91/.test(el.value || '')) have = have.slice(2);
        if (have !== p && !document.hasFocus() && (state.tapTries || 0) < 1) {
          state.tapTries = (state.tapTries || 0) + 1;
          const rc = el.getBoundingClientRect();
          return done(false, 'Tap the phone box once and I will fill the number', {
            needTap: true,
            x: rc.left + rc.width * 0.6,
            y: rc.top + rc.height / 2,
            iw: window.innerWidth,
          });
        }
        if (el.isContentEditable && el.tagName !== 'INPUT') {
          el.focus();
          try {
            document.execCommand('selectAll');
            document.execCommand('insertText', false, p);
          } catch (e) {}
        }
        let ok;
        let how = '';
        if (el.isContentEditable && el.tagName !== 'INPUT') {
          ok = digits(el.innerText).endsWith(p);
        } else {
          const r = await typePhone(el, p);
          ok = r.ok;
          how = r.how;
        }
        await sleep(250);
        if (!ok) return done(false, 'Could not type the number (box shows "' + (el.value || '') + '") ' + how);
        let btn = getOtpButton();
        if (btn && isDisabled(btn)) {
          // The page may only trust real key events: type the number again key by key.
          await sleep(800);
          btn = getOtpButton();
        }
        if (!btn) return done(true, 'Phone filled, tap Get OTP');
        if (isDisabled(btn)) return done(false, 'Number typed but Get OTP is still disabled');
        fireClick(btn);
        await sleep(500);
        done(true, 'Phone filled, OTP requested');
      });
    },

    // True when the Log in box (Get OTP button) is on screen: the site logged us out or asked to sign in.
    loginShown() {
      return run(async () => {
        const b = getOtpButton();
        done(!!b && vis(b), b && vis(b) ? 'Login box is showing' : 'No login box');
      });
    },

    loggedIn() {
      return run(async () => {
        const dlg = inputs(['otp', 'enter otp']);
        if (dlg.length || phoneInput() || otpVisible()) {
          state.sawDialog = true;
          state.gone = 0;
          // Number is typed but the OTP boxes never appeared: press Get OTP again.
          const boxes = [...document.querySelectorAll('input')].filter((e) => vis(e) && e.maxLength === 1);
          const gb = getOtpButton();
          if (boxes.length < 4 && gb && !isDisabled(gb)) {
            state.noBoxes = (state.noBoxes || 0) + 1;
            if (state.noBoxes >= 3 && (state.reclicks || 0) < 3) {
              state.noBoxes = 0;
              state.reclicks = (state.reclicks || 0) + 1;
              fireClick(gb);
              return done(false, 'Pressed Get OTP again (' + state.reclicks + ')');
            }
          } else {
            state.noBoxes = 0;
          }
          return done(false, '');
        }
        const ic = headerIcon();
        if (ic && iconKind(ic) === 'logout') return done(true, 'Signed in');
        if (state.sawDialog) {
          state.gone++;
          if (state.gone >= 2) return done(true, 'Signed in');
        }
        done(false, '');
      });
    },

    click(texts, exact) {
      return run(async () => {
        if (clickText(texts, !!exact)) {
          await sleep(900);
          done(true, 'Opened ' + texts[0]);
        } else {
          if (!window.__ttdClickDiag || Date.now() - window.__ttdClickDiag > 15000) {
            window.__ttdClickDiag = Date.now();
            const hits = [...document.querySelectorAll('a,button,div,span,p,li,h1,h2,h3,h4')]
              .filter((e) => e.children.length < 3 && /darshan|entry|seva|service/i.test(e.innerText || ''))
              .map((e) => (e.innerText || '').replace(/\s+/g, ' ').trim().slice(0, 40) + (vis(e) ? '' : ' [hidden]'))
              .filter((t, i, a) => t && a.indexOf(t) === i)
              .slice(0, 12);
            post({ type: 'log', msg: 'tile diag: ' + (hits.join(' | ') || 'nothing like it on this page') });
          }
          done(false, 'Waiting for "' + texts[0] + '"...');
        }
      });
    },

    pickDate(a) {
      return run(async () => {
        window.__ttdTap = null;
        const ok = await gotoMonth(a.year, a.month - 1);
        if (!ok && window.__ttdTap) {
          const tp = window.__ttdTap;
          window.__ttdTap = null;
          return done(false, 'Moving the calendar...', { needTap: true, x: tp.x, y: tp.y, iw: tp.iw });
        }
        if (!ok) {
          const hh = calHeader();
          let ctx = '';
          if (hh) {
            let c = hh;
            for (let i = 0; i < 3 && c.parentElement; i++) c = c.parentElement;
            ctx = (c.innerText || '').replace(/\s+/g, ' ').slice(0, 160);
          }
          post({ type: 'log', msg: 'calendar text: ' + ctx });
          return done(
            false,
            'Calendar shows ' + (hh ? '"' + hh.innerText.trim() + '"' : 'no month') +
              ', but your date is ' + MONTHS[a.month - 1] + ' ' + a.year +
              '. If that month is not on the calendar, change the date in the app.'
          );
        }
        const hdr = calHeader();
        const top = hdr ? hdr.getBoundingClientRect().bottom : 0;
        const day = String(a.day);
        let c = [
          ...document.querySelectorAll('td,button,a,div,span,li,[role=gridcell]'),
        ].filter((e) => {
          if (!vis(e)) return false;
          const r = e.getBoundingClientRect();
          return norm(e.innerText) === day && r.width <= 150 && r.height <= 150 && r.top >= top - 5 && r.top < top + 800;
        });
        c = c.filter((e) => !c.some((o) => o !== e && e.contains(o)));
        if (!c.length) {
          state.dayWait = (state.dayWait || 0) + 1;
          if (state.dayWait === 3 || state.dayWait === 30) {
            const body = (document.body.innerText || '').replace(/\s+/g, ' ');
            post({ type: 'log', msg: 'no day ' + day + ' yet; header=' + (hdr ? hdr.innerText.trim() : 'none') + ' | page: ' + body.slice(0, 300) });
          }
          return done(false, 'Waiting for day ' + day + ' on the calendar...');
        }
        state.dayWait = 0;
        const cell = c[0];
        const st = dateState(bgOf(cell));
        if (st === 'full') return done(false, 'Quota is full on this date. Pick another date.');
        if (st === 'na') return done(false, 'Slots are not available on this date.');
        if (st === 'notreleased') return done(false, 'Quota is not released for this date yet.');
        fireClick(cell);
        await sleep(900);
        done(true, 'Date ' + day + ' selected');
      });
    },

    tickets(n) {
      return run(async () => {
        const want = String(n);
        const keys = ['number of tickets', 'no of tickets', 'tickets'];
        const s = selects(keys)[0];
        if (s && (await pickFrom(s, want))) return done(true, 'Tickets set to ' + want);
        const labs = labelEls(keys);
        if (!labs[0]) return done(false, 'Waiting for the tickets box...');
        const ctl = controlFor(labs[0]);
        const words = norm(ctl.innerText).split(' ');
        if (words[words.length - 1] === want) return done(true, 'Tickets already ' + want);
        const r = await openAndPick(ctl, want, true);
        done(r.ok, r.ok ? 'Tickets set to ' + want : 'Tickets: ' + r.why);
      });
    },

    slot(a) {
      return run(async () => {
        const all = [...document.querySelectorAll('div,span,p,label,li,mat-radio-button')].filter(
          (e) => vis(e) && (e.innerText || '').length < 90
        );
        let el = null;
        let used = '';
        if (!a.slots || !a.slots.length) {
          // No slot chosen: pick the slot with the most available seats.
          const timeRe = /\b\d{1,2}:\d{2}\s*(am|pm)\b/i;
          const cand = [...document.querySelectorAll('div,label,li,mat-radio-button')].filter((e) => {
            const t = e.innerText || '';
            return vis(e) && t.length < 140 && timeRe.test(t) && /\d+\s*(available|seats?|left)|(available|seats?|left)\D{0,4}\d+/i.test(t);
          });
          const inner = cand.filter((t) => !cand.some((o) => o !== t && t.contains(o)));
          const scored = inner.map((e) => {
            const t = (e.innerText || '').replace(/\s+/g, ' ');
            const rest = t.replace(timeRe, ' ');
            let m = /(\d+)\s*(available|seats?|left|tickets?)/i.exec(rest) || /(available|seats?|left)\D{0,4}(\d+)/i.exec(rest);
            let n = m ? parseInt(m[1].match(/^\d+$/) ? m[1] : m[2], 10) : -1;
            if (n < 0) {
              const nums = (rest.match(/\d+/g) || []).map(Number);
              n = nums.length ? Math.max(...nums) : -1;
            }
            return { e, t, n, full: /\b(sold out|full|not available)\b/i.test(t) };
          }).filter((x) => !x.full);
          if (!scored.length) return done(false, 'Waiting for the slot list...');
          if (!state.slotDiag) {
            state.slotDiag = 1;
            post({ type: 'log', msg: 'slots: ' + scored.map((x) => x.t.slice(0, 40) + ' => ' + x.n).join(' | ') });
          }
          scored.sort((x, y) => y.n - x.n);
          el = scored[0].e;
          const tm = timeRe.exec(scored[0].t);
          used = (tm ? tm[0] : 'most available') + ' (' + scored[0].n + ' available)';
        }
        for (const v of (el ? [] : a.slots)) {
          const w = ' ' + norm(v) + ' ';
          const c = all.filter((e) => (' ' + norm(e.innerText) + ' ').includes(w));
          const pref = c.filter((e) => norm(e.innerText).includes('slot time'));
          const pool = pref.length ? pref : c;
          if (pool.length) {
            el = pool.sort((x, y) => x.innerText.length - y.innerText.length)[0];
            used = v;
            break;
          }
        }
        if (!el) {
          const seen = all
            .map((e) => (e.innerText || '').trim())
            .filter((s) => /^slot time/i.test(s) && s.length < 30)
            .slice(0, 6)
            .join(' | ');
          return done(false, 'Slot ' + (a.slots[0] || '') + ' not found' + (seen ? ' (page shows: ' + seen + ')' : ''));
        }
        let card = el;
        let radio = null;
        for (let i = 0; i < 7 && card; i++) {
          radio = card.querySelector(
            'input[type=radio],mat-radio-button,[role=radio],.mat-radio-outer-circle,.mat-mdc-radio-button'
          );
          if (radio) break;
          card = card.parentElement;
        }
        if (!card) card = el;
        if (/\b(sold out|full|not available)\b/.test(norm(card.innerText)))
          return done(false, 'That slot is full. Pick another slot.');
        if (radio) {
          if (radio.tagName === 'INPUT') radio.click();
          else fireClick(radio);
        } else {
          fireClick(card);
        }
        await sleep(500);
        const inp = card.querySelector('input[type=radio]');
        if (inp && !inp.checked) {
          fireClick(card);
          await sleep(500);
          if (!inp.checked) return done(false, 'Could not tick the slot, tap it yourself');
        }
        done(true, 'Slot ' + used + ' selected');
      });
    },

    next() {
      return run(async () => {
        const onForm = () =>
          present(['pilgrim details']) || (inputs(['name']).length > 0 && inputs(['age']).length > 0);
        if (onForm()) return done(true, 'Pilgrim form is open');
        const dis = (e) => {
          const b = e.closest('button') || e;
          return !!b.disabled || b.getAttribute('aria-disabled') === 'true' || /disabled/i.test(String(b.className || ''));
        };
        const all = [...document.querySelectorAll('button,[role=button],a,input[type=button],input[type=submit],div,span')].filter(
          (e) => vis(e) && e.childElementCount <= 2 && ['continue', 'proceed', 'next'].includes(norm(e.innerText || e.textContent))
        );
        const btns = all.filter((e) => !dis(e));
        if (!btns.length) return done(false, all.length ? 'Continue is greyed out - fill the missing field.' : 'Waiting for the Continue button...');
        const b0 = btns[btns.length - 1];
        const b = b0.closest('button') || b0;
        bring(b);
        await sleep(250);
        fireClick(b);
        await sleep(1500);
        if (!onForm()) {
          // Script click ignored: tap it for real.
          await realTap(b, 0.5);
          await sleep(1200);
        }
        done(onForm(), 'Clicked Continue');
      });
    },

    devotees(a) {
      return run(async () => {
        const r = await fillDevotees(a.list);
        if (r.n < 0) return done(false, 'Waiting for the devotee form...');
        done(
          r.n > 0 && r.fails.length === 0,
          r.fails.length
            ? 'Not filled: ' + r.fails.join(', ') + '. Fill these yourself.'
            : 'Filled ' + r.n + ' of ' + a.list.length + ' devotees'
        );
      });
    },

    general(a) {
      return run(async () => {
        const r = await fillGeneral(a);
        done(
          r.n >= 3 && r.fails.length <= 1,
          r.fails.length ? 'Not filled: ' + r.fails.join(', ') : 'General details filled'
        );
      });
    },

    fillAll(a) {
      return run(async () => {
        const d = await fillDevotees(a.list);
        const g = await fillGeneral(a.general);
        const fails = d.fails.concat(g.fails);
        done(
          d.n > 0 || g.n > 0,
          fails.length
            ? 'Filled what I could. Not filled: ' + fails.join(', ')
            : 'Filled devotees and general details'
        );
      });
    },
  };
})();
''';

const kAutomationJs = kJsHelpers + kJsSteps;
