const router = require('express').Router();
const config = require('../../config/config');
const wa = require('./whatsapp.service');
const { authenticate } = require('../../middleware/auth.middleware');
const { requireValidLicense } = require('../../middleware/license.middleware');
const { asyncHandler: h, requireFields } = require('../../middleware/errorHandler');

router.use(authenticate, requireValidLicense);

/** GET /api/whatsapp/status -> { configured, mode } (the dialog shows "Send PDF" only when configured). */
router.get('/status', (req, res) => {
  res.json({ configured: wa.isConfigured(), mode: config.whatsapp.templateName ? 'template' : 'document' });
});

/**
 * POST /api/whatsapp/send-pdf
 * { to, fileName, pdfBase64, caption, customerName, docTitle, docNum, amount, companyName }
 * The PDF is built in the browser (same one as Download PDF) and sent here as base64.
 */
router.post(
  '/send-pdf',
  h(async (req, res) => {
    requireFields(req.body, ['to', 'fileName', 'pdfBase64']);
    const b = req.body;
    const fileName = String(b.fileName).replace(/[^\w.-]/g, '_').slice(0, 80);
    if (!/\.pdf$/i.test(fileName)) throw Object.assign(new Error('Only PDF files can be sent.'), { status: 400 });
    const buffer = Buffer.from(String(b.pdfBase64), 'base64');
    if (buffer.length < 100 || buffer.subarray(0, 4).toString() !== '%PDF') {
      throw Object.assign(new Error('The file is not a valid PDF.'), { status: 400 });
    }
    // The JSON body limit is 5 MB, so the base64 PDF itself stays under ~3.5 MB.
    if (buffer.length > 3.5 * 1024 * 1024) throw Object.assign(new Error('PDF is larger than 3.5 MB - use a smaller company logo.'), { status: 400 });

    const result = await wa.sendPdf({
      to: b.to,
      buffer,
      fileName,
      caption: b.caption,
      vars: { customerName: b.customerName, docTitle: b.docTitle, docNum: b.docNum, amount: b.amount, companyName: b.companyName },
    });
    // eslint-disable-next-line no-console
    console.log(`[whatsapp] ${req.user.userCode} sent ${fileName} to ${result.to} (${result.mode}) id=${result.messageId}`);
    res.json(result);
  })
);

module.exports = router;
