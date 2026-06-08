const initSqlJs = require('sql.js');
const fs = require('fs');
const path = require('path');

const DB_PATH = path.join(__dirname, '..', 'electricity.db');
let sqlDb = null;
let db = null;

function save() {
  const data = sqlDb.export();
  fs.writeFileSync(DB_PATH, Buffer.from(data));
}

const dbModule = {
  exec(sql) {
    sqlDb.exec(sql);
    save();
  },
  all(sql, params = []) {
    const stmt = sqlDb.prepare(sql);
    if (params.length > 0) stmt.bind(params);
    const results = [];
    while (stmt.step()) {
      results.push(stmt.getAsObject());
    }
    stmt.free();
    return results;
  },
  get(sql, params = []) {
    const stmt = sqlDb.prepare(sql);
    if (params.length > 0) stmt.bind(params);
    let result = undefined;
    if (stmt.step()) {
      result = stmt.getAsObject();
    }
    stmt.free();
    return result;
  },
  run(sql, params = []) {
    if (params.length > 0) {
      const stmt = sqlDb.prepare(sql);
      stmt.bind(params);
      stmt.step();
      stmt.free();
    } else {
      sqlDb.run(sql);
    }
    save();
  },
  insert(sql, params = []) {
    const stmt = sqlDb.prepare(sql);
    stmt.bind(params);
    stmt.step();
    stmt.free();
    save();
    const row = sqlDb.exec("SELECT last_insert_rowid() as id");
    return row[0]?.values[0][0];
  }
};

async function initDatabase() {
  const SQL = await initSqlJs();
  if (fs.existsSync(DB_PATH)) {
    const fileBuffer = fs.readFileSync(DB_PATH);
    sqlDb = new SQL.Database(fileBuffer);
  } else {
    sqlDb = new SQL.Database();
  }
  dbModule.exec(`
    CREATE TABLE IF NOT EXISTS users (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      name TEXT NOT NULL,
      phone TEXT UNIQUE NOT NULL,
      role TEXT NOT NULL CHECK(role IN ('admin','collector')),
      password TEXT NOT NULL,
      zone TEXT,
      created_at TEXT DEFAULT (datetime('now','localtime'))
    );
    CREATE TABLE IF NOT EXISTS subscribers (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      name TEXT NOT NULL,
      address TEXT,
      zone TEXT,
      ampere REAL,
      monthly_rate REAL,
      collector_id INTEGER REFERENCES users(id),
      is_active INTEGER DEFAULT 1,
      created_at TEXT DEFAULT (datetime('now','localtime'))
    );
    CREATE TABLE IF NOT EXISTS readings (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      subscriber_id INTEGER REFERENCES subscribers(id),
      collector_id INTEGER REFERENCES users(id),
      old_reading REAL,
      new_reading REAL,
      consumption REAL,
      amount_due REAL,
      month INTEGER,
      year INTEGER,
      date TEXT,
      photo_uri TEXT,
      created_at TEXT DEFAULT (datetime('now','localtime'))
    );
    CREATE TABLE IF NOT EXISTS invoices (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      reading_id INTEGER REFERENCES readings(id),
      subscriber_id INTEGER REFERENCES subscribers(id),
      total REAL,
      paid REAL DEFAULT 0,
      remaining REAL,
      status TEXT CHECK(status IN ('paid','partial','debt')),
      created_at TEXT DEFAULT (datetime('now','localtime'))
    );
    CREATE TABLE IF NOT EXISTS debts (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      subscriber_id INTEGER REFERENCES subscribers(id),
      amount REAL,
      settled INTEGER DEFAULT 0,
      original_month INTEGER NOT NULL,
      original_year INTEGER NOT NULL,
      parent_debt_id INTEGER REFERENCES debts(id),
      created_at TEXT DEFAULT (datetime('now','localtime'))
    );
  `);

  try { dbModule.run('ALTER TABLE users ADD COLUMN zone TEXT'); } catch(e) {}
  try { dbModule.exec(`
    CREATE TABLE IF NOT EXISTS zones (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      name TEXT NOT NULL UNIQUE
    );
  `); } catch(e) {}
  try { dbModule.run('ALTER TABLE users ADD COLUMN zone_id INTEGER REFERENCES zones(id)'); } catch(e) {}
  try { dbModule.run('ALTER TABLE subscribers ADD COLUMN zone_id INTEGER REFERENCES zones(id)'); } catch(e) {}
  // Migrate existing zone text values to zone_id (handles NULL and 0 values)
  try {
    const zones = dbModule.all('SELECT DISTINCT zone FROM users WHERE zone IS NOT NULL AND (zone_id IS NULL OR zone_id = 0)');
    for (const z of zones) {
      let zoneRow = dbModule.get('SELECT id FROM zones WHERE name = ?', [z.zone]);
      if (!zoneRow) {
        const id = dbModule.insert('INSERT INTO zones (name) VALUES (?)', [z.zone]);
        dbModule.run('UPDATE users SET zone_id = ? WHERE zone = ? AND (zone_id IS NULL OR zone_id = 0)', [id, z.zone]);
      } else {
        dbModule.run('UPDATE users SET zone_id = ? WHERE zone = ? AND (zone_id IS NULL OR zone_id = 0)', [zoneRow.id, z.zone]);
      }
    }
    const subZones = dbModule.all('SELECT DISTINCT zone FROM subscribers WHERE zone IS NOT NULL AND (zone_id IS NULL OR zone_id = 0)');
    for (const z of subZones) {
      let zoneRow = dbModule.get('SELECT id FROM zones WHERE name = ?', [z.zone]);
      if (!zoneRow) {
        const id = dbModule.insert('INSERT INTO zones (name) VALUES (?)', [z.zone]);
        dbModule.run('UPDATE subscribers SET zone_id = ? WHERE zone = ? AND (zone_id IS NULL OR zone_id = 0)', [id, z.zone]);
      } else {
        dbModule.run('UPDATE subscribers SET zone_id = ? WHERE zone = ? AND (zone_id IS NULL OR zone_id = 0)', [zoneRow.id, z.zone]);
      }
    }
  } catch(e) {}
  try { dbModule.run('ALTER TABLE debts ADD COLUMN original_month INTEGER'); } catch(e) {}
  try { dbModule.run('ALTER TABLE debts ADD COLUMN original_year INTEGER'); } catch(e) {}
  try { dbModule.run('ALTER TABLE debts ADD COLUMN parent_debt_id INTEGER REFERENCES debts(id)'); } catch(e) {}
  try { dbModule.run("ALTER TABLE subscribers ADD COLUMN neighborhood TEXT DEFAULT ''"); } catch(e) {}
  try { dbModule.run("ALTER TABLE subscribers ADD COLUMN initial_reading REAL DEFAULT 0"); } catch(e) {}
  try { dbModule.run("ALTER TABLE readings ADD COLUMN photo_uri TEXT"); } catch(e) {}
  try { dbModule.run(`
    CREATE TABLE IF NOT EXISTS discounts (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      subscriber_id INTEGER REFERENCES subscribers(id),
      invoice_id INTEGER REFERENCES invoices(id),
      amount REAL,
      reason TEXT,
      month INTEGER,
      year INTEGER,
      created_by INTEGER REFERENCES users(id),
      created_at TEXT DEFAULT (datetime('now','localtime'))
    )
  `); } catch(e) {}

  try { dbModule.run(`
    CREATE TABLE IF NOT EXISTS pricing (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      zone TEXT NOT NULL,
      ampere TEXT NOT NULL,
      monthly_rate REAL NOT NULL,
      kwh_rate REAL DEFAULT 0,
      updated_at TEXT DEFAULT (datetime('now','localtime'))
    )
  `); } catch(e) {}
  try { dbModule.run('CREATE UNIQUE INDEX IF NOT EXISTS idx_pricing_zone_ampere ON pricing(zone, ampere)'); } catch(e) {}

  try { dbModule.run(`
    CREATE TABLE IF NOT EXISTS fuel_entries (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      zone TEXT NOT NULL,
      liters REAL NOT NULL,
      price_per_liter REAL NOT NULL,
      total_cost REAL,
      date TEXT,
      notes TEXT,
      created_at TEXT DEFAULT (datetime('now','localtime'))
    )
  `); } catch(e) {}
  try { dbModule.run(`
    CREATE TABLE IF NOT EXISTS oil_changes (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      zone TEXT NOT NULL,
      cost REAL NOT NULL,
      date TEXT,
      notes TEXT,
      created_at TEXT DEFAULT (datetime('now','localtime'))
    )
  `); } catch(e) {}
  try { dbModule.run(`
    CREATE TABLE IF NOT EXISTS expense_settings (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      zone TEXT NOT NULL UNIQUE,
      fuel_price_per_liter REAL DEFAULT 0,
      updated_at TEXT DEFAULT (datetime('now','localtime'))
    )
  `); } catch(e) {}
  try { dbModule.run('INSERT OR IGNORE INTO expense_settings (zone, fuel_price_per_liter) VALUES (\'الباروك\', 0)'); } catch(e) {}
  try { dbModule.run('INSERT OR IGNORE INTO expense_settings (zone, fuel_price_per_liter) VALUES (\'بيصور\', 0)'); } catch(e) {}

  const defaultPricing = [
    { ampere: '1A', monthly_rate: 5.00 },
    { ampere: '2A', monthly_rate: 8.00 },
    { ampere: '3A', monthly_rate: 12.00 },
    { ampere: '5A', monthly_rate: 20.00 },
    { ampere: '10A', monthly_rate: 35.00 },
  ];
  for (const zone of ['الباروك', 'بيصور']) {
    for (const price of defaultPricing) {
      dbModule.run('INSERT OR IGNORE INTO pricing (zone, ampere, monthly_rate, kwh_rate) VALUES (?, ?, ?, 0)', [zone, price.ampere, price.monthly_rate]);
    }
  }

  return dbModule;
}

function getDb() {
  return dbModule;
}

module.exports = { getDb, initDatabase };
