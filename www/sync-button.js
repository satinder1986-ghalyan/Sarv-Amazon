/* SYNC BUTTON (every app page): a small see-through round button. A tap reads the page's lists and tables again
   from the server WITHOUT reloading the page, so whatever is typed in a form stays (a new Item added by someone
   shows up in the New PR form's list). Only on a tap: nothing here runs by itself.

   What one tap does:
     1. the page's own list loaders (PAGES below; one line per page, a new page = one entry),
     2. a 'sarv-sync' window event (for loaders that live inside a React component / closure),
     3. presses the screen's own visible Refresh buttons — but NOT while something typed and unsaved is on screen,
        because some of those redraw a form,
     4. asks the app inside every visible iframe (ERP › Order Form, Packing ...) to do the same,
     5. puts back any typed / chosen value a redraw emptied or changed.
   A button that must never be pressed by Sync gets data-no-sync. Other code may add a loader with SarvSync.add(fn). */
(function () {
  'use strict';
  if (window.SarvSync) return;

  var PAGE = (location.pathname.split('/').pop() || 'index.html').toLowerCase();
  try { PAGE = decodeURIComponent(PAGE); } catch (e) {}
  var TOP = window.top === window.self;

  /* Each loader is a one-line arrow so that a function the page does not have is simply skipped (ReferenceError).
     c.typing = something typed and unsaved is on screen: do not redraw anything that holds a form then. */
  var PAGES = {
    'index.html': [function () { return sarvSyncMasters(); }],
    'mobile.html': [
      function () { return loadDashboard(); },
      function () { return prmMastersLoaded ? prmLoadMasters(true) : null; },
      function () { return loadFieldBoys(); }],
    'my-requests.html': [
      // loadPrMasters returns at once while PRM is set: it is emptied only for that check, the form keeps the old lists
      function () { if (!PRM) return null; var old = PRM; PRM = null; var p = loadPrMasters(); PRM = old; return p; },
      function () { return load(false, true); }],
    'bill-check.html': [function () { return loadList(); }],
    'barcode.html': [function () { return reloadAll(false); }],
    'catalog_maker.html': [function () { return loadTemplateList(); }],
    'fms-tracking.html': [function () { return load(true); }],
    'ios_leave_approval.html': [function () {
      return loadBoot().then(function () {
        if (S.tab === 'mine') return loadList('MINE', true);
        if (S.tab === 'todo') return loadList(S.seg, true);
        if (S.tab === 'apply' && document.getElementById('fSteps')) paintSteps();
      });
    }],
    'live-assist.html': [function () { return loadOnline(); }],
    // names here must not be ones this file declares itself (the page's function would be hidden by it)
    'notepad.html': [function () { return sync(); }],
    'order-form.html': [function () { return SB_READY ? fetchDrops() : null; }],
    'packing.html': [
      function () { return loadPkDropdowns(); },
      function () { return clearCachedData('orderDropdowns').then(loadOrderDropdowns); },
      function () {
        if (!session) return null;
        var t = document.getElementById('packing-type');
        return gasGet({ token: session.token, type: t ? t.value : 'Billed' }).then(function (d) {
          if (!d || !d.success) return;
          if (d.brands && d.brands.length) buildBrandDatalist(d.brands);
          if (d.vehicles && d.vehicles.length) buildVehicleDatalist(d.vehicles);
          if (d.dataEntryUsers) dataEntryUsers = d.dataEntryUsers;
        });
      },
      function () { return session ? loadPendingOrdersDeferred() : null; },
      function () { return session ? loadWeightRules() : null; },
      function () { return session ? slLoadRates() : null; },
      function () { return session ? pmLoad(true) : null; }],
    'printing-lot.html': [
      function () { CHEM_ITEMS = null; return loadMasters(); },
      function () { return loadSuggestions(); }],
    'trims-manager.html': [
      function () { return loadItems(); },
      function () { return loadOrders(); },
      function () { return refreshStoreData(true); }],
    'task_manager.html': [function (c) {
      // view screens are drawn again; forms only get the fresh data behind them
      if (!c.typing && TM_AUTO_SCREENS.indexOf(appState.currentScreen) >= 0) return refreshAndRerender();
      return loadData(appState.loadedFrom, appState.loadedTo);
    }],
    'wasteentry.html': [
      function () { return loadMasters(); },
      function () { return loadVehicles(false); },
      function () { return syncNow(false); }],
    'gate_2.html': [function () { return gateSync(false); }, function () { return gateLoadMasters(true); }],
    'gate_1.html': [function () { return gateSync(false); }, function () { return gateLoadMasters(true); }],
    'truck-load.html': [function () { return cloudSync(); }],
    'solar-live.html': [function () { return APP.refresh(true); }],
    'hr-payroll.html': [function (c) {
      DD_ROWS = null;
      return loadDropdowns().then(loadEmployees).then(function () { if (!c.typing) route(); });
    }],
    'launcher.html': [
      function () { return window.sarvAppSwitch ? window.sarvAppSwitch.refresh() : null; },
      // the home screen is drawn again only while it is on screen (never over the login card after a logout)
      function () { return loadMasters().then(function () { var h = document.getElementById('homeWrap'); if (LAST_HOME_USER && h && h.style.display === 'block') renderHome(LAST_HOME_USER); }); }]
  };

  var added = [], busy = null;
  var touched = new Set();   // boxes the user has typed in / ticked / chosen themselves
  var duringSync = null;     // ... those touched while a sync is running are never put back

  function onUserEdit(e) {
    // __iosdlg: a pick made in ios-dropdown.js's own list (a script event, but the user's choice)
    if (!(e.isTrusted || e.__iosdlg)) return;
    var t = e.target;
    if (!t || t.nodeType !== 1) return;
    touched.add(t);
    if (duringSync) duringSync.add(t);
  }
  document.addEventListener('input', onUserEdit, true);
  document.addEventListener('change', onUserEdit, true);

  var shown = function (el) { return el.isConnected && el.getClientRects().length > 0 && getComputedStyle(el).visibility !== 'hidden'; };
  var SEARCHY = /search|filter|find|query|खोज/i;

  // is there something typed and not yet saved on the screen? (search / filter / date boxes do not count)
  function typing() {
    var yes = false;
    touched.forEach(function (el) {
      if (!el.isConnected) { touched.delete(el); return; }
      if (yes || el.disabled || el.readOnly || !shown(el)) return;
      if (el.isContentEditable) { yes = !!el.textContent.trim(); return; }
      var type = (el.type || '').toLowerCase();
      if (el.tagName === 'SELECT' || /^(search|date|month|file|button|submit|range|hidden|password)$/.test(type) || el.getAttribute('data-dmy')) return;
      var name = [el.id, el.name, el.placeholder, el.className, el.getAttribute('aria-label')].join(' ');
      if (SEARCHY.test(name)) return;
      if (type === 'checkbox' || type === 'radio') yes = el.checked !== el.defaultChecked;
      else yes = !!String(el.value || '').trim();
    });
    return yes;
  }

  function snapshot() {
    var out = [];
    document.querySelectorAll('input,select,textarea').forEach(function (el) {
      var type = (el.type || '').toLowerCase();
      if (/^(file|button|submit|reset|hidden|password|image)$/.test(type) || el.disabled || el.readOnly) return;
      out.push({ el: el, id: el.id, value: el.value, checked: el.checked, type: type, mine: touched.has(el) });
    });
    return out;
  }

  // put back what a redraw emptied / changed; values the user changed during the sync stay as they are
  function restore(kept) {
    kept.forEach(function (k) {
      var el = k.el;
      if (!el.isConnected) {            // redrawn: the new box of the same id gets the typed value back
        el = k.id && k.mine ? document.getElementById(k.id) : null;
        if (!el) return;
        touched.add(el);
      }
      if ((duringSync && duringSync.has(el)) || el.disabled || el.readOnly) return;
      if (k.type === 'checkbox' || k.type === 'radio') { if (k.mine && el.checked !== k.checked) el.checked = k.checked; return; }
      if (el.value === k.value || k.value === '') return;
      if (el.tagName === 'SELECT') {
        if (Array.prototype.some.call(el.options, function (o) { return o.value === k.value; })) el.value = k.value;
      } else if (el.value === '' || k.mine) el.value = k.value;
    });
  }

  var LABEL = /^(refresh( list| now| all)?|reload|read the data again)$/i;
  function refreshButtons() {
    var out = [];
    document.querySelectorAll('button,[role="button"]').forEach(function (b) {
      if (b.id === 'sarvSyncBtn' || b.disabled || b.closest('[data-no-sync]')) return;
      if (/location\s*\.\s*reload/.test(b.getAttribute('onclick') || '')) return;
      var text = String(b.textContent || '').replace(/[^A-Za-z0-9 ]+/g, ' ').replace(/\s+/g, ' ').trim();
      var label = text || String(b.getAttribute('aria-label') || b.title || '').trim();
      if (LABEL.test(label) && shown(b)) out.push(b);
    });
    return out.slice(0, 8);
  }

  var wait = function (ms) { return new Promise(function (r) { setTimeout(r, ms); }); };
  function capped(p, ms) {
    return Promise.race([p, wait(ms).then(function () { throw new Error('took too long'); })]);
  }
  function call(fn, ctx) {
    var r;
    try { r = fn(ctx); }
    catch (e) {
      if (e instanceof ReferenceError) { console.debug('[SYNC] skipped:', e.message); return Promise.resolve(); }
      return Promise.reject(e);
    }
    return capped(Promise.resolve(r), 25000);
  }

  // wait until the reads that were started have come back (the buttons pressed above give no promise)
  function settle() {
    var start = Date.now(), quiet = Date.now();
    return new Promise(function (done) {
      (function look() {
        var n = window.sarvSpeedInflight ? window.sarvSpeedInflight() : 0;
        if (n) quiet = Date.now();
        if (Date.now() - quiet >= 700 || Date.now() - start > 20000) return done();
        setTimeout(look, 100);
      })();
    });
  }

  // the apps inside this page's visible iframes: asked by message, so it also works over file://
  function frames() {
    var jobs = [];
    document.querySelectorAll('iframe').forEach(function (f) {
      if (!f.contentWindow || !f.offsetWidth || !shown(f)) return;
      jobs.push(new Promise(function (done) {
        var id = 'ss' + Math.random().toString(36).slice(2), acked = false, over = false;
        function end(ok) { if (over) return; over = true; removeEventListener('message', on); done(ok); }
        function on(e) {
          if (e.source !== f.contentWindow || !e.data || e.data.id !== id) return;
          if (e.data.sarvSync === 'ack') acked = true;
          if (e.data.sarvSync === 'done') end(e.data.failed ? false : true);
        }
        addEventListener('message', on);
        f.contentWindow.postMessage({ sarvSync: 'run', id: id }, '*');
        setTimeout(function () { if (!acked) end(true); }, 600);      // not one of our pages
        setTimeout(function () { end(false); }, 30000);
      }));
    });
    return jobs;
  }

  async function runSync() {
    var ctx = { typing: typing() }, kept = snapshot(), failed = 0, did = 0;
    duringSync = new Set();
    window.__sarvSyncing = true;            // store-core.js: read every list from the server, not from the device copy
    window.__sarvChgBust = Date.now();      // CHANGE CHECK (offline-sync.js): do not trust an older "nothing changed"
    try {
      var jobs = (PAGES[PAGE] || []).concat(added).map(function (fn) { return call(fn, ctx); });
      var waits = [];
      window.dispatchEvent(new CustomEvent('sarv-sync', { detail: { typing: ctx.typing, waitFor: function (p) { waits.push(p); } } }));
      waits.forEach(function (p) { jobs.push(capped(Promise.resolve(p), 25000)); });
      if (!ctx.typing) refreshButtons().forEach(function (b) { try { b.click(); did++; } catch (e) { console.warn('[SYNC]', e); } });
      frames().forEach(function (p) { jobs.push(p.then(function (ok) { if (!ok) throw new Error('inner app'); })); });
      did += jobs.length;
      var res = await Promise.allSettled(jobs);
      res.forEach(function (r) { if (r.status === 'rejected') { failed++; console.warn('[SYNC]', r.reason && (r.reason.message || r.reason)); } });
      await settle();
      restore(kept);
    } finally {
      window.__sarvSyncing = false;
      duringSync = null;
    }
    return { failed: failed, typing: ctx.typing, did: did };
  }

  function now() {
    if (!busy) busy = runSync().finally(function () { busy = null; });
    return busy;
  }

  window.SarvSync = { add: function (fn) { added.push(fn); }, now: now, typing: typing };

  // inside an iframe: no button of its own, only answers the page around it
  addEventListener('message', function (e) {
    if (TOP || e.source !== window.parent || !e.data || e.data.sarvSync !== 'run') return;
    var id = e.data.id;
    window.parent.postMessage({ sarvSync: 'ack', id: id }, '*');
    now().then(function (r) { window.parent.postMessage({ sarvSync: 'done', id: id, failed: r.failed }, '*'); },
      function () { window.parent.postMessage({ sarvSync: 'done', id: id, failed: 1 }, '*'); });
  });
  if (!TOP) return;

  /* ── the button ───────────────────────────────────────────────────── */
  var KEY = 'sarv_syncbtn_pos_v1', SIZE = 40, EDGE = 8;
  var btn, tip, tipTimer, pos = { side: 'r', y: 0.62 };
  try { var p = JSON.parse(localStorage.getItem(KEY) || 'null'); if (p && (p.side === 'l' || p.side === 'r') && p.y >= 0 && p.y <= 1) pos = p; } catch (e) {}

  function place() {
    var w = document.documentElement.clientWidth || innerWidth, h = innerHeight;
    var top = Math.round(Math.min(Math.max(pos.y * h, 6), Math.max(6, h - SIZE - 6)));
    btn.style.top = top + 'px';
    btn.style.left = (pos.side === 'l' ? EDGE : Math.max(EDGE, w - SIZE - EDGE)) + 'px';
  }
  function say(text, ms) {
    clearTimeout(tipTimer);
    tip.textContent = text;
    tip.hidden = !text;
    if (!text) { btn.classList.remove('ssb-on'); return; }
    btn.classList.add('ssb-on');
    var b = btn.getBoundingClientRect(), w = document.documentElement.clientWidth || innerWidth;
    tip.style.top = Math.round(b.top + SIZE / 2 - 15) + 'px';
    tip.style.left = pos.side === 'l' ? (b.right + 8) + 'px' : 'auto';
    tip.style.right = pos.side === 'l' ? 'auto' : (w - b.left + 8) + 'px';
    if (ms) tipTimer = setTimeout(function () { say(''); }, ms);
  }
  function press() {
    if (busy) return;
    if (navigator.onLine === false) { say('No internet', 3000); return; }
    btn.classList.add('ssb-spin'); btn.setAttribute('aria-busy', 'true');
    say('Syncing…');
    now().then(function (r) {
      var t = new Date().toLocaleTimeString('en-IN', { hour: '2-digit', minute: '2-digit' });
      if (r.failed) say('Some data not updated · try again', 4500);
      else if (!r.did) say(r.typing ? 'Not refreshed · save or clear what you typed first' : 'Nothing to update on this screen', 5000);
      else say('Updated ' + t + (r.typing ? ' · your typing is kept' : ''), 3000);
    }, function (e) { console.warn('[SYNC]', e); say('Sync failed', 3500); })
      .then(function () { btn.classList.remove('ssb-spin'); btn.removeAttribute('aria-busy'); });
  }

  function build() {
    var css = document.createElement('style');
    // below the launcher's Lock screen / Screen Saver (9500 / 10000), above everything elsewhere
    var z = PAGE === 'launcher.html' ? 8990 : 2147482000;
    css.textContent =
      '#sarvSyncBtn{position:fixed;z-index:' + z + ';width:' + SIZE + 'px;height:' + SIZE + 'px;min-width:0;min-height:0;margin:0;padding:0;border-radius:50%;' +
      'border:1px solid rgba(255,255,255,.35);background:rgba(28,28,30,.72);color:#fff;display:flex;align-items:center;justify-content:center;cursor:pointer;' +
      'box-shadow:0 2px 10px rgba(0,0,0,.28);opacity:.42;transition:opacity .25s ease;touch-action:none;user-select:none;-webkit-user-select:none;-webkit-tap-highlight-color:transparent}' +
      '#sarvSyncBtn:hover,#sarvSyncBtn:focus-visible,#sarvSyncBtn:active,#sarvSyncBtn.ssb-on,#sarvSyncBtn.ssb-spin{opacity:1}' +
      '#sarvSyncBtn:focus-visible{outline:3px solid #0a84ff;outline-offset:2px}' +
      '#sarvSyncBtn svg{width:20px;height:20px;display:block;pointer-events:none}' +
      '#sarvSyncBtn.ssb-spin svg{animation:ssbSpin .8s linear infinite}' +
      '@keyframes ssbSpin{to{transform:rotate(360deg)}}' +
      '#sarvSyncTip{position:fixed;z-index:' + z + ';max-width:70vw;padding:7px 12px;border-radius:15px;background:rgba(28,28,30,.92);color:#fff;' +
      'font:600 12.5px/16px -apple-system,Segoe UI,Roboto,sans-serif;pointer-events:none;box-shadow:0 2px 10px rgba(0,0,0,.28)}' +
      '#sarvSyncTip[hidden]{display:none}' +
      '@media (prefers-reduced-motion:reduce){#sarvSyncBtn{transition:none}#sarvSyncBtn.ssb-spin svg{animation-duration:2.4s}}' +
      '@media print{#sarvSyncBtn,#sarvSyncTip{display:none !important}}';
    document.head.appendChild(css);

    btn = document.createElement('button');
    btn.type = 'button'; btn.id = 'sarvSyncBtn';
    btn.title = 'Sync: get the latest lists (the page is not reloaded)';
    btn.setAttribute('aria-label', 'Sync');
    btn.innerHTML = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">' +
      '<path d="M21 12a9 9 0 0 1-15.5 6.2L3 16"/><path d="M3 12a9 9 0 0 1 15.5-6.2L21 8"/><path d="M21 3v5h-5"/><path d="M3 21v-5h5"/></svg>';
    tip = document.createElement('div');
    tip.id = 'sarvSyncTip'; tip.setAttribute('role', 'status'); tip.hidden = true;
    [btn, tip].forEach(function (el) {
      el.setAttribute('data-html2canvas-ignore', 'true');
      el.setAttribute('data-no-back-close', '');
      el.setAttribute('data-no-caps', '');
      document.body.appendChild(el);
    });

    // a tap syncs; a drag moves it (kept on this device, it sticks to the nearer side)
    var drag = null, moved = false;
    btn.addEventListener('mousedown', function (e) { e.preventDefault(); });   // the box being typed in keeps the cursor
    btn.addEventListener('pointerdown', function (e) {
      var b = btn.getBoundingClientRect();
      drag = { x: e.clientX, y: e.clientY, left: b.left, top: b.top, id: e.pointerId };
      moved = false;
      try { btn.setPointerCapture(e.pointerId); } catch (er) {}
    });
    btn.addEventListener('pointermove', function (e) {
      if (!drag || e.pointerId !== drag.id) return;
      var dx = e.clientX - drag.x, dy = e.clientY - drag.y;
      if (!moved && Math.abs(dx) + Math.abs(dy) < 8) return;
      moved = true; say('');
      btn.style.left = (drag.left + dx) + 'px'; btn.style.top = (drag.top + dy) + 'px';
    });
    function drop() {
      if (!drag) return;
      drag = null;
      if (!moved) return;
      var b = btn.getBoundingClientRect(), w = document.documentElement.clientWidth || innerWidth;
      pos = { side: b.left + SIZE / 2 < w / 2 ? 'l' : 'r', y: Math.min(1, Math.max(0, b.top / innerHeight)) };
      try { localStorage.setItem(KEY, JSON.stringify(pos)); } catch (e) {}
      place();
    }
    btn.addEventListener('pointerup', drop);
    btn.addEventListener('pointercancel', drop);
    btn.addEventListener('click', function (e) {
      e.stopPropagation();                    // a tap on Sync must not close the page's open list / menu
      if (moved) { moved = false; return; }
      press();
    });
    addEventListener('resize', place);
    place();
  }

  if (document.body) build(); else document.addEventListener('DOMContentLoaded', build, { once: true });
})();
