/* ════════════════════════════════════════════════════════════════════
   tw-guard.js (2026-12-04)  —  safety net for the pages whose Tailwind CSS is built by make-tw.js
   ────────────────────────────────────────────────────────────────────
   Reads the class names the built CSS (<link data-tw>) can style, then looks at the page (now and as it
   changes, at most once a second). A class that LOOKS like a Tailwind utility (p-4, text-slate-600,
   md:flex, hover:bg-blue-50, w-[120px], hidden …) and is NOT in the built CSS means the page was changed
   without running  node make-tw.js  (or a class is made up in code): the old Tailwind Play CDN is then loaded
   for this page view, exactly as before the change, and the console names the missing classes. Its <style>
   lands at the end of <head>, like before, so nothing looks different; only that page view is slower.
   Does nothing when the CSS cannot be read (file:// in some browsers) or the page has no data-tw link.
   ════════════════════════════════════════════════════════════════════ */
(function () {
  'use strict';
  if (window.__twGuard) return; window.__twGuard = true;
  var link = document.querySelector('link[data-tw]');
  if (!link) return;
  var known = null, fell = false, timer = null;
  // first part of a Tailwind utility name (after its variants hover: md: dark: … and a leading - or !)
  var UTIL = /^(?:p|px|py|pt|pr|pb|pl|ps|pe|m|mx|my|mt|mr|mb|ml|ms|me|w|h|size|min-w|min-h|max-w|max-h|text|bg|border|rounded|shadow|flex|grid|gap|gap-x|gap-y|space-x|space-y|col|row|items|justify|self|place|content|top|left|right|bottom|inset|start|end|z|opacity|font|leading|tracking|ring|divide|overflow|cursor|transition|duration|ease|delay|animate|translate|scale|rotate|skew|origin|from|via|to|order|basis|grow|shrink|whitespace|break|object|aspect|backdrop|blur|brightness|contrast|grayscale|invert|saturate|sepia|drop-shadow|line-clamp|outline|decoration|underline-offset|truncate|sr|pointer-events|select|resize|list|table|caption|columns|fill|stroke|accent|caret|scroll|snap|touch|will-change|indent|align|hyphens|float|clear|box|isolation|mix-blend|bg-blend|tabular|ordinal|slashed|lining|oldstyle|proportional|diagonal|stacked)(?:-|$)/;
  var WORDS = /^(?:hidden|block|inline|inline-block|inline-flex|inline-grid|contents|flow-root|static|fixed|absolute|relative|sticky|visible|invisible|collapse|uppercase|lowercase|capitalize|normal-case|italic|not-italic|underline|overline|line-through|no-underline|antialiased|subpixel-antialiased|container|grow|shrink|truncate|sr-only|not-sr-only|transform|filter|ring|shadow|border|rounded|transition|outline|isolate|flex|grid|table|clip|resize|invisible)$/;
  function looksTw(c) {
    var base = c.split(':').pop().replace(/^!/, '').replace(/^-/, '');
    if (!base || base.length > 80) return false;
    return WORDS.test(base) || UTIL.test(base);
  }
  function collect(rules, into) {
    for (var i = 0; i < rules.length; i++) {
      var r = rules[i];
      if (r.cssRules && r.cssRules.length) collect(r.cssRules, into);
      var sel = r.selectorText; if (!sel) continue;
      var re = /\.((?:\\.|[A-Za-z0-9_-])+)/g, m;
      while ((m = re.exec(sel))) into[m[1].replace(/\\(.)/g, '$1')] = 1;
    }
  }
  function load() {
    try { var s = link.sheet; if (!s) return false; known = {}; collect(s.cssRules, known); return true; } catch (e) { return false; }
  }
  function keepThemeOnTop() {
    var lf = document.getElementById('lightThemeFix');
    if (!lf || !document.head) return;
    function bump() { if (lf.parentNode === document.head && document.head.lastElementChild !== lf) document.head.appendChild(lf); }
    bump();
    if (window.MutationObserver) {
      new MutationObserver(bump).observe(document.head, { childList: true });
    }
  }
  function fallback(missing) {
    if (fell) return; fell = true;
    console.warn('[tw-guard] Tailwind classes not in ' + link.getAttribute('href') + ': ' + missing.slice(0, 20).join(' ')
      + (missing.length > 20 ? ' …' : '') + '. Loading the Tailwind Play CDN for this page view. Fix: run  node make-tw.js');
    var sc = document.createElement('script'); sc.src = 'https://cdn.tailwindcss.com/3.4.17';
    sc.onload = keepThemeOnTop;
    document.head.appendChild(sc);
    keepThemeOnTop();
    if (obs) obs.disconnect();
  }
  function check() {
    timer = null;
    if (fell || !known) return;
    var miss = {}, els = document.querySelectorAll('[class]');
    for (var i = 0; i < els.length; i++) {
      var cl = els[i].classList;
      for (var j = 0; j < cl.length; j++) { var c = cl[j]; if (!known[c] && !miss[c] && looksTw(c)) miss[c] = 1; }
    }
    var list = Object.keys(miss);
    if (list.length) fallback(list);
  }
  function soon() { if (!timer && !fell) timer = setTimeout(check, 1000); }
  var obs = window.MutationObserver ? new MutationObserver(soon) : null;
  function start() {
    if (!load()) return;                 // cannot read the CSS: nothing to compare with
    check();
    if (obs && !fell) obs.observe(document.documentElement, { subtree: true, childList: true, attributes: true, attributeFilter: ['class'] });
  }
  if (link.sheet) start(); else link.addEventListener('load', start);
  window.twGuardCheck = function () { if (!known) load(); check(); return fell; };   // console check
})();
