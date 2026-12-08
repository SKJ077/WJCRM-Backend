const router = require('express').Router();
const c = require('./auth.controller');
const { authenticate } = require('../../middleware/auth.middleware');
const { asyncHandler: h } = require('../../middleware/errorHandler');

router.post('/login', h(c.login));
router.post('/forgot-password/request-otp', h(c.requestOtp));
router.post('/forgot-password/verify-otp', h(c.verifyOtp));
router.post('/forgot-password/reset', h(c.resetPassword));

router.post('/logout', authenticate, h(c.logout));
router.get('/me', authenticate, h(c.me));
router.get('/appearance', authenticate, h(c.getAppearance));
router.put('/appearance', authenticate, h(c.saveAppearance));

module.exports = router;
