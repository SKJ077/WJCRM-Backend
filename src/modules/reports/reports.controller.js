const { exec, execList } = require('../../config/db');

/** GET /api/reports/stock?search=&whsCode=&hideZero=1 */
async function stock(req, res) {
  res.json(
    await execList('WJCRM_SP_Stock_Report', {
      Search: req.query.search || '',
      WhsCode: req.query.whsCode || '',
      HideZero: req.query.hideZero === '1',
    })
  );
}

/** GET /api/reports/dashboard?month=2026-10-01 */
async function dashboard(req, res) {
  const [totals, topSales, topPurchase, trend, lowStock] = await exec('WJCRM_SP_Dashboard', {
    AnyDateInMonth: req.query.month ? String(req.query.month).slice(0, 10) : null,
  });
  res.json({ totals: totals[0], topSales, topPurchase, trend, lowStock });
}

/** GET /api/reports/dashboard-daily?month=2026-11-01 -> Daily Sales Order details for the dashboard */
async function dashboardDaily(req, res) {
  const [totals, days, items, openSheets] = await exec('WJCRM_SP_Dashboard_Daily', {
    AnyDateInMonth: req.query.month ? String(req.query.month).slice(0, 10) : null,
  });
  res.json({ totals: totals[0], days, items, openSheets });
}

module.exports = { stock, dashboard, dashboardDaily };
