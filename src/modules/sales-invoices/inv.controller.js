const { exec, execList, execOne } = require('../../config/db');
const { requireFields } = require('../../middleware/errorHandler');

const dateOrNull = (v) => (v ? String(v).slice(0, 10) : null);

/** GET /api/sales-invoices?search=&fromDate=&toDate=&status=O|C */
async function list(req, res) {
  const q = req.query;
  res.json(
    await execList('WJCRM_SP_INV_List', {
      Search: q.search || '', FromDate: dateOrNull(q.fromDate), ToDate: dateOrNull(q.toDate), Status: q.status || '',
    })
  );
}

/** GET /api/sales-invoices/next-num */
async function nextNum(req, res) {
  res.json(await execOne('WJCRM_SP_INV_NextNum'));
}

/** GET /api/sales-invoices/:id  -> header + lines */
async function getOne(req, res) {
  const [header, lines] = await exec('WJCRM_SP_INV_Get', { DocEntry: parseInt(req.params.id, 10) });
  if (!header || !header[0]) return res.status(404).json({ message: 'Sales Invoice not found' });
  return res.json({ ...header[0], lines: lines || [] });
}

/**
 * POST /api/sales-invoices
 * { docDate, baseSOEntry?, cardCode?, customerName, mobile, remarks, discount, roundOff,
 *   upiAcctCode, upiAmount, upiRefNo, cashAcctCode, cashAmount, cardAcctCode, cardAmount,
 *   lines: [{ itemCode, whsCode, quantity, price }] }
 * With baseSOEntry the customer, lines and advance are copied from that Sales Order inside the SP.
 * Takes stock out; balance = DocTotal - advance - UPI - Cash - Card. The customer's BP Account gets - DocTotal.
 */
async function create(req, res) {
  requireFields(req.body, ['docDate']);
  const BaseSOEntry = req.body.baseSOEntry ? parseInt(req.body.baseSOEntry, 10) : null;
  res.status(201).json(await execOne('WJCRM_SP_INV_Add', { BaseSOEntry, ...docParams(req) }));
}

/**
 * PUT /api/sales-invoices/:id  (admin only) - same body as create, without baseSOEntry (the link and
 * advance are kept). The SP puts the old stock back, re-checks stock and posts the new values.
 */
async function update(req, res) {
  requireFields(req.body, ['docDate']);
  res.json(await execOne('WJCRM_SP_INV_Update', { DocEntry: parseInt(req.params.id, 10), ...docParams(req) }));
}

function docParams(req) {
  const b = req.body;
  const lines = (b.lines || []).map((l) => ({
    itemCode: l.itemCode, whsCode: l.whsCode, quantity: Number(l.quantity) || 0, price: Number(l.price) || 0,
  }));
  return {
    DocDate: dateOrNull(b.docDate),
    CardCode: b.cardCode || null,
    CustomerName: (b.customerName || '').trim(),
    Mobile: b.mobile || null,
    Remarks: b.remarks || null,
    Discount: Number(b.discount) || 0,
    RoundOff: Number(b.roundOff) || 0,
    UPIAcctCode: b.upiAcctCode || null,
    UPIAmount: Number(b.upiAmount) || 0,
    UPIRefNo: b.upiRefNo || null,
    CashAcctCode: b.cashAcctCode || null,
    CashAmount: Number(b.cashAmount) || 0,
    CardAcctCode: b.cardAcctCode || null,
    CardAmount: Number(b.cardAmount) || 0,
    Lines: JSON.stringify(lines),
    ActionBy: req.user.userCode,
  };
}

/** POST /api/sales-invoices/:id/cancel  (admin only) */
async function cancel(req, res) {
  res.json(await execOne('WJCRM_SP_INV_Cancel', { DocEntry: parseInt(req.params.id, 10), ActionBy: req.user.userCode }));
}

module.exports = { list, nextNum, getOne, create, update, cancel };
