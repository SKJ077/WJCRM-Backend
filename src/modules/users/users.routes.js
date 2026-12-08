const router = require('express').Router();
const c = require('./users.controller');
const { authenticate, requireAdmin } = require('../../middleware/auth.middleware');
const { asyncHandler: h } = require('../../middleware/errorHandler');

router.use(authenticate, requireAdmin);

router.get('/', h(c.list));
router.post('/', h(c.create));
router.put('/:id', h(c.update));

module.exports = router;
