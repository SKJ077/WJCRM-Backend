const express = require('express');
const cors = require('cors');
const config = require('./config/config');
const { errorHandler, notFoundHandler } = require('./middleware/errorHandler');
const path = require('path');
const authRoutes = require('./modules/auth/auth.routes');
const userRoutes = require('./modules/users/users.routes');
const companyRoutes = require('./modules/company/company.routes');
const licenseRoutes = require('./modules/license/license.routes');
const warehouseRoutes = require('./modules/warehouses/warehouses.routes');
const itemRoutes = require('./modules/items/items.routes');
const accountRoutes = require('./modules/accounts/accounts.routes');
const bpRoutes = require('./modules/business-partners/bp.routes');
const poRoutes = require('./modules/purchase-orders/po.routes');
const piRoutes = require('./modules/purchase-invoices/pi.routes');
const jeRoutes = require('./modules/journal-entries/je.routes');
const soRoutes = require('./modules/sales-orders/so.routes');
const quotationRoutes = require('./modules/quotations/qt.routes');
const dailySalesRoutes = require('./modules/daily-sales-orders/dso.routes');
const invoiceRoutes = require('./modules/sales-invoices/inv.routes');
const whatsappRoutes = require('./modules/whatsapp/whatsapp.routes');
const reportRoutes = require('./modules/reports/reports.routes');

const app = express();

app.use(cors({ origin: config.app.clientBaseUrl.split(',').map((s) => s.trim()), credentials: true }));
// Company logos are sent as base64, so allow a slightly larger body.
app.use(express.json({ limit: '5mb' }));
app.use(express.urlencoded({ extended: true }));

app.get('/api/health', (req, res) => res.json({ status: 'ok', app: 'WJCRM', env: config.app.env }));


const frontendPath = path.join(
  __dirname,
  '..',
  'Host',
  'Build_V1'
);

app.use(express.static(frontendPath));
app.use(express.static(frontendPath, {
  index: false,
  setHeaders: (res, filePath) => {
    if (filePath.endsWith('index.html')) {
      res.setHeader('Cache-Control', 'no-cache');
    }
  }
}));

app.get('*', (req, res, next) => {
  if (req.path.startsWith('/api/') || req.path.startsWith('/uploads/') || path.extname(req.path)) {
    return next(); // falls through to notFoundHandler -> real 404
  }
  res.setHeader('Cache-Control', 'no-cache');
  res.sendFile(path.join(frontendPath, 'index.html'));
});


// Administration (not license-gated so an admin can always log in and renew)
app.use('/api/auth', authRoutes);
app.use('/api/users', userRoutes);
app.use('/api/company', companyRoutes);
app.use('/api/license', licenseRoutes);

// Masters
app.use('/api/warehouses', warehouseRoutes);
app.use('/api/items', itemRoutes);
app.use('/api/accounts', accountRoutes);
app.use('/api/business-partners', bpRoutes);

// Transactions & reports
app.use('/api/purchase-orders', poRoutes);
app.use('/api/purchase-invoices', piRoutes);
app.use('/api/journal-entries', jeRoutes);
app.use('/api/quotations', quotationRoutes);
app.use('/api/daily-sales-orders', dailySalesRoutes);
app.use('/api/sales-orders', soRoutes);
app.use('/api/sales-invoices', invoiceRoutes);
app.use('/api/reports', reportRoutes);
app.use('/api/whatsapp', whatsappRoutes);

app.use(notFoundHandler);
app.use(errorHandler);

module.exports = app;
