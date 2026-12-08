const crypto = require('crypto');
const bcrypt = require('bcryptjs');
const jwt = require('jsonwebtoken');
const config = require('../../config/config');
const { exec, execOne } = require('../../config/db');
const { sendOtpEmail } = require('../../utils/mailer');
const { requireFields } = require('../../middleware/errorHandler');

const httpError = (status, message) => Object.assign(new Error(message), { status });

function toUser(u) {
  return {
    userId: u.userId,
    userCode: u.userCode,
    userName: u.userName,
    email: u.email,
    mobile: u.mobile,
    isAdmin: u.isAdmin === 'Y',
  };
}

/** POST /api/auth/login  { userCode, password } */
async function login(req, res) {
  requireFields(req.body, ['userCode', 'password']);
  const { userCode, password } = req.body;

  const user = await execOne('WJCRM_SP_Auth_GetUser', { UserCode: userCode.trim() });
  if (!user || !(await bcrypt.compare(password, user.passwordHash))) {
    throw httpError(401, 'Invalid Login ID or password');
  }
  if (user.active !== 'Y') throw httpError(403, 'This user account is inactive');

  const sessionId = crypto.randomUUID();
  await exec('WJCRM_SP_Session_Start', {
    SessionId: sessionId,
    UserId: user.userId,
    UserCode: user.userCode,
    IPAddress: req.ip || '',
    UserAgent: (req.headers['user-agent'] || '').slice(0, 300),
  });

  const payload = {
    userId: user.userId,
    userCode: user.userCode,
    userName: user.userName,
    isAdmin: user.isAdmin === 'Y',
    sessionId,
  };
  const token = jwt.sign(payload, config.jwt.secret, { expiresIn: config.jwt.expiresIn });
  res.json({ token, user: toUser(user) });
}

const LOGOUT_REASONS = ['Logout', 'Idle', 'Expired'];

/** POST /api/auth/logout  { reason?: 'Logout' | 'Idle' | 'Expired' } */
async function logout(req, res) {
  const reason = LOGOUT_REASONS.includes(req.body && req.body.reason) ? req.body.reason : 'Logout';
  await exec('WJCRM_SP_Session_End', { SessionId: req.user.sessionId, Reason: reason });
  res.json({ message: 'Logged out' });
}

/** GET /api/auth/me */
async function me(req, res) {
  const user = await execOne('WJCRM_SP_Auth_GetUser', { UserId: req.user.userId });
  if (!user) throw httpError(404, 'User not found');
  res.json(toUser(user));
}

/** GET /api/auth/appearance - the signed-in user's saved theme / colours / text size (or null). */
async function getAppearance(req, res) {
  const row = await execOne('WJCRM_SP_User_GetAppearance', { UserId: req.user.userId });
  res.json(parseAppearance(row && row.appearance));
}

/** PUT /api/auth/appearance  { mode, accent, ... }  (an empty body resets to the defaults) */
async function saveAppearance(req, res) {
  const body = req.body && Object.keys(req.body).length ? JSON.stringify(req.body) : null;
  if (body && body.length > 4000) throw httpError(400, 'Appearance settings are too large');
  const row = await execOne('WJCRM_SP_User_SaveAppearance', { UserId: req.user.userId, Appearance: body });
  res.json(parseAppearance(row && row.appearance));
}

function parseAppearance(raw) {
  try {
    return raw ? JSON.parse(raw) : null;
  } catch (err) {
    return null;
  }
}

/** POST /api/auth/forgot-password/request-otp  { userCode, email } */
async function requestOtp(req, res) {
  requireFields(req.body, ['userCode', 'email']);
  const otp = crypto.randomInt(0, 10 ** config.otp.length).toString().padStart(config.otp.length, '0');
  const row = await execOne('WJCRM_SP_Otp_Create', {
    UserCode: req.body.userCode.trim(),
    Email: req.body.email.trim(),
    OTP: otp,
    ExpiryMinutes: config.otp.expiryMinutes,
  });
  await sendOtpEmail(req.body.email.trim(), otp, row && row.userName);
  res.json({ message: `OTP sent to ${req.body.email.trim()}. It is valid for ${config.otp.expiryMinutes} minutes.` });
}

/** POST /api/auth/forgot-password/verify-otp  { userCode, otp } */
async function verifyOtp(req, res) {
  requireFields(req.body, ['userCode', 'otp']);
  const row = await execOne('WJCRM_SP_Otp_Verify', { UserCode: req.body.userCode.trim(), OTP: String(req.body.otp).trim() });
  // Short-lived token that only unlocks the "New Password" step.
  const resetToken = jwt.sign({ otpId: row.otpId, purpose: 'reset-password' }, config.jwt.secret, { expiresIn: '15m' });
  res.json({ resetToken, message: 'OTP verified. Please enter your new password.' });
}

/** POST /api/auth/forgot-password/reset  { resetToken, newPassword, confirmPassword } */
async function resetPassword(req, res) {
  requireFields(req.body, ['resetToken', 'newPassword', 'confirmPassword']);
  const { resetToken, newPassword, confirmPassword } = req.body;
  if (newPassword !== confirmPassword) throw httpError(400, 'New Password and Confirm Password do not match');
  if (newPassword.length < 6) throw httpError(400, 'Password must be at least 6 characters');

  let payload;
  try {
    payload = jwt.verify(resetToken, config.jwt.secret);
  } catch (err) {
    throw httpError(400, 'Reset session expired. Please request a new OTP.');
  }
  if (payload.purpose !== 'reset-password') throw httpError(400, 'Invalid reset request');

  const hash = await bcrypt.hash(newPassword, 10);
  await exec('WJCRM_SP_Auth_ResetPassword', { OtpId: payload.otpId, PasswordHash: hash });
  res.json({ message: 'Password has been reset successfully. Please log in.' });
}

module.exports = { login, logout, me, getAppearance, saveAppearance, requestOtp, verifyOtp, resetPassword };
