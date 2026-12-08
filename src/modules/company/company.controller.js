const fs = require('fs');
const path = require('path');
const config = require('../../config/config');
const { exec, execList, execOne } = require('../../config/db');
const { requireFields } = require('../../middleware/errorHandler');

/** GET /api/company/public - login screen "Client Name and Icon" (no auth). */
async function getPublic(req, res) {
  res.json((await execOne('WJCRM_SP_Company_GetPublic')) || { companyName: 'WJCRM', logoBase64: null });
}

/** GET /api/company/current - letterhead for PO / Quotation / SO / Invoice PDFs (any signed-in user). */
async function getCurrent(req, res) {
  const company = (await execOne('WJCRM_SP_Company_GetCurrent')) || { companyName: 'WJCRM', logoBase64: null };
  res.json({ ...company, signatureBase64: readSignature() });
}

const SIGNATURE_TYPES = { '.png': 'image/png', '.jpg': 'image/jpeg', '.jpeg': 'image/jpeg' };
let signatureCache = { file: '', mtimeMs: 0, dataUrl: null };

/**
 * Authorised-signatory image printed on every PDF, read from PDF_SIGNATURE_PATH
 * (default: <backend>/assets/signature.png). Re-read only when the file changes; null if missing.
 */
function readSignature() {
  const file = path.resolve(config.pdf.signaturePath);
  const type = SIGNATURE_TYPES[path.extname(file).toLowerCase()];
  try {
    if (!type) throw new Error(`PDF_SIGNATURE_PATH must be a .png or .jpg file: ${file}`);
    const stat = fs.statSync(file);
    if (stat.size > 1024 * 1024) throw new Error(`Signature image is larger than 1 MB: ${file}`);
    if (signatureCache.file !== file || signatureCache.mtimeMs !== stat.mtimeMs) {
      signatureCache = { file, mtimeMs: stat.mtimeMs, dataUrl: `data:${type};base64,${fs.readFileSync(file).toString('base64')}` };
    }
    return signatureCache.dataUrl;
  } catch (err) {
    if (err.code !== 'ENOENT') console.warn(`[pdf] signature not used - ${err.message}`); // eslint-disable-line no-console
    return null;
  }
}

/** GET /api/company?search= */
async function list(req, res) {
  res.json(await execList('WJCRM_SP_Company_List', { Search: req.query.search || '' }));
}

async function save(req, res, isNew) {
  requireFields(req.body, ['companyId', 'companyName']);
  const b = req.body;
  if (b.logoBase64 && b.logoBase64.length > 2 * 1024 * 1024) {
    throw Object.assign(new Error('Logo is too large - please use an image under 1.5 MB'), { status: 400 });
  }
  const row = await execOne('WJCRM_SP_Company_Save', {
    IsNew: isNew,
    CompanyId: (isNew ? b.companyId : req.params.id).trim(),
    CompanyName: b.companyName.trim(),
    GSTIN: b.gstin || null,
    Address: b.address || null,
    Phone: b.phone || null,
    Email: b.email || null,
    LogoBase64: b.logoBase64 || null,
    Active: b.active === 'N' ? 'N' : 'Y',
    ActionBy: req.user.userCode,
  });
  res.status(isNew ? 201 : 200).json(row);
}

const create = (req, res) => save(req, res, true);
const update = (req, res) => save(req, res, false);

async function remove(req, res) {
  await exec('WJCRM_SP_Company_Delete', { CompanyId: req.params.id });
  res.json({ message: 'Company deleted' });
}

module.exports = { getPublic, getCurrent, list, create, update, remove };
