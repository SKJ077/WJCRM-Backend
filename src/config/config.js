/**
 * Central application configuration.
 *
 * Values are read from environment variables (see .env.sample) so real
 * secrets never have to be committed to source control.
 */
const path = require('path');
require('dotenv').config();
    ///-----t
const config = {
  app: {
    port: parseInt(process.env.PORT || '4100', 10),
    env: process.env.NODE_ENV || 'development',
    clientBaseUrl: process.env.CLIENT_BASE_URL || 'http://localhost:4300',
  },

  jwt: {
    secret: process.env.JWT_SECRET || 'change-this-WJCRM-secret',
    expiresIn: process.env.JWT_EXPIRES_IN || '8h',
  },

  db: {
    server: process.env.DB_SERVER || 'localhost',
    instanceName: process.env.DB_INSTANCE || undefined,
    port: parseInt(process.env.DB_PORT || '1433', 10),
    database: process.env.DB_NAME || 'WJCRM',
    user: process.env.DB_USER || 'sa',
    password: process.env.DB_PASSWORD || '',
    autoMigrate: (process.env.DB_AUTO_MIGRATE || 'true') === 'true',
    options: {
      encrypt: (process.env.DB_ENCRYPT || 'false') === 'true',
      trustServerCertificate: (process.env.DB_TRUST_SERVER_CERTIFICATE || 'true') === 'true',
      enableArithAbort: true,
    },
    pool: { max: 10, min: 0, idleTimeoutMillis: 30000 },
  },

  smtp: {
    host: process.env.SMTP_HOST || '',
    port: parseInt(process.env.SMTP_PORT || '587', 10),
    secure: (process.env.SMTP_SECURE || 'false') === 'true',
    user: process.env.SMTP_USER || '',
    password: process.env.SMTP_PASSWORD || '',
    from: process.env.SMTP_FROM || 'WJCRM <no-reply@wjcrm.local>',
  },

  pdf: {
    // Authorised-signatory image (.png with transparent background works best) printed on every PDF.
    // Absolute path, or relative to the backend folder. Missing file = no signature, just the line.
    signaturePath: path.resolve(path.join(__dirname, '..', '..'), process.env.PDF_SIGNATURE_PATH || path.join('assets', 'signature.png')),
  },

  // WhatsApp Cloud API (Meta) - sends PO / Quotation / SO / Invoice PDFs as WhatsApp documents.
  // Only outgoing HTTPS calls to graph.facebook.com, so it works from an office PC too.
  whatsapp: {
    phoneNumberId: process.env.WHATSAPP_PHONE_NUMBER_ID || '',
    accessToken: process.env.WHATSAPP_ACCESS_TOKEN || '',
    apiVersion: process.env.WHATSAPP_API_VERSION || 'v21.0',
    // Approved template with a DOCUMENT header - needed to message customers who have not
    // written to you in the last 24 hours. Empty = plain document message (24-hour window only).
    templateName: process.env.WHATSAPP_TEMPLATE_NAME || '',
    templateLang: process.env.WHATSAPP_TEMPLATE_LANG || 'en',
    // How many {{n}} body variables the template has (0-5): customer, document, number, amount, company.
    templateBodyParams: parseInt(process.env.WHATSAPP_TEMPLATE_BODY_PARAMS || '5', 10),
    defaultCountryCode: process.env.WHATSAPP_DEFAULT_COUNTRY_CODE || '91',
  },

  otp: {
    length: parseInt(process.env.OTP_LENGTH || '6', 10),
    expiryMinutes: parseInt(process.env.OTP_EXPIRY_MINUTES || '10', 10),
  },

  seed: {
    userCode: process.env.SEED_ADMIN_USERCODE || 'admin',
    password: process.env.SEED_ADMIN_PASSWORD || 'Admin@123',
    name: process.env.SEED_ADMIN_NAME || 'System Administrator',
    email: process.env.SEED_ADMIN_EMAIL || null,
    companyId: process.env.SEED_COMPANY_ID || 'WJ001',
    companyName: process.env.SEED_COMPANY_NAME || 'WJ CRM',
  },
};

module.exports = config;
