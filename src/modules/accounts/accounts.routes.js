const router = require('express').Router();
const c = require('./accounts.controller');
const { authenticate } = require('../../middleware/auth.middleware');
const { requireValidLicense } = require('../../middleware/license.middleware');
const { asyncHandler: h } = require('../../middleware/errorHandler');

router.use(authenticate, requireValidLicense);

router.get('/', h(c.list));
router.get('/:code/ledger', h(c.ledger));
router.post('/', h(c.create));
router.put('/:code', h(c.update));
router.delete('/:code', h(c.remove));

module.exports = router;
