const router = require('express').Router();
const c = require('./inv.controller');
const { authenticate, requireAdmin } = require('../../middleware/auth.middleware');
const { requireValidLicense } = require('../../middleware/license.middleware');
const { asyncHandler: h } = require('../../middleware/errorHandler');

router.use(authenticate, requireValidLicense);

router.get('/', h(c.list));
router.get('/next-num', h(c.nextNum));
router.get('/:id', h(c.getOne));
router.post('/', h(c.create));
router.put('/:id', requireAdmin, h(c.update));
router.post('/:id/cancel', requireAdmin, h(c.cancel));

module.exports = router;
