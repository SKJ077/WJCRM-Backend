const { exec, execList, execOne } = require('../../config/db');
const { requireFields } = require('../../middleware/errorHandler');

const dateOrNull = (v) => (v ? String(v).slice(0, 10) : null);

/** GET /api/purchase-orders?search=&fromDate=&toDate=&status=O|C */
async function list(req, res) {
  const q = req.query;
  res.json(
    await execList('WJCRM_SP_PO_List', {
      Search: q.search || '', FromDate: dateOrNull(q.fromDate), ToDate: dateOrNull(q.toDate), Status: q.status || '',
    })
  );
}

/** GET /api/purchase-orders/next-num */
async function nextNum(req, res) {
  res.json(await execOne('WJCRM_SP_PO_NextNum'));
}

/** GET /api/purchase-orders/:id  -> header + lines */
async function getOne(req, res) {
  const [header, lines] = await exec('WJCRM_SP_PO_Get', { DocEntry: parseInt(req.params.id, 10) });
  if (!header || !header[0]) return res.status(404).json({ message: 'Purchase Order not found' });
  return res.json({ ...header[0], lines: lines || [] });
}

/**
 * POST /api/purchase-orders  (order only - the Purchase Invoice posts stock and accounts)
 * { docDate, cardCode, payType, acctCode, remarks, discount, roundOff,
 *   lines: [{ itemCode, whsCode, quantity, price }] }
 * Totals are re-calculated inside the SP - the client values are display only.
 */
async function create(req, res) {
  requireFields(req.body, ['docDate', 'cardCode', 'payType', 'acctCode']);
  res.status(201).json(await execOne('WJCRM_SP_PO_Add', docParams(req)));
}

/**
 * PUT /api/purchase-orders/:id  (admin only) - same body as create.
 * The SP reverses the old stock / account posting and posts the new values in one transaction.
 */
async function update(req, res) {
  requireFields(req.body, ['docDate', 'cardCode', 'payType', 'acctCode']);
  res.json(await execOne('WJCRM_SP_PO_Update', { DocEntry: parseInt(req.params.id, 10), ...docParams(req) }));
}

function docParams(req) {
  const b = req.body;
  const lines = (b.lines || []).map((l) => ({
    itemCode: l.itemCode, whsCode: l.whsCode, quantity: Number(l.quantity) || 0, price: Number(l.price) || 0,
  }));
  return {
    DocDate: dateOrNull(b.docDate),
    CardCode: b.cardCode,
    PayType: b.payType,
    // Account of the Payment Type (Cash / Card / UPI) - never a BP account.
    AcctCode: b.acctCode || null,
    Remarks: b.remarks || null,
    Discount: Number(b.discount) || 0,
    RoundOff: Number(b.roundOff) || 0,
    Lines: JSON.stringify(lines),
    ActionBy: req.user.userCode,
  };
}

/** POST /api/purchase-orders/:id/cancel  (admin only) */
async function cancel(req, res) {
  res.json(await execOne('WJCRM_SP_PO_Cancel', { DocEntry: parseInt(req.params.id, 10), ActionBy: req.user.userCode }));
}

module.exports = { list, nextNum, getOne, create, update, cancel };
