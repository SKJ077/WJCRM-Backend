const { execOne } = require('../config/db');

const CACHE_MS = 60 * 1000;
let cache = { at: 0, license: null };

/** Clears the cached license so a License Management save takes effect at once. */
function resetLicenseCache() {
  cache = { at: 0, license: null };
}

/**
 * Global gate: blocks the business screens once the latest license has
 * expired or is suspended. Auth, Company and License endpoints are mounted
 * without this gate so an administrator can always log in and renew.
 */
async function requireValidLicense(req, res, next) {
  try {
    if (!cache.license || Date.now() - cache.at > CACHE_MS) {
      cache = { at: Date.now(), license: await execOne('WJCRM_SP_License_Current') };
    }
    const license = cache.license;
    if (!license) return res.status(403).json({ message: 'No license configured for this portal.', code: 'LICENSE' });
    if (!license.isValid) {
      return res.status(403).json({
        message: 'The portal license has expired or is inactive. Please contact your administrator.',
        code: 'LICENSE',
      });
    }
    return next();
  } catch (err) {
    return next(err);
  }
}

module.exports = { requireValidLicense, resetLicenseCache };
