/**
 * Manual database deployment: creates the DB (if missing), runs every
 * /database/*.sql script (tables + stored procedures) and seeds first-run data.
 *
 * Usage:  npm run db:migrate
 * (The same thing also runs automatically on server start when DB_AUTO_MIGRATE=true.)
 */
const { migrate } = require('../src/database/migrate');
const { closePool } = require('../src/config/db');

migrate()
  .then(async () => {
    await closePool();
    process.exit(0);
  })
  .catch(async (err) => {
    // eslint-disable-next-line no-console
    console.error('[migrate] Failed:', err.message);
    await closePool();
    process.exit(1);
  });
