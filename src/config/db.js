const sql = require('mssql');
const config = require('./config');

/** @type {sql.ConnectionPool | null} */
let pool = null;
let poolConnectPromise = null;

function buildSqlConfig(database = config.db.database) {
  return {
    server: config.db.server,
    port: config.db.instanceName ? undefined : config.db.port,
    database,
    user: config.db.user,
    password: config.db.password,
    options: {
      ...config.db.options,
      instanceName: config.db.instanceName,
      // GETDATE() returns the DB server's local time - read it back as local
      // time too, otherwise every timestamp shifts by the UTC offset.
      useUTC: false,
    },
    pool: config.db.pool,
    requestTimeout: 60000,
  };
}

/** Returns a shared, lazily-initialised MSSQL connection pool for the app database. */
async function getPool() {
  if (pool && pool.connected) return pool;
  if (!poolConnectPromise) {
    pool = new sql.ConnectionPool(buildSqlConfig());
    pool.on('error', (err) => {
      // eslint-disable-next-line no-console
      console.error('[mssql] pool error:', err.message);
    });
    poolConnectPromise = pool.connect().catch((err) => {
      poolConnectPromise = null;
      throw err;
    });
  }
  await poolConnectPromise;
  return pool;
}

function bindParams(request, params = {}) {
  for (const [key, val] of Object.entries(params)) {
    if (val && typeof val === 'object' && 'type' in val && 'value' in val) {
      request.input(key, val.type, val.value === undefined ? null : val.value);
    } else {
      request.input(key, val === undefined ? null : val);
    }
  }
  return request;
}

/** Converts SP column names to camelCase: DocEntry -> docEntry, UPIAmount -> upiAmount, GSTIN -> gstin. */
function camelKey(key) {
  const m = key.match(/^[A-Z]+/);
  if (!m) return key;
  const caps = m[0];
  if (caps.length === key.length) return key.toLowerCase();
  if (caps.length === 1) return caps.toLowerCase() + key.slice(1);
  return caps.slice(0, -1).toLowerCase() + key.slice(caps.length - 1);
}

const pad2 = (n) => String(n).padStart(2, '0');

/**
 * DATE columns (DocDate, ValidUntil...) come back as local midnight because of useUTC: false.
 * Serialised to JSON that becomes the previous day in UTC (e.g. 2026-11-01T18:30:00Z in IST),
 * so the screens showed - and re-saved - yesterday. Send them as plain 'yyyy-MM-dd' instead.
 */
function dateOnly(v) {
  if (!(v instanceof Date) || isNaN(v.getTime())) return v;
  return `${v.getFullYear()}-${pad2(v.getMonth() + 1)}-${pad2(v.getDate())}`;
}

function camelRows(rows = []) {
  const cols = rows.columns || {};
  const dateCols = new Set(Object.keys(cols).filter((k) => cols[k].type === sql.Date));
  return rows.map((row) => {
    const out = {};
    for (const [k, v] of Object.entries(row)) out[camelKey(k)] = dateCols.has(k) ? dateOnly(v) : v;
    return out;
  });
}

/**
 * Executes a stored procedure and returns every result set as camelCased rows.
 * @param {string} procName - e.g. 'WJCRM_SP_Item_List' (dbo. is added automatically)
 * @param {Record<string, any>} params - plain values or { type, value }
 * @returns {Promise<any[][]>}
 */
async function exec(procName, params = {}) {
  const p = await getPool();
  const result = await bindParams(p.request(), params).execute(`dbo.${procName}`);
  return (result.recordsets || []).map(camelRows);
}

/** First row of the first result set (or null). */
async function execOne(procName, params = {}) {
  const sets = await exec(procName, params);
  return (sets[0] && sets[0][0]) || null;
}

/** Rows of the first result set. */
async function execList(procName, params = {}) {
  const sets = await exec(procName, params);
  return sets[0] || [];
}

async function closePool() {
  if (pool) {
    await pool.close();
    pool = null;
    poolConnectPromise = null;
  }
}

module.exports = { sql, getPool, exec, execOne, execList, closePool, buildSqlConfig };
