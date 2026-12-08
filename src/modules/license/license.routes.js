const router = require('express').Router();
const c = require('./license.controller');
const { authenticate, requireAdmin } = require('../../middleware/auth.middleware');
const { asyncHandler: h } = require('../../middleware/errorHandler');

router.use(authenticate);
router.get('/current', h(c.current));

router.get('/', requireAdmin, h(c.list));
router.post('/', requireAdmin, h(c.create));
router.put('/:id', requireAdmin, h(c.update));

module.exports = router;
