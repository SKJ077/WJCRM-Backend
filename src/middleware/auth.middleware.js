const jwt = require('jsonwebtoken');
const config = require('../config/config');
const { execOne } = require('../config/db');

/**
 * Verifies the JWT, makes sure its session is still active in WJCRM_OSES
 * (logged-out / deactivated users are rejected immediately) and attaches
 * { userId, userCode, userName, isAdmin, sessionId } to req.user.
 */
async function authenticate(req, res, next) {
  const header = req.headers.authorization || '';
  const token = header.startsWith('Bearer ') ? header.slice(7) : null;
  if (!token) return res.status(401).json({ message: 'Authentication token missing' });

  let payload;
  try {
    payload = jwt.verify(token, config.jwt.secret);
  } catch (err) {
    return res.status(401).json({ message: 'Invalid or expired session. Please log in again.' });
  }

  try {
    const row = await execOne('WJCRM_SP_Session_IsActive', { SessionId: payload.sessionId });
    if (!row || !row.isActive) {
      const reason = (row && row.endReason) || 'Logout';
      const message =
        reason === 'Replaced'
          ? 'You were signed out because this account signed in on another device or browser.'
          : 'This session has been logged out. Please log in again.';
      return res.status(401).json({ message, code: `SESSION_${reason.toUpperCase()}` });
    }
    req.user = payload;
    return next();
  } catch (err) {
    return next(err);
  }
}

/** Company, License and User screens are restricted to administrator users. */
function requireAdmin(req, res, next) {
  if (!req.user) return res.status(401).json({ message: 'Not authenticated' });
  if (!req.user.isAdmin) {
    return res.status(403).json({ message: 'This screen is restricted to administrator users only.' });
  }
  return next();
}

module.exports = { authenticate, requireAdmin };
