const { exec, execList, execOne } = require('../../config/db');
const { requireFields } = require('../../middleware/errorHandler');

const yn = (v, def = 'Y') => (v === undefined || v === null ? def : v === 'Y' || v === true ? 'Y' : 'N');

/**
 * GET /api/items?search=&activeOnly=1&for=S|P  (includes TotalStock and LastPOPrice)
 * for=S -> Sales Items + Service items, for=P -> Purchase Items + Service items.
 */
async function list(req, res) {
  const f = String(req.query.for || '').toUpperCase();
  res.json(
    await execList('WJCRM_SP_Item_List', {
      Search: req.query.search || '', ActiveOnly: req.query.activeOnly === '1', For: f === 'S' || f === 'P' ? f : '',
    })
  );
}

/** GET /api/items/:code  -> header + warehouse lines */
async function getOne(req, res) {
  const [header, lines] = await exec('WJCRM_SP_Item_Get', { ItemCode: req.params.code });
  if (!header || !header[0]) return res.status(404).json({ message: 'Item not found' });
  return res.json({ ...header[0], warehouses: lines || [] });
}

/** GET /api/items/:code/stock  -> on hand per active warehouse (used by PO / SO lines) */
async function stock(req, res) {
  res.json(await execList('WJCRM_SP_Item_StockByWhs', { ItemCode: req.params.code }));
}

async function save(req, res, isNew) {
  requireFields(req.body, ['itemCode', 'itemName']);
  const b = req.body;
  const whsLines = (b.warehouses || [])
    .filter((w) => w && w.whsCode)
    .map((w) => ({ whsCode: w.whsCode, stock: Number(w.stock) || 0 }));
  const row = await execOne('WJCRM_SP_Item_Save', {
    IsNew: isNew,
    ItemCode: (isNew ? b.itemCode : req.params.code).trim(),
    ItemName: b.itemName.trim(),
    UOM: b.uom || null,
    Active: b.active === 'N' ? 'N' : 'Y',
    WhsLines: JSON.stringify(whsLines),
    ActionBy: req.user.userCode,
    // Sales / Purchase / Inventory item - none ticked = Service item.
    SellItem: yn(b.sellItem),
    PrchseItem: yn(b.prchseItem),
    InvntItem: yn(b.invntItem),
  });
  res.status(isNew ? 201 : 200).json(row);
}

const create = (req, res) => save(req, res, true);
const update = (req, res) => save(req, res, false);

async function remove(req, res) {
  await exec('WJCRM_SP_Item_Delete', { ItemCode: req.params.code });
  res.json({ message: 'Item deleted' });
}

module.exports = { list, getOne, stock, create, update, remove };
