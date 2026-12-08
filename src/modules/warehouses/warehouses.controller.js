const { exec, execList, execOne } = require('../../config/db');
const { requireFields } = require('../../middleware/errorHandler');

/** GET /api/warehouses?search=&activeOnly=1 */
async function list(req, res) {
  res.json(await execList('WJCRM_SP_Whs_List', { Search: req.query.search || '', ActiveOnly: req.query.activeOnly === '1' }));
}

async function save(req, res, isNew) {
  requireFields(req.body, ['whsCode', 'whsName']);
  const b = req.body;
  const row = await execOne('WJCRM_SP_Whs_Save', {
    IsNew: isNew,
    WhsCode: (isNew ? b.whsCode : req.params.code).trim(),
    WhsName: b.whsName.trim(),
    Location: b.location || null,
    Active: b.active === 'N' ? 'N' : 'Y',
    ActionBy: req.user.userCode,
  });
  res.status(isNew ? 201 : 200).json(row);
}

const create = (req, res) => save(req, res, true);
const update = (req, res) => save(req, res, false);

async function remove(req, res) {
  await exec('WJCRM_SP_Whs_Delete', { WhsCode: req.params.code });
  res.json({ message: 'Warehouse deleted' });
}

module.exports = { list, create, update, remove };
