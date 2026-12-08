const http = require('http');
const app = require('./src/app');
const config = require('./src/config/config');
const { getPool } = require('./src/config/db');
const { migrate } = require('./src/database/migrate');
const cors = require('cors');
app.use(cors());
const server = http.createServer(app);

async function start() {
  try {
    if (config.db.autoMigrate) {
      // Creates the DB if missing and (re)deploys all tables + stored procedures.
      await migrate();
    } else {
      await getPool();
    }
    // eslint-disable-next-line no-console
    console.log('[db] Connected to MSSQL:', config.db.server, '/', config.db.database);
  } catch (err) {
    // eslint-disable-next-line no-console
    console.error('[db] Database setup failed. Check .env (DB_SERVER / DB_USER / DB_PASSWORD).');
    console.error(err.message);
  }
  //////------git
const PORT = process.env.PORT || 4101;
app.listen(Number(PORT), "0.0.0.0", () => {
    console.log(`Server running on port ${PORT}`);
});  
//----lOcal
  // server.listen(config.app.port, () => {
  //   // eslint-disable-next-line no-console
  //   console.log(`[server] WJCRM backend listening on port ${config.app.port}`);
  // });
}

start();



