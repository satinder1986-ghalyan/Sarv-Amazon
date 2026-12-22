/* ════════════════════════════════════════════════════════════════════
   SarvDesigner: the drag-and-drop sticker editor of barcode.html (Admin).
   It only edits the layouts document of barcode-labels.js and draws it with
   that same renderer, so what is seen here is what prints.
   open(opts): doc, rev, layoutId, note, custom(), brands, parents,
     samples(kind), sample(kind,id,doc), startSample(kind), save(doc,rev)→rev,
     history(), version(id), addField(type,name,print), printTest(item), closed()
   A new element setting = one line in SETTINGS; a new element type = one
   entry in ADD (+ its drawing in barcode-labels.js).
   ════════════════════════════════════════════════════════════════════ */
(function () {
  'use strict';
  if (window.SarvDesigner) return;
  var L = function () { return window.SarvLabels; };
  var PXMM = 96 / 25.4, STEP = 0.5, GUIDE = 0.8, MIN = 0.5;
  var S = null;   // the open editor

  var esc = function (s) { return String(s == null ? '' : s).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); };
  var r2 = function (n) { return Math.round(n * 100) / 100; };
  var copy = function (o) { return JSON.parse(JSON.stringify(o)); };
  var $$ = function (sel) { return S.root.querySelector(sel); };

  /* ── small asks (the iOS boxes when they are on the page) ── */
  var confirmBox = function (m) { return window.IosDialog ? IosDialog.confirm(m) : Promise.resolve(window.confirm(m)); };
  var promptBox = function (m, d) { return window.IosDialog ? IosDialog.prompt(m, d || '') : Promise.resolve(window.prompt(m, d || '')); };
  var chooseBox = function (m, list) {
    if (window.IosDialog && IosDialog.choose) return IosDialog.choose(m, list);
    var i = Number(window.prompt(m + '\n' + list.map(function (b, n) { return (n + 1) + '. ' + b.label; }).join('\n'), '1'));
    return Promise.resolve(list[i - 1] ? list[i - 1].value : null);
  };
  function say(msg, bad) { if (typeof window.toast === 'function') window.toast(msg, bad); else window.alert(msg); }

  var TYPE_NAME = { text: 'Text', barcode: 'Barcode', qr: 'QR code', image: 'Picture', line: 'Line', box: 'Box', table: 'SKU table', extras: 'Extra fields list' };
  var codeOf = function (layout) { return layout.kind === 'master' ? '{parentSku}' : '{sku}'; };
  /* what a new element starts with */
  var ADD = {
    text: function () { return { w: 40, h: 5, text: 'TEXT', size: 9, weight: 700 }; },
    barcode: function (l) { return { w: Math.min(80, l.w - 8), h: Math.min(15, l.h - 6), value: codeOf(l) }; },
    qr: function (l) { var s = Math.min(22, l.w - 6, l.h - 6); return { w: s, h: s, value: codeOf(l) }; },
    image: function (l) { return { w: Math.min(30, l.w - 6), h: 10, src: 'logo' }; },
    line: function (l) { return { w: l.w - 8, h: 0.3 }; },
    box: function (l) { return { w: Math.min(40, l.w - 6), h: Math.min(20, l.h - 6), stroke: 0.3 }; },
    table: function (l) { return { w: l.w - 10, h: Math.min(30, l.h - 6), size: 7.5, weight: 600, maxRows: 10, header: true, cols: [{ key: 'sku', title: 'SKU', w: 70, mono: true }, { key: 'color', title: 'COLOUR', w: 30, align: 'right' }] }; },
    extras: function (l) { return { w: l.w - 8, h: 4, size: 7.5, weight: 700, mono: true }; }
  };

  /* settings shown for each element type: [property, control, label, extra] */
  var WEIGHTS = [[400, 'Normal'], [500, 'Medium'], [600, 'Semi bold'], [700, 'Bold'], [900, 'Heavy']];
  var ALIGN = [['left', 'Left'], ['center', 'Centre'], ['right', 'Right']];
  var SETTINGS = {
    text: [['text', 'template', 'Text'], ['size', 'num', 'Font size (pt)', { min: 4, max: 72, step: 0.25 }], ['weight', 'select', 'Weight', { options: WEIGHTS, number: true, dflt: 400 }],
      ['align', 'select', 'Align', { options: ALIGN, dflt: 'left' }], ['valign', 'select', 'Vertical', { options: [['top', 'Top'], ['middle', 'Middle'], ['bottom', 'Bottom']], dflt: 'top' }],
      ['wrap', 'check', 'Wrap to more lines', { dflt: true }], ['lines', 'num', 'Max lines (0 = as many as fit)', { min: 0, max: 20, step: 1 }],
      ['fit', 'check', 'Shrink to fit', { dflt: true }], ['hideEmpty', 'check', 'Hide when its field is empty', { dflt: true }],
      ['upper', 'check', 'CAPITALS'], ['italic', 'check', 'Italic'], ['mono', 'check', 'Typewriter font'], ['invert', 'check', 'White on black'],
      ['lh', 'num', 'Line height', { min: 0.8, max: 3, step: 0.05, dflt: 1.25 }], ['spacing', 'num', 'Letter spacing', { min: -0.05, max: 1, step: 0.01 }], ['border', 'num', 'Border (mm)', { min: 0, max: 3, step: 0.1 }]],
    barcode: [['value', 'template', 'Value in the barcode'], ['showText', 'check', 'Print the value under it'], ['size', 'num', 'Size of that text (pt)', { min: 4, max: 30, step: 0.5, dflt: 8 }]],
    qr: [['value', 'template', 'Value in the QR code']],
    image: [['src', 'picture', 'Picture']],
    line: [['color', 'select', 'Colour', { options: [['black', 'Black'], ['gray', 'Grey']], dflt: 'black' }]],
    box: [['stroke', 'num', 'Border (mm)', { min: 0, max: 5, step: 0.1, dflt: 0.3 }], ['fill', 'select', 'Fill', { options: [['', 'None'], ['light', 'Light grey'], ['black', 'Black']], dflt: '' }], ['radius', 'num', 'Round corners (mm)', { min: 0, max: 20, step: 0.5 }]],
    table: [['cols', 'columns', 'Columns'], ['header', 'check', 'Heading row'], ['maxRows', 'num', 'Max rows', { min: 1, max: 100, step: 1, dflt: 10 }], ['size', 'num', 'Font size (pt)', { min: 4, max: 30, step: 0.25, dflt: 7.5 }],
      ['weight', 'select', 'Weight', { options: WEIGHTS, number: true, dflt: 400 }], ['fit', 'check', 'Shrink to fit', { dflt: true }]],
    extras: [['size', 'num', 'Font size (pt)', { min: 4, max: 30, step: 0.25, dflt: 7.5 }], ['weight', 'select', 'Weight', { options: WEIGHTS, number: true, dflt: 400 }], ['mono', 'check', 'Typewriter font'],
      ['dir', 'select', 'Arrange', { options: [['row', 'Side by side'], ['col', 'One under another']], dflt: 'row' }], ['align', 'select', 'Align', { options: ALIGN, dflt: 'left' }], ['fit', 'check', 'Shrink to fit', { dflt: true }]]
  };

  /* ── document helpers ── */
  var layout = function () { return S.doc.layouts.filter(function (l) { return l.id === S.cur; })[0] || S.doc.layouts[0]; };
  var selected = function () { return layout().els.filter(function (e) { return S.sel.indexOf(e.id) >= 0; }); };
  var snapshot = function () { return { doc: JSON.stringify(S.doc), cur: S.cur, sel: S.sel.slice() }; };
  function remember(before) {
    if (before.doc === JSON.stringify(S.doc)) return;
    S.undo.push(before); if (S.undo.length > 100) S.undo.shift();
    S.redo = [];
  }
  var dirty = function () { return JSON.stringify(S.doc) !== S.saved; };
  function change(fn) { var before = snapshot(); fn(); remember(before); paint(); }
  function travel(from, to) {
    if (!from.length) return;
    to.push(snapshot());
    var s = from.pop(); S.doc = JSON.parse(s.doc); S.cur = s.cur; S.sel = s.sel;
    paint();
  }
  function fieldList() {
    var master = layout().kind === 'master';
    return L().fields(S.doc, S.opts.custom()).filter(function (f) { return !(master && (f.group === 'Slave SKU' || f.group === 'Custom (Slave)')); });
  }
  function fieldOptions(first) {
    var groups = [], by = {};
    fieldList().forEach(function (f) { if (!by[f.group]) { by[f.group] = []; groups.push(f.group); } by[f.group].push(f); });
    return '<option value="">' + esc(first) + '</option>' + groups.map(function (g) {
      return '<optgroup label="' + esc(g) + '">' + by[g].map(function (f) { return '<option value="' + esc(f.key) + '">' + esc(f.label) + '</option>'; }).join('') + '</optgroup>';
    }).join('');
  }
  // a column of the carton table shows a value of each slave SKU in it
  function columnFields() {
    return L().fields(S.doc, S.opts.custom()).filter(function (f) { return f.group === 'Slave SKU' || f.group === 'Custom (Slave)' || f.key === 'qty' || f.key === 'size'; });
  }
  function nameOf(el) {
    if (el.type === 'text') return String(el.text || '').replace(/\*\*|\+\+|\[\[|\]\]/g, '').replace(/\s+/g, ' ').trim() || 'Empty text';
    if (el.type === 'barcode' || el.type === 'qr') return TYPE_NAME[el.type] + ' ' + (el.value || '');
    return TYPE_NAME[el.type] || el.type;
  }

  function addElement(type, more) {
    change(function () {
      var l = layout(), el = Object.assign({ id: L().uid('e'), type: type, x: 0, y: 0 }, ADD[type](l), more || {});
      el.w = r2(Math.max(MIN, el.w)); el.h = r2(Math.max(0.2, el.h));
      el.x = r2(Math.max(0, Math.round((l.w - el.w) / 2 / STEP) * STEP));
      el.y = r2(Math.max(0, Math.round((l.h - el.h) / 2 / STEP) * STEP));
      l.els.push(el); S.sel = [el.id];
    });
  }
  function addField(key) {
    var f = fieldList().filter(function (x) { return x.key === key; })[0];
    if (!f) return;
    var bold = f.money, more = { text: key === 'title' ? '{title}' : f.label + ': ' + (bold ? '**{' + key + '}**' : '{' + key + '}'), w: 50, h: 4.5, size: 8.25, weight: 700 };
    if (key === 'title') Object.assign(more, { w: Math.min(90, layout().w - 8), h: 12, lines: 3, weight: 600 });
    addElement('text', more);
  }
  function removeSelected() { if (S.sel.length) change(function () { var l = layout(); l.els = l.els.filter(function (e) { return S.sel.indexOf(e.id) < 0; }); S.sel = []; }); }
  function duplicateSelected() {
    if (!S.sel.length) return;
    change(function () {
      var l = layout(), made = selected().map(function (e) { var c = copy(e); c.id = L().uid('e'); c.x = r2(c.x + 2); c.y = r2(c.y + 2); return c; });
      l.els = l.els.concat(made); S.sel = made.map(function (c) { return c.id; });
    });
  }
  function order(front) {
    change(function () {
      var l = layout(), mine = selected(), rest = l.els.filter(function (e) { return S.sel.indexOf(e.id) < 0; });
      l.els = front ? rest.concat(mine) : mine.concat(rest);
    });
  }
  function bump(id, up) {   // one step forward / back in the layer list
    change(function () {
      var l = layout(), i = l.els.map(function (e) { return e.id; }).indexOf(id), j = i + (up ? 1 : -1);
      if (i < 0 || j < 0 || j >= l.els.length) return;
      var t = l.els[i]; l.els[i] = l.els[j]; l.els[j] = t;
    });
  }
  function bounds(list) {
    var x = Math.min.apply(null, list.map(function (e) { return e.x; })), y = Math.min.apply(null, list.map(function (e) { return e.y; }));
    return { x: x, y: y, w: Math.max.apply(null, list.map(function (e) { return e.x + e.w; })) - x, h: Math.max.apply(null, list.map(function (e) { return e.y + e.h; })) - y };
  }
  // one element: against the sticker; several: against each other
  function align(how) {
    var list = selected(); if (!list.length) return;
    change(function () {
      var l = layout(), b = list.length > 1 ? bounds(list) : { x: 0, y: 0, w: l.w, h: l.h };
      list.forEach(function (e) {
        if (how === 'left') e.x = r2(b.x);
        if (how === 'center') e.x = r2(b.x + (b.w - e.w) / 2);
        if (how === 'right') e.x = r2(b.x + b.w - e.w);
        if (how === 'top') e.y = r2(b.y);
        if (how === 'middle') e.y = r2(b.y + (b.h - e.h) / 2);
        if (how === 'bottom') e.y = r2(b.y + b.h - e.h);
      });
    });
  }
  function nudge(dx, dy) { if (S.sel.length) change(function () { selected().forEach(function (e) { e.x = r2(e.x + dx); e.y = r2(e.y + dy); }); }); }

  /* ── painting ── */
  function paint() {
    if (!S.doc.layouts.some(function (l) { return l.id === S.cur; })) S.cur = S.doc.layouts[0].id;
    var ids = layout().els.map(function (e) { return e.id; });
    S.sel = S.sel.filter(function (id) { return ids.indexOf(id) >= 0; });
    paintTop(); paintSamples(); paintCanvas(); paintLayers(); paintProps();
  }
  function paintTop() {
    var sel = $$('[data-el="layout"]');
    sel.innerHTML = ['slave', 'master'].map(function (kind) {
      return '<optgroup label="' + (kind === 'slave' ? 'Slave stickers' : 'Master carton stickers') + '">' + S.doc.layouts.filter(function (l) { return l.kind === kind; }).map(function (l) {
        return '<option value="' + esc(l.id) + '">' + esc(l.name + ' · ' + l.w + ' x ' + l.h + (S.doc.defaults[kind] === l.id ? ' · default' : '')) + '</option>';
      }).join('') + '</optgroup>';
    }).join('');
    sel.value = S.cur;
    $$('[data-a="undo"]').disabled = !S.undo.length;
    $$('[data-a="redo"]').disabled = !S.redo.length;
    $$('[data-a="save"]').disabled = !dirty() || S.saving;
    $$('[data-a="save"]').textContent = S.saving ? 'Saving…' : dirty() ? 'Save' : 'Saved';
    $$('[data-el="addfield"]').innerHTML = fieldOptions('+ Add a field…');
    $$('[data-add="table"]').hidden = layout().kind !== 'master';
    $$('[data-add="extras"]').hidden = layout().kind !== 'slave';
  }
  function paintSamples() {
    var kind = layout().kind, list = S.opts.samples(kind), sel = $$('[data-el="sample"]');
    if (!list.some(function (x) { return x.id === S.sample[kind]; })) {
      var first = S.opts.startSample ? S.opts.startSample(kind) : '';
      S.sample[kind] = list.some(function (x) { return x.id === first; }) ? first : (list[0] && list[0].id) || '';
    }
    sel.innerHTML = list.map(function (x) { return '<option value="' + esc(x.id) + '">' + esc(x.label) + '</option>'; }).join('');
    sel.value = S.sample[kind];
  }
  var sampleData = function () { return S.opts.sample(layout().kind, S.sample[layout().kind], S.doc); };
  function fitZoom() {
    var box = $$('.ldz-scroll'), l = layout();
    var z = Math.min((box.clientWidth - 48) / (l.w * PXMM), (box.clientHeight - 48) / (l.h * PXMM));
    return Math.max(0.4, Math.min(4, z > 0 ? z : 1));
  }
  function paintCanvas() {
    var l = layout(), paper = $$('.ldz-paper'), cv = $$('.ldz-canvas'), sizer = $$('.ldz-sizer');
    var z = S.zoom || fitZoom();
    S.z = z;
    cv.style.width = l.w + 'mm'; cv.style.height = l.h + 'mm'; cv.style.transform = 'scale(' + z + ')';
    sizer.style.width = (l.w * PXMM * z) + 'px'; sizer.style.height = (l.h * PXMM * z) + 'px';
    S.root.style.setProperty('--z', z);
    $$('[data-el="zoom"]').textContent = Math.round(z * 100) + '%';
    paper.innerHTML = '';
    var data = sampleData();
    var wantsQr = l.els.some(function (e) { return e.type === 'qr'; });
    if (wantsQr && window.SarvQR && !S.qrAsked) { S.qrAsked = true; SarvQR.ready().then(function (ok) { if (ok && S) paintCanvas(); }); }
    S.drawn = L().mount(l, data.vals, data, paper);
    paintOverlay();
    var warns = L().warnings(l, S.drawn);
    $$('.ldz-warn').innerHTML = warns.slice(0, 12).map(function (w) { return '<li><button type="button" data-pick="' + esc(w.id) + '">' + esc(w.msg) + '</button></li>'; }).join('') || '<li class="ok">No problems found.</li>';
  }
  function place(node, e) { node.style.left = e.x + 'mm'; node.style.top = e.y + 'mm'; node.style.width = e.w + 'mm'; node.style.height = e.h + 'mm'; }
  function paintOverlay() {
    var over = $$('.ldz-over');
    over.innerHTML = '';
    layout().els.forEach(function (e) {
      var h = document.createElement('div');
      var on = S.sel.indexOf(e.id) >= 0, drawn = S.drawn && S.drawn.querySelector('[data-el="' + e.id + '"]');
      h.className = 'ldz-hit' + (on ? ' on' : '') + (drawn && drawn.getAttribute('data-hidden') ? ' empty' : '') + (e.type === 'box' ? ' frame' : '') + (e.h < 2 ? ' thin' : '') + (e.w < 2 ? ' narrow' : '');
      h.setAttribute('data-id', e.id);
      h.title = nameOf(e);
      place(h, e);
      if (on && S.sel.length === 1) ['nw', 'n', 'ne', 'e', 'se', 's', 'sw', 'w'].forEach(function (d) {
        var k = document.createElement('span'); k.className = 'ldz-h ' + d; k.setAttribute('data-dir', d); h.appendChild(k);
      });
      over.appendChild(h);
    });
  }
  function paintLayers() {
    var list = layout().els.slice().reverse();
    $$('.ldz-layers').innerHTML = list.map(function (e) {
      return '<li class="' + (S.sel.indexOf(e.id) >= 0 ? 'on' : '') + '"><button type="button" class="nm" data-pick="' + esc(e.id) + '"><i>' + esc(TYPE_NAME[e.type] || e.type) + '</i>' + esc(nameOf(e).slice(0, 34)) + '</button>' +
        '<button type="button" data-up="' + esc(e.id) + '" title="Bring forward" aria-label="Bring forward">▲</button><button type="button" data-down="' + esc(e.id) + '" title="Send back" aria-label="Send back">▼</button></li>';
    }).join('') || '<li class="none">Nothing yet. Add something above.</li>';
  }

  var numRow = function (prop, label, value, o) {
    return '<label class="ldz-f"><span>' + esc(label) + '</span><input type="number" data-prop="' + prop + '" value="' + esc(value) + '" step="' + (o.step || STEP) + '"' +
      (o.min !== undefined ? ' min="' + o.min + '"' : '') + (o.max !== undefined ? ' max="' + o.max + '"' : '') + '></label>';
  };
  var ALIGN_BTNS = [['left', 'Left'], ['center', 'Centre'], ['right', 'Right'], ['top', 'Top'], ['middle', 'Middle'], ['bottom', 'Bottom']];
  function control(el, spec) {
    var prop = spec[0], type = spec[1], label = spec[2], o = spec[3] || {};
    var v = el[prop] === undefined ? o.dflt : el[prop];
    if (type === 'num') return numRow(prop, label, v === undefined ? '' : v, o);
    if (type === 'check') return '<label class="ldz-c"><input type="checkbox" data-prop="' + prop + '"' + (v ? ' checked' : '') + '><span>' + esc(label) + '</span></label>';
    if (type === 'select') return '<label class="ldz-f"><span>' + esc(label) + '</span><select data-prop="' + prop + '">' + o.options.map(function (p) {
      return '<option value="' + esc(p[0]) + '"' + (String(p[0]) === String(v) ? ' selected' : '') + '>' + esc(p[1]) + '</option>';
    }).join('') + '</select></label>';
    if (type === 'template') return '<div class="ldz-wide"><label class="ldz-f col"><span>' + esc(label) + '</span><textarea data-prop="' + prop + '" rows="' + (el.type === 'text' ? 3 : 1) + '" spellcheck="false">' + esc(el[prop] || '') + '</textarea></label>' +
      '<select data-insert="' + prop + '" aria-label="Insert a field">' + fieldOptions('Insert a field…') + '</select>' +
      (el.type === 'text' ? '<p class="ldz-help">**bold** &nbsp; ++bigger++ &nbsp; [[hidden when its field is empty]]</p>' : '') + '</div>';
    if (type === 'picture') return '<div class="ldz-wide ldz-row"><button type="button" class="ldz-btn' + (el.src === 'logo' ? ' on' : '') + '" data-a="logo">Sarv logo</button><button type="button" class="ldz-btn' + (el.src !== 'logo' ? ' on' : '') + '" data-a="picture">Upload a picture…</button></div>';
    if (type === 'columns') {
      var cols = columnFields();
      return '<div class="ldz-wide"><span class="ldz-cap">' + esc(label) + '</span>' + (el.cols || []).map(function (c, i) {
        return '<div class="ldz-col" data-col="' + i + '"><select data-colprop="key" aria-label="Field">' + cols.map(function (f) { return '<option value="' + esc(f.key) + '"' + (f.key.toLowerCase() === String(c.key).toLowerCase() ? ' selected' : '') + '>' + esc(f.label) + '</option>'; }).join('') + '</select>' +
          '<input type="text" data-colprop="title" value="' + esc(c.title || '') + '" aria-label="Heading" placeholder="Heading">' +
          '<input type="number" data-colprop="w" value="' + esc(c.w || '') + '" min="1" max="100" aria-label="Width %" title="Width %">' +
          '<select data-colprop="align" aria-label="Align">' + ALIGN.map(function (a) { return '<option value="' + a[0] + '"' + ((c.align || 'left') === a[0] ? ' selected' : '') + '>' + a[1] + '</option>'; }).join('') + '</select>' +
          '<label class="ldz-c"><input type="checkbox" data-colprop="mono"' + (c.mono ? ' checked' : '') + '><span>Typewriter</span></label>' +
          '<button type="button" data-colremove="' + i + '" aria-label="Remove column">✕</button></div>';
      }).join('') + '<button type="button" class="ldz-btn" data-a="addcol">+ Column</button></div>';
    }
    return '';
  }
  function paintProps() {
    var box = $$('.ldz-right'), l = layout(), list = selected(), keep = box.scrollTop;
    var alignHtml = '<div class="ldz-align">' + ALIGN_BTNS.map(function (a) { return '<button type="button" class="ldz-btn" data-align="' + a[0] + '">' + a[1] + '</button>'; }).join('') + '</div>';
    var actions = '<div class="ldz-row"><button type="button" class="ldz-btn" data-a="duplicate">Duplicate</button><button type="button" class="ldz-btn" data-a="front">To front</button><button type="button" class="ldz-btn" data-a="back">To back</button><button type="button" class="ldz-btn danger" data-a="remove">Delete</button></div>';
    if (!list.length) {
      var isDefault = S.doc.defaults[l.kind] === l.id;
      box.innerHTML = '<h3>' + (l.kind === 'master' ? 'Master carton sticker' : 'Slave sticker') + '</h3>' +
        '<label class="ldz-f col"><span>Layout name</span><input type="text" data-layout="name" value="' + esc(l.name) + '" maxlength="60"></label>' +
        '<div class="ldz-grid"><label class="ldz-f"><span>Width (mm)</span><input type="number" data-layout="w" value="' + l.w + '" min="10" max="200"></label>' +
        '<label class="ldz-f"><span>Height (mm)</span><input type="number" data-layout="h" value="' + l.h + '" min="10" max="300"></label></div>' +
        '<div class="ldz-row">' + [[100, 100], [100, 150], [100, 50], [75, 50], [50, 25]].map(function (p) { return '<button type="button" class="ldz-btn" data-size="' + p[0] + 'x' + p[1] + '">' + p[0] + '×' + p[1] + '</button>'; }).join('') + '</div>' +
        '<div class="ldz-row"><button type="button" class="ldz-btn" data-a="default"' + (isDefault ? ' disabled' : '') + '>' + (isDefault ? 'This is the default ✓' : 'Make this the default') + '</button>' +
        (l.origin ? '<button type="button" class="ldz-btn" data-a="reset">Reset to the original</button>' : '') + '</div>' +
        '<p class="ldz-help">Click something on the sticker to change it. Shift + click picks several.<br>Arrows move (Shift = 5 mm) · Delete · Ctrl+D copy · Ctrl+Z undo · Ctrl+S save.</p>';
    } else if (list.length > 1) {
      box.innerHTML = '<h3>' + list.length + ' selected</h3><p class="ldz-help">Align them with each other:</p>' + alignHtml + actions;
    } else {
      var e = list[0];
      box.innerHTML = '<h3>' + esc(TYPE_NAME[e.type] || e.type) + '</h3>' +
        '<div class="ldz-grid">' + numRow('x', 'X (mm)', e.x, {}) + numRow('y', 'Y (mm)', e.y, {}) + numRow('w', 'Width', e.w, { min: MIN }) + numRow('h', 'Height', e.h, { min: 0.2, step: 0.1 }) + '</div>' +
        '<p class="ldz-help">Put it on the sticker:</p>' + alignHtml + '<div class="ldz-grid">' + (SETTINGS[e.type] || []).map(function (s) { return control(e, s); }).join('') + '</div>' + actions;
    }
    box.scrollTop = keep;
  }

  /* ── drag and resize ── */
  function guides(axis, moving, skip) {
    var l = layout(), size = axis === 'x' ? l.w : l.h, len = axis === 'x' ? 'w' : 'h';
    var targets = [0, size / 2, size];
    l.els.forEach(function (e) { if (skip.indexOf(e.id) < 0) targets.push(e[axis], e[axis] + e[len] / 2, e[axis] + e[len]); });
    var best = null;
    moving.forEach(function (m) { targets.forEach(function (t) { var d = t - m; if (Math.abs(d) <= GUIDE && (!best || Math.abs(d) < Math.abs(best.d))) best = { d: d, at: t }; }); });
    return best;
  }
  function showGuides(gx, gy) {
    var v = $$('.ldz-gx'), h = $$('.ldz-gy');
    v.style.display = gx === null ? 'none' : 'block'; if (gx !== null) v.style.left = gx + 'mm';
    h.style.display = gy === null ? 'none' : 'block'; if (gy !== null) h.style.top = gy + 'mm';
  }
  function startDrag(ev, id, dir) {
    var several = !dir && S.sel.length > 1;
    var before = snapshot(), startX = ev.clientX, startY = ev.clientY, moved = false;
    var items = selected().map(function (e) { return { el: e, x: e.x, y: e.y, w: e.w, h: e.h }; });
    var box = bounds(items.map(function (i) { return i.el; }));
    var snapStep = function (v) { return Math.round(v / STEP) * STEP; };
    function move(m) {
      var dx = (m.clientX - startX) / (PXMM * S.z), dy = (m.clientY - startY) / (PXMM * S.z);
      if (!moved && Math.abs(m.clientX - startX) < 3 && Math.abs(m.clientY - startY) < 3) return;
      moved = true;
      var free = m.altKey || !S.snap, gx = null, gy = null;
      if (!dir) {
        var nx = box.x + dx, ny = box.y + dy;
        if (!free) {
          var ax = guides('x', [nx, nx + box.w / 2, nx + box.w], S.sel), ay = guides('y', [ny, ny + box.h / 2, ny + box.h], S.sel);
          nx = ax ? nx + ax.d : snapStep(nx); ny = ay ? ny + ay.d : snapStep(ny);
          gx = ax ? ax.at : null; gy = ay ? ay.at : null;
        }
        items.forEach(function (i) { i.el.x = r2(i.x + nx - box.x); i.el.y = r2(i.y + ny - box.y); });
      } else {
        var i = items[0], left = i.x, top = i.y, right = i.x + i.w, bottom = i.y + i.h;
        var edge = function (axis, v) {
          if (free) return v;
          var g = guides(axis, [v], S.sel);
          if (g) { if (axis === 'x') gx = g.at; else gy = g.at; return v + g.d; }
          return snapStep(v);
        };
        if (dir.indexOf('w') >= 0) left = Math.min(edge('x', i.x + dx), right - MIN);
        if (dir.indexOf('e') >= 0) right = Math.max(edge('x', i.x + i.w + dx), left + MIN);
        if (dir.indexOf('n') >= 0) top = Math.min(edge('y', i.y + dy), bottom - 0.2);
        if (dir.indexOf('s') >= 0) bottom = Math.max(edge('y', i.y + i.h + dy), top + 0.2);
        i.el.x = r2(left); i.el.y = r2(top); i.el.w = r2(right - left); i.el.h = r2(bottom - top);
      }
      showGuides(gx, gy);
      items.forEach(function (i2) {
        var hit = $$('.ldz-hit[data-id="' + i2.el.id + '"]'), node = S.drawn.querySelector('[data-el="' + i2.el.id + '"]');
        if (hit) place(hit, i2.el);
        if (node) place(node, i2.el);
      });
    }
    function up() {
      window.removeEventListener('pointermove', move);
      window.removeEventListener('pointerup', up);
      window.removeEventListener('pointercancel', up);
      showGuides(null, null);
      if (moved) { remember(before); paint(); }
      else if (several) { S.sel = [id]; paintOverlay(); paintLayers(); paintProps(); }
    }
    window.addEventListener('pointermove', move);
    window.addEventListener('pointerup', up);
    window.addEventListener('pointercancel', up);
  }
  function onPointerDown(ev) {
    if (ev.button > 0) return;
    var hit = ev.target.closest('.ldz-hit');
    if (document.activeElement && S.root.contains(document.activeElement)) document.activeElement.blur();
    if (!hit) { if (ev.target.closest('.ldz-scroll') && S.sel.length) { S.sel = []; paintOverlay(); paintLayers(); paintProps(); } return; }
    ev.preventDefault();
    var id = hit.getAttribute('data-id'), dir = ev.target.getAttribute('data-dir');
    if (ev.shiftKey || ev.ctrlKey || ev.metaKey) {
      S.sel = S.sel.indexOf(id) >= 0 ? S.sel.filter(function (x) { return x !== id; }) : S.sel.concat([id]);
      paintOverlay(); paintLayers(); paintProps();
      return;
    }
    if (S.sel.indexOf(id) < 0) { S.sel = [id]; paintOverlay(); paintLayers(); paintProps(); }
    startDrag(ev, id, dir);
  }

  /* ── settings typed on the right ── */
  function applyProp(ctl) {
    var prop = ctl.getAttribute('data-prop'), e = selected()[0];
    if (prop && e) {
      var spec = (SETTINGS[e.type] || []).filter(function (s) { return s[0] === prop; })[0], o = (spec && spec[3]) || {};
      if (ctl.type === 'checkbox') e[prop] = ctl.checked;
      else if (ctl.type === 'number') {
        if (ctl.value === '' || !isFinite(Number(ctl.value))) return false;
        var n = Number(ctl.value);
        if (prop === 'w' || prop === 'h') n = Math.max(prop === 'w' ? MIN : 0.2, n);
        if (o.min !== undefined) n = Math.max(o.min, n);
        if (o.max !== undefined) n = Math.min(o.max, n);
        e[prop] = r2(n);
        if (prop === 'size' && e.type === 'text' && e.fit !== false) {
          var lc = (e.wrap !== false && Number(e.lines) > 0) ? Number(e.lines) : 1;
          var minH = r2((lc * n * 0.3528 * (Number(e.lh) || 1.25)) + 0.8);
          if (e.h < minH) e.h = minH;
        }
      } else e[prop] = o.number ? Number(ctl.value) : ctl.value;
      return true;
    }
    var lp = ctl.getAttribute('data-layout');
    if (lp) {
      var l = layout();
      if (lp === 'name') { if (!ctl.value.trim()) return false; l.name = ctl.value.trim(); return true; }
      var v = Number(ctl.value), max = lp === 'w' ? 200 : 300;
      if (!isFinite(v) || v < 10 || v > max) return false;
      l[lp] = r2(v); return true;
    }
    var cp = ctl.getAttribute('data-colprop');
    if (cp && e) {
      var c = e.cols[Number(ctl.closest('[data-col]').getAttribute('data-col'))];
      if (!c) return false;
      if (cp === 'mono') c.mono = ctl.checked;
      else if (cp === 'w') c.w = Math.min(100, Math.max(1, Number(ctl.value) || 1));
      else if (cp === 'key') {
        if (!ctl.value) return false;
        var f = columnFields().filter(function (x) { return x.key === ctl.value; })[0];
        c.key = ctl.value; c.title = f ? f.label.toUpperCase() : ctl.value;
      } else c[cp] = ctl.value;
      return true;
    }
    return false;
  }
  function onInput(ev) {   // live while typing; one undo step per edit (kept at "change")
    var ctl = ev.target;
    if (ctl.matches('textarea[data-prop], input[type="text"][data-prop], input[type="number"][data-prop], input[type="text"][data-colprop]')) {
      if (!S.typing) S.typing = snapshot();
      if (applyProp(ctl)) { paintCanvas(); paintTop(); }
    }
  }
  function onChange(ev) {
    var ctl = ev.target, name = ctl.getAttribute('data-el');
    if (name === 'layout') { S.cur = ctl.value; S.sel = []; S.zoom = 0; paint(); return; }
    if (name === 'sample') { S.sample[layout().kind] = ctl.value; paintCanvas(); return; }
    if (name === 'snap') { S.snap = ctl.checked; return; }
    if (name === 'addfield') { if (ctl.value) addField(ctl.value); ctl.value = ''; return; }
    if (name === 'file') { importFile(ctl); return; }
    if (name === 'picture') { usePicture(ctl); return; }
    var ins = ctl.getAttribute('data-insert');
    if (ins) {
      if (!ctl.value) return;
      var token = '{' + ctl.value + '}';
      change(function () {
        var e = selected()[0], t = String(e[ins] || ''), c = S.caret;
        var at = c && c.id === e.id && c.prop === ins ? Math.min(c.at, t.length) : t.length;
        e[ins] = t.slice(0, at) + token + t.slice(at);
      });
      return;
    }
    if (ctl.matches('[data-prop], [data-layout], [data-colprop]')) {
      var before = S.typing || snapshot();
      S.typing = null;
      applyProp(ctl);
      remember(before);
      paint();
    }
  }

  /* ── layouts: new, copy, delete, default, rules, print boxes, history, files ── */
  function newLayout() {
    chooseBox('Which sticker is the new layout for?', [{ label: 'Slave sticker', value: 'slave', bold: true }, { label: 'Master carton sticker', value: 'master' }, { label: 'Cancel', value: null, cancel: true }]).then(function (kind) {
      if (!kind) return;
      promptBox('Name of the new layout:', kind === 'master' ? 'Carton layout' : 'Sticker layout').then(function (name) {
        if (!name || !String(name).trim()) return;
        change(function () {
          var l = { id: L().uid('l'), name: String(name).trim().slice(0, 60), kind: kind, w: 100, h: 100, els: [] };
          S.doc.layouts.push(l); S.cur = l.id; S.sel = []; S.zoom = 0;
        });
      });
    });
  }
  function copyLayout() {
    promptBox('Name of the copy:', layout().name + ' copy').then(function (name) {
      if (!name || !String(name).trim()) return;
      change(function () {
        var c = copy(layout()); c.id = L().uid('l'); c.name = String(name).trim().slice(0, 60); delete c.origin;
        S.doc.layouts.push(c); S.cur = c.id; S.sel = [];
      });
    });
  }
  function deleteLayout() {
    var l = layout();
    if (S.doc.layouts.filter(function (x) { return x.kind === l.kind; }).length < 2) { say('This is the only ' + (l.kind === 'master' ? 'carton' : 'slave') + ' layout: make another one first.', true); return; }
    confirmBox('Delete the layout "' + l.name + '"? Its Brand / SKU rules go with it.').then(function (yes) {
      if (!yes) return;
      change(function () {
        S.doc.layouts = S.doc.layouts.filter(function (x) { return x.id !== l.id; });
        S.doc.rules = S.doc.rules.filter(function (r) { return r.layout !== l.id; });
        if (S.doc.defaults[l.kind] === l.id) S.doc.defaults[l.kind] = S.doc.layouts.filter(function (x) { return x.kind === l.kind; })[0].id;
        S.cur = S.doc.defaults[l.kind]; S.sel = []; S.zoom = 0;
      });
    });
  }
  function resetLayout() {
    var l = layout(), orig = L().starter(l.origin);
    if (!orig) return;
    confirmBox('Put "' + l.name + '" back to the original design? (You can still Undo.)').then(function (yes) {
      if (yes) change(function () { l.els = orig.els; l.w = orig.w; l.h = orig.h; S.sel = []; });
    });
  }

  function dialog(title, html, wire) {
    closeDialog();
    var d = document.createElement('div');
    d.className = 'ldz-dlg';
    d.innerHTML = '<div class="ldz-card" role="dialog" aria-label="' + esc(title) + '"><header><h3>' + esc(title) + '</h3><button type="button" class="ldz-btn" data-dlg="close">Done</button></header><div class="ldz-dbody">' + html + '</div></div>';
    d.addEventListener('click', function (ev) { if (ev.target === d || ev.target.closest('[data-dlg="close"]')) { closeDialog(); paint(); } });
    S.root.appendChild(d);
    if (wire) wire(d.querySelector('.ldz-dbody'));
  }
  function closeDialog() { var d = S && S.root.querySelector('.ldz-dlg'); if (d) d.remove(); }

  function rulesDialog() {
    var options = function (list, v) {
      if (v && list.indexOf(v) < 0) list = [v].concat(list);
      return list.map(function (x) { return '<option value="' + esc(x) + '"' + (x === v ? ' selected' : '') + '>' + esc(x) + '</option>'; }).join('');
    };
    var layoutsOf = function (kind, v) { return S.doc.layouts.filter(function (l) { return l.kind === kind; }).map(function (l) { return '<option value="' + esc(l.id) + '"' + (l.id === v ? ' selected' : '') + '>' + esc(l.name) + '</option>'; }).join(''); };
    var draw = function (body) {
      body.innerHTML = '<p class="ldz-help">A label takes its Parent SKU rule first, then its Brand rule, else the default layout.</p>' +
        S.doc.rules.map(function (r, i) {
          return '<div class="ldz-rule" data-rule="' + i + '"><select data-r="kind" aria-label="Sticker">' + '<option value="slave"' + (r.kind === 'slave' ? ' selected' : '') + '>Slave sticker</option><option value="master"' + (r.kind === 'master' ? ' selected' : '') + '>Carton sticker</option></select>' +
            '<select data-r="by" aria-label="By"><option value="brand"' + (r.by === 'brand' ? ' selected' : '') + '>Brand</option><option value="parent"' + (r.by === 'parent' ? ' selected' : '') + '>Parent SKU</option></select>' +
            '<select data-r="value" aria-label="Value">' + options(r.by === 'brand' ? S.opts.brands : S.opts.parents, r.value) + '</select><span>uses</span>' +
            '<select data-r="layout" aria-label="Layout">' + layoutsOf(r.kind, r.layout) + '</select><button type="button" data-rdel="' + i + '" aria-label="Remove rule">✕</button></div>';
        }).join('') + (S.doc.rules.length ? '' : '<p class="ldz-help">No rule yet: every label uses the default layout.</p>') +
        '<button type="button" class="ldz-btn" data-radd="1">+ Rule</button>';
    };
    dialog('Which layout for which product', '', function (body) {
      draw(body);
      body.addEventListener('click', function (ev) {
        var add = ev.target.closest('[data-radd]'), del = ev.target.closest('[data-rdel]');
        if (add) {
          if (!S.opts.brands.length) { say('Add a product to the catalog first.', true); return; }
          var before = snapshot(); S.doc.rules.push({ by: 'brand', value: S.opts.brands[0], kind: 'slave', layout: S.doc.defaults.slave }); remember(before); draw(body);
        }
        if (del) { var b2 = snapshot(); S.doc.rules.splice(Number(del.getAttribute('data-rdel')), 1); remember(b2); draw(body); }
      });
      body.addEventListener('change', function (ev) {
        var row = ev.target.closest('[data-rule]'), key = ev.target.getAttribute('data-r');
        if (!row || !key) return;
        ev.stopPropagation();
        var before = snapshot(), r = S.doc.rules[Number(row.getAttribute('data-rule'))];
        r[key] = ev.target.value;
        if (key === 'by') r.value = (r.by === 'brand' ? S.opts.brands : S.opts.parents)[0] || '';
        if (key === 'kind') r.layout = S.doc.defaults[r.kind];
        remember(before); draw(body);
      });
    });
  }
  function boxesDialog() {
    var draw = function (body) {
      body.innerHTML = '<p class="ldz-help">Values typed at the time of printing, such as a Batch No. PO No, Ship To, Total Units, Box No and Total Boxes are already there.</p>' +
        S.doc.inputs.map(function (i, n) {
          return '<div class="ldz-rule"><b>' + esc(i.label) + '</b><code>{' + esc(i.key) + '}</code><button type="button" data-idel="' + n + '" aria-label="Remove">✕</button></div>';
        }).join('') + '<button type="button" class="ldz-btn" data-iadd="1">+ Print box</button>';
    };
    dialog('Print-time boxes', '', function (body) {
      draw(body);
      body.addEventListener('click', function (ev) {
        var add = ev.target.closest('[data-iadd]'), del = ev.target.closest('[data-idel]');
        if (add) promptBox('Name of the new box (for example Batch No):', '').then(function (v) {
          var label = String(v || '').replace(/[{}\[\]]/g, '').trim().slice(0, 40);
          if (!label) return;
          if (S.doc.inputs.some(function (i) { return i.label.toLowerCase() === label.toLowerCase(); })) { say('That box already exists.', true); return; }
          var before = snapshot(); S.doc.inputs.push({ key: 'in:' + label, label: label, kind: 'both' }); remember(before); draw(body);
        });
        if (del) {
          var item = S.doc.inputs[Number(del.getAttribute('data-idel'))];
          confirmBox('Remove the box "' + item.label + '"? A sticker that uses it will print nothing there.').then(function (yes) {
            if (!yes) return;
            var before = snapshot(); S.doc.inputs = S.doc.inputs.filter(function (i) { return i !== item; }); remember(before); draw(body);
          });
        }
      });
    });
  }
  function replaceDoc(doc) {
    change(function () { S.doc = L().normalize(doc); S.cur = S.doc.layouts.some(function (l) { return l.id === S.cur; }) ? S.cur : S.doc.layouts[0].id; S.sel = []; S.zoom = 0; });
  }
  function historyDialog() {
    S.opts.history().then(function (list) {
      if (!S) return;
      dialog('Saved versions', list.length ? list.map(function (v) {
        return '<div class="ldz-rule"><b>' + esc(new Date(v.at).toLocaleString('en-IN', { day: '2-digit', month: 'short', hour: '2-digit', minute: '2-digit' })) + '</b><span>' + esc(v.by || '') + '</span><span class="ldz-names">' + esc(v.names || '') + '</span><button type="button" class="ldz-btn" data-ver="' + esc(v.id) + '">Load</button></div>';
      }).join('') + '<p class="ldz-help">Load puts that version in the editor. Press Save to keep it.</p>' : '<p class="ldz-help">Nothing has been saved yet.</p>', function (body) {
        body.addEventListener('click', function (ev) {
          var b = ev.target.closest('[data-ver]');
          if (!b) return;
          S.opts.version(Number(b.getAttribute('data-ver'))).then(function (doc) { closeDialog(); replaceDoc(doc); say('Version loaded. Press Save to keep it.'); }).catch(function (e) { say(e.message, true); });
        });
      });
    }).catch(function (e) { say(e.message, true); });
  }
  function exportFile() {
    var a = document.createElement('a');
    a.href = URL.createObjectURL(new Blob([JSON.stringify(S.doc, null, 2)], { type: 'application/json' }));
    a.download = 'SARV_STICKER_LAYOUTS.json';
    document.body.appendChild(a); a.click();
    setTimeout(function () { URL.revokeObjectURL(a.href); a.remove(); }, 500);
  }
  function importFile(input) {
    var file = input.files && input.files[0];
    input.value = '';
    if (!file) return;
    var reader = new FileReader();
    reader.onload = function () {
      var doc = null;
      try { doc = JSON.parse(reader.result); } catch (e) {}
      if (!doc || !Array.isArray(doc.layouts) || !doc.layouts.length) { say('This is not a sticker layouts file.', true); return; }
      confirmBox('Replace the ' + S.doc.layouts.length + ' layouts in the editor with the ' + doc.layouts.length + ' of this file? Nothing is saved until you press Save.').then(function (yes) { if (yes) replaceDoc(doc); });
    };
    reader.readAsText(file);
  }
  function usePicture(input) {
    var file = input.files && input.files[0];
    input.value = '';
    if (!file) return;
    var img = new Image(), url = URL.createObjectURL(file);
    img.onload = function () {
      var max = 500, k = Math.min(1, max / Math.max(img.width, img.height));
      var c = document.createElement('canvas'); c.width = Math.max(1, Math.round(img.width * k)); c.height = Math.max(1, Math.round(img.height * k));
      var g = c.getContext('2d'); g.drawImage(img, 0, 0, c.width, c.height);
      c.__upq = true;   // keep this size (upload-guard.js must not enlarge it)
      var data = c.toDataURL('image/png');
      if (data.length > 200000) { g.globalCompositeOperation = 'destination-over'; g.fillStyle = '#fff'; g.fillRect(0, 0, c.width, c.height); data = c.toDataURL('image/jpeg', 0.8); }
      URL.revokeObjectURL(url);
      if (data.length > 300000) { say('That picture is too big. Use a smaller one.', true); return; }
      change(function () { var e = selected()[0]; if (e && e.type === 'image') e.src = data; });
    };
    img.onerror = function () { URL.revokeObjectURL(url); say('That file is not a picture.', true); };
    img.src = url;
  }
  function newField() {
    var kind = layout().kind;
    chooseBox('A new custom field belongs to which form?', (kind === 'master' ? [] : [{ label: 'Slave SKU', value: 'slave', bold: true }]).concat([{ label: 'Parent SKU', value: 'parent' }, { label: 'Cancel', value: null, cancel: true }])).then(function (type) {
      if (!type) return;
      promptBox('Name of the new field (for example Fabric):', '').then(function (v) {
        var name = String(v || '').replace(/[{}\[\]]/g, '').trim().slice(0, 60);
        if (!name) return;
        if ((S.opts.custom()[type] || []).some(function (f) { return f.name.toLowerCase() === name.toLowerCase(); })) { say('That field already exists: pick it from "Add a field".', true); return; }
        S.opts.addField(type, name, false).then(function (ok) {
          if (!ok || !S) return;
          addField(type + ':' + name);
          say('Field added to the ' + (type === 'slave' ? 'Slave' : 'Parent') + ' SKU form. Fill it with Edit on the SKU.');
        });
      });
    });
  }

  function save() {
    if (!dirty() || S.saving) return;
    S.saving = true; paintTop();
    var sending = JSON.stringify(S.doc);
    S.opts.save(JSON.parse(sending), S.rev).then(function (rev) {
      if (!S) return;
      S.rev = rev; S.saved = sending; S.saving = false; paintTop();
      say('Layouts saved: every PC and phone uses them now.');
    }).catch(function (e) {
      if (!S) return;
      S.saving = false; paintTop(); say(e.message || String(e), true);
    });
  }
  function close(force) {
    if (!S) return Promise.resolve(true);
    var done = function () {
      var opts = S.opts;
      document.removeEventListener('keydown', onKey, true);
      window.removeEventListener('resize', onResize);
      window.removeEventListener('beforeunload', onUnload);
      S.root.remove(); S = null;
      document.documentElement.classList.remove('ldz-open');
      if (opts.closed) opts.closed();
      return true;
    };
    if (force || !dirty()) return Promise.resolve(done());
    return confirmBox('Close without saving? The changes made in the editor are lost.').then(function (yes) { return yes && S ? done() : false; });
  }

  var ACTIONS = {
    close: function () { close(); }, 'new': newLayout, copy: copyLayout, 'delete': deleteLayout, rules: rulesDialog, boxes: boxesDialog, history: historyDialog,
    'export': exportFile, 'import': function () { $$('[data-el="file"]').click(); }, undo: function () { travel(S.undo, S.redo); }, redo: function () { travel(S.redo, S.undo); },
    save: save, test: function () { var d = sampleData(); S.opts.printTest({ layout: copy(layout()), vals: d.vals, rows: d.rows, extras: d.extras }); },
    newfield: newField, zoomin: function () { S.zoom = Math.min(6, (S.z || 1) * 1.2); paintCanvas(); }, zoomout: function () { S.zoom = Math.max(0.3, (S.z || 1) / 1.2); paintCanvas(); },
    zoomfit: function () { S.zoom = 0; paintCanvas(); },
    duplicate: duplicateSelected, remove: removeSelected, front: function () { order(true); }, back: function () { order(false); },
    'default': function () { change(function () { S.doc.defaults[layout().kind] = layout().id; }); }, reset: resetLayout,
    logo: function () { change(function () { var e = selected()[0]; if (e) e.src = 'logo'; }); }, picture: function () { $$('[data-el="picture"]').click(); },
    addcol: function () {
      change(function () {
        var e = selected()[0]; e.cols = e.cols || [];
        var wide = e.cols.slice().sort(function (a, b) { return (b.w || 0) - (a.w || 0); })[0];
        if (wide) wide.w = Math.max(10, (wide.w || 100) - 20);   // make room: the widths stay 100 % together
        e.cols.push({ key: 'asin', title: 'ASIN', w: 20 });
      });
    }
  };
  function onClick(ev) {
    var t = ev.target.closest('button');
    if (!t || t.disabled || ev.target.closest('.ldz-dlg')) return;
    var a = t.getAttribute('data-a');
    if (a && ACTIONS[a]) { ACTIONS[a](); return; }
    if (t.getAttribute('data-add')) { addElement(t.getAttribute('data-add')); return; }
    if (t.getAttribute('data-pick')) { S.sel = [t.getAttribute('data-pick')]; paintOverlay(); paintLayers(); paintProps(); return; }
    if (t.getAttribute('data-up')) { bump(t.getAttribute('data-up'), true); return; }
    if (t.getAttribute('data-down')) { bump(t.getAttribute('data-down'), false); return; }
    if (t.getAttribute('data-align')) { align(t.getAttribute('data-align')); return; }
    if (t.getAttribute('data-size')) {
      var p = t.getAttribute('data-size').split('x');
      change(function () { layout().w = Number(p[0]); layout().h = Number(p[1]); S.zoom = 0; });
      return;
    }
    if (t.getAttribute('data-colremove') !== null) {
      var i = Number(t.getAttribute('data-colremove'));
      change(function () { var e = selected()[0]; if (e.cols.length > 1) e.cols.splice(i, 1); });
    }
  }
  function onKey(ev) {
    if (!S || document.querySelector('.iosdlg-root, .iosdd-root .iosdd-pop, .iosdd-root .iosdd-sheet')) return;
    var typing = ev.target && ev.target.matches && ev.target.matches('input, textarea, select');
    var ctrl = ev.ctrlKey || ev.metaKey, key = ev.key.toLowerCase();
    var stop = function () { ev.preventDefault(); ev.stopPropagation(); };
    if (ctrl && key === 's') { stop(); if (typing) ev.target.blur(); save(); return; }
    if (key === 'escape') {
      stop();
      if (S.root.querySelector('.ldz-dlg')) { closeDialog(); paint(); }
      else if (typing) ev.target.blur();
      else if (S.sel.length) { S.sel = []; paintOverlay(); paintLayers(); paintProps(); }
      else close();
      return;
    }
    if (typing || S.root.querySelector('.ldz-dlg')) return;
    if (ctrl && key === 'z') { stop(); travel(ev.shiftKey ? S.redo : S.undo, ev.shiftKey ? S.undo : S.redo); return; }
    if (ctrl && key === 'y') { stop(); travel(S.redo, S.undo); return; }
    if (ctrl && key === 'd') { stop(); duplicateSelected(); return; }
    if (ctrl && key === 'a') { stop(); S.sel = layout().els.map(function (e) { return e.id; }); paintOverlay(); paintLayers(); paintProps(); return; }
    if (key === 'delete' || key === 'backspace') { stop(); removeSelected(); return; }
    var step = ev.shiftKey ? 5 : STEP;
    var move = { arrowleft: [-step, 0], arrowright: [step, 0], arrowup: [0, -step], arrowdown: [0, step] }[key];
    if (move && S.sel.length) { stop(); nudge(move[0], move[1]); }
  }
  var onResize = function () { if (S && !S.zoom) paintCanvas(); };
  var onUnload = function (ev) { if (S && dirty()) { ev.preventDefault(); ev.returnValue = ''; } };

  function shell() {
    var btn = function (a, text, title, more) { return '<button type="button" class="ldz-btn' + (more || '') + '" data-a="' + a + '"' + (title ? ' title="' + title + '" aria-label="' + title + '"' : '') + '>' + text + '</button>'; };
    return '<header class="ldz-top">' + btn('close', '‹ Close', 'Close the editor (Esc)') + '<select data-el="layout" aria-label="Layout"></select>' + btn('new', 'New') + btn('copy', 'Copy') + btn('delete', 'Delete', 'Delete this layout') +
      '<span class="ldz-sep"></span>' + btn('rules', 'Rules', 'Which layout for which Brand / Parent SKU') + btn('boxes', 'Print boxes') + btn('history', 'History') + btn('export', 'Export') + btn('import', 'Import') +
      '<span class="ldz-grow"></span>' + btn('undo', '↶', 'Undo (Ctrl+Z)') + btn('redo', '↷', 'Redo (Ctrl+Y)') + btn('test', 'Test print') + btn('save', 'Save', 'Save (Ctrl+S)', ' primary') + '</header>' +
      '<p class="ldz-note" hidden></p>' +
      '<div class="ldz-body"><aside class="ldz-left"><h3>Add</h3><select data-el="addfield" data-iosdd-search aria-label="Add a field"></select><div class="ldz-add">' +
      ['text', 'barcode', 'qr', 'image', 'line', 'box', 'table', 'extras'].map(function (t) { return '<button type="button" class="ldz-btn" data-add="' + t + '">' + TYPE_NAME[t] + '</button>'; }).join('') +
      '</div>' + btn('newfield', '+ New custom field…', '', ' wide') + '<h3>On this sticker</h3><ul class="ldz-layers"></ul></aside>' +
      '<section class="ldz-mid"><div class="ldz-tools"><label>Sample <select data-el="sample" data-iosdd-search></select></label><span class="ldz-grow"></span>' +
      '<label class="ldz-c"><input type="checkbox" data-el="snap" checked><span>Snap (Alt = free)</span></label>' + btn('zoomout', '−', 'Zoom out') + '<span data-el="zoom">100%</span>' + btn('zoomin', '+', 'Zoom in') + btn('zoomfit', 'Fit') + '</div>' +
      '<div class="ldz-scroll"><div class="ldz-sizer"><div class="ldz-canvas"><div class="ldz-paper"></div><div class="ldz-over"></div><div class="ldz-gx"></div><div class="ldz-gy"></div></div></div></div>' +
      '<ul class="ldz-warn" aria-live="polite"></ul></section><aside class="ldz-right"></aside></div>' +
      '<input type="file" data-el="file" data-up="amz-layout-import" accept=".json,application/json" hidden><input type="file" data-el="picture" data-up="amz-layout-picture" accept="image/png,image/jpeg,image/webp" hidden>';
  }

  function open(opts) {
    if (S) return;
    if (window.innerWidth < 900) {
      var msg = 'Designing a sticker needs a bigger screen (a PC or a tablet held sideways). Printing works on this device.';
      if (window.IosDialog) IosDialog.alert(msg); else window.alert(msg);
      return;
    }
    var root = document.createElement('div');
    root.className = 'ldz';
    root.setAttribute('data-no-caps', '');
    root.setAttribute('data-no-ios-pop', '');
    root.setAttribute('role', 'dialog'); root.setAttribute('aria-label', 'Design sticker layouts');
    root.innerHTML = shell();
    document.body.appendChild(root);
    document.documentElement.classList.add('ldz-open');
    var doc = L().normalize(opts.doc);
    S = { opts: opts, root: root, doc: doc, saved: JSON.stringify(doc), rev: opts.rev || 0, cur: opts.layoutId, sel: [], undo: [], redo: [], zoom: 0, z: 1, snap: true, sample: {}, typing: null, saving: false };
    if (opts.note) { var n = $$('.ldz-note'); n.hidden = false; n.textContent = opts.note; }
    root.addEventListener('click', onClick);
    root.addEventListener('input', onInput);
    root.addEventListener('change', onChange);
    var keepCaret = function (ev) {
      var p = ev.target.tagName === 'TEXTAREA' && ev.target.getAttribute('data-prop');
      if (p && S && S.sel.length === 1) S.caret = { id: S.sel[0], prop: p, at: ev.target.selectionStart };
    };
    ['keyup', 'pointerup', 'input', 'focusout'].forEach(function (t) { root.addEventListener(t, keepCaret); });
    $$('.ldz-mid').addEventListener('pointerdown', onPointerDown);
    document.addEventListener('keydown', onKey, true);
    window.addEventListener('resize', onResize);
    window.addEventListener('beforeunload', onUnload);
    paint();
  }

  window.SarvDesigner = { open: open, isOpen: function () { return !!S; }, close: close, _state: function () { return S; } };
})();
