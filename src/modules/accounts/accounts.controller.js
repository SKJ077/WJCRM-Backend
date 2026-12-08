const { exec, execList, execOne } = require('../../config/db');
const { requireFields } = require('../../middleware/errorHandler');

const yn = (v) => (v === 'Y' || v === true ? 'Y' : 'N');

/** GET /api/accounts?search=&type=CASH|CARD|UPI|BP|PAY&activeOnly=1  (PAY = Cash / Card / UPI accounts, never a BP account) */
async function list(req, res) {
  res.json(
    await execList('WJCRM_SP_Acct_List', {
      Search: req.query.search || '',
      AcctType: (req.query.type || '').toUpperCase(),
      ActiveOnly: req.query.activeOnly === '1',
    })
  );
}

/** GET /api/accounts/:code/ledger */
async function ledger(req, res) {
  res.json(await execList('WJCRM_SP_Acct_Ledger', { AcctCode: req.params.code }));
}

async function save(req, res, isNew) {
  requireFields(req.body, ['acctCode', 'acctName']);
  const b = req.body;
  const row = await execOne('WJCRM_SP_Acct_Save', {
    IsNew: isNew,
    AcctCode: (isNew ? b.acctCode : req.params.code).trim(),
    AcctName: b.acctName.trim(),
    // Balance is read-only: it only moves through documents and Journal Entries.
    IsCash: yn(b.isCash),
    IsCard: yn(b.isCard),
    IsUPI: yn(b.isUPI ?? b.isUpi),
    IsVendor: yn(b.isVendor), // "BP Account"
    CardCode: yn(b.isVendor) === 'Y' ? b.cardCode || null : null,
    Active: b.active === 'N' ? 'N' : 'Y',
    ActionBy: req.user.userCode,
  });
  res.status(isNew ? 201 : 200).json(row);
}

const create = (req, res) => save(req, res, true);
const update = (req, res) => save(req, res, false);

async function remove(req, res) {
  await exec('WJCRM_SP_Acct_Delete', { AcctCode: req.params.code });
  res.json({ message: 'Account deleted' });
}

module.exports = { list, ledger, create, update, remove };
