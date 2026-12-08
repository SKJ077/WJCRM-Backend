const config = require('../../config/config');

const httpError = (status, message) => Object.assign(new Error(message), { status });

function isConfigured() {
  const w = config.whatsapp;
  return !!(w.phoneNumberId && w.accessToken);
}

/** Digits with country code, as the Cloud API expects ("9876543210" -> "919876543210"). */
function normalizePhone(raw) {
  let d = String(raw || '').replace(/\D/g, '');
  if (d.length === 11 && d.startsWith('0')) d = d.slice(1);
  if (d.length === 10) d = config.whatsapp.defaultCountryCode + d;
  if (d.length < 11 || d.length > 15) throw httpError(400, 'Enter a valid mobile number (10 digits, or with country code).');
  return d;
}

function graphUrl(path) {
  const w = config.whatsapp;
  return `https://graph.facebook.com/${w.apiVersion}/${w.phoneNumberId}/${path}`;
}

/** Turns a Graph API error into a readable message (with the usual fixes for common codes). */
async function graphError(res) {
  let body = {};
  try {
    body = await res.json();
  } catch {
    // Non-JSON error body.
  }
  const e = body.error || {};
  const code = e.code;
  const detail = (e.error_data && e.error_data.details) || e.message || `HTTP ${res.status}`;
  let hint = '';
  if (code === 190 || res.status === 401) hint = ' - the WhatsApp access token is invalid or expired; update WHATSAPP_ACCESS_TOKEN.';
  else if (code === 131047) hint = ' - more than 24 hours since the customer last messaged you; set WHATSAPP_TEMPLATE_NAME to an approved document template.';
  else if (code === 132001) hint = ' - the template name / language does not match an approved template in WhatsApp Manager.';
  else if (code === 131030) hint = ' - this number is not in the allowed recipient list of your test WhatsApp number.';
  else if (code === 132000) hint = ' - WHATSAPP_TEMPLATE_BODY_PARAMS does not match the number of {{n}} variables in the template.';
  return httpError(502, `WhatsApp: ${detail}${hint}`);
}

/** Uploads the PDF to WhatsApp and returns its media id. */
async function uploadPdf(buffer, fileName) {
  const form = new FormData();
  form.append('messaging_product', 'whatsapp');
  form.append('type', 'application/pdf');
  form.append('file', new Blob([buffer], { type: 'application/pdf' }), fileName);
  const res = await fetch(graphUrl('media'), {
    method: 'POST',
    headers: { Authorization: `Bearer ${config.whatsapp.accessToken}` },
    body: form,
  });
  if (!res.ok) throw await graphError(res);
  const body = await res.json();
  return body.id;
}

/**
 * Sends a PDF to a customer / vendor as a WhatsApp document.
 * With WHATSAPP_TEMPLATE_NAME it uses that approved template (document header + body variables),
 * so it reaches anyone; without it, a plain document message (only within the 24-hour window).
 */
async function sendPdf({ to, buffer, fileName, caption, vars }) {
  if (!isConfigured()) {
    throw httpError(400, 'WhatsApp is not set up - add WHATSAPP_PHONE_NUMBER_ID and WHATSAPP_ACCESS_TOKEN to the backend .env.');
  }
  const phone = normalizePhone(to);
  const mediaId = await uploadPdf(buffer, fileName);
  const w = config.whatsapp;

  let message;
  if (w.templateName) {
    const values = [vars.customerName, vars.docTitle, vars.docNum, vars.amount, vars.companyName]
      .slice(0, Math.max(0, Math.min(5, w.templateBodyParams)))
      .map((v) => ({ type: 'text', text: String(v || '-').slice(0, 200) }));
    const components = [{ type: 'header', parameters: [{ type: 'document', document: { id: mediaId, filename: fileName } }] }];
    if (values.length) components.push({ type: 'body', parameters: values });
    message = { type: 'template', template: { name: w.templateName, language: { code: w.templateLang }, components } };
  } else {
    message = { type: 'document', document: { id: mediaId, filename: fileName, caption: String(caption || '').slice(0, 1000) } };
  }

  const res = await fetch(graphUrl('messages'), {
    method: 'POST',
    headers: { Authorization: `Bearer ${w.accessToken}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({ messaging_product: 'whatsapp', recipient_type: 'individual', to: phone, ...message }),
  });
  if (!res.ok) throw await graphError(res);
  const body = await res.json();
  return { to: phone, messageId: body.messages && body.messages[0] && body.messages[0].id, mode: w.templateName ? 'template' : 'document' };
}

module.exports = { isConfigured, normalizePhone, sendPdf };
