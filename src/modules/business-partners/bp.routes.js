const router = require('express').Router();
const c = require('./bp.controller');
const { authenticate } = require('../../middleware/auth.middleware');
const { requireValidLicense } = require('../../middleware/license.middleware');
const { asyncHandler: h } = require('../../middleware/errorHandler');

router.use(authenticate, requireValidLicense);

router.get('/', h(c.list));
router.get('/next-code', h(c.nextCode));

router.post('/', h(c.create));
router.put('/:code', h(c.update));
router.delete('/:code', h(c.remove));

module.exports = router;
