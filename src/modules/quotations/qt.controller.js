const { exec, execList, execOne } = require('../../config/db');
const { requireFields } = require('../../middleware/errorHandler');

const dateOrNull = (v) => (v ? String(v).slice(0, 10) : null);

/** GET /api/quotations?search=&fromDate=&toDate=&status=O|L|C */
async function list(req, res) {
  const q = req.query;
  res.json(
    await execList('WJCRM_SP_QT_List', {
      Search: q.search || '', FromDate: dateOrNull(q.fromDate), ToDate: dateOrNull(q.toDate), Status: q.status || '',
    })
  );
}

/** GET /api/quotations/next-num */
async function nextNum(req, res) {
  res.json(await execOne('WJCRM_SP_QT_NextNum'));
}

/** GET /api/quotations/:id  -> header + lines */
async function getOne(req, res) {
  const [header, lines] = await exec('WJCRM_SP_QT_Get', { DocEntry: parseInt(req.params.id, 10) });
  if (!header || !header[0]) return res.status(404).json({ message: 'Quotation not found' });
  return res.json({ ...header[0], lines: lines || [] });
}

/**
 * POST /api/quotations
 * { docDate, validUntil?, cardCode?, customerName, mobile, remarks, discount, roundOff,
 *   lines: [{ itemCode, whsCode, quantity, price }] }
 */
async function create(req, res) {
  requireFields(req.body, ['docDate']);
  res.status(201).json(await execOne('WJCRM_SP_QT_Add', docParams(req)));
}

/** PUT /api/quotations/:id - same body as create; only an open quotation can be edited. */
async function update(req, res) {
  requireFields(req.body, ['docDate']);
  res.json(await execOne('WJCRM_SP_QT_Update', { DocEntry: parseInt(req.params.id, 10), ...docParams(req) }));
}

function docParams(req) {
  const b = req.body;
  const lines = (b.lines || []).map((l) => ({
    itemCode: l.itemCode, whsCode: l.whsCode, quantity: Number(l.quantity) || 0, price: Number(l.price) || 0,
  }));
  return {
    DocDate: dateOrNull(b.docDate),
    ValidUntil: dateOrNull(b.validUntil),
    CardCode: b.cardCode || null,
    CustomerName: (b.customerName || '').trim(),
    Mobile: b.mobile || null,
    Remarks: b.remarks || null,
    Discount: Number(b.discount) || 0,
    RoundOff: Number(b.roundOff) || 0,
    Lines: JSON.stringify(lines),
    ActionBy: req.user.userCode,
  };
}

/** POST /api/quotations/:id/cancel */
async function cancel(req, res) {
  res.json(await execOne('WJCRM_SP_QT_Cancel', { DocEntry: parseInt(req.params.id, 10), ActionBy: req.user.userCode }));
}

module.exports = { list, nextNum, getOne, create, update, cancel };
