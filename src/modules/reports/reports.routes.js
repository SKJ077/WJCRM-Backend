const router = require('express').Router();
const c = require('./reports.controller');
const { authenticate } = require('../../middleware/auth.middleware');
const { requireValidLicense } = require('../../middleware/license.middleware');
const { asyncHandler: h } = require('../../middleware/errorHandler');

router.use(authenticate, requireValidLicense);

router.get('/stock', h(c.stock));
router.get('/dashboard', h(c.dashboard));
router.get('/dashboard-daily', h(c.dashboardDaily));

module.exports = router;
