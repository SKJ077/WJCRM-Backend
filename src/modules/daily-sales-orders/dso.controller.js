const { exec, execList, execOne } = require('../../config/db');
const { requireFields } = require('../../middleware/errorHandler');

const dateOrNull = (v) => (v ? String(v).slice(0, 10) : null);

/** GET /api/daily-sales-orders?search=&fromDate=&toDate=&status=O|L|C */
async function list(req, res) {
  const q = req.query;
  res.json(
    await execList('WJCRM_SP_DSO_List', {
      Search: q.search || '', FromDate: dateOrNull(q.fromDate), ToDate: dateOrNull(q.toDate), Status: q.status || '',
    })
  );
}

/** GET /api/daily-sales-orders/next-num */
async function nextNum(req, res) {
  res.json(await execOne('WJCRM_SP_DSO_NextNum'));
}

/** GET /api/daily-sales-orders/:id  -> header + lines */
async function getOne(req, res) {
  const [header, lines] = await exec('WJCRM_SP_DSO_Get', { DocEntry: parseInt(req.params.id, 10) });
  if (!header || !header[0]) return res.status(404).json({ message: 'Daily Sales Order not found' });
  return res.json({ ...header[0], lines: lines || [] });
}

/** GET /api/daily-sales-orders/:id/so-lines -> lines summed per item + warehouse for "Convert to Sales Order" */
async function soLines(req, res) {
  res.json(await execList('WJCRM_SP_DSO_SOLines', { DocEntry: parseInt(req.params.id, 10) }));
}

/**
 * POST /api/daily-sales-orders
 * { docDate, cardCode?, customerName, mobile, remarks,
 *   lines: [{ lineDate, itemCode, whsCode, quantity, price }] }
 */
async function create(req, res) {
  requireFields(req.body, ['docDate']);
  res.status(201).json(await execOne('WJCRM_SP_DSO_Save', { DocEntry: 0, ...docParams(req) }));
}

/** PUT /api/daily-sales-orders/:id - same body as create; only an open document can be edited. */
async function update(req, res) {
  requireFields(req.body, ['docDate']);
  res.json(await execOne('WJCRM_SP_DSO_Save', { DocEntry: parseInt(req.params.id, 10), ...docParams(req) }));
}

function docParams(req) {
  const b = req.body;
  const lines = (b.lines || []).map((l) => ({
    lineDate: dateOrNull(l.lineDate) || dateOrNull(b.docDate),
    itemCode: l.itemCode,
    whsCode: l.whsCode,
    quantity: Number(l.quantity) || 0,
    price: Number(l.price) || 0,
  }));
  return {
    DocDate: dateOrNull(b.docDate),
    CardCode: b.cardCode || null,
    CustomerName: (b.customerName || '').trim(),
    Mobile: b.mobile || null,
    Remarks: b.remarks || null,
    Lines: JSON.stringify(lines),
    ActionBy: req.user.userCode,
  };
}

/** POST /api/daily-sales-orders/:id/cancel */
async function cancel(req, res) {
  res.json(await execOne('WJCRM_SP_DSO_Cancel', { DocEntry: parseInt(req.params.id, 10), ActionBy: req.user.userCode }));
}

module.exports = { list, nextNum, getOne, soLines, create, update, cancel };
