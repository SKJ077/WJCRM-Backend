const { exec, execList, execOne } = require('../../config/db');
const { requireFields } = require('../../middleware/errorHandler');

/** GET /api/business-partners?search=&cardType=S|C&activeOnly=1 */
async function list(req, res) {
  res.json(
    await execList('WJCRM_SP_BP_List', {
      Search: req.query.search || '',
      CardType: req.query.cardType || '',
      ActiveOnly: req.query.activeOnly === '1',
    })
  );
}

/** GET /api/business-partners/next-code?cardType=C|S  -> { nextCode: 'CUS1001' | 'VEN1001' } */
async function nextCode(req, res) {
  res.json(await execOne('WJCRM_SP_BP_NextCode', { CardType: req.query.cardType === 'C' ? 'C' : 'S' }));
}

/**
 * New BP: the code is generated (CUS1001 / VEN1001 ...) when none is sent, and a BP Account with the
 * same code is created in Account Master when no account is chosen.
 */
async function save(req, res, isNew) {
  requireFields(req.body, isNew ? ['cardName'] : ['cardCode', 'cardName']);
  const b = req.body;
  const row = await execOne('WJCRM_SP_BP_Save', {
    IsNew: isNew,
    CardCode: (isNew ? b.cardCode || '' : req.params.code).trim() || null,
    CardName: b.cardName.trim(),
    CardType: b.cardType === 'C' ? 'C' : 'S',
    AcctCode: b.acctCode || null,
    Mobile: b.mobile || null,
    GSTIN: b.gstin || null,
    Active: b.active === 'N' ? 'N' : 'Y',
    ActionBy: req.user.userCode,
  });
  res.status(isNew ? 201 : 200).json(row);
}

const create = (req, res) => save(req, res, true);
const update = (req, res) => save(req, res, false);

async function remove(req, res) {
  await exec('WJCRM_SP_BP_Delete', { CardCode: req.params.code });
  res.json({ message: 'Business Partner deleted' });
}

module.exports = { list, nextCode, create, update, remove };
