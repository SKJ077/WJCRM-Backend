const nodemailer = require('nodemailer');
const config = require('../config/config');

let transporter = null;

function getTransporter() {
  if (!config.smtp.host || !config.smtp.user) return null;
  if (!transporter) {
    transporter = nodemailer.createTransport({
      host: config.smtp.host,
      port: config.smtp.port,
      secure: config.smtp.secure,
      auth: { user: config.smtp.user, pass: config.smtp.password },
    });
  }
  return transporter;
}

/**
 * Sends the forgot-password OTP email. If SMTP has not been configured
 * yet, the OTP is logged to the console instead of throwing, so the
 * flow can still be tested in development.
 */
async function sendOtpEmail(toEmail, otp, userName) {
  const subject = 'Your One-Time Password (OTP) - WJCRM';
  const html = `
    <p>Hello ${userName || ''},</p>
    <p>Your One-Time Password (OTP) to reset your WJCRM password is:</p>
    <h2 style="letter-spacing:4px;">${otp}</h2>
    <p>This OTP is valid for ${config.otp.expiryMinutes} minutes. If you did not request this,
       please ignore this email.</p>
  `;

  const t = getTransporter();
  if (!t) {
    // eslint-disable-next-line no-console
    console.warn(`[mailer] SMTP not configured. OTP for ${toEmail}: ${otp}`);
    return { simulated: true };
  }
  return t.sendMail({ from: config.smtp.from, to: toEmail, subject, html });
}

module.exports = { sendOtpEmail };
