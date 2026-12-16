/* Master carton plan of an Amazon PO. Used by barcode.html and Truck-load.html, so both always count the same boxes.
 *
 * Each Parent SKU is packed STD pcs to a box. The LOOSE pcs (total % STD) are adjusted the way the user chose:
 *   SEPARATE  (A) one more box that holds only the loose pcs
 *   FILL      (B) put into the full boxes (no extra box)
 *   EVEN      (C) one more box, and ALL pcs of the parent shared equally over the boxes
 *   MIX       (D) packed with other parents' loose pcs of the SAME outer box size; a pc takes 1/STD of a box
 * No choice yet = counted as SEPARATE, but `method` stays '' so the screen can ask.
 */
(function (root) {
  'use strict';
  const METHODS = ['SEPARATE', 'FILL', 'EVEN', 'MIX'];
  const NAMES = { SEPARATE: 'A. Separate box', FILL: 'B. Into full boxes', EVEN: 'C. Share equally', MIX: 'D. Mix with another Parent' };

  const boxKey = box => String(box || '').toLowerCase().replace(/\s+/g, '').replace(/[x×]/g, '*');

  // n boxes holding `total` pcs as equally as possible, bigger ones first
  function spread(total, n) {
    const base = Math.floor(total / n), more = total % n;
    return Array.from({ length: n }, (_, i) => base + (i < more ? 1 : 0));
  }
  function ownBoxes(r, method) {
    const full = Array(r.full).fill(r.std);
    if (!r.loose || method === 'MIX') return full;
    if (method === 'FILL') return spread(r.total, r.full);
    if (method === 'EVEN') return spread(r.total, r.full + 1);
    return full.concat(r.loose);
  }

  /* parents: [{sku, total, std, box}], choices: {sku: method}
   * -> {rows: [{sku, total, std, box, full, loose, allowed: {method: bool}, method, boxes: [pcs per own box]}],
   *     mixed: [{box, pcs: [{sku, qty, std}], used}], totalBoxes, undecided: [sku]} */
  function plan(parents, choices) {
    const rows = (parents || []).map(p => {
      const std = Math.max(1, parseInt(p.std, 10) || 1), total = Math.max(0, parseInt(p.total, 10) || 0);
      return { sku: p.sku, total, std, box: String(p.box || ''), full: Math.floor(total / std), loose: total % std };
    });
    rows.forEach(r => {
      const partner = rows.some(o => o !== r && o.loose && boxKey(o.box) === boxKey(r.box));
      r.allowed = { SEPARATE: !!r.loose, FILL: !!(r.loose && r.full), EVEN: !!(r.loose && r.full), MIX: !!(r.loose && partner) };
      const want = choices && choices[r.sku];
      r.method = r.allowed[want] ? want : '';
      r.boxes = ownBoxes(r, r.method);
    });
    // the shared boxes: biggest share first, into the first box of the same size that still has room
    const mixed = [];
    rows.filter(r => r.method === 'MIX').sort((a, b) => b.loose / b.std - a.loose / a.std).forEach(r => {
      const share = r.loose / r.std;
      let m = mixed.find(x => boxKey(x.box) === boxKey(r.box) && x.used + share <= 1 + 1e-9);
      if (!m) { m = { box: r.box, pcs: [], used: 0 }; mixed.push(m); }
      m.pcs.push({ sku: r.sku, qty: r.loose, std: r.std });
      m.used += share;
    });
    return {
      rows, mixed,
      totalBoxes: rows.reduce((t, r) => t + r.boxes.length, 0) + mixed.length,
      undecided: rows.filter(r => r.loose && !r.method).map(r => r.sku)
    };
  }

  // [10, 10, 3] -> "2 × 10 pcs + 1 × 3 pcs"
  function text(boxes) {
    const sizes = [];
    boxes.forEach(n => { const g = sizes.find(x => x.n === n); if (g) g.count++; else sizes.push({ n, count: 1 }); });
    return sizes.map(g => g.count + ' × ' + g.n + ' pcs').join(' + ') || 'no box of its own';
  }
  // what a choice would give: the number of this parent's own boxes
  const countFor = (row, method) => ownBoxes(row, method).length;

  const api = { METHODS, NAMES, plan, text, countFor, boxKey };
  if (typeof module !== 'undefined' && module.exports) module.exports = api;
  else root.AmzBoxes = api;
})(typeof self !== 'undefined' ? self : this);
