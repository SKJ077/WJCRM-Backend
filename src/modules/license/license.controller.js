const { sql, execList, execOne } = require('../../config/db');
const { requireFields } = require('../../middleware/errorHandler');
const { resetLicenseCache } = require('../../middleware/license.middleware');

/** GET /api/license/current - any signed-in user (header banner / expiry warning). */
async function current(req, res) {
  res.json(await execOne('WJCRM_SP_License_Current'));
}

/** GET /api/license */
async function list(req, res) {
  res.json(await execList('WJCRM_SP_License_List'));
}

async function save(req, res, licenseId) {
  requireFields(req.body, ['licenseKey', 'validFrom', 'validTo']);
  const b = req.body;
  const row = await execOne('WJCRM_SP_License_Save', {
    LicenseId: licenseId,
    LicenseKey: b.licenseKey.trim(),
    CompanyId: b.companyId || null,
    LicenseType: b.licenseType || 'Standard',
    MaxUsers: { type: sql.Int, value: b.maxUsers ? parseInt(b.maxUsers, 10) : null },
    ValidFrom: b.validFrom,
    ValidTo: b.validTo,
    Status: b.status || 'Active',
    ActionBy: req.user.userCode,
  });
  resetLicenseCache();
  res.status(licenseId ? 200 : 201).json(row);
}

const create = (req, res) => save(req, res, 0);
const update = (req, res) => save(req, res, parseInt(req.params.id, 10));

module.exports = { current, list, create, update };
