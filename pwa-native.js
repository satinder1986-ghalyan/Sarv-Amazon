/* ════════════════════════════════════════════════════════════════════
   SARV Barcode — Native PWA Layer (pwa-native.js)
   Features:
     1. Install App button on Login page (Android/Desktop native prompt + iOS guide)
     2. Service Worker registration + instant update banner
     3. Swipe-to-Back edge gesture (closes topmost modal or goes to previous tab)
     4. Android hardware Back button integration (History API popstate)
     5. Pull-to-Refresh from top of page
     6. Screen Wake Lock (keeps screen on in 4x4 Studio, Queue & Scan-to-Pack)
     7. Haptic feedback on navigation & gestures
     8. Offline / Online native status toast
     9. App Shortcuts handler (?tab=orders, ?tab=studio, ?open=catalog, ?open=planning)
   Uses pure .pwa-* CSS classes so tw-guard.js is never triggered.
   ════════════════════════════════════════════════════════════════════ */
(function () {
  'use strict';
  if (window.__sarvPwaNative) return;
  window.__sarvPwaNative = true;

  var MODAL_ORDER = [
    'stickerPrintModal',
    'pipePinModal',
    'scanPackModal',
    'dispatchModal',
    'catalogModal',
    'waModal',
    'adminModal',
    'planningModal',
    'poReportModal',
    'slaveModal',
    'parentModal',
    'poModal',
    'shipModal'
  ];

  var deferredPrompt = null;
  var swWaiting = null;
  var tabHistory = ['skus'];
  var handlingPop = false;
  var wakeLock = null;
  var shortcutPending = null;
  var lastModalState = {};

  /* ── helpers ─────────────────────────────────────────────────────── */
  function isStandalone() {
    try {
      return (window.matchMedia && window.matchMedia('(display-mode: standalone)').matches) ||
        window.navigator.standalone === true ||
        document.referrer.indexOf('android-app://') === 0;
    } catch (e) { return false; }
  }
  function isIOS() {
    var ua = navigator.userAgent || '';
    return /iPhone|iPad|iPod/i.test(ua) || (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);
  }
  function haptic(ms) {
    try { if (navigator.vibrate) navigator.vibrate(ms || 8); } catch (e) {}
  }
  function showToast(msg, bad) {
    if (typeof window.toast === 'function') window.toast(msg, bad);
  }
  function isLocked() {
    return document.body && document.body.classList.contains('app-locked');
  }
  function getTopOpenModal() {
    for (var i = 0; i < MODAL_ORDER.length; i++) {
      var id = MODAL_ORDER[i];
      var el = document.getElementById(id);
      if (el && !el.classList.contains('hidden')) return id;
    }
    return '';
  }
  function getActiveTab() {
    var el = document.querySelector('.tab-content:not(.hidden)');
    return el ? el.id.replace('tab-', '') : 'skus';
  }
  function closeTopModal(id) {
    try {
      if (id === 'poModal' && typeof window.closePOModal === 'function') { window.closePOModal(); return true; }
      if (id === 'poReportModal' && typeof window.closePoReportModal === 'function') { window.closePoReportModal(); return true; }
      if (typeof window.closeModal === 'function') { window.closeModal(id); return true; }
      var el = document.getElementById(id);
      if (el) { el.classList.add('hidden'); return true; }
    } catch (e) {}
    return false;
  }

  /* ── injected scoped CSS (zero Tailwind classes) ─────────────────── */
  function injectStyle() {
    if (document.getElementById('pwaNativeStyle')) return;
    var st = document.createElement('style');
    st.id = 'pwaNativeStyle';
    st.textContent =
      'html, body { overscroll-behavior-y: contain; }' +
      '@media (display-mode: standalone) { body > header { padding-top: max(12px, env(safe-area-inset-top)); } }' +
      '.pwa-install-btn { width:100%; display:flex; align-items:center; justify-content:center; gap:8px; padding:10px 14px; border-radius:12px; border:1.5px solid #007AFF; background:#EFF6FF; color:#007AFF; font-size:12.5px; font-weight:800; cursor:pointer; transition:transform .12s, background .15s, color .15s; }' +
      '.pwa-install-btn:hover { background:#007AFF; color:#FFFFFF; }' +
      '.pwa-install-btn:active { transform:scale(0.98); }' +
      '.pwa-install-btn.is-installed { border-color:#16A34A; background:#F0FDF4; color:#15803D; cursor:default; }' +
      '.pwa-install-btn.is-installed:hover { background:#F0FDF4; color:#15803D; }' +
      'html.dark .pwa-install-btn { background:rgba(10,132,255,.16); border-color:#38BDF8; color:#7DD3FC; }' +
      'html.dark .pwa-install-btn:hover { background:#0A84FF; color:#FFFFFF; }' +
      'html.dark .pwa-install-btn.is-installed { background:rgba(34,197,94,.16); border-color:#22C55E; color:#86EFAC; }' +
      '#pwaBackPill { position:fixed; left:-56px; top:50%; transform:translateY(-50%) scale(.88); z-index:2147483000; width:46px; height:46px; border-radius:999px; background:#FFFFFF; color:#0F172A; border:1.5px solid #CBD5E1; box-shadow:0 8px 24px rgba(15,23,42,.22); display:flex; align-items:center; justify-content:center; font-size:18px; pointer-events:none; opacity:0; transition:background .12s, color .12s, border-color .12s; }' +
      '#pwaBackPill.ready { background:#007AFF; color:#FFFFFF; border-color:#007AFF; }' +
      'html.dark #pwaBackPill { background:#1C1C1E; color:#F8FAFC; border-color:#3A3A3C; }' +
      'html.dark #pwaBackPill.ready { background:#0A84FF; color:#FFFFFF; border-color:#0A84FF; }' +
      '#pwaPtrPill { position:fixed; left:50%; top:-56px; transform:translateX(-50%); z-index:2147482999; display:flex; align-items:center; gap:8px; padding:8px 14px; border-radius:999px; background:#FFFFFF; color:#0F172A; border:1.5px solid #CBD5E1; box-shadow:0 8px 24px rgba(15,23,42,.16); font-size:12px; font-weight:800; pointer-events:none; opacity:0; }' +
      '#pwaPtrPill.ready { background:#EFF6FF; border-color:#007AFF; color:#007AFF; }' +
      'html.dark #pwaPtrPill { background:#1C1C1E; color:#F8FAFC; border-color:#3A3A3C; }' +
      '#pwaPtrSpin { width:15px; height:15px; border-radius:999px; border:2.5px solid rgba(0,122,255,.25); border-top-color:#007AFF; }' +
      '#pwaPtrPill.spinning #pwaPtrSpin { animation:pwaSpin .7s linear infinite; }' +
      '@keyframes pwaSpin { to { transform:rotate(360deg); } }' +
      '#pwaUpdateBar { position:fixed; left:50%; top:12px; transform:translateX(-50%); z-index:2147483100; display:none; align-items:center; gap:10px; padding:9px 14px; border-radius:999px; background:#0F172A; color:#FFFFFF; font-size:12px; font-weight:700; box-shadow:0 12px 28px rgba(0,0,0,.28); max-width:92vw; }' +
      '#pwaUpdateBar.show { display:flex; }' +
      '#pwaUpdateBtn { padding:5px 12px; border-radius:999px; border:0; background:#007AFF; color:#FFFFFF; font-size:11.5px; font-weight:800; cursor:pointer; white-space:nowrap; }' +
      '#pwaHelpModal { position:fixed; inset:0; z-index:2147483200; background:rgba(0,0,0,.55); display:none; align-items:center; justify-content:center; padding:16px; }' +
      '#pwaHelpModal.show { display:flex; }' +
      '#pwaHelpCard { width:100%; max-width:360px; background:#FFFFFF; color:#0F172A; border-radius:22px; padding:20px; border:1px solid #CBD5E1; box-shadow:0 20px 50px rgba(0,0,0,.25); font-size:13px; line-height:1.5; }' +
      'html.dark #pwaHelpCard { background:#1C1C1E; color:#F8FAFC; border-color:#3A3A3C; }' +
      '#pwaHelpCard h4 { margin:0 0 8px; font-size:16px; font-weight:800; }' +
      '#pwaHelpCard ol { margin:8px 0 14px; padding-left:20px; }' +
      '#pwaHelpCard li { margin-bottom:6px; }' +
      '#pwaHelpClose { width:100%; padding:10px; border-radius:12px; border:0; background:#007AFF; color:#FFFFFF; font-size:13px; font-weight:800; cursor:pointer; }' +
      '.pwa-hdr-install { display:inline-flex; align-items:center; justify-content:center; gap:5px; padding:0 10px; height:36px; border-radius:12px; border:1.5px solid #BFDBFE; background:#EFF6FF; color:#007AFF; font-size:12px; font-weight:800; cursor:pointer; white-space:nowrap; }' +
      '.pwa-hdr-install.hidden { display:none !important; }' +
      'html.dark .pwa-hdr-install { background:rgba(10,132,255,.18); border-color:#38BDF8; color:#7DD3FC; }' +
      '@media print { #pwaBackPill, #pwaPtrPill, #pwaUpdateBar, #pwaHelpModal, .pwa-hdr-install { display:none !important; } }';
    (document.head || document.documentElement).appendChild(st);
  }

  function createElements() {
    if (!document.getElementById('pwaBackPill')) {
      var bp = document.createElement('div');
      bp.id = 'pwaBackPill';
      bp.setAttribute('aria-hidden', 'true');
      bp.innerHTML = '<i class="fa-solid fa-chevron-left"></i>';
      document.body.appendChild(bp);
    }
    if (!document.getElementById('pwaPtrPill')) {
      var pp = document.createElement('div');
      pp.id = 'pwaPtrPill';
      pp.setAttribute('aria-hidden', 'true');
      pp.innerHTML = '<span id="pwaPtrSpin"></span><span id="pwaPtrText">Pull to refresh</span>';
      document.body.appendChild(pp);
    }
    if (!document.getElementById('pwaUpdateBar')) {
      var ub = document.createElement('div');
      ub.id = 'pwaUpdateBar';
      ub.innerHTML = '<span>New app update ready</span><button type="button" id="pwaUpdateBtn">Update</button>';
      document.body.appendChild(ub);
      ub.querySelector('#pwaUpdateBtn').addEventListener('click', function () {
        if (swWaiting) {
          swWaiting.postMessage({ type: 'SKIP_WAITING' });
        } else {
          location.reload();
        }
      });
    }
    if (!document.getElementById('pwaHelpModal')) {
      var hm = document.createElement('div');
      hm.id = 'pwaHelpModal';
      hm.innerHTML = '<div id="pwaHelpCard"><h4 id="pwaHelpTitle">Install SARV Barcode App</h4><div id="pwaHelpBody"></div><button type="button" id="pwaHelpClose">Got It</button></div>';
      document.body.appendChild(hm);
      hm.addEventListener('click', function (e) { if (e.target === hm) hm.classList.remove('show'); });
      hm.querySelector('#pwaHelpClose').addEventListener('click', function () { hm.classList.remove('show'); });
    }
  }

  function openInstallHelp(title, html) {
    var m = document.getElementById('pwaHelpModal');
    if (!m) return;
    document.getElementById('pwaHelpTitle').textContent = title;
    document.getElementById('pwaHelpBody').innerHTML = html;
    m.classList.add('show');
  }

  function updateInstallButtons() {
    var installed = isStandalone();
    var loginBtn = document.getElementById('pwaInstallBtnLogin');
    if (loginBtn) {
      if (installed) {
        loginBtn.classList.add('is-installed');
        loginBtn.disabled = true;
        loginBtn.innerHTML = '<i class="fa-solid fa-circle-check"></i><span>App Installed</span>';
      } else {
        loginBtn.classList.remove('is-installed');
        loginBtn.disabled = false;
        loginBtn.innerHTML = '<i class="fa-solid fa-download"></i><span>Install App</span>';
      }
    }
    var hdrBtn = document.getElementById('pwaInstallBtnHdr');
    if (hdrBtn) {
      hdrBtn.classList.toggle('hidden', installed || !deferredPrompt);
    }
  }

  window.triggerPwaInstall = function () {
    haptic(10);
    if (isStandalone()) {
      showToast('App is already installed');
      return;
    }
    if (deferredPrompt) {
      var p = deferredPrompt;
      deferredPrompt = null;
      p.prompt();
      p.userChoice.then(function (choice) {
        if (choice && choice.outcome === 'accepted') {
          showToast('Installing SARV Barcode App...');
        }
        updateInstallButtons();
      }).catch(function () { updateInstallButtons(); });
      return;
    }
    if (isIOS()) {
      openInstallHelp(
        'Install on iPhone / iPad',
        '<ol>' +
          '<li>Open this page in <b>Safari</b>.</li>' +
          '<li>Tap the <b>Share</b> button (<i class="fa-solid fa-arrow-up-from-bracket"></i>) at the bottom.</li>' +
          '<li>Scroll down and tap <b>Add to Home Screen</b>.</li>' +
          '<li>Tap <b>Add</b> to use it like a native app with Swipe-to-Back!</li>' +
        '</ol>'
      );
      return;
    }
    if (location.protocol === 'file:') {
      openInstallHelp(
        'Install App (Requires HTTPS / Localhost)',
        '<p>Browser app install works only when opened from your live <b>https://</b> URL (Netlify / Cloudflare / GitHub Pages) or <b>http://localhost</b>.</p>' +
        '<p style="margin-top:8px;">Open the hosted link in <b>Chrome</b> or <b>Edge</b>, then tap <b>Install App</b> on the login page.</p>'
      );
      return;
    }
    openInstallHelp(
      'Install App',
      '<ol>' +
        '<li>In <b>Chrome / Edge</b>, open the browser menu (<b>⋮</b>).</li>' +
        '<li>Tap <b>Install app</b> or <b>Add to Home screen</b>.</li>' +
        '<li>Confirm <b>Install</b> to launch SARV Barcode full-screen like a native app.</li>' +
      '</ol>'
    );
  };

  window.addEventListener('beforeinstallprompt', function (e) {
    e.preventDefault();
    deferredPrompt = e;
    updateInstallButtons();
  });
  window.addEventListener('appinstalled', function () {
    deferredPrompt = null;
    updateInstallButtons();
    showToast('App installed successfully!');
  });

  /* ── Service Worker registration & auto update banner ───────────── */
  function registerSW() {
    if (!('serviceWorker' in navigator)) return;
    var okProto = location.protocol === 'https:' || location.hostname === 'localhost' || location.hostname === '127.0.0.1';
    if (!okProto) return;

    navigator.serviceWorker.register('./sw.js', { scope: './' }).then(function (reg) {
      if (reg.waiting && navigator.serviceWorker.controller) {
        swWaiting = reg.waiting;
        var ub = document.getElementById('pwaUpdateBar');
        if (ub) ub.classList.add('show');
      }
      reg.addEventListener('updatefound', function () {
        var nw = reg.installing;
        if (!nw) return;
        nw.addEventListener('statechange', function () {
          if (nw.state === 'installed' && navigator.serviceWorker.controller) {
            swWaiting = nw;
            var ub = document.getElementById('pwaUpdateBar');
            if (ub) ub.classList.add('show');
          }
        });
      });
    }).catch(function () {});

    var refreshing = false;
    navigator.serviceWorker.addEventListener('controllerchange', function () {
      if (refreshing) return;
      refreshing = true;
      location.reload();
    });
  }

  /* ── Back navigation (Swipe-to-Back + Android Back button) ──────── */
  function pushHistory(label) {
    if (handlingPop) return;
    try { history.pushState({ pwa: 1, label: label || '' }, '', location.href); } catch (e) {}
  }

  function performBack(fromPop) {
    // 1. Help modal
    var hm = document.getElementById('pwaHelpModal');
    if (hm && hm.classList.contains('show')) { hm.classList.remove('show'); return true; }
    // 2. Barcode layout designer overlay
    if (window.SarvDesigner && typeof SarvDesigner.isOpen === 'function' && SarvDesigner.isOpen()) {
      var closeBtn = document.querySelector('#sarvDesigner button[aria-label="Close"], .sd-close, .sd-btn-close');
      if (closeBtn) { closeBtn.click(); return true; }
    }
    // 3. Topmost open modal
    var topModal = getTopOpenModal();
    if (topModal) {
      closeTopModal(topModal);
      if (!fromPop) {
        try { if (history.state && history.state.pwa) history.back(); } catch (e) {}
      }
      return true;
    }
    // 4. Previous tab in history
    if (!isLocked() && tabHistory.length > 1) {
      tabHistory.pop();
      var prev = tabHistory[tabHistory.length - 1] || 'skus';
      handlingPop = true;
      try {
        if (typeof window.switchTab === 'function') window.switchTab(prev);
      } finally {
        handlingPop = false;
      }
      return true;
    }
    // 5. Fallback to SKUs tab if user is on another tab
    if (!isLocked() && getActiveTab() !== 'skus') {
      handlingPop = true;
      try {
        if (typeof window.switchTab === 'function') window.switchTab('skus');
      } finally {
        handlingPop = false;
      }
      tabHistory = ['skus'];
      return true;
    }
    return false;
  }

  window.addEventListener('popstate', function () {
    if (handlingPop) return;
    handlingPop = true;
    try {
      var did = performBack(true);
      if (did) syncWakeLock();
    } finally {
      setTimeout(function () { handlingPop = false; }, 40);
    }
  });

  function observeModalsAndTabs() {
    MODAL_ORDER.forEach(function (id) {
      var el = document.getElementById(id);
      if (!el) return;
      lastModalState[id] = !el.classList.contains('hidden');
      new MutationObserver(function () {
        var open = !el.classList.contains('hidden');
        if (open !== lastModalState[id]) {
          lastModalState[id] = open;
          if (open && !handlingPop) pushHistory('modal:' + id);
          syncWakeLock();
        }
      }).observe(el, { attributes: true, attributeFilter: ['class'] });
    });

    // Hook switchTab cleanly for tab history + haptics + WakeLock
    if (typeof window.switchTab === 'function' && !window.switchTab.__pwaWrapped) {
      var origSwitch = window.switchTab;
      var wrapped = function (tabId) {
        var before = getActiveTab();
        var ret = origSwitch.apply(this, arguments);
        var after = getActiveTab();
        if (after && after !== before) {
          haptic(8);
          if (!handlingPop) {
            if (tabHistory[tabHistory.length - 1] !== after) {
              tabHistory.push(after);
              if (tabHistory.length > 20) tabHistory.shift();
            }
            pushHistory('tab:' + after);
          }
        }
        syncWakeLock();
        return ret;
      };
      wrapped.__pwaWrapped = true;
      window.switchTab = wrapped;
    }
  }

  /* ── Swipe-to-Back Edge Gesture + Pull-to-Refresh ───────────────── */
  function setupTouchGestures() {
    var pill = document.getElementById('pwaBackPill');
    var ptr = document.getElementById('pwaPtrPill');
    var ptrText = document.getElementById('pwaPtrText');

    var mode = ''; // 'back' | 'ptr' | ''
    var sx = 0, sy = 0, dx = 0, dy = 0, buzzed = false;

    document.addEventListener('touchstart', function (e) {
      if (!e.touches || e.touches.length !== 1) { mode = ''; return; }
      var t = e.touches[0];
      sx = t.clientX; sy = t.clientY; dx = 0; dy = 0; buzzed = false; mode = '';

      var tag = (e.target && e.target.tagName) || '';
      if (tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT') return;
      if (e.target && e.target.closest && e.target.closest('[data-no-swipe]')) return;

      // Left-edge swipe-to-back (works on login-unlocked screens and inside all modals)
      if (sx <= 34 && (!isLocked() || getTopOpenModal())) {
        mode = 'back';
        return;
      }
      // Pull-to-refresh only at top of page when unlocked & no modal open
      if (!isLocked() && !getTopOpenModal() && (window.scrollY || document.documentElement.scrollTop || 0) <= 0) {
        mode = 'ptr';
      }
    }, { passive: true });

    document.addEventListener('touchmove', function (e) {
      if (!mode || !e.touches || e.touches.length !== 1) return;
      var t = e.touches[0];
      dx = t.clientX - sx;
      dy = t.clientY - sy;

      if (mode === 'back' && pill) {
        if (dx < 0 || Math.abs(dy) > Math.abs(dx) * 1.1) {
          if (dx < 12) { pill.style.opacity = '0'; pill.style.left = '-56px'; }
          return;
        }
        var clamped = Math.min(110, dx);
        var ready = clamped >= 72;
        pill.style.left = (-46 + clamped * 0.62) + 'px';
        pill.style.opacity = String(Math.min(1, clamped / 45));
        pill.style.transform = 'translateY(-50%) scale(' + (ready ? 1.06 : 0.92 + clamped / 700) + ')';
        pill.classList.toggle('ready', ready);
        if (ready && !buzzed) { buzzed = true; haptic(10); }
        else if (!ready) buzzed = false;
      } else if (mode === 'ptr' && ptr) {
        if (dy < 16 || Math.abs(dx) > Math.abs(dy) * 0.9 || (window.scrollY || 0) > 2) {
          if (dy < 16) { ptr.style.opacity = '0'; ptr.style.top = '-56px'; }
          return;
        }
        var pd = Math.min(110, dy);
        var pReady = pd >= 78;
        ptr.style.top = (-48 + pd * 0.68) + 'px';
        ptr.style.opacity = String(Math.min(1, pd / 45));
        ptr.classList.toggle('ready', pReady);
        if (ptrText) ptrText.textContent = pReady ? 'Release to refresh' : 'Pull to refresh';
        if (pReady && !buzzed) { buzzed = true; haptic(8); }
        else if (!pReady) buzzed = false;
      }
    }, { passive: true });

    function resetGestures() {
      if (mode === 'back' && pill) {
        var doBack = dx >= 72 && Math.abs(dy) <= Math.abs(dx) * 1.1;
        pill.style.opacity = '0';
        pill.style.left = '-56px';
        pill.classList.remove('ready');
        if (doBack) {
          var did = performBack(false);
          if (!did) showToast('Already on Home tab');
        }
      } else if (mode === 'ptr' && ptr) {
        var doRefresh = dy >= 78 && Math.abs(dx) <= Math.abs(dy) * 0.9 && (window.scrollY || 0) <= 4;
        if (doRefresh && typeof window.reloadAll === 'function' && navigator.onLine !== false) {
          ptr.classList.add('spinning');
          ptr.style.top = '12px';
          ptr.style.opacity = '1';
          if (ptrText) ptrText.textContent = 'Refreshing...';
          Promise.resolve(window.reloadAll(true)).finally(function () {
            setTimeout(function () {
              ptr.classList.remove('spinning', 'ready');
              ptr.style.opacity = '0';
              ptr.style.top = '-56px';
            }, 350);
          });
        } else {
          ptr.classList.remove('ready', 'spinning');
          ptr.style.opacity = '0';
          ptr.style.top = '-56px';
        }
      }
      mode = ''; dx = 0; dy = 0; buzzed = false;
    }

    document.addEventListener('touchend', resetGestures, { passive: true });
    document.addEventListener('touchcancel', resetGestures, { passive: true });
  }

  /* ── Screen Wake Lock (4x4 Studio, Queue, Scan-to-Pack) ─────────── */
  function shouldHoldWakeLock() {
    if (isLocked()) return false;
    var scanOpen = document.getElementById('scanPackModal');
    if (scanOpen && !scanOpen.classList.contains('hidden')) return true;
    var t = getActiveTab();
    return t === 'studio' || t === 'queue';
  }
  function syncWakeLock() {
    if (!('wakeLock' in navigator)) return;
    if (shouldHoldWakeLock() && document.visibilityState === 'visible') {
      if (!wakeLock) {
        navigator.wakeLock.request('screen').then(function (lock) {
          wakeLock = lock;
          lock.addEventListener('release', function () { wakeLock = null; });
        }).catch(function () {});
      }
    } else if (wakeLock) {
      try { wakeLock.release(); } catch (e) {}
      wakeLock = null;
    }
  }
  document.addEventListener('visibilitychange', syncWakeLock);

  /* ── Network status toasts ──────────────────────────────────────── */
  window.addEventListener('offline', function () { showToast('No internet — Offline mode active', true); });
  window.addEventListener('online', function () { showToast('Back online — Syncing latest data'); });

  /* ── App Shortcuts (?tab=... or ?open=...) after login ──────────── */
  function readShortcut() {
    try {
      var sp = new URLSearchParams(location.search);
      var tab = sp.get('tab');
      var open = sp.get('open');
      if (tab || open) shortcutPending = { tab: tab, open: open };
    } catch (e) {}
  }
  function runShortcutIfReady() {
    if (!shortcutPending || isLocked()) return;
    var s = shortcutPending;
    shortcutPending = null;
    setTimeout(function () {
      if (s.tab && typeof window.switchTab === 'function') window.switchTab(s.tab);
      if (s.open === 'catalog' && typeof window.openCatalogModal === 'function') window.openCatalogModal();
      else if (s.open === 'planning' && typeof window.openPlanningModal === 'function') window.openPlanningModal();
      else if (s.open === 'po' && typeof window.openAcceptPOModal === 'function') window.openAcceptPOModal();
    }, 150);
  }
  function observeUnlock() {
    if (!document.body) return;
    new MutationObserver(function () {
      if (!isLocked()) { runShortcutIfReady(); syncWakeLock(); }
    }).observe(document.body, { attributes: true, attributeFilter: ['class'] });
  }

  /* ── Boot ───────────────────────────────────────────────────────── */
  function init() {
    injectStyle();
    createElements();
    readShortcut();
    updateInstallButtons();
    observeModalsAndTabs();
    observeUnlock();
    setupTouchGestures();
    registerSW();
    runShortcutIfReady();
  }

  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init, { once: true });
  else init();
})();
