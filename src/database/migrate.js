/**
 * Auto-run database deployment.
 *
 * 1. Connects to [master] and creates the WJCRM database if it is missing.
 * 2. Runs every /database/NNN_*.sql file in name order, batch by batch
 *    (split on "GO" lines, exactly like SSMS / sqlcmd). The scripts are
 *    idempotent - tables are created only if missing and every stored
 *    procedure is dropped and re-created - so this is safe on every start
 *    and always deploys the latest SPs.
 * 3. First-run seed (only when empty): admin user, trial license,
 *    default company and a default warehouse.
 */
const fs = require('fs');
const path = require('path');
const bcrypt = require('bcryptjs');
const sql = require('mssql');
const config = require('../config/config');
const { buildSqlConfig, getPool, exec, execOne } = require('../config/db');

const SCRIPTS_DIR = path.join(__dirname, '..', '..', 'database');

function log(...args) {
  // eslint-disable-next-line no-console
  console.log('[migrate]', ...args);
}

async function ensureDatabase() {
  const master = new sql.ConnectionPool(buildSqlConfig('master'));
  await master.connect();
  try {
    const dbName = config.db.database;
    if (!/^[A-Za-z0-9_]+$/.test(dbName)) throw new Error(`Invalid DB_NAME "${dbName}"`);
    const exists = await master.request().input('n', sql.NVarChar, dbName).query('SELECT DB_ID(@n) AS id');
    if (exists.recordset[0].id === null) {
      log(`Creating database [${dbName}] ...`);
      await master.request().batch(`CREATE DATABASE [${dbName}]`);
    }
    const lvl = await master
      .request()
      .input('n', sql.NVarChar, dbName)
      .query('SELECT compatibility_level AS lvl FROM sys.databases WHERE name = @n');
    if (lvl.recordset[0].lvl < 130) {
      // OPENJSON (used by the document SPs) needs compatibility level 130 = SQL Server 2016+.
      log(`Raising [${dbName}] compatibility level to 130 (needed for OPENJSON)`);
      await master.request().batch(`ALTER DATABASE [${dbName}] SET COMPATIBILITY_LEVEL = 130`);
    }
  } finally {
    await master.close();
  }
}

function splitBatches(text) {
  return text
    .split(/^\s*GO\s*;?\s*$/gim)
    .map((b) => b.trim())
    .filter(Boolean);
}

async function runScripts() {
  const pool = await getPool();
  const files = fs
    .readdirSync(SCRIPTS_DIR)
    .filter((f) => /^\d+_.+\.sql$/i.test(f))
    .sort();
  for (const file of files) {
    const batches = splitBatches(fs.readFileSync(path.join(SCRIPTS_DIR, file), 'utf8'));
    for (const batch of batches) {
      try {
        await pool.request().batch(batch);
      } catch (err) {
        err.message = `${file}: ${err.message}`;
        throw err;
      }
    }
    log(`applied ${file} (${batches.length} batches)`);
  }
}

async function seed() {
  const s = config.seed;

  const pool = await getPool();
  const userCount = (await pool.request().query('SELECT COUNT(*) AS n FROM dbo.WJCRM_OUSR')).recordset[0].n;
  const licCount = (await pool.request().query('SELECT COUNT(*) AS n FROM dbo.WJCRM_OLIC')).recordset[0].n;
  const cmpCount = (await pool.request().query('SELECT COUNT(*) AS n FROM dbo.WJCRM_OCMP')).recordset[0].n;
  const whsCount = (await pool.request().query('SELECT COUNT(*) AS n FROM dbo.WJCRM_OWHS')).recordset[0].n;

  if (cmpCount === 0) {
    await exec('WJCRM_SP_Company_Save', {
      IsNew: true, CompanyId: s.companyId, CompanyName: s.companyName, ActionBy: 'SYSTEM',
    });
    log(`seeded company ${s.companyId}`);
  }

  if (licCount === 0) {
    const from = new Date();
    const to = new Date();
    to.setFullYear(to.getFullYear() + 1);
    await exec('WJCRM_SP_License_Save', {
      LicenseId: 0,
      LicenseKey: `WJCRM-TRIAL-${Date.now()}`,
      CompanyId: s.companyId,
      LicenseType: 'Trial',
      MaxUsers: { type: sql.Int, value: null },
      ValidFrom: { type: sql.Date, value: from },
      ValidTo: { type: sql.Date, value: to },
      Status: 'Active',
      ActionBy: 'SYSTEM',
    });
    log('seeded 1-year trial license');
  }

  if (userCount === 0) {
    const hash = await bcrypt.hash(s.password, 10);
    await exec('WJCRM_SP_User_Save', {
      UserId: 0, UserCode: s.userCode, UserName: s.name, Email: s.email, PasswordHash: hash,
      IsAdmin: 'Y', Active: 'Y', ActionBy: 'SYSTEM',
    });
    log(`seeded admin user  Login ID="${s.userCode}"  Password="${s.password}"  (change it after first login)`);
  }

  if (whsCount === 0) {
    await exec('WJCRM_SP_Whs_Save', { IsNew: true, WhsCode: 'WH01', WhsName: 'Main Warehouse', ActionBy: 'SYSTEM' });
    log('seeded warehouse WH01');
  }
}

async function migrate() {
  await ensureDatabase();
  await runScripts();
  await seed();
  const sp = await execOne('WJCRM_SP_License_Current');
  log(`done. License valid: ${sp ? sp.isValid : false}`);
}

module.exports = { migrate, splitBatches };
