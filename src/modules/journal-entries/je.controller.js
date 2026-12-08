const { exec, execList, execOne } = require('../../config/db');
const { requireFields } = require('../../middleware/errorHandler');

const dateOrNull = (v) => (v ? String(v).slice(0, 10) : null);

/** GET /api/journal-entries?search=&fromDate=&toDate=&origin=JE|PO|PI|SO|INV|OPENING|ADJUST */
async function list(req, res) {
  const q = req.query;
  res.json(
    await execList('WJCRM_SP_JE_List', {
      Search: q.search || '', FromDate: dateOrNull(q.fromDate), ToDate: dateOrNull(q.toDate), Origin: q.origin || '',
    })
  );
}

/** GET /api/journal-entries/next-num */
async function nextNum(req, res) {
  res.json(await execOne('WJCRM_SP_JE_NextNum'));
}

/** GET /api/journal-entries/:id  -> header + lines */
async function getOne(req, res) {
  const [header, lines] = await exec('WJCRM_SP_JE_Get', { JournalId: parseInt(req.params.id, 10) });
  if (!header || !header[0]) return res.status(404).json({ message: 'Journal Entry not found' });
  return res.json({ ...header[0], lines: lines || [] });
}

/**
 * POST /api/journal-entries  - manual entry
 * { refDate, ref1, remarks, lines: [{ acctCode, debit, credit, remarks }] }
 * Total Debit must equal total Credit (checked again in the SP).
 */
async function create(req, res) {
  const b = req.body;
  requireFields(b, ['refDate']);
  const lines = (b.lines || [])
    .filter((l) => l && l.acctCode)
    .map((l) => ({
      acctCode: l.acctCode, debit: Number(l.debit) || 0, credit: Number(l.credit) || 0, remarks: l.remarks || null,
    }));
  res.status(201).json(
    await execOne('WJCRM_SP_JE_Add', {
      RefDate: dateOrNull(b.refDate),
      Ref1: b.ref1 || null,
      Remarks: b.remarks || null,
      Lines: JSON.stringify(lines),
      ActionBy: req.user.userCode,
    })
  );
}

/** POST /api/journal-entries/:id/cancel  (admin only) - reverses a manual entry */
async function cancel(req, res) {
  res.json(await execOne('WJCRM_SP_JE_Cancel', { JournalId: parseInt(req.params.id, 10), ActionBy: req.user.userCode }));
}

module.exports = { list, nextNum, getOne, create, cancel };
