const { exec, execList, execOne } = require('../../config/db');
const { requireFields } = require('../../middleware/errorHandler');

const dateOrNull = (v) => (v ? String(v).slice(0, 10) : null);

/** GET /api/purchase-invoices?search=&fromDate=&toDate=&status=O|C */
async function list(req, res) {
  const q = req.query;
  res.json(
    await execList('WJCRM_SP_PI_List', {
      Search: q.search || '', FromDate: dateOrNull(q.fromDate), ToDate: dateOrNull(q.toDate), Status: q.status || '',
    })
  );
}

/** GET /api/purchase-invoices/next-num */
async function nextNum(req, res) {
  res.json(await execOne('WJCRM_SP_PI_NextNum'));
}

/** GET /api/purchase-invoices/:id  -> header + lines */
async function getOne(req, res) {
  const [header, lines] = await exec('WJCRM_SP_PI_Get', { DocEntry: parseInt(req.params.id, 10) });
  if (!header || !header[0]) return res.status(404).json({ message: 'Purchase Invoice not found' });
  return res.json({ ...header[0], lines: lines || [] });
}

/**
 * POST /api/purchase-invoices
 * { docDate, basePOEntry?, cardCode, payType, acctCode, remarks, discount, roundOff,
 *   lines: [{ itemCode, whsCode, quantity, price }] }
 * With basePOEntry the vendor and lines come from that open Purchase Order (full copy).
 * Stock comes in; the Cash / Card / UPI account goes down and the vendor's BP Account goes up.
 */
async function create(req, res) {
  const b = req.body;
  requireFields(b, ['docDate', 'payType']);
  if (!b.basePOEntry) requireFields(b, ['cardCode']);
  const lines = (b.lines || []).map((l) => ({
    itemCode: l.itemCode, whsCode: l.whsCode, quantity: Number(l.quantity) || 0, price: Number(l.price) || 0,
  }));
  res.status(201).json(
    await execOne('WJCRM_SP_PI_Add', {
      DocDate: dateOrNull(b.docDate),
      BasePOEntry: b.basePOEntry ? parseInt(b.basePOEntry, 10) : null,
      CardCode: b.cardCode || null,
      PayType: b.payType,
      AcctCode: b.acctCode || null,
      Remarks: b.remarks || null,
      Discount: Number(b.discount) || 0,
      RoundOff: Number(b.roundOff) || 0,
      Lines: JSON.stringify(lines),
      ActionBy: req.user.userCode,
    })
  );
}

/** POST /api/purchase-invoices/:id/cancel  (admin only) */
async function cancel(req, res) {
  res.json(await execOne('WJCRM_SP_PI_Cancel', { DocEntry: parseInt(req.params.id, 10), ActionBy: req.user.userCode }));
}

module.exports = { list, nextNum, getOne, create, cancel };
