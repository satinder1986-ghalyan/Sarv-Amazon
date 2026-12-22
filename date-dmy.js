/* date-dmy.js — keyboard-friendly DD/MM/YYYY (& DD/MM/YYYY HH:MM) date boxes across the app.
 *
 * Keyboard workflow:
 *   • Empty date boxes show current Month & Year right away on focus: DD/MM/YYYY (e.g. DD/12/2026)
 *     with "DD" selected so the user only types the day (e.g. "25") and is done!
 *   • Typing 2 digits for the day fills DD/curMM/curYYYY immediately and selects MM (then YYYY on MM),
 *     so Month & Year are always visible AND one-keystroke changeable whenever needed.
 *   • datetime-local boxes work the same way as DD/MM/YYYY HH:MM (pre-filling current MM/YYYY HH:MM on focus).
 *   • ArrowUp / ArrowDown on DD, MM, YYYY (or HH, MM) adjusts that part cleanly with the keyboard.
 *   • `.value` keeps speaking ISO ('YYYY-MM-DD' for dates, 'YYYY-MM-DDTHH:MM' for datetime-local), returning ''
 *     while "DD" is untouched or incomplete so optional pending dates stay empty until a real day is entered.
 */
(function () {
  'use strict';
  if (window.SARV_DMY) return;

  const NATIVE = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value');
  const nGet = el => NATIVE.get.call(el);
  const nSet = (el, v) => NATIVE.set.call(el, v);
  const pad = n => String(n).padStart(2, '0');
  const thisYear = () => new Date().getFullYear();
  const thisMonth = () => pad(new Date().getMonth() + 1);
  const curHm = () => { const d = new Date(); return pad(d.getHours()) + ':' + pad(d.getMinutes()); };

  function validYmd(y, m, d) {
    if (!(y >= 1000 && y <= 9999 && m >= 1 && m <= 12 && d >= 1)) return false;
    return d <= new Date(y, m, 0).getDate();
  }
  function validHm(h, mi) { return h >= 0 && h <= 23 && mi >= 0 && mi <= 59; }

  // Anything a person might type or a program might set -> 'YYYY-MM-DD' or ''.
  function toIso(v) {
    if (v == null) return '';
    if (v instanceof Date) return isNaN(v) ? '' : v.getFullYear() + '-' + pad(v.getMonth() + 1) + '-' + pad(v.getDate());
    const s = String(v).trim();
    if (!s) return '';
    let m = /^(\d{4})-(\d{1,2})-(\d{1,2})/.exec(s);
    if (m) { const y = +m[1], mo = +m[2], d = +m[3]; return validYmd(y, mo, d) ? y + '-' + pad(mo) + '-' + pad(d) : ''; }
    m = /^(\d{1,2})[\/.\-\s](\d{1,2})[\/.\-\s](\d{2}|\d{4})$/.exec(s);
    if (m) {
      let y = +m[3]; if (m[3].length === 2) y += 2000;
      const mo = +m[2], d = +m[1];
      return validYmd(y, mo, d) ? y + '-' + pad(mo) + '-' + pad(d) : '';
    }
    m = /^(\d{2})(\d{2})(\d{4})$/.exec(s);
    if (m) { const y = +m[3], mo = +m[2], d = +m[1]; return validYmd(y, mo, d) ? y + '-' + pad(mo) + '-' + pad(d) : ''; }
    return '';
  }

  // Anything for datetime-local -> 'YYYY-MM-DDTHH:MM' or ''.
  function toIsoDt(v) {
    if (v == null) return '';
    if (v instanceof Date) return isNaN(v) ? '' : v.getFullYear() + '-' + pad(v.getMonth() + 1) + '-' + pad(v.getDate()) + 'T' + pad(v.getHours()) + ':' + pad(v.getMinutes());
    const s = String(v).trim();
    if (!s) return '';
    let m = /^(\d{4})-(\d{1,2})-(\d{1,2})[T\s](\d{1,2}):(\d{1,2})/.exec(s);
    if (m) {
      const y = +m[1], mo = +m[2], d = +m[3], h = +m[4], mi = +m[5];
      return (validYmd(y, mo, d) && validHm(h, mi)) ? y + '-' + pad(mo) + '-' + pad(d) + 'T' + pad(h) + ':' + pad(mi) : '';
    }
    m = /^(\d{1,2})[\/.\-\s](\d{1,2})[\/.\-\s](\d{2}|\d{4})(?:\s+|T)(\d{1,2}):(\d{1,2})/.exec(s);
    if (m) {
      let y = +m[3]; if (m[3].length === 2) y += 2000;
      const mo = +m[2], d = +m[1], h = +m[4], mi = +m[5];
      return (validYmd(y, mo, d) && validHm(h, mi)) ? y + '-' + pad(mo) + '-' + pad(d) + 'T' + pad(h) + ':' + pad(mi) : '';
    }
    return '';
  }

  const isoToDmy = iso => { const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(iso || ''); return m ? m[3] + '/' + m[2] + '/' + m[1] : ''; };
  const isoToDmyt = iso => { const m = /^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2})/.exec(iso || ''); return m ? m[3] + '/' + m[2] + '/' + m[1] + ' ' + m[4] + ':' + m[5] : ''; };
  const isDt = el => el && el.getAttribute('data-dmy-mode') === 'datetime-local';
  const defaultPlaceholder = dt => 'DD/' + thisMonth() + '/' + thisYear() + (dt ? ' HH:MM' : '');

  /* ── look ─────────────────────────────────────────────────────────── */
  const ICON = "url(\"data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24' fill='none' stroke='%2364748b' stroke-width='2' stroke-linecap='round' stroke-linejoin='round'%3E%3Crect x='3' y='4' width='18' height='18' rx='2'/%3E%3Cpath d='M16 2v4M8 2v4M3 10h18'/%3E%3C/svg%3E\")";
  function addCss() {
    if (document.getElementById('sarvDmyCss')) return;
    const st = document.createElement('style');
    st.id = 'sarvDmyCss';
    st.textContent =
      'input[data-dmy]{background-image:' + ICON + ' !important;background-repeat:no-repeat !important;' +
      'background-position:right 7px center !important;background-size:15px 15px !important;padding-right:28px !important;' +
      'font-variant-numeric:tabular-nums;}' +
      'input[data-dmy][readonly],input[data-dmy]:disabled{background-image:none !important;padding-right:8px !important;}' +
      'input[data-dmy].dmy-bad{border-color:#dc2626 !important;box-shadow:0 0 0 2px rgba(220,38,38,.15) !important;}' +
      '#sarvDmyCal{position:fixed;z-index:2147483646;display:none;width:264px;box-sizing:border-box;background:#fff;color:#0f172a;' +
        'border:1px solid #cbd5e1;border-radius:10px;box-shadow:0 12px 32px rgba(15,23,42,.22);padding:10px;' +
        'font:13px/1.2 -apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,Arial,sans-serif;text-transform:none;letter-spacing:0;}' +
      '#sarvDmyCal *{box-sizing:border-box;font:inherit;text-transform:none;letter-spacing:0;}' +
      '#sarvDmyCal .dc-head{display:flex;align-items:center;gap:4px;margin-bottom:8px;}' +
      '#sarvDmyCal .dc-nav{width:28px;height:28px;border:1px solid #e2e8f0;background:#f8fafc;border-radius:6px;cursor:pointer;color:#334155;font-size:15px;line-height:1;padding:0;}' +
      '#sarvDmyCal .dc-nav:hover{background:#e2e8f0;}' +
      '#sarvDmyCal select{flex:1;height:28px;border:1px solid #e2e8f0;border-radius:6px;background:#fff;color:#0f172a;padding:0 4px;cursor:pointer;min-width:0;}' +
      '#sarvDmyCal .dc-grid{display:grid;grid-template-columns:repeat(7,1fr);gap:2px;}' +
      '#sarvDmyCal .dc-wd{text-align:center;font-size:10.5px;font-weight:600;color:#64748b;padding:3px 0;}' +
      '#sarvDmyCal .dc-day{height:30px;border:0;border-radius:6px;background:transparent;color:#0f172a;cursor:pointer;padding:0;font-variant-numeric:tabular-nums;}' +
      '#sarvDmyCal .dc-day:hover{background:#eff6ff;}' +
      '#sarvDmyCal .dc-day.dc-out{color:#cbd5e1;}' +
      '#sarvDmyCal .dc-day.dc-today{box-shadow:inset 0 0 0 1px #2563eb;font-weight:700;}' +
      '#sarvDmyCal .dc-day.dc-sel{background:#2563eb;color:#fff;font-weight:700;}' +
      '#sarvDmyCal .dc-day:disabled{color:#d4d4d8;background:transparent;cursor:not-allowed;text-decoration:line-through;}' +
      '#sarvDmyCal .dc-foot{display:flex;gap:6px;margin-top:8px;padding-top:8px;border-top:1px solid #f1f5f9;}' +
      '#sarvDmyCal .dc-btn{flex:1;height:28px;border:1px solid #e2e8f0;border-radius:6px;background:#f8fafc;color:#334155;cursor:pointer;font-size:12px;font-weight:600;}' +
      '#sarvDmyCal .dc-btn:hover{background:#e2e8f0;}' +
      '#sarvDmyCal .dc-btn.dc-pri{background:#2563eb;border-color:#2563eb;color:#fff;}' +
      '#sarvDmyCal .dc-note{font-size:10.5px;color:#64748b;margin-top:6px;text-align:center;}';
    (document.head || document.documentElement).appendChild(st);
  }

  /* ── calendar popup ─────────────────────────────────────────────────── */
  const MONTHS = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
  let cal = null, calFor = null, calY = 0, calM = 0;
  const ymd = (y, m, d) => y + '-' + pad(m + 1) + '-' + pad(d);
  const todayIso = () => { const t = new Date(); return ymd(t.getFullYear(), t.getMonth(), t.getDate()); };
  function getCal() {
    if (cal) return cal;
    cal = document.createElement('div');
    cal.id = 'sarvDmyCal';
    cal.setAttribute('role', 'dialog');
    cal.setAttribute('aria-label', 'Choose a date');
    cal.innerHTML =
      '<div class="dc-head">' +
        '<button type="button" class="dc-nav" data-nav="-1" title="Previous month">&#8249;</button>' +
        '<select class="dc-m" aria-label="Month"></select>' +
        '<select class="dc-y" aria-label="Year"></select>' +
        '<button type="button" class="dc-nav" data-nav="1" title="Next month">&#8250;</button>' +
      '</div>' +
      '<div class="dc-grid"></div>' +
      '<div class="dc-foot">' +
        '<button type="button" class="dc-btn dc-pri" data-act="today">Today</button>' +
        '<button type="button" class="dc-btn" data-act="clear">Clear</button>' +
        '<button type="button" class="dc-btn" data-act="close">Close</button>' +
      '</div>' +
      '<div class="dc-note"></div>';
    cal.querySelector('.dc-m').innerHTML = MONTHS.map((m, i) => '<option value="' + i + '">' + m + '</option>').join('');
    cal.addEventListener('mousedown', e => { if (e.target.tagName !== 'SELECT') e.preventDefault(); });
    cal.addEventListener('click', e => {
      const t = e.target.closest('button'); if (!t || !calFor) return;
      if (t.dataset.nav) { calM += +t.dataset.nav; if (calM < 0) { calM = 11; calY--; } if (calM > 11) { calM = 0; calY++; } drawCal(); return; }
      if (t.dataset.day) { pick(t.dataset.day); return; }
      if (t.dataset.act === 'today') { const ti = todayIso(); if (inRange(ti)) pick(ti); else { calY = +ti.slice(0, 4); calM = +ti.slice(5, 7) - 1; drawCal(); } return; }
      if (t.dataset.act === 'clear') { calFor.value = ''; fire(calFor); validate(calFor); closeCal(true); return; }
      if (t.dataset.act === 'close') closeCal(true);
    });
    cal.querySelector('.dc-m').addEventListener('change', e => { calM = +e.target.value; drawCal(); });
    cal.querySelector('.dc-y').addEventListener('change', e => { calY = +e.target.value; drawCal(); });
    cal.addEventListener('keydown', e => { if (e.key === 'Escape') { e.preventDefault(); closeCal(true); } });
    document.addEventListener('mousedown', e => {
      if (cal.style.display !== 'block') return;
      if (cal.contains(e.target) || e.target === calFor) return;
      closeCal(false);
    }, true);
    window.addEventListener('resize', () => { if (cal.style.display === 'block') placeCal(); });
    document.addEventListener('scroll', e => { if (cal.style.display === 'block' && !cal.contains(e.target)) placeCal(); }, true);
    (document.body || document.documentElement).appendChild(cal);
    return cal;
  }
  function inRange(iso) {
    if (!calFor) return true;
    const mn = calFor.getAttribute('min'), mx = calFor.getAttribute('max');
    return !((mn && iso < mn) || (mx && iso > mx));
  }
  function pick(iso) {
    const el = calFor; if (!el) return;
    if (isDt(el)) {
      const m = /\s(\d{2}:\d{2})$/.exec(nGet(el).trim());
      el.value = iso + 'T' + (m ? m[1] : curHm());
    } else {
      el.value = iso;
    }
    fire(el);
    validate(el);
    closeCal(true);
  }
  function drawCal() {
    const c = getCal();
    const ty = new Date().getFullYear();
    let y0 = Math.min(ty - 60, calY - 5), y1 = Math.max(ty + 20, calY + 5);
    const mn = calFor && calFor.getAttribute('min'), mx = calFor && calFor.getAttribute('max');
    if (mn) y0 = Math.min(y0, +mn.slice(0, 4)); if (mx) y1 = Math.max(y1, +mx.slice(0, 4));
    const ys = c.querySelector('.dc-y');
    if (ys.dataset.range !== y0 + '-' + y1) {
      let h = ''; for (let y = y1; y >= y0; y--) h += '<option value="' + y + '">' + y + '</option>';
      ys.innerHTML = h; ys.dataset.range = y0 + '-' + y1;
    }
    ys.value = String(calY);
    c.querySelector('.dc-m').value = String(calM);
    const sel = calFor ? (calFor.value || '').slice(0, 10) : '', tIso = todayIso();
    const first = new Date(calY, calM, 1).getDay();
    const dim = new Date(calY, calM + 1, 0).getDate();
    const prevDim = new Date(calY, calM, 0).getDate();
    let h = ['Su', 'Mo', 'Tu', 'We', 'Th', 'Fr', 'Sa'].map(d => '<div class="dc-wd">' + d + '</div>').join('');
    for (let i = 0; i < 42; i++) {
      let y = calY, m = calM, d = i - first + 1, out = false;
      if (d < 1) { m--; d += prevDim; out = true; if (m < 0) { m = 11; y--; } }
      else if (d > dim) { m++; d -= dim; out = true; if (m > 11) { m = 0; y++; } }
      const iso = ymd(y, m, d);
      const cls = 'dc-day' + (out ? ' dc-out' : '') + (iso === tIso ? ' dc-today' : '') + (iso === sel ? ' dc-sel' : '');
      h += '<button type="button" class="' + cls + '" data-day="' + iso + '"' + (inRange(iso) ? '' : ' disabled') +
        ' title="' + pad(d) + '/' + pad(m + 1) + '/' + y + '">' + d + '</button>';
    }
    c.querySelector('.dc-grid').innerHTML = h;
    const note = c.querySelector('.dc-note');
    note.textContent = (mn || mx) ? 'Allowed: ' + (mn ? 'from ' + isoToDmy(mn) : '') + (mn && mx ? ' ' : '') + (mx ? 'up to ' + isoToDmy(mx) : '') : '';
    note.style.display = note.textContent ? '' : 'none';
  }
  function placeCal() {
    if (!cal || !calFor) return;
    const r = calFor.getBoundingClientRect(), w = cal.offsetWidth || 264, h = cal.offsetHeight || 330;
    let left = Math.min(Math.max(6, r.right - w), window.innerWidth - w - 6);
    if (r.left + w <= window.innerWidth - 6) left = Math.max(6, r.left);
    let top = r.bottom + 4;
    if (top + h > window.innerHeight - 6 && r.top - h - 4 >= 6) top = r.top - h - 4;
    cal.style.left = left + 'px';
    cal.style.top = Math.max(6, top) + 'px';
  }
  function openPicker(el) {
    if (el.readOnly || el.disabled) return;
    getCal();
    calFor = el;
    let base = (el.value || '').slice(0, 10) || todayIso();
    if (!el.value) {
      const mn = el.getAttribute('min'), mx = el.getAttribute('max');
      if (mn && base < mn) base = mn; else if (mx && base > mx) base = mx;
    }
    calY = +base.slice(0, 4); calM = +base.slice(5, 7) - 1;
    drawCal();
    cal.style.display = 'block';
    placeCal();
  }
  function closeCal(refocus) {
    if (!cal || cal.style.display !== 'block') return;
    cal.style.display = 'none';
    const el = calFor; calFor = null;
    if (refocus && el) { try { el.focus(); } catch (e) {} }
  }

  function fire(el) {
    el.dispatchEvent(new Event('input', { bubbles: true }));
    el.dispatchEvent(new Event('change', { bubbles: true }));
  }
  function sel(el, a, b) {
    try { el.setSelectionRange(a, b); } catch (x) {}
  }

  // Red border + tooltip for invalid date or outside min/max. Untouched "DD/MM/YYYY" template is treated as blank (no error).
  function validate(el) {
    const text = nGet(el).trim();
    const dt = isDt(el);
    let msg = '';
    if (text && !/^DD\//i.test(text)) {
      const iso = dt ? toIsoDt(text) : toIso(text);
      if (!iso) msg = dt ? 'Enter valid date & time as DD/MM/YYYY HH:MM' : 'Enter a valid date as DD/MM/YYYY';
      else {
        const mn = el.getAttribute('min'), mx = el.getAttribute('max');
        const isoD = iso.slice(0, 10);
        if (mn && isoD < mn.slice(0, 10)) msg = 'Date cannot be before ' + isoToDmy(mn.slice(0, 10));
        else if (mx && isoD > mx.slice(0, 10)) msg = 'Date cannot be after ' + isoToDmy(mx.slice(0, 10));
      }
    }
    el.classList.toggle('dmy-bad', !!msg);
    try { el.setCustomValidity(msg); } catch (e) {}
    if (msg) el.title = msg;
    else if (el.dataset.dmyTitle != null) el.title = el.dataset.dmyTitle;
  }

  /* ── keyboard focus: pre-show current Month & Year, select DD ───────── */
  function onFocus(e) {
    const el = e.currentTarget;
    if (el.readOnly || el.disabled) return;
    const raw = nGet(el).trim();
    const dt = isDt(el);
    if (!raw) {
      const tmpl = 'DD/' + thisMonth() + '/' + thisYear() + (dt ? ' ' + curHm() : '');
      nSet(el, tmpl);
      el._dmyPrefilled = true;
      setTimeout(() => { if (document.activeElement === el && /^DD\//i.test(nGet(el))) sel(el, 0, 2); }, 0);
    } else if (/^DD\//i.test(raw)) {
      setTimeout(() => { if (document.activeElement === el) sel(el, 0, 2); }, 0);
    }
  }
  function onMouseUp(e) {
    const el = e.currentTarget;
    if (el._dmyPrefilled) {
      el._dmyPrefilled = false;
      if (/^DD\//i.test(nGet(el))) { e.preventDefault(); sel(el, 0, 2); }
    }
  }

  /* ── typing: segment-aware DD / curMM / curYYYY (+ HH:MM) ───────────── */
  function onInput(e) {
    const el = e.currentTarget;
    if (el.readOnly || el.disabled || el._dmyQuiet) return;
    if (calOpenFor(el)) closeCal(false);
    el._dmyPrefilled = false;
    const dt = isDt(el);
    const raw = nGet(el);
    const caret = typeof el.selectionStart === 'number' ? el.selectionStart : raw.length;
    const deleting = /^delete/.test(e.inputType || '');

    // Pasted or auto-filled ISO / hyphenated date
    if (!deleting && !dt && /[-.]|^\d{4}-/.test(raw)) {
      const iso = toIso(raw);
      if (iso) { nSet(el, isoToDmy(iso)); validate(el); return; }
    }
    if (!deleting && dt && (/^\d{4}-/.test(raw) || /[-.]/.test(raw.split(' ')[0] || ''))) {
      const iso = toIsoDt(raw);
      if (iso) { nSet(el, isoToDmyt(iso)); validate(el); return; }
    }
    if (deleting) { el.classList.remove('dmy-bad'); return; }

    // Segment-aware masking when '/' already exists (preserves visible current Month & Year while user types Day!)
    if (raw.includes('/')) {
      const slashParts = raw.split('/');
      const p0 = slashParts[0] || '';
      const p1 = slashParts[1] || '';
      const rest = slashParts.slice(2).join('');
      const spaceIdx = rest.indexOf(' ');
      const yRaw = spaceIdx >= 0 ? rest.slice(0, spaceIdx) : (dt && rest.length > 4 ? rest.slice(0, 4) : rest);
      const tRaw = dt ? (spaceIdx >= 0 ? rest.slice(spaceIdx + 1) : (rest.length > 4 ? rest.slice(4) : '')) : '';

      const dPart = p0.replace(/\D/g, '').slice(0, 2);
      const mPart = p1.replace(/\D/g, '').slice(0, 2) || thisMonth();
      const yPart = yRaw.replace(/\D/g, '').slice(0, 4) || thisYear();

      // Determine which segment caret was in
      const s1 = raw.indexOf('/');
      const s2 = raw.indexOf('/', s1 + 1);
      const inDay = caret <= s1 + 1;
      const inMonth = caret > s1 + 1 && (s2 < 0 || caret <= s2 + 1);

      let out = (dPart || 'DD') + '/' + mPart + '/' + yPart;
      let nextSel = null;

      if (dt) {
        const cleanT = tRaw.replace(/[^\d:]/g, '');
        let hh = '', mm = '';
        if (cleanT.includes(':')) {
          const tp = cleanT.split(':');
          hh = (tp[0] || '').replace(/\D/g, '').slice(0, 2);
          mm = (tp[1] || '').replace(/\D/g, '').slice(0, 2);
        } else {
          const tdg = cleanT.replace(/\D/g, '').slice(0, 4);
          hh = tdg.slice(0, 2);
          mm = tdg.slice(2, 4);
        }
        if (!cleanT) {
          const cur = curHm().split(':');
          hh = cur[0]; mm = cur[1];
        }
        const colonPosInRaw = s2 >= 0 ? raw.indexOf(':', s2) : -1;
        const tStartInOut = out.length + 1;
        out += ' ' + hh + (mm !== '' || cleanT.includes(':') ? ':' + mm : '');

        if (inDay && dPart.length === 2) {
          nextSel = [3, 3 + mPart.length];
        } else if (inMonth && mPart.length === 2 && !/^DD/i.test(p0) && slashParts[1].replace(/\D/g, '').length === 2) {
          nextSel = [3 + mPart.length + 1, 3 + mPart.length + 1 + yPart.length];
        } else if (!inDay && !inMonth && s2 >= 0 && yRaw.replace(/\D/g, '').length === 4 && caret <= s2 + 5 && spaceIdx >= 0) {
          nextSel = [tStartInOut, tStartInOut + hh.length];
        } else if (colonPosInRaw < 0 && caret > s2 + 5 && hh.length === 2 && mm.length <= 2 && cleanT.replace(/\D/g, '').length === 2) {
          nextSel = [tStartInOut + 3, out.length];
        } else {
          const diff = out.length - raw.length;
          const pos = Math.max(0, Math.min(out.length, caret + diff));
          nextSel = [pos, pos];
        }
      } else {
        if (inDay && dPart.length === 2) {
          nextSel = [3, 3 + mPart.length];
        } else if (inMonth && slashParts[1].replace(/\D/g, '').length === 2) {
          nextSel = [3 + mPart.length + 1, out.length];
        } else {
          const pos = inDay ? dPart.length : inMonth ? (3 + mPart.length) : Math.min(out.length, Math.max(6, caret));
          nextSel = [pos, pos];
        }
      }

      if (out !== raw) nSet(el, out);
      if (nextSel) sel(el, nextSel[0], nextSel[1]);
      el.classList.remove('dmy-bad');
      return;
    }

    // Raw digits fallback (e.g. user erased slashes completely and typed digits)
    const dg = raw.replace(/\D/g, '').slice(0, dt ? 12 : 8);
    if (!dg) return;
    if (dg.length === 2) {
      const m = thisMonth(), y = thisYear();
      const out = dg + '/' + m + '/' + y + (dt ? ' ' + curHm() : '');
      nSet(el, out);
      sel(el, 3, 5);
      el.classList.remove('dmy-bad');
      return;
    }
    let out = dg.slice(0, 2);
    if (dg.length >= 2) out += '/' + dg.slice(2, 4);
    if (dg.length >= 4) out += '/' + dg.slice(4, 8);
    let selYear = false;
    if (dg.length === 4) { out = dg.slice(0, 2) + '/' + dg.slice(2, 4) + '/' + thisYear() + (dt ? ' ' + curHm() : ''); selYear = true; }
    else if (dt && dg.length > 8) {
      const t = dg.slice(8, 12);
      out += ' ' + t.slice(0, 2) + (t.length > 2 ? ':' + t.slice(2, 4) : '');
    }
    if (out !== raw) nSet(el, out);
    if (selYear) sel(el, 6, 10);
    else sel(el, out.length, out.length);
    el.classList.remove('dmy-bad');
  }

  function onBlur(e) {
    const el = e.currentTarget;
    if (calOpenFor(el)) setTimeout(() => {
      if (calOpenFor(el) && document.activeElement !== el && !cal.contains(document.activeElement)) closeCal(false);
    }, 0);
    if (el.readOnly || el.disabled) return;
    const dt = isDt(el);
    const raw = nGet(el).trim();
    if (!raw || /^DD\//i.test(raw) || raw.startsWith('/')) {
      if (raw) nSet(el, '');
      el.classList.remove('dmy-bad');
      validate(el);
      return;
    }
    if (dt) {
      // Allow "5/12/2026 9:30" or "5/12 14:30" -> normalize
      const parts = raw.split(/\s+/);
      const dm = /^(\d{1,2})(?:\/(\d{1,2}))?(?:\/(\d{2,4}))?$/.exec(parts[0] || '');
      const tm = /^(\d{1,2})(?::(\d{1,2}))?$/.exec(parts[1] || '');
      let iso = '';
      if (dm) {
        const d = +dm[1], mo = dm[2] ? +dm[2] : (new Date().getMonth() + 1);
        let y = dm[3] ? +dm[3] : thisYear(); if (dm[3] && dm[3].length === 2) y += 2000;
        const hm = curHm().split(':');
        const h = tm ? +tm[1] : +hm[0], mi = (tm && tm[2] != null) ? +tm[2] : (tm ? 0 : +hm[1]);
        if (validYmd(y, mo, d) && validHm(h, mi)) iso = y + '-' + pad(mo) + '-' + pad(d) + 'T' + pad(h) + ':' + pad(mi);
      } else iso = toIsoDt(raw);
      if (iso) {
        const shown = isoToDmyt(iso);
        if (shown !== raw) { nSet(el, shown); fire(el); }
      }
    } else {
      // Accept "5", "5/12", "5/12/26", "5/12/2026"
      const m = /^(\d{1,2})(?:\/(\d{1,2}))?(?:\/(\d{0,4}))?$/.exec(raw);
      let iso = '';
      if (m) {
        const d = +m[1], mo = m[2] ? +m[2] : (new Date().getMonth() + 1);
        let y = (m[3] && m[3].length > 0) ? +m[3] : thisYear(); if (m[3] && m[3].length === 2) y += 2000;
        iso = validYmd(y, mo, d) ? y + '-' + pad(mo) + '-' + pad(d) : '';
      } else iso = toIso(raw);
      if (iso) {
        const shown = isoToDmy(iso);
        if (shown !== raw) { nSet(el, shown); fire(el); }
      }
    }
    validate(el);
  }

  const calOpenFor = el => !!cal && cal.style.display === 'block' && calFor === el;
  function stepSegment(el, delta) {
    const dt = isDt(el);
    let raw = nGet(el).trim();
    if (!raw || /^DD\//i.test(raw)) {
      const now = new Date();
      raw = pad(now.getDate()) + '/' + pad(now.getMonth() + 1) + '/' + now.getFullYear() + (dt ? ' ' + curHm() : '');
      nSet(el, raw);
      sel(el, 0, 2);
      fire(el);
      return;
    }
    const pos = el.selectionStart || 0;
    const m = dt
      ? /^(\d{1,2})\/(\d{1,2})\/(\d{4})\s+(\d{1,2}):(\d{1,2})$/.exec(raw)
      : /^(\d{1,2})\/(\d{1,2})\/(\d{4})$/.exec(raw);
    if (!m) return;
    let d = +m[1], mo = +m[2], y = +m[3], h = dt ? +m[4] : 0, mi = dt ? +m[5] : 0;
    let sa = 0, sb = 2;
    if (pos <= 2) {
      const maxD = new Date(y, mo, 0).getDate();
      d += delta; if (d < 1) d = maxD; if (d > maxD) d = 1;
      sa = 0; sb = 2;
    } else if (pos <= 5) {
      mo += delta; if (mo < 1) mo = 12; if (mo > 12) mo = 1;
      d = Math.min(d, new Date(y, mo, 0).getDate());
      sa = 3; sb = 5;
    } else if (pos <= 10) {
      y = Math.max(1900, Math.min(2100, y + delta));
      d = Math.min(d, new Date(y, mo, 0).getDate());
      sa = 6; sb = 10;
    } else if (dt && pos <= 13) {
      h = (h + delta + 24) % 24;
      sa = 11; sb = 13;
    } else if (dt) {
      mi = (mi + delta + 60) % 60;
      sa = 14; sb = 16;
    }
    nSet(el, pad(d) + '/' + pad(mo) + '/' + y + (dt ? ' ' + pad(h) + ':' + pad(mi) : ''));
    sel(el, sa, sb);
    validate(el);
    fire(el);
  }

  function onKey(e) {
    const el = e.currentTarget;
    if (e.key === 'Escape' && calOpenFor(el)) { e.preventDefault(); e.stopPropagation(); closeCal(true); return; }
    if ((e.altKey && e.key === 'ArrowDown') || e.key === 'F4') { e.preventDefault(); openPicker(el); return; }
    if ((e.key === 'ArrowUp' || e.key === 'ArrowDown') && !calOpenFor(el) && !el.readOnly && !el.disabled) {
      e.preventDefault();
      stepSegment(el, e.key === 'ArrowUp' ? 1 : -1);
    }
  }
  function onClick(e) {
    const el = e.currentTarget;
    if (el.readOnly || el.disabled) return;
    const r = el.getBoundingClientRect();
    if (e.clientX < r.right - 30) return;
    if (calOpenFor(el)) closeCal(true); else openPicker(el);
  }

  /* ── convert / mode switch ───────────────────────────────────────── */
  function setMode(el, mode) {
    if (!el) return;
    const targetMode = (mode === 'datetime-local') ? 'datetime-local' : 'date';
    if (!el._dmy) {
      el.type = targetMode;
      convert(el);
      return;
    }
    if (el.getAttribute('data-dmy-mode') === targetMode) return;
    const curVal = el.value;
    el.setAttribute('data-dmy-mode', targetMode);
    el.maxLength = targetMode === 'datetime-local' ? 16 : 10;
    el.setAttribute('placeholder', defaultPlaceholder(targetMode === 'datetime-local'));
    el.title = targetMode === 'datetime-local' ? 'DD/MM/YYYY HH:MM' : 'DD/MM/YYYY';
    el.dataset.dmyTitle = el.title;
    if (curVal) {
      if (targetMode === 'datetime-local') el.value = curVal.length === 10 ? curVal + 'T' + curHm() : curVal;
      else el.value = curVal.slice(0, 10);
    } else nSet(el, '');
  }

  function convert(el) {
    if (!el || el._dmy) return;
    const rawType = String(el.getAttribute('type') || el.type || '').toLowerCase();
    if (rawType !== 'date' && rawType !== 'datetime-local') return;
    el._dmy = true;
    const dt = rawType === 'datetime-local';
    const iso = nGet(el);
    el.type = 'text';
    el.setAttribute('data-dmy', '1');
    el.setAttribute('data-dmy-mode', dt ? 'datetime-local' : 'date');
    el.setAttribute('inputmode', 'numeric');
    el.setAttribute('autocomplete', 'off');
    const curPh = el.getAttribute('placeholder');
    if (!curPh || curPh === 'DD/MM/YYYY' || curPh === 'DD/MM/YYYY HH:MM') {
      el.setAttribute('placeholder', defaultPlaceholder(dt));
    }
    el.maxLength = dt ? 16 : 10;
    if (!el.title) el.title = dt ? 'DD/MM/YYYY HH:MM' : 'DD/MM/YYYY';
    el.dataset.dmyTitle = el.title;
    nSet(el, dt ? isoToDmyt(toIsoDt(iso)) : isoToDmy(toIso(iso)));
    Object.defineProperty(el, 'value', {
      configurable: true,
      get() {
        const txt = nGet(this);
        if (/^DD\//i.test(txt.trim())) return '';
        return isDt(this) ? toIsoDt(txt) : toIso(txt);
      },
      set(v) {
        const s = v == null ? '' : String(v);
        if (!s) { nSet(this, ''); }
        else if (isDt(this)) { nSet(this, isoToDmyt(toIsoDt(s))); }
        else { nSet(this, isoToDmy(toIso(s))); }
        this.classList.remove('dmy-bad');
        try { this.setCustomValidity(''); } catch (e) {}
      }
    });
    Object.defineProperty(el, 'valueAsDate', {
      configurable: true,
      get() { const i = toIso(nGet(this).slice(0, 10)); if (!i) return null; const p = i.split('-'); return new Date(Date.UTC(+p[0], +p[1] - 1, +p[2])); },
      set(d) {
        if (!d || isNaN(d)) { this.value = ''; return; }
        const utcMidnight = d.getUTCHours() === 0 && d.getUTCMinutes() === 0 && d.getUTCSeconds() === 0 && d.getUTCMilliseconds() === 0;
        const base = utcMidnight
          ? d.getUTCFullYear() + '-' + pad(d.getUTCMonth() + 1) + '-' + pad(d.getUTCDate())
          : d.getFullYear() + '-' + pad(d.getMonth() + 1) + '-' + pad(d.getDate());
        this.value = isDt(this) ? base + 'T' + curHm() : base;
      }
    });
    el.addEventListener('focus', onFocus);
    el.addEventListener('mouseup', onMouseUp);
    el.addEventListener('input', onInput, true);
    el.addEventListener('blur', onBlur);
    el.addEventListener('keydown', onKey);
    el.addEventListener('click', onClick);
  }

  function scan(root) {
    if (!root || root.nodeType !== 1) return;
    if (root.tagName === 'INPUT') {
      const t = String(root.getAttribute('type') || root.type || '').toLowerCase();
      if (root._dmy && (t === 'date' || t === 'datetime-local')) {
        setMode(root, t);
        root.type = 'text';
        return;
      }
      if (t === 'date' || t === 'datetime-local') convert(root);
      return;
    }
    if (root.firstElementChild) root.querySelectorAll('input[type="date"], input[type="datetime-local"]').forEach(convert);
  }

  addCss();
  scan(document.documentElement);
  new MutationObserver(list => {
    for (const rec of list) {
      if (rec.type === 'attributes') { if (rec.target.tagName === 'INPUT') scan(rec.target); continue; }
      rec.addedNodes.forEach(scan);
    }
  }).observe(document.documentElement, { childList: true, subtree: true, attributes: true, attributeFilter: ['type'] });
  document.addEventListener('DOMContentLoaded', () => { addCss(); scan(document.body); });

  window.SARV_DMY = { toIso, toIsoDt, toDmy: v => isoToDmy(toIso(v)), toDmyt: v => isoToDmyt(toIsoDt(v)), setMode, convert, scan };
})();
