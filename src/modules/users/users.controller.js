const bcrypt = require('bcryptjs');
const { execList, execOne } = require('../../config/db');
const { requireFields } = require('../../middleware/errorHandler');

/** GET /api/users?search= */
async function list(req, res) {
  res.json(await execList('WJCRM_SP_User_List', { Search: req.query.search || '' }));
}

async function save(req, res, userId) {
  requireFields(req.body, ['userCode', 'userName']);
  const b = req.body;
  if (!userId && !b.password) throw Object.assign(new Error('Password is required for a new user'), { status: 400 });
  if (b.password && b.password.length < 6) {
    throw Object.assign(new Error('Password must be at least 6 characters'), { status: 400 });
  }
  const row = await execOne('WJCRM_SP_User_Save', {
    UserId: userId,
    UserCode: b.userCode.trim(),
    UserName: b.userName.trim(),
    Email: b.email || null,
    Mobile: b.mobile || null,
    PasswordHash: b.password ? await bcrypt.hash(b.password, 10) : null,
    IsAdmin: b.isAdmin === 'Y' ? 'Y' : 'N',
    Active: b.active === 'N' ? 'N' : 'Y',
    ActionBy: req.user.userCode,
  });
  res.status(userId ? 200 : 201).json(row);
}

/** POST /api/users */
const create = (req, res) => save(req, res, 0);
/** PUT /api/users/:id  (password optional - empty keeps the current one) */
const update = (req, res) => save(req, res, parseInt(req.params.id, 10));

module.exports = { list, create, update };
