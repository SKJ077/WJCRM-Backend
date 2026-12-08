const router = require('express').Router();
const c = require('./company.controller');
const { authenticate, requireAdmin } = require('../../middleware/auth.middleware');
const { asyncHandler: h } = require('../../middleware/errorHandler');

router.get('/public', h(c.getPublic));
router.get('/current', authenticate, h(c.getCurrent));

router.use(authenticate, requireAdmin);
router.get('/', h(c.list));
router.post('/', h(c.create));
router.put('/:id', h(c.update));
router.delete('/:id', h(c.remove));

module.exports = router;
