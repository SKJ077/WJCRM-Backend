const { exec, execList, execOne } = require('../../config/db');
const { requireFields } = require('../../middleware/errorHandler');

const dateOrNull = (v) => (v ? String(v).slice(0, 10) : null);

/** GET /api/sales-orders?search=&fromDate=&toDate=&status=O|C */
async function list(req, res) {
  const q = req.query;
  res.json(
    await execList('WJCRM_SP_SO_List', {
      Search: q.search || '', FromDate: dateOrNull(q.fromDate), ToDate: dateOrNull(q.toDate), Status: q.status || '',
    })
  );
}

/** GET /api/sales-orders/next-num */
async function nextNum(req, res) {
  res.json(await execOne('WJCRM_SP_SO_NextNum'));
}

/** GET /api/sales-orders/:id  -> header + lines */
async function getOne(req, res) {
  const [header, lines] = await exec('WJCRM_SP_SO_Get', { DocEntry: parseInt(req.params.id, 10) });
  if (!header || !header[0]) return res.status(404).json({ message: 'Sales Order not found' });
  return res.json({ ...header[0], lines: lines || [] });
}

/**
 * POST /api/sales-orders
 * { docDate, baseQuoteEntry?, baseDailyEntry?, cardCode?, customerName, mobile, remarks, discount, roundOff,
 *   upiAcctCode, upiAmount, upiRefNo, cashAcctCode, cashAmount, cardAcctCode, cardAmount,
 *   lines: [{ itemCode, whsCode, quantity, price }] }
 * baseQuoteEntry copies customer + lines from that open quotation. UPI / Cash are an advance;
 * stock is only committed here - the Sales Invoice takes it out.
 */
async function create(req, res) {
  requireFields(req.body, ['docDate']);
  const BaseQuoteEntry = req.body.baseQuoteEntry ? parseInt(req.body.baseQuoteEntry, 10) : null;
  // Converted from a Daily Sales Order: lines come from the body (summed per item), the daily sheet closes.
  const BaseDailyEntry = req.body.baseDailyEntry ? parseInt(req.body.baseDailyEntry, 10) : null;
  res.status(201).json(await execOne('WJCRM_SP_SO_Add', { BaseQuoteEntry, BaseDailyEntry, ...docParams(req) }));
}

/**
 * PUT /api/sales-orders/:id  (admin only) - same body as create, without baseQuoteEntry (the link is kept).
 * The SP reverses the old advance / BP total and posts the new values in one transaction.
 */
async function update(req, res) {
  requireFields(req.body, ['docDate']);
  res.json(await execOne('WJCRM_SP_SO_Update', { DocEntry: parseInt(req.params.id, 10), ...docParams(req) }));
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

/** POST /api/sales-orders/:id/cancel  (admin only) */
async function cancel(req, res) {
  res.json(await execOne('WJCRM_SP_SO_Cancel', { DocEntry: parseInt(req.params.id, 10), ActionBy: req.user.userCode }));
}

module.exports = { list, nextNum, getOne, create, update, cancel };
