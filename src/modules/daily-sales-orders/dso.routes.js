const router = require('express').Router();
const c = require('./dso.controller');
const { authenticate } = require('../../middleware/auth.middleware');
const { requireValidLicense } = require('../../middleware/license.middleware');
const { asyncHandler: h } = require('../../middleware/errorHandler');

router.use(authenticate, requireValidLicense);

router.get('/', h(c.list));
router.get('/next-num', h(c.nextNum));
router.get('/:id/so-lines', h(c.soLines));
router.get('/:id', h(c.getOne));
router.post('/', h(c.create));
router.put('/:id', h(c.update));
// A Daily Sales Order posts nothing, so any user may cancel it.
router.post('/:id/cancel', h(c.cancel));

module.exports = router;
