/* ════════════════════════════════════════════════════════════════════
   SarvLabels: the stickers of barcode.html (2026-12-08).
   No sticker is fixed in code: a LAYOUT is data (size in mm + elements with
   their place), drawn by this ONE renderer for the preview, the print, the
   PNG and the editor (barcode-designer.js).
     doc    = {v, layouts[], defaults{slave,master}, rules[], inputs[]}
     layout = {id, name, kind:'slave'|'master', w, h, origin?, els[]}
   A text may hold {field} tokens, **bold**, ++bigger++ and [[a part that
   disappears when its field is empty]]. Fields are looked up by name, not
   case, so a new custom field or print box works without a code change.
   A new element type = one entry in DRAW (+ its settings in the editor).
   ════════════════════════════════════════════════════════════════════ */
(function () {
  'use strict';
  if (window.SarvLabels) return;

  var SANS = 'ui-sans-serif, system-ui, sans-serif';
  var MONO = 'ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, "Liberation Mono", "Courier New", monospace';
  var MIN_PT = 5;            // shrink to fit never goes below this (keeps text readable on thermal print)
  var BAR_MIN_MM = 0.25;     // a thinner Code 128 bar is hard to scan on a thermal print
  var TYPES = ['text', 'barcode', 'qr', 'image', 'line', 'box', 'table', 'extras'];

  /* every value a sticker can show: [key, label, group]. Custom fields and print boxes are added at run time. */
  var BASE = [
    ['sku', 'SKU', 'Slave SKU'], ['asin', 'ASIN', 'Slave SKU'], ['color', 'Colour / Design', 'Slave SKU'], ['title', 'Product Title', 'Slave SKU'],
    ['mrp', 'MRP', 'Slave SKU'], ['sp', 'Selling Price', 'Slave SKU'],
    ['brand', 'Brand', 'Parent SKU'], ['parentSku', 'Parent SKU', 'Parent SKU'], ['hsn', 'HSN Code', 'Parent SKU'], ['size', 'Size', 'Parent SKU'],
    ['stdPack', 'Standard Pack Qty', 'Parent SKU'], ['packType', 'Slave Packing Type', 'Parent SKU'], ['packing', 'Slave Packing', 'Parent SKU'],
    ['outerBox', 'Outer Box', 'Parent SKU'], ['wt', 'Weight', 'Parent SKU'], ['parentAsin', 'Parent ASIN', 'Parent SKU'],
    ['po', 'PO No', 'Amazon PO'], ['poSeq', 'PO Sequence', 'Amazon PO'], ['shipTo', 'Ship To', 'Amazon PO'], ['address', 'Shipping Address', 'Amazon PO'], ['packDate', 'Packing Date', 'Amazon PO'],
    ['dispatchDate', 'Dispatch Date', 'Amazon PO'], ['checkIn', 'Check-in', 'Amazon PO'], ['remarks', 'PO Remarks', 'Amazon PO'], ['qty', 'PO Qty of this SKU', 'Amazon PO'],
    ['total', 'Total Units', 'Print time'], ['boxNo', 'Box No', 'Print time'], ['boxCount', 'Total Boxes', 'Print time'],
    ['today', 'Print Date', 'Print'], ['copy', 'Label No', 'Print'], ['copies', 'Total Labels', 'Print']
  ];
  var MONEY = { mrp: 1, sp: 1 };
  var PRINT_BOXES = ['po', 'shipto', 'total', 'boxno', 'boxcount'];   // typed at print time (plus the Admin's own in:...)

  var esc = function (s) { return String(s == null ? '' : s).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); };
  var low = function (k) { return String(k == null ? '' : k).trim().toLowerCase(); };
  var blank = function (v) { return v == null || String(v).trim() === ''; };
  var seq = 0;
  var uid = function (p) { seq += 1; return (p || 'e') + Date.now().toString(36) + seq.toString(36) + Math.random().toString(36).slice(2, 5); };

  function money(v) {
    if (blank(v)) return '';
    var n = Number(v);
    return isFinite(n) ? '₹' + n.toLocaleString('en-IN', { maximumFractionDigits: 2 }) : String(v);
  }
  function dmy(v) { var m = /^(\d{4})-(\d{2})-(\d{2})/.exec(String(v || '')); return m ? m[3] + '/' + m[2] + '/' + m[1] : (v || ''); }

  function fields(doc, custom) {
    var out = BASE.map(function (f) { return { key: f[0], label: f[1], group: f[2], money: !!MONEY[f[0]] }; });
    ((custom && custom.slave) || []).forEach(function (f) { out.push({ key: 'slave:' + f.name, label: f.name, group: 'Custom (Slave)' }); });
    ((custom && custom.parent) || []).forEach(function (f) { out.push({ key: 'parent:' + f.name, label: f.name, group: 'Custom (Parent)' }); });
    ((doc && doc.inputs) || []).forEach(function (i) { out.push({ key: i.key, label: i.label, group: 'Print time' }); });
    return out;
  }
  var isPrintBox = function (key) { var k = low(key); return PRINT_BOXES.indexOf(k) >= 0 || k.indexOf('in:') === 0; };

  /* the flat map a sticker is filled from (keys in lower case). Later sources win:
     catalog → the PO → print-time boxes (a blank box changes nothing) → "for this print only" (a blank one blanks). */
  function values(src) {
    src = src || {};
    var v = {}, s = src.slave || {}, p = src.parent || {}, o = src.order || {};
    var put = function (k, x) { if (x !== undefined && x !== null) v[low(k)] = x; };
    ['sku', 'asin', 'color', 'title', 'mrp', 'sp'].forEach(function (k) { put(k, s[k]); });
    ['parentSku', 'brand', 'hsn', 'size', 'wt', 'parentAsin', 'outerBox'].forEach(function (k) { put(k, p[k]); });
    put('stdPack', p.stdPackingQty); put('packType', p.slavePackingType); put('packing', p.slavePacking);
    Object.keys(s.custom || {}).forEach(function (k) { put('slave:' + k, s.custom[k]); });
    Object.keys(p.custom || {}).forEach(function (k) { put('parent:' + k, p.custom[k]); });
    put('po', o.poNumber); put('poSeq', o.poSequence ? ('PO-SQ-' + o.poSequence) : ''); put('shipTo', o.shipToCode); put('address', o.shippingAddress);
    put('packDate', dmy(o.packingDate)); put('dispatchDate', dmy(o.dispatchDate)); put('checkIn', o.checkInDate); put('remarks', o.remarks);
    if (src.line) put('qty', src.line.qty);
    Object.keys(src.inputs || {}).forEach(function (k) { if (!blank(src.inputs[k])) put(k, src.inputs[k]); });
    Object.keys(src.over || {}).forEach(function (k) { put(k, src.over[k]); });
    var d = new Date(), two = function (n) { return (n < 10 ? '0' : '') + n; };
    v.today = two(d.getDate()) + '/' + two(d.getMonth() + 1) + '/' + d.getFullYear();
    v.copy = src.copy || 1; v.copies = src.copies || 1;
    return v;
  }

  /* template → {html, text, tokens, empty}. Typed text and values are both escaped; markup is only read from
     the typed text, so a value holding ** or {x} prints as it is. */
  function fill(template, vals) {
    var parts = String(template == null ? '' : template).split(/(\[\[[\s\S]*?\]\])/), tokens = 0, filled = 0, dropped = false;
    var kept = [];
    parts.forEach(function (part) {
      var optional = /^\[\[[\s\S]*\]\]$/.test(part), body = optional ? part.slice(2, -2) : part;
      var bits = [], n = 0, got = 0;
      body.split(/(\{[^{}]+\}|\*\*|\+\+)/).forEach(function (b) {
        if (!b) return;
        if (/^\{[^{}]+\}$/.test(b)) {
          var key = low(b.slice(1, -1)), val = vals ? vals[key] : '';
          val = MONEY[key] ? money(val) : (val == null ? '' : String(val));
          n += 1; if (val.trim() !== '') got += 1;
          bits.push({ t: val });
        } else if (b === '**' || b === '++') bits.push({ m: b });
        else bits.push({ t: b });
      });
      tokens += n; filled += got;
      if (optional && n && !got) { dropped = true; return; }
      kept = kept.concat(bits);
    });
    if (dropped) {   // the separator that joined the dropped part goes with it
      var texts = kept.filter(function (b) { return b.t !== undefined && b.t !== ''; });
      if (texts.length) {
        texts[0].t = texts[0].t.replace(/^\s*[·|\/,-]?\s*/, '');
        texts[texts.length - 1].t = texts[texts.length - 1].t.replace(/\s*[·|\/,-]?\s*$/, '');
      }
    }
    var open = {}, html = '', text = '';
    kept.forEach(function (b) {
      if (b.m) {
        var tag = b.m === '**' ? ['<b>', '</b>'] : ['<span class="lbl-big">', '</span>'];
        html += open[b.m] ? tag[1] : tag[0]; open[b.m] = !open[b.m];
      } else { html += esc(b.t); text += b.t; }
    });
    if (open['**']) html += '</b>';
    if (open['++']) html += '</span>';
    var empty = tokens > 0 && filled === 0;
    if (empty && !text.trim()) { html = ''; text = ''; }
    return { html: html, text: text, tokens: tokens, empty: empty };
  }

  function used(layout) {
    var out = [];
    var add = function (k) { k = low(k); if (k && out.indexOf(k) < 0) out.push(k); };
    ((layout && layout.els) || []).forEach(function (el) {
      var t = el.type === 'text' ? el.text : (el.type === 'barcode' || el.type === 'qr') ? el.value : '';
      String(t || '').replace(/\{([^{}]+)\}/g, function (m, k) { add(k); return m; });
      if (el.type === 'table') (el.cols || []).forEach(function (c) { add(c.key); });
    });
    return out;
  }

  /* ── the four designs of before 2026-12-08, as ordinary layouts (places measured from them) ── */
  function T(id, x, y, w, h, text, size, weight, more) { return Object.assign({ id: id, type: 'text', x: x, y: y, w: w, h: h, text: text, size: size, weight: weight }, more || {}); }
  function E(id, type, x, y, w, h, more) { return Object.assign({ id: id, type: type, x: x, y: y, w: w, h: h }, more || {}); }
  function starterList() {
    var std = [
      T('brand', 4.2, 4.2, 50, 5.4, '{brand} INDIA', 10.5, 900, { upper: true, spacing: 0.05, wrap: false }),
      T('hsn', 55, 4.8, 40.7, 4.3, 'HSN: {hsn}', 9, 700, { mono: true, align: 'right', wrap: false }),
      E('l1', 'line', 4.2, 10.5, 91.5, 0.3),
      T('title', 4.2, 11.9, 91.5, 12.8, '{title}', 8.25, 600, { lines: 3, lh: 1.37 }),
      E('bar', 'barcode', 4.2, 37.5, 91.5, 14.8, { value: '{sku}' }),
      T('skutxt', 4.2, 52.8, 91.5, 5.4, '{sku}', 10.5, 900, { mono: true, upper: true, align: 'center', spacing: 0.1, wrap: false }),
      E('l2', 'line', 4.2, 75.7, 91.5, 0.3),
      T('asin', 4.2, 76.6, 46, 4.4, 'ASIN: {asin}', 8.25, 700, { mono: true, wrap: false }),
      T('color', 50.5, 76.6, 45.2, 4.4, 'COLOR: {color}', 8.25, 700, { mono: true, align: 'right', wrap: false }),
      T('size', 4.2, 81.1, 46, 4.4, 'SIZE: {size}', 8.25, 700, { mono: true, wrap: false }),
      T('pack', 50.5, 81.1, 45.2, 4.4, 'STD PACK: {stdPack} Pcs', 8.25, 700, { align: 'right', wrap: false }),
      E('ex', 'extras', 4.2, 85.6, 91.5, 3.6, { size: 7.5, weight: 700, mono: true }),
      E('l3', 'line', 4.2, 89.4, 91.5, 0.3, { color: 'gray' }),
      T('mrp', 4.2, 90.3, 35.5, 5.6, 'MRP: **{mrp}**', 9, 700, { valign: 'middle', wrap: false }),
      T('sp', 40, 90.3, 55.7, 5.6, 'SELLING PRICE: ++**{sp}**++', 9, 700, { valign: 'middle', align: 'right', wrap: false })
    ];
    var wh = [
      T('band', 5.3, 5.3, 89.4, 7.4, '{brand} WAREHOUSE FBA', 10.5, 900, { upper: true, invert: true, align: 'center', valign: 'middle', spacing: 0.1, wrap: false }),
      T('title', 5.3, 24.4, 89.4, 7.4, '{title}', 7.5, 700, { align: 'center', lines: 2 }),
      E('bar', 'barcode', 5.3, 43.8, 89.4, 16.9, { value: '{sku}' }),
      T('skutxt', 5.3, 60.8, 89.4, 6.5, '{sku}', 12, 900, { mono: true, upper: true, align: 'center', wrap: false }),
      E('frame', 'box', 5.3, 79.9, 89.4, 14.8, { stroke: 0.5 }),
      T('asin', 6.9, 81.5, 45, 3.9, 'ASIN: {asin}', 8.25, 900, { wrap: false }),
      T('color', 52.5, 81.5, 40.6, 3.9, 'COLOR: {color}', 8.25, 900, { align: 'right', wrap: false }),
      E('ex', 'extras', 6.9, 85.7, 86.2, 3.5, { size: 7.5, weight: 900, mono: true }),
      T('mrp', 6.9, 89.5, 43, 3.9, 'MRP: {mrp}', 8.25, 900, { wrap: false }),
      T('sp', 50, 89.5, 43.1, 3.9, 'SP: {sp}', 8.25, 900, { align: 'right', wrap: false })
    ];
    var tag = [
      E('frame', 'box', 4.2, 4.2, 91.6, 91.6, { stroke: 0.3 }),
      T('head', 6.6, 6.6, 86.8, 9, '{brand} PREMIUM', 13.5, 900, { upper: true, align: 'center', valign: 'middle', wrap: false }),
      E('l1', 'line', 6.6, 16, 86.8, 0.5),
      T('skutxt', 6.6, 24.2, 86.8, 4.4, 'SKU: {sku}', 9, 700, { mono: true, upper: true, wrap: false }),
      E('bar', 'barcode', 6.6, 37, 86.8, 12.7, { value: '{sku}' }),
      T('title', 6.6, 58.3, 86.8, 7.4, '{title}', 7.5, 500, { lines: 2 }),
      E('ex', 'extras', 6.6, 73.6, 86.8, 3.5, { size: 7.5, weight: 400, mono: true }),
      E('price', 'box', 6.6, 85.5, 86.8, 7.9, { stroke: 0.3, fill: 'light', radius: 1 }),
      T('mrp', 8.5, 86.4, 41, 6, 'MRP: {mrp}', 9, 900, { valign: 'middle', wrap: false }),
      T('sp', 50.5, 86.4, 41, 6, 'OFFER: {sp}', 9, 900, { valign: 'middle', align: 'right', wrap: false })
    ];
    var mc = [
      T('band', 4.2, 4.2, 91.5, 7.2, '{brand} · MASTER CARTON', 10.5, 900, { upper: true, invert: true, align: 'center', valign: 'middle', spacing: 0.1, wrap: false }),
      T('parent', 4.2, 11.6, 91.5, 7.0, '{parentSku}', 14.5, 900, { mono: true, upper: true, align: 'center', valign: 'middle', wrap: false }),
      T('po', 4.2, 18.8, 91.5, 5.2, '[[PO: {po}]][[ · SHIP TO: {shipTo}]]', 8, 700, { align: 'center', valign: 'middle', wrap: true, lines: 2, lh: 1.15 }),
      E('bar', 'barcode', 4.2, 24.4, 91.5, 13.0, { value: '{parentSku}' }),
      E('frame', 'box', 4.2, 37.8, 91.5, 50.8, { stroke: 0.3 }),
      T('head', 5.6, 39.0, 44, 3.6, 'CARTON CONTENTS', 7.5, 900, { wrap: false }),
      T('hsn', 50, 39.0, 44.5, 3.6, 'HSN: {hsn}', 7.5, 900, { align: 'right', wrap: false }),
      E('l1', 'line', 5.6, 42.6, 88.9, 0.3),
      E('tbl', 'table', 5.6, 43.2, 88.9, 44.8, { size: 7.5, weight: 600, maxRows: 10, header: false, cols: [{ key: 'sku', title: 'SKU', w: 70, mono: true }, { key: 'color', title: 'COLOUR', w: 30, align: 'right' }] }),
      E('l2', 'line', 4.2, 88.9, 91.5, 0.5),
      T('total', 4.2, 90.4, 55, 5.4, 'TOTAL UNITS: {total}', 10.5, 900, { valign: 'middle', wrap: false }),
      T('boxno', 59.5, 90.4, 36.2, 5.4, 'BOX {boxNo} OF {boxCount}', 10.5, 900, { valign: 'middle', align: 'right', wrap: false })
    ];
    var L = function (id, name, kind, origin, els) { return { id: id, name: name, kind: kind, w: 100, h: 100, origin: origin, els: els }; };
    return [L('std', 'Amazon FBA Standard', 'slave', 'std', std), L('wh', 'Warehouse Bold', 'slave', 'wh', wh),
      L('tag', 'Compact Tag', 'slave', 'tag', tag), L('mc', 'Master Carton', 'master', 'mc', mc)];
  }
  function starters() { return { v: 1, layouts: starterList(), defaults: { slave: 'std', master: 'mc' }, rules: [], inputs: [] }; }
  function starter(origin) { return starterList().filter(function (l) { return l.origin === origin; })[0] || null; }

  /* whatever was saved (or imported) → a document this page can always work with */
  function normalize(raw) {
    var out = { v: 1, layouts: [], defaults: { slave: '', master: '' }, rules: [], inputs: [] };
    var num = function (v, d, a, b) { var n = Number(v); if (v === '' || v === null || !isFinite(n)) n = d; return Math.min(b, Math.max(a, Math.round(n * 100) / 100)); };
    var ids = {};
    var list = raw && Array.isArray(raw.layouts) ? raw.layouts : [];
    list.forEach(function (l) {
      if (!l || typeof l !== 'object') return;
      var kind = l.kind === 'master' ? 'master' : 'slave';
      var id = typeof l.id === 'string' && l.id && !ids[l.id] ? l.id : uid('l');
      ids[id] = 1;
      var seen = {}, els = [];
      (Array.isArray(l.els) ? l.els : []).forEach(function (e) {
        if (!e || typeof e !== 'object' || TYPES.indexOf(e.type) < 0) return;
        var c = Object.assign({}, e);
        c.id = typeof c.id === 'string' && c.id && !seen[c.id] ? c.id : uid('e'); seen[c.id] = 1;
        c.x = num(c.x, 0, -50, 300); c.y = num(c.y, 0, -50, 400); c.w = num(c.w, 10, 0.2, 300); c.h = num(c.h, 5, 0.2, 400);
        if (c.text !== undefined) c.text = String(c.text);
        if (c.value !== undefined) c.value = String(c.value);
        els.push(c);
      });
      var x = { id: id, name: String(l.name || '').trim() || (kind === 'master' ? 'Master layout' : 'Slave layout'), kind: kind, w: num(l.w, 100, 10, 200), h: num(l.h, 100, 10, 300), els: els };
      if (l.origin) x.origin = String(l.origin);
      out.layouts.push(x);
    });
    if (!out.layouts.length) out.layouts = starterList();
    else ['slave', 'master'].forEach(function (kind) {
      if (!out.layouts.some(function (l) { return l.kind === kind; })) out.layouts.push(starter(kind === 'master' ? 'mc' : 'std'));
    });
    var has = function (id, kind) { return out.layouts.some(function (l) { return l.id === id && l.kind === kind; }); };
    ['slave', 'master'].forEach(function (kind) {
      var d = raw && raw.defaults && raw.defaults[kind];
      out.defaults[kind] = has(d, kind) ? d : out.layouts.filter(function (l) { return l.kind === kind; })[0].id;
    });
    (raw && Array.isArray(raw.rules) ? raw.rules : []).forEach(function (r) {
      if (!r || (r.by !== 'brand' && r.by !== 'parent') || blank(r.value) || !has(r.layout, r.kind)) return;
      out.rules.push({ by: r.by, value: String(r.value).trim(), kind: r.kind, layout: r.layout });
    });
    var keys = {};
    (raw && Array.isArray(raw.inputs) ? raw.inputs : []).forEach(function (i) {
      var label = String((i && i.label) || '').replace(/[{}\[\]]/g, '').trim();
      if (!label || keys[low(label)]) return;
      keys[low(label)] = 1;
      out.inputs.push({ key: 'in:' + label, label: label, kind: i.kind === 'slave' || i.kind === 'master' ? i.kind : 'both' });
    });
    return out;
  }

  /* which layout a label takes: its Parent SKU rule, else its Brand rule, else the default */
  function choose(doc, kind, parentSku, brand) {
    var of = ((doc && doc.layouts) || []).filter(function (l) { return l.kind === kind; });
    var byId = function (id) { return of.filter(function (l) { return l.id === id; })[0]; };
    var rule = function (by, v) {
      if (blank(v)) return null;
      var r = ((doc && doc.rules) || []).filter(function (x) { return x.kind === kind && x.by === by && low(x.value) === low(v) && byId(x.layout); })[0];
      return r ? byId(r.layout) : null;
    };
    return rule('parent', parentSku) || rule('brand', brand) || byId(doc && doc.defaults && doc.defaults[kind]) || of[0] || starter(kind === 'master' ? 'mc' : 'std');
  }

  /* ── drawing ─────────────────────────────────────────────────── */
  function style() {
    if (document.getElementById('lblStyle')) return;
    var s = document.createElement('style'); s.id = 'lblStyle';
    s.textContent = '.lbl-root, .lbl-root * { box-sizing: border-box; margin: 0; padding: 0; text-decoration: none !important; }' +
      '.lbl-root b { font-weight: 900; } .lbl-root .lbl-big { font-size: 1.17em; }' +
      '.lbl-stage { position: absolute; left: -10000px; top: 0; visibility: hidden; }';
    document.head.appendChild(s);
  }
  var css = function (node, o) { Object.keys(o).forEach(function (k) { node.style[k] = o[k]; }); };
  var div = function (cls) { var d = document.createElement('div'); if (cls) d.className = cls; return d; };
  function font(node, el, dflt) {
    var pt = Number(el.size) || dflt || 9;
    css(node, { fontSize: pt + 'pt', fontWeight: String(el.weight || 400), fontStyle: el.italic ? 'italic' : 'normal',
      fontFamily: el.mono ? MONO : SANS, lineHeight: String(el.lh || 1.25), letterSpacing: el.spacing ? el.spacing + 'em' : 'normal',
      textTransform: el.upper ? 'uppercase' : 'none' });
    node.setAttribute('data-pt', pt);
  }
  var paint = function (el, node) {
    if (el.invert) css(node, { background: '#000', color: '#fff' });
    if (Number(el.border) > 0) css(node, { border: el.border + 'mm solid #000', padding: '0 0.8mm' });
  };

  var DRAW = {
    text: function (el, node, vals) {
      var f = fill(el.text, vals);
      if (f.empty && el.hideEmpty !== false) { node.setAttribute('data-hidden', '1'); node.style.display = 'none'; return; }
      var allowOverflow = el.fit === false;
      css(node, { display: 'flex', flexDirection: 'column', textAlign: el.align || 'left', overflow: allowOverflow ? 'visible' : 'hidden',
        justifyContent: el.valign === 'middle' ? 'center' : el.valign === 'bottom' ? 'flex-end' : 'flex-start' });
      paint(el, node);
      var t = div('lbl-t'); t.innerHTML = f.html;
      var wrap = el.wrap !== false;
      css(t, { whiteSpace: wrap ? 'pre-wrap' : 'pre', overflowWrap: wrap ? 'break-word' : 'normal', flex: 'none', width: '100%' });
      if (wrap && !allowOverflow && Number(el.lines) > 0) { css(t, { maxHeight: (el.lines * (el.lh || 1.25)) + 'em', overflow: 'hidden' }); t.setAttribute('data-lines', el.lines); }
      font(node, el); node.appendChild(t);
    },
    barcode: function (el, node, vals) {
      var v = fill(el.value, vals).text.trim();
      if (!v) { node.setAttribute('data-hidden', '1'); node.style.display = 'none'; return; }
      css(node, { display: 'flex', flexDirection: 'column', alignItems: 'stretch' });
      var svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
      svg.setAttribute('data-code', v);
      css(svg, { display: 'block', width: '100%', height: el.showText ? 'auto' : '100%', flex: '1 1 auto', minHeight: '0' });
      node.appendChild(svg);
      if (el.showText) {
        var t = div(); t.textContent = v;
        css(t, { textAlign: 'center', fontFamily: MONO, fontSize: (el.size || 8) + 'pt', fontWeight: String(el.weight || 700), lineHeight: '1.2', whiteSpace: 'nowrap', overflow: 'hidden' });
        node.appendChild(t);
      }
    },
    qr: function (el, node, vals) {
      var v = fill(el.value, vals).text.trim();
      if (!v) { node.setAttribute('data-hidden', '1'); node.style.display = 'none'; return; }
      var q = div(); q.setAttribute('data-qr', v);
      css(q, { width: '100%', height: '100%', backgroundRepeat: 'no-repeat', backgroundPosition: 'center', backgroundSize: 'contain' });
      node.appendChild(q);
    },
    image: function (el, node, vals, ctx) {
      var src = el.src === 'logo' ? ((ctx && ctx.logo) || 'logo.png') : String(el.src || '');
      if (el.src !== 'logo' && !/^data:image\/(png|jpe?g|webp);base64,[A-Za-z0-9+\/=]+$/.test(src)) return;
      var p = div();
      css(p, { width: '100%', height: '100%', backgroundImage: 'url("' + src + '")', backgroundRepeat: 'no-repeat', backgroundPosition: 'center', backgroundSize: 'contain' });
      node.appendChild(p);
    },
    line: function (el, node) {
      var col = el.color === 'gray' ? '#999' : '#000';
      node.style.background = col;
    },
    box: function (el, node) {
      var s = el.stroke === undefined ? 0.3 : Number(el.stroke);
      css(node, { border: s > 0 ? s + 'mm solid #000' : '0', borderRadius: (Number(el.radius) || 0) + 'mm',
        background: el.fill === 'black' ? '#000' : el.fill === 'light' ? '#f1f5f9' : 'transparent' });
    },
    table: function (el, node, vals, ctx) {
      var rows = (ctx && ctx.rows) || [], cols = el.cols && el.cols.length ? el.cols : [{ key: 'sku', title: 'SKU', w: 100 }];
      var max = Number(el.maxRows) > 0 ? Number(el.maxRows) : rows.length;
      css(node, { overflow: 'hidden' });
      font(node, el, 7.5); paint(el, node);
      var line = function (cells, head) {
        var r = div(head ? 'lbl-th' : 'lbl-tr');
        css(r, { display: 'flex', justifyContent: 'space-between', gap: '1mm' });
        if (head) css(r, { borderBottom: '0.25mm solid #000', fontWeight: '900' });
        cols.forEach(function (c, i) {
          var s = div();
          css(s, { width: (Number(c.w) || 100 / cols.length) + '%', textAlign: c.align || 'left', overflow: 'hidden', whiteSpace: 'nowrap' });
          if (c.mono) s.style.fontFamily = MONO;
          if (c.weight) s.style.fontWeight = String(c.weight);
          s.textContent = cells[i];
          r.appendChild(s);
        });
        node.appendChild(r);
      };
      if (el.header) line(cols.map(function (c) { return c.title || c.key; }), true);
      rows.slice(0, max).forEach(function (row) {
        var m = {}; Object.keys(row).forEach(function (k) { m[low(k)] = row[k]; });
        line(cols.map(function (c) { var k = low(c.key), x = m[k]; return MONEY[k] ? money(x) : (x == null ? '' : String(x)); }), false);
      });
      var more = div('lbl-more'); css(more, { textAlign: 'center', fontWeight: '700' });
      node.appendChild(more);
      node.setAttribute('data-more', Math.max(0, rows.length - max));
      if (rows.length > max) more.textContent = '+ ' + (rows.length - max) + ' more';
      if (!rows.length) { more.textContent = 'No SKUs'; more.style.color = '#666'; }
    },
    extras: function (el, node, vals, ctx) {
      var list = ((ctx && ctx.extras) || []).filter(function (x) { return x && !blank(x.value); });
      if (!list.length) { node.setAttribute('data-hidden', '1'); node.style.display = 'none'; return; }
      css(node, { overflow: 'hidden', textAlign: el.align || 'left' });
      font(node, el, 7.5); paint(el, node);
      var t = div('lbl-t');
      css(t, { display: 'flex', flexDirection: el.dir === 'col' ? 'column' : 'row', flexWrap: el.dir === 'col' ? 'nowrap' : 'wrap', columnGap: '3.2mm',
        justifyContent: el.align === 'center' ? 'center' : el.align === 'right' ? 'flex-end' : 'flex-start' });
      list.forEach(function (x) { var s = document.createElement('span'); s.textContent = x.name + ': ' + x.value; t.appendChild(s); });
      node.appendChild(t);
    }
  };

  /* the sticker as an element (true size, mm). Barcodes, QR and shrink-to-fit need finish() on an attached element. */
  function render(layout, vals, ctx) {
    style();
    var root = div('lbl-root');
    css(root, { position: 'relative', width: layout.w + 'mm', height: layout.h + 'mm', background: '#fff', color: '#000', overflow: 'hidden', fontFamily: SANS, textAlign: 'left' });
    (layout.els || []).forEach(function (el) {
      var draw = DRAW[el.type];
      if (!draw) return;
      var node = div('lbl-el');
      node.setAttribute('data-el', el.id); node.setAttribute('data-type', el.type);
      if (el.fit === false) node.setAttribute('data-nofit', '1');
      css(node, { position: 'absolute', left: el.x + 'mm', top: el.y + 'mm', width: el.w + 'mm', height: el.h + 'mm' });
      draw(el, node, vals || {}, ctx || {});
      root.appendChild(node);
    });
    return root;
  }

  function overflows(node) {
    var t = node.querySelector('.lbl-t');
    if (t) {
      if (t.getAttribute('data-lines') && t.scrollHeight > t.clientHeight + 1.5) return true;
      return t.offsetHeight > node.clientHeight + 1.5 || t.scrollWidth > t.clientWidth + 1.5;
    }
    if (node.getAttribute('data-type') === 'table') {
      if (node.scrollHeight > node.clientHeight + 1.5) return true;
      return Array.prototype.some.call(node.querySelectorAll('.lbl-tr > div'), function (c) { return c.scrollWidth > c.clientWidth + 1.5; });
    }
    return false;
  }
  /* a text too big for its box gets smaller; if it is still too big the box is marked data-cut (the editor warns) */
  function fit(root) {
    Array.prototype.forEach.call(root.querySelectorAll('.lbl-el'), function (node) {
      var type = node.getAttribute('data-type');
      if (node.getAttribute('data-hidden') || (type !== 'text' && type !== 'table' && type !== 'extras')) return;
      var pt = Number(node.getAttribute('data-pt')) || 9;
      if (!node.getAttribute('data-nofit')) {
        while (overflows(node) && pt > MIN_PT) { pt = Math.round((pt - 0.25) * 100) / 100; node.style.fontSize = pt + 'pt'; }
      }
      if (type === 'table') {   // too many rows for the box: drop the last ones into "+ n more"
        var rows = node.querySelectorAll('.lbl-tr'), more = node.querySelector('.lbl-more'), extra = Number(node.getAttribute('data-more')) || 0;
        for (var i = rows.length - 1; i > 0 && node.scrollHeight > node.clientHeight + 1; i--) {
          rows[i].parentNode.removeChild(rows[i]); extra += 1; more.textContent = '+ ' + extra + ' more';
        }
      }
      if (overflows(node)) node.setAttribute('data-cut', '1'); else node.removeAttribute('data-cut');
    });
  }
  function finish(root, ctx) {
    Array.prototype.forEach.call(root.querySelectorAll('svg[data-code]'), function (svg) {
      var v = String(svg.getAttribute('data-code') || '').replace(/[^\x20-\x7E]/g, '-').trim();
      try {
        window.JsBarcode(svg, v, { format: 'CODE128', width: 2, height: 50, displayValue: false, margin: 0 });
        var w = parseFloat(svg.getAttribute('width')) || 0;
        svg.setAttribute('data-modules', Math.round(w / 2));
        svg.setAttribute('preserveAspectRatio', 'none');
        svg.setAttribute('width', '100%'); svg.setAttribute('height', '100%');
      } catch (e) {
        svg.parentNode.setAttribute('data-bad', '1');
        console.warn('Barcode not drawn for', v, e);
      }
    });
    var qr = (ctx && ctx.qr) || (window.SarvQR && function (v) { return window.SarvQR.dataUrl(v, 600); });
    Array.prototype.forEach.call(root.querySelectorAll('[data-qr]'), function (q) {
      var url = qr ? qr(q.getAttribute('data-qr')) : '';
      if (url) q.style.backgroundImage = 'url("' + url + '")';
      else q.parentNode.setAttribute('data-bad', '1');
    });
    fit(root);
  }
  /* draw + finish off screen (a hidden print box cannot be measured), then move it into the target */
  function mount(layout, vals, ctx, target) {
    var stage = div('lbl-stage'), root = render(layout, vals, ctx);
    stage.appendChild(root); document.body.appendChild(stage);
    finish(root, ctx);
    target.appendChild(root); document.body.removeChild(stage);
    return root;
  }

  /* what the editor tells the Admin about a finished, attached sticker */
  function warnings(layout, root) {
    var out = [], content = [];
    var name = function (el) {
      if (el.type === 'text') return '"' + String(el.text || '').replace(/\*\*|\+\+|\[\[|\]\]/g, '').slice(0, 22) + '"';
      return ({ barcode: 'Barcode', qr: 'QR code', image: 'Picture', line: 'Line', box: 'Box', table: 'SKU table', extras: 'Extra fields' })[el.type] || el.type;
    };
    (layout.els || []).forEach(function (el) {
      var node = root && root.querySelector('[data-el="' + el.id + '"]');
      if (el.x < -0.05 || el.y < -0.05 || el.x + el.w > layout.w + 0.05 || el.y + el.h > layout.h + 0.05) out.push({ id: el.id, msg: name(el) + ' goes outside the sticker' });
      if (!node || node.getAttribute('data-hidden')) return;
      var reqPt = Number(node.getAttribute('data-pt')) || 0;
      var gotPt = parseFloat(node.style.fontSize) || reqPt;
      if (el.fit !== false && reqPt > 0 && gotPt < reqPt - 0.5) {
        out.push({ id: el.id, msg: name(el) + ' shrunk from ' + reqPt + 'pt to ' + gotPt + 'pt to fit box (widen box or untick "Shrink to fit")' });
      }
      if (el.fit !== false && node.getAttribute('data-cut')) out.push({ id: el.id, msg: name(el) + ' is cut: make the box bigger or the text smaller' });
      if (node.getAttribute('data-bad')) out.push({ id: el.id, msg: name(el) + ' cannot be made from this value' });
      var svg = el.type === 'barcode' && node.querySelector('svg[data-modules]');
      if (svg) {
        var mm = el.w / (Number(svg.getAttribute('data-modules')) || 1);
        if (mm < BAR_MIN_MM) out.push({ id: el.id, msg: 'Barcode bars are only ' + mm.toFixed(2) + ' mm wide: it may not scan. Make it wider.' });
      }
      if (['text', 'barcode', 'qr', 'table', 'extras'].indexOf(el.type) >= 0) content.push(el);
    });
    for (var i = 0; i < content.length; i++) {
      for (var j = i + 1; j < content.length; j++) {
        var a = content[i], b = content[j];
        var ox = Math.min(a.x + a.w, b.x + b.w) - Math.max(a.x, b.x), oy = Math.min(a.y + a.h, b.y + b.h) - Math.max(a.y, b.y);
        if (ox > 1 && oy > 0.6) out.push({ id: b.id, msg: name(a) + ' and ' + name(b) + ' overlap' });
      }
    }
    return out;
  }

  window.SarvLabels = { fields: fields, values: values, fill: fill, used: used, isPrintBox: isPrintBox, starters: starters, starter: starter,
    normalize: normalize, choose: choose, render: render, finish: finish, mount: mount, warnings: warnings, uid: uid, money: money, TYPES: TYPES };
})();
