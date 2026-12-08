// eslint-disable-next-line no-unused-vars
function errorHandler(err, req, res, next) {
  // Business-rule errors THROWn by the stored procedures (50000 - 50999)
  // carry a user-facing message - return it as a 400, not a 500.
  if (err && err.number >= 50000 && err.number < 51000) {
    return res.status(400).json({ message: err.message });
  }

  // eslint-disable-next-line no-console
  console.error(err);

  if (err && (err.number === 2627 || err.number === 2601)) {
    return res.status(409).json({ message: 'A record with these details already exists.' });
  }
  if (err && err.number === 547) {
    return res.status(400).json({ message: 'This record is linked to other data and cannot be changed or deleted.' });
  }

  const status = err.status || 500;
  return res.status(status).json({ message: err.message || 'Internal server error' });
}

function notFoundHandler(req, res) {
  res.status(404).json({ message: `Route not found: ${req.method} ${req.originalUrl}` });
}

/** Wraps an async route handler so rejected promises reach errorHandler. */
const asyncHandler = (fn) => (req, res, next) => Promise.resolve(fn(req, res, next)).catch(next);

/** Throws a 400 with the given message when any of the listed body fields is empty. */
function requireFields(body, fields) {
  const missing = fields.filter((f) => body[f] === undefined || body[f] === null || String(body[f]).trim() === '');
  if (missing.length) {
    throw Object.assign(new Error(`Required: ${missing.join(', ')}`), { status: 400 });
  }
}

module.exports = { errorHandler, notFoundHandler, asyncHandler, requireFields };
