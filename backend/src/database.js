const initSqlJs = require('sql.js');
const fs = require('fs');
const path = require('path');
const { canonicalAmpere, CANONICAL_SINGLE_PHASE, CANONICAL_THREE_PHASE } = require('./utils/ampere');
const { billingPeriod } = require('./utils/period');

// The path is overridable so tests can run against a throwaway database instead of live data.
const DB_PATH = process.env.ELECTRICITY_DB || path.join(__dirname, '..', 'electricity.db');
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
    const row = sqlDb.exec("SELECT last_insert_rowid() as id");
    const id = row[0]?.values[0][0];
    save();
    return id;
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
      -- The invoice this debt was raised from, when there was one. Without it a debt could only
      -- be tied to a period, and a debt that merely shared a month with an invoice was impossible
      -- to tell apart from that invoice's own remainder -- paying the invoice silently marked such
      -- a debt settled without collecting it.
      invoice_id INTEGER REFERENCES invoices(id),
      created_at TEXT DEFAULT (datetime('now','localtime'))
    );
    CREATE TABLE IF NOT EXISTS debt_settlements (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      debt_id INTEGER REFERENCES debts(id),
      subscriber_id INTEGER REFERENCES subscribers(id),
      amount REAL NOT NULL,
      settled_at TEXT DEFAULT (datetime('now','+3 hours')),
      collector_id INTEGER REFERENCES users(id),
      created_at TEXT DEFAULT (datetime('now','localtime'))
    );
    CREATE TABLE IF NOT EXISTS collector_balances (
      collector_id INTEGER PRIMARY KEY REFERENCES users(id),
      opening_balance REAL DEFAULT 0,
      updated_at TEXT DEFAULT (datetime('now','localtime'))
    );
    CREATE TABLE IF NOT EXISTS collector_settlements (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      collector_id INTEGER REFERENCES users(id),
      amount REAL NOT NULL,
      note TEXT,
      received_at TEXT DEFAULT (datetime('now','+3 hours')),
      created_at TEXT DEFAULT (datetime('now','localtime'))
    );
    -- Every closed receipt gets a row here, attributed to the person who actually took the
    -- money. Previously a collection was only visible as invoices.paid and was credited to
    -- readings.collector_id (whoever took the reading), so an admin-closed receipt landed in an
    -- arbitrary collector's account and a collector could never be settled for their own work.
    CREATE TABLE IF NOT EXISTS receipt_payments (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      invoice_id INTEGER REFERENCES invoices(id),
      subscriber_id INTEGER REFERENCES subscribers(id),
      collector_id INTEGER REFERENCES users(id),
      amount REAL NOT NULL,
      source TEXT DEFAULT 'collector',
      note TEXT,
      paid_at TEXT DEFAULT (datetime('now','localtime')),
      invoice_amount REAL DEFAULT 0,
      debt_amount REAL DEFAULT 0
    );
    CREATE INDEX IF NOT EXISTS idx_receipt_payments_collector ON receipt_payments(collector_id);
    CREATE INDEX IF NOT EXISTS idx_receipt_payments_invoice ON receipt_payments(invoice_id);
  `);

  // One receipt can cover the current invoice and old debts at once, so each part is stored
  // beside the total. Existing rows keep 0 and read as all-invoice.
  try { dbModule.run('ALTER TABLE receipt_payments ADD COLUMN invoice_amount REAL DEFAULT 0'); } catch(e) {}
  try { dbModule.run('ALTER TABLE receipt_payments ADD COLUMN debt_amount REAL DEFAULT 0'); } catch(e) {}

  try { dbModule.run('ALTER TABLE users ADD COLUMN zone TEXT'); } catch(e) {}
  // The office ("المكتب") is modelled as a collector account so that receipts closed by the
  // admin show up in the collectors list with their own balance and a تسوية button.
  try { dbModule.run('ALTER TABLE users ADD COLUMN is_office INTEGER DEFAULT 0'); } catch(e) {}
  // Special invoices ("فواتير خاصة") carry their own prices and ignore the pricing table.
  try { dbModule.run('ALTER TABLE invoices ADD COLUMN is_special INTEGER DEFAULT 0'); } catch(e) {}
  try { dbModule.run('ALTER TABLE invoices ADD COLUMN special_subscription REAL'); } catch(e) {}
  try { dbModule.run('ALTER TABLE invoices ADD COLUMN special_kwh_rate REAL'); } catch(e) {}
  // A special invoice replaces the normal statement for the same subscriber and period, so the
  // normal invoice is retired rather than deleted: the row keeps the record of what the collector
  // would have charged, and every report skips it so nobody chases it a second time.
  try { dbModule.run('ALTER TABLE invoices ADD COLUMN superseded_by INTEGER REFERENCES invoices(id)'); } catch(e) {}
  try { dbModule.exec(`
    CREATE TABLE IF NOT EXISTS zones (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      name TEXT NOT NULL UNIQUE
    );
  `); } catch(e) {}
  try { dbModule.run('ALTER TABLE users ADD COLUMN zone_id INTEGER REFERENCES zones(id)'); } catch(e) {}
  try { dbModule.run("ALTER TABLE users ADD COLUMN neighborhood TEXT DEFAULT ''"); } catch(e) {}
  try { dbModule.run("UPDATE users SET neighborhood = '' WHERE neighborhood IS NULL"); } catch(e) {}
  try { dbModule.run('ALTER TABLE subscribers ADD COLUMN zone_id INTEGER REFERENCES zones(id)'); } catch(e) {}
  // Ties a debt to the invoice that raised it. Existing rows stay NULL, which is the safe
  // direction: an unlinked debt is treated as a genuine old debt that an invoice payment must not
  // touch, rather than as remainder that is safe to wipe.
  try { dbModule.run('ALTER TABLE debts ADD COLUMN invoice_id INTEGER REFERENCES invoices(id)'); } catch(e) {}
  // A bill's remainder moved to the client's old debts (see lib/carry_over.js). The invoice remembers
  // how much left it, and the debt which bill it came from, because invoice_id has to stay empty for
  // the money to count as an old debt.
  try { dbModule.run('ALTER TABLE invoices ADD COLUMN carried_amount REAL DEFAULT 0'); } catch(e) {}
  try { dbModule.run('ALTER TABLE invoices ADD COLUMN carried_at TEXT'); } catch(e) {}
  try { dbModule.run('ALTER TABLE debts ADD COLUMN carried_from_invoice INTEGER REFERENCES invoices(id)'); } catch(e) {}
  // A zone row with a blank name is never a real zone. This migration used to treat the office
  // account's empty zone (users.zone = '') as a zone name, because '' passes "IS NOT NULL", and
  // inserted a nameless zone for it on the first boot after the office account was created. Drop
  // any such row and detach whatever pointed at it, so a stray zone cannot reappear in the app.
  try { dbModule.run("DELETE FROM zones WHERE name IS NULL OR TRIM(name) = ''"); } catch(e) {}
  try { dbModule.run('UPDATE users SET zone_id = NULL WHERE zone_id IS NOT NULL AND zone_id NOT IN (SELECT id FROM zones)'); } catch(e) {}
  try { dbModule.run('UPDATE subscribers SET zone_id = NULL WHERE zone_id IS NOT NULL AND zone_id NOT IN (SELECT id FROM zones)'); } catch(e) {}
  // Migrate existing zone text values to zone_id (handles NULL and 0 values). A blank or
  // whitespace-only zone is skipped: the office account carries one and belongs to no zone, so it
  // must keep a NULL zone_id rather than be given a zone of its own.
  try {
    const zones = dbModule.all("SELECT DISTINCT zone FROM users WHERE zone IS NOT NULL AND TRIM(zone) <> '' AND (zone_id IS NULL OR zone_id = 0)");
    for (const z of zones) {
      let zoneRow = dbModule.get('SELECT id FROM zones WHERE name = ?', [z.zone]);
      if (!zoneRow) {
        const id = dbModule.insert('INSERT INTO zones (name) VALUES (?)', [z.zone]);
        dbModule.run('UPDATE users SET zone_id = ? WHERE zone = ? AND (zone_id IS NULL OR zone_id = 0)', [id, z.zone]);
      } else {
        dbModule.run('UPDATE users SET zone_id = ? WHERE zone = ? AND (zone_id IS NULL OR zone_id = 0)', [zoneRow.id, z.zone]);
      }
    }
    const subZones = dbModule.all("SELECT DISTINCT zone FROM subscribers WHERE zone IS NOT NULL AND TRIM(zone) <> '' AND (zone_id IS NULL OR zone_id = 0)");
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
  try { dbModule.run("ALTER TABLE debts ADD COLUMN note TEXT DEFAULT ''"); } catch(e) {}
  // Who took the money. A settlement used to be an anonymous row, so cash a collector took against
  // a debt could never be credited to that collector's balance or appear in their receipt log.
  try { dbModule.run('ALTER TABLE debt_settlements ADD COLUMN collector_id INTEGER REFERENCES users(id)'); } catch(e) {}
  try { dbModule.run("ALTER TABLE subscribers ADD COLUMN neighborhood TEXT DEFAULT ''"); } catch(e) {}
  try { dbModule.run("ALTER TABLE subscribers ADD COLUMN phone TEXT DEFAULT ''"); } catch(e) {}
  try { dbModule.run("UPDATE subscribers SET phone = '' WHERE phone IS NULL"); } catch(e) {}
  try { dbModule.run("ALTER TABLE subscribers ADD COLUMN initial_reading REAL DEFAULT 0"); } catch(e) {}
  try { dbModule.run("ALTER TABLE readings ADD COLUMN photo_uri TEXT"); } catch(e) {}
  // Audit trail for admin counter corrections and offline client replay de-duplication
  try { dbModule.run(`
    CREATE TABLE IF NOT EXISTS reading_corrections (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      reading_id INTEGER REFERENCES readings(id),
      subscriber_id INTEGER REFERENCES subscribers(id),
      old_reading REAL,
      new_reading REAL,
      old_consumption REAL,
      new_consumption REAL,
      reason TEXT,
      corrected_by INTEGER REFERENCES users(id),
      corrected_by_name TEXT,
      invoice_adjusted INTEGER DEFAULT 0,
      created_at TEXT DEFAULT (datetime('now','localtime'))
    )
  `); } catch(e) {}
  // "العداد الحالي قبل القراءة" (readings.old_reading) can now be corrected too. Existing rows
  // use old_reading/new_reading for the corrected *new* counter, so the pre-reading counter is
  // stored separately to keep the audit unambiguous.
  try { dbModule.run('ALTER TABLE reading_corrections ADD COLUMN was_old_reading REAL'); } catch(e) {}
  try { dbModule.run('ALTER TABLE reading_corrections ADD COLUMN now_old_reading REAL'); } catch(e) {}
  try { dbModule.run('CREATE INDEX IF NOT EXISTS idx_reading_corrections_reading ON reading_corrections(reading_id)'); } catch(e) {}
  // Offline outbox de-duplication: a replayed queued op is applied at most once
  try { dbModule.run("ALTER TABLE readings ADD COLUMN client_op_id TEXT"); } catch(e) {}
  try { dbModule.run('CREATE UNIQUE INDEX IF NOT EXISTS idx_readings_client_op ON readings(client_op_id)'); } catch(e) {}
  normalizeStoredDates();
  repairMeterNumbers();
  canonicalizeAmperes();
  backfillReceiptPayments();
  repairLegacyReceiptRows();
  hashStoredPasswords();
  // Undo for debt payments: the receipt-to-settlement link, the audit table, and links for old rows.
  { const undo = require('./lib/debt_undo'); undo.ensureSchema(dbModule); undo.linkOldDebtReceipts(dbModule); }
  // Generic idempotency ledger for offline outbox replays (payments, debt settlement, annual reads)
  try { dbModule.run(`
    CREATE TABLE IF NOT EXISTS client_operations (
      op_id TEXT PRIMARY KEY,
      kind TEXT,
      user_id INTEGER,
      response TEXT,
      created_at TEXT DEFAULT (datetime('now','localtime'))
    )
  `); } catch(e) {}
  try { dbModule.run("ALTER TABLE invoices ADD COLUMN invoice_number INTEGER"); } catch(e) {}
  try { dbModule.run("ALTER TABLE subscribers ADD COLUMN meter_number TEXT DEFAULT ''"); } catch(e) {}
  // Flag existing subscribers without meter_number for admin
  try { dbModule.run("UPDATE subscribers SET meter_number = '' WHERE meter_number IS NULL"); } catch(e) {}
  try { dbModule.run("ALTER TABLE invoices ADD COLUMN printed INTEGER DEFAULT 0"); } catch(e) {}
  try { dbModule.run("ALTER TABLE invoices ADD COLUMN printed_at TEXT"); } catch(e) {}
  try { dbModule.run("ALTER TABLE invoices ADD COLUMN original_amount REAL"); } catch(e) {}
  // Set original_amount = total for existing rows where it's NULL
  try { dbModule.run("UPDATE invoices SET original_amount = total WHERE original_amount IS NULL"); } catch(e) {}
  // Invoices are created as drafts (issued=0) and become visible to collectors only after the admin
  // runs "إصدار الفواتير". Existing invoices default to issued=1 so they keep appearing.
  try { dbModule.run("ALTER TABLE invoices ADD COLUMN issued INTEGER DEFAULT 1"); } catch(e) {}
  try { dbModule.run("UPDATE invoices SET issued = 1 WHERE issued IS NULL"); } catch(e) {}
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

  // Which billing period a subscriber is frozen for. subscribers.is_active can only answer
  // "frozen in the period collectors are working in right now", so a screen showing a past month
  // had no way to tell the difference: freezing someone today removed them from every already
  // published month's totals as well. This table is the record; the column stays as a cache for
  // the current period so every consumer that does not name a month keeps working unchanged.
  try { dbModule.run(`
    CREATE TABLE IF NOT EXISTS subscriber_freezes (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      subscriber_id INTEGER NOT NULL REFERENCES subscribers(id),
      month INTEGER NOT NULL,
      year INTEGER NOT NULL,
      created_at TEXT DEFAULT (datetime('now','localtime')),
      UNIQUE(subscriber_id, month, year)
    )
  `); } catch(e) {}
  // Subscribers frozen before this table existed carry no period at all. They were frozen for
  // whatever period was being worked, so seed them for the current billing period: every screen
  // keeps showing exactly what it shows today, and history starts from here.
  try {
    const seedPeriod = billingPeriod();
    dbModule.run(
      'INSERT OR IGNORE INTO subscriber_freezes (subscriber_id, month, year) ' +
      'SELECT id, ?, ? FROM subscribers WHERE is_active = 0',
      [seedPeriod.month, seedPeriod.year]
    );
  } catch(e) {}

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

  try { dbModule.run(`
    CREATE TABLE IF NOT EXISTS exchange_rate (
      id INTEGER PRIMARY KEY,
      rate REAL NOT NULL DEFAULT 89500,
      updated_at TEXT DEFAULT CURRENT_TIMESTAMP
    )
  `); } catch(e) {}
  try { dbModule.run('INSERT OR IGNORE INTO exchange_rate (id, rate) VALUES (1, 89500)'); } catch(e) {}

  try { dbModule.run(`
    CREATE TABLE IF NOT EXISTS generators (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      zone_id INTEGER REFERENCES zones(id),
      name TEXT NOT NULL,
      is_active INTEGER DEFAULT 1,
      created_at TEXT DEFAULT CURRENT_TIMESTAMP
    )
  `); } catch(e) {}
  try { dbModule.run('ALTER TABLE fuel_entries ADD COLUMN generator_id INTEGER REFERENCES generators(id)'); } catch(e) {}
  try { dbModule.run('ALTER TABLE oil_changes ADD COLUMN generator_id INTEGER REFERENCES generators(id)'); } catch(e) {}
  try { dbModule.run('ALTER TABLE oil_changes ADD COLUMN motor_number INTEGER DEFAULT 1'); } catch(e) {}

  // Installation value on subscriber (قيمة التركيب) — paid=1 means no pending install payment
  try { dbModule.run("ALTER TABLE subscribers ADD COLUMN installation_value REAL DEFAULT 0"); } catch(e) {}
  try { dbModule.run("ALTER TABLE subscribers ADD COLUMN installation_paid INTEGER DEFAULT 1"); } catch(e) {}
  try { dbModule.run("UPDATE subscribers SET installation_paid = 1 WHERE installation_paid IS NULL"); } catch(e) {}
  try { dbModule.run("UPDATE subscribers SET installation_value = 0 WHERE installation_value IS NULL"); } catch(e) {}

  // Generator maintenance entries (صيانة المولدات) — mirrors oil_changes
  try { dbModule.run(`
    CREATE TABLE IF NOT EXISTS generator_maintenance (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      zone TEXT NOT NULL,
      cost REAL NOT NULL,
      date TEXT,
      notes TEXT,
      generator_id INTEGER REFERENCES generators(id),
      motor_number INTEGER DEFAULT 1,
      created_at TEXT DEFAULT (datetime('now','localtime'))
    )
  `); } catch(e) {}

  // Custom motor names (admin can rename موتور 1 / موتور 2 per generator)
  try { dbModule.run(`
    CREATE TABLE IF NOT EXISTS generator_motor_names (
      generator_id INTEGER NOT NULL REFERENCES generators(id),
      motor_number INTEGER NOT NULL,
      name TEXT NOT NULL,
      PRIMARY KEY (generator_id, motor_number)
    )
  `); } catch(e) {}

  try { dbModule.run(`
    CREATE TABLE IF NOT EXISTS general_expense_categories (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      zone_id INTEGER REFERENCES zones(id),
      name TEXT NOT NULL,
      created_at TEXT DEFAULT CURRENT_TIMESTAMP
    )
  `); } catch(e) {}
  try { dbModule.run(`
    CREATE TABLE IF NOT EXISTS general_expenses (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      category_id INTEGER REFERENCES general_expense_categories(id),
      zone_id INTEGER REFERENCES zones(id),
      amount REAL NOT NULL,
      date TEXT,
      notes TEXT,
      created_at TEXT DEFAULT CURRENT_TIMESTAMP
    )
  `); } catch(e) {}

  try { dbModule.run(`
    CREATE TABLE IF NOT EXISTS annual_subscribers (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      zone_id INTEGER REFERENCES zones(id),
      name TEXT NOT NULL,
      phone TEXT,
      address TEXT,
      neighborhood TEXT,
      ampere TEXT,
      yearly_amount REAL NOT NULL,
      is_active INTEGER DEFAULT 1,
      created_at TEXT DEFAULT CURRENT_TIMESTAMP
    )
  `); } catch(e) {}
  try { dbModule.run(`
    CREATE TABLE IF NOT EXISTS annual_subscriber_payments (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      subscriber_id INTEGER REFERENCES annual_subscribers(id),
      amount_paid REAL,
      payment_date TEXT,
      year INTEGER,
      notes TEXT,
      created_at TEXT DEFAULT CURRENT_TIMESTAMP
    )
  `); } catch(e) {}
  try { dbModule.run("ALTER TABLE annual_subscribers ADD COLUMN start_date TEXT"); } catch(e) {}
  try { dbModule.run("ALTER TABLE annual_subscribers ADD COLUMN monthly_rate REAL DEFAULT 0"); } catch(e) {}
  try { dbModule.run("ALTER TABLE annual_subscriber_payments ADD COLUMN collector_id INTEGER"); } catch(e) {}
  try { dbModule.run("ALTER TABLE annual_subscribers ADD COLUMN past_counter REAL DEFAULT 0"); } catch(e) {}
  try { dbModule.run("ALTER TABLE annual_subscribers ADD COLUMN current_counter REAL DEFAULT 0"); } catch(e) {}
  try { dbModule.run(`
    CREATE TABLE IF NOT EXISTS annual_subscriber_readings (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      subscriber_id INTEGER NOT NULL REFERENCES annual_subscribers(id),
      counter REAL NOT NULL,
      reading_date TEXT,
      year INTEGER,
      collector_id INTEGER,
      notes TEXT,
      created_at TEXT DEFAULT CURRENT_TIMESTAMP
    )
  `); } catch(e) {}
  try { dbModule.run("ALTER TABLE annual_subscriber_readings ADD COLUMN client_op_id TEXT"); } catch(e) {}
  try { dbModule.run('CREATE UNIQUE INDEX IF NOT EXISTS idx_annual_readings_client_op ON annual_subscriber_readings(client_op_id)'); } catch(e) {}
  try { dbModule.run(`
    CREATE TABLE IF NOT EXISTS annual_entries (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      zone_id INTEGER REFERENCES zones(id),
      kind TEXT NOT NULL,
      amount REAL NOT NULL,
      month INTEGER,
      year INTEGER,
      notes TEXT,
      entry_date TEXT,
      created_at TEXT DEFAULT CURRENT_TIMESTAMP
    )
  `); } catch(e) {}

  // Remove old ampere tiers that no longer exist
  const oldAmperes = ['1A', '2A', '3A', '5A'];
  for (const zone of ['الباروك', 'بيصور']) {
    for (const ampere of oldAmperes) {
      dbModule.run('DELETE FROM pricing WHERE zone = ? AND ampere = ?', [zone, ampere]);
    }
  }

  // Migrate subscribers with old/legacy ampere values to a valid default.
  // These must be matched as LITERALS. CAST(ampere AS INTEGER) is a prefix parse in SQLite:
  // CAST('3x20' AS INTEGER) = 3 and CAST('3x100A' AS INTEGER) = 3, so the old cast-based test
  // matched every legitimate three-phase meter and rewrote them all to '10A' on every boot.
  try {
    const legacySubs = dbModule.all(
      `SELECT id, ampere FROM subscribers
       WHERE (typeof(ampere) IN ('integer', 'real') AND ampere IN (1, 2, 3, 5))
          OR TRIM(ampere) IN ('1', '2', '3', '5', '1A', '2A', '3A', '5A', '1a', '2a', '3a', '5a')
          OR UPPER(TRIM(ampere)) IN ('1A', '2A', '3A', '5A')`);
    for (const s of legacySubs) {
      dbModule.run('UPDATE subscribers SET ampere = ? WHERE id = ?', ['10A', s.id]);
    }
  } catch(e) {}

  const defaultSinglePhase = ['6A','10A','16A','20A','25A','32A','35A','40A','50A'];
  const defaultThreePhase = ['3×10A','3×16A','3×20A','3×32A','3×40A','3×50A','3×60A','3×80A','3×100A'];
  const defaultAmperes = [...defaultSinglePhase, ...defaultThreePhase];
  for (const zone of ['الباروك', 'بيصور']) {
    for (const ampere of defaultAmperes) {
      dbModule.run('INSERT OR IGNORE INTO pricing (zone, ampere, monthly_rate, kwh_rate) VALUES (?, ?, 0, 0)', [zone, ampere]);
    }
  }

  return dbModule;
}

/**
 * Meter codes are "<letter>/<number>", e.g. "ح/56". A bug composed the code twice, so rows were
 * saved as "ح/56/56". Collapse the exact-duplication case back to "ح/56" in both meter_number and
 * neighborhood. Codes whose halves disagree are left untouched rather than guessed at.
 */
function repairMeterNumbers() {
  let rows;
  try {
    rows = dbModule.all(
      "SELECT id, meter_number, neighborhood FROM subscribers WHERE meter_number LIKE '%/%/%' OR neighborhood LIKE '%/%/%'");
  } catch (e) { return; }
  for (const row of rows) {
    for (const [col, value] of [['meter_number', row.meter_number], ['neighborhood', row.neighborhood]]) {
      if (!value) continue;
      const m = /^([\u0600-\u06FF]+)\s*[\/\\]\s*(\d+)\s*[\/\\]\s*(\d+)\s*$/.exec(String(value).trim());
      // Only fix the unambiguous "same number twice" case.
      if (!m || m[2] !== m[3]) continue;
      const fixed = m[1] + '/' + m[2];
      if (fixed !== String(value).trim()) {
        try { dbModule.run(`UPDATE subscribers SET ${col} = ? WHERE id = ?`, [fixed, row.id]); } catch (e) {}
      }
    }
  }
}

function getDb() {
  return dbModule;
}

/**
 * Stores meter types in one canonical shape so they always match a pricing tier.
 * "3x20" / "3X20A" / "3*32" all become "3×20A" / "3×32A". Runs once per boot and is a no-op when
 * the data is already canonical.
 */
function canonicalizeAmperes() {
  let rows;
  try {
    rows = dbModule.all("SELECT id, ampere FROM subscribers WHERE ampere IS NOT NULL AND TRIM(ampere) <> ''");
  } catch (e) { return; }
  for (const row of rows) {
    const current = String(row.ampere).trim();
    if (current === canonicalAmpere(current)) continue;
    const fixed = canonicalAmpere(current);
    if (fixed) {
      try { dbModule.run('UPDATE subscribers SET ampere = ? WHERE id = ?', [fixed, row.id]); } catch (e) {}
    }
  }
  canonicalizePricingAmperes();
}

/**
 * The pricing tier keys must use the same canonical spelling as subscribers. A tier saved as
 * "3x20A" never matched a subscriber stored as "3×20A" and billed three-phase customers at the
 * wrong rate, so both spellings are folded into the canonical one, keeping the non-zero rate.
 */
function canonicalizePricingAmperes() {
  let rows;
  try {
    rows = dbModule.all('SELECT id, zone, ampere, monthly_rate, kwh_rate FROM pricing WHERE ampere IS NOT NULL');
  } catch (e) { return; }
  for (const row of rows) {
    const current = String(row.ampere).trim();
    const fixed = canonicalAmpere(current);
    if (!fixed || fixed === current) continue;
    const twin = dbModule.get('SELECT id, monthly_rate, kwh_rate FROM pricing WHERE zone = ? AND ampere = ?', [row.zone, fixed]);
    try {
      if (twin) {
        // Both spellings exist: keep the one that has a real rate and retire the other.
        const keepRate = Number(twin.monthly_rate) !== 0 ? twin : row;
        dbModule.run('UPDATE pricing SET monthly_rate = ?, kwh_rate = ? WHERE id = ?', [
          keepRate.monthly_rate, keepRate.kwh_rate, keepRate.id,
        ]);
        dbModule.run('DELETE FROM pricing WHERE id = ?', [keepRate.id === row.id ? twin.id : row.id]);
      } else {
        dbModule.run('UPDATE pricing SET ampere = ? WHERE id = ?', [fixed, row.id]);
      }
    } catch (e) {}
  }
}

/**
 * Gives every collector the account they should already have had.
 *
 * Money used to be attributed through readings.collector_id, so collectors who took a reading
 * but were paid by somebody else lost the credit. This moves the existing invoices.paid onto the
 * receipt ledger, attributed to the reading's collector, so current balances do not jump when the
 * new attribution rule takes effect.
 */
function backfillReceiptPayments() {
  // Make sure the office account exists before anything is booked against it.
  try { require('./lib/collections').getOfficeId(dbModule); } catch (e) {}

  let rows;
  try {
    rows = dbModule.all(
      `SELECT i.id AS invoice_id, i.subscriber_id, i.paid, r.collector_id, r.month, r.year
       FROM invoices i
       JOIN readings r ON i.reading_id = r.id
       WHERE COALESCE(i.paid, 0) > 0`);
  } catch (e) { return; }
  for (const row of rows) {
    if (!row.collector_id) continue;
    let already = 0;
    try {
      already = dbModule.get(
        'SELECT COALESCE(SUM(amount), 0) as t FROM receipt_payments WHERE invoice_id = ?',
        [row.invoice_id]
      ).t || 0;
    } catch (e) { continue; }
    // Only top up what the ledger does not know about yet, so repeated boots never double count.
    // Rounded to the cent: subtracting money held as floating point leaves residue such as
    // 7e-15 when the two sides are really equal, and that residue was being booked as a payment.
    const missing = Math.round((parseFloat(row.paid) - parseFloat(already)) * 100) / 100;
    if (!(missing >= 0.01)) continue;
    try {
      dbModule.run(
        `INSERT INTO receipt_payments (invoice_id, subscriber_id, collector_id, amount, source, note, paid_at)
         VALUES (?, ?, ?, ?, 'legacy', ?, ?)`,
        [row.invoice_id, row.subscriber_id, row.collector_id, missing,
         'ترحيل تلقائي', legacyPaidAt(row.month, row.year)]
      );
    } catch (e) {}
  }
}

/** The first of the bill's month as YYYY-MM-DD, the only shape the reports' strftime can read. */
function legacyPaidAt(month, year) {
  const m = parseInt(month, 10);
  const y = parseInt(year, 10);
  if (!m || !y) return null;
  return `${y}-${String(m).padStart(2, '0')}-01`;
}

/**
 * Cleans up after the old backfill: removes the zero-value rows it booked from floating-point
 * residue, and rewrites the "M/YYYY" dates it stored so date-filtered reports can see the row.
 * Runs on every boot; a no-op once the data is clean.
 */
function repairLegacyReceiptRows() {
  try {
    dbModule.run("DELETE FROM receipt_payments WHERE source = 'legacy' AND ABS(amount) < 0.005");
  } catch (e) { return; }
  let rows;
  try {
    rows = dbModule.all(
      `SELECT id, paid_at FROM receipt_payments
       WHERE source = 'legacy' AND paid_at IS NOT NULL
         AND paid_at NOT GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]*'`);
  } catch (e) { return; }
  for (const row of rows) {
    const m = /^\s*(\d{1,2})\s*\/\s*(\d{4})\s*$/.exec(String(row.paid_at));
    if (!m) continue;
    try { dbModule.run('UPDATE receipt_payments SET paid_at = ? WHERE id = ?', [legacyPaidAt(m[1], m[2]), row.id]); } catch (e) {}
  }
}

/**
 * Converts any password still stored as plain text into a hash, so a copy of the database no
 * longer gives away anyone's password. Everyone keeps the password they have now.
 */
function hashStoredPasswords() {
  const { hashPassword, isHashed } = require('./lib/passwords');
  let users;
  try { users = dbModule.all('SELECT id, password FROM users'); } catch (e) { return; }
  for (const u of users) {
    if (u.password == null || isHashed(u.password)) continue;
    try { dbModule.run('UPDATE users SET password = ? WHERE id = ?', [hashPassword(u.password), u.id]); } catch (e) {}
  }
}

/**
 * Repairs date text that reports cannot read. Every month/year report filters with
 * strftime('%m', date), which returns NULL for anything that is not exactly YYYY-MM-DD, so a
 * row like "2026-9-1" or "1/9/2026" was stored happily and then vanished from every summary.
 * Runs on every boot; it is a no-op once the data is clean.
 */
function normalizeStoredDates() {
  const { normalizeDate, normalizeReadingDate } = require('./utils/date');
  const tables = [
    ['fuel_entries', 'id', 'date'],
    ['oil_changes', 'id', 'date'],
    ['generator_maintenance', 'id', 'date'],
    ['general_expenses', 'id', 'date'],
    ['annual_entries', 'id', 'entry_date'],
    ['annual_subscriber_payments', 'id', 'payment_date'],
  ];
  for (const [table, idCol, dateCol] of tables) {
    let rows;
    try {
      rows = dbModule.all(
        `SELECT ${idCol} AS rid, ${dateCol} AS raw FROM ${table} WHERE ${dateCol} IS NOT NULL AND TRIM(${dateCol}) <> ''`);
    } catch (e) { continue; }
    for (const row of rows) {
      const fixed = normalizeDate(row.raw);
      const current = String(row.raw).trim();
      // Already canonical: leave it alone.
      if (fixed === current) continue;
      if (fixed === null) {
        // Unreadable and unrecoverable: store NULL rather than poison every report.
        try { dbModule.run(`UPDATE ${table} SET ${dateCol} = NULL WHERE ${idCol} = ?`, [row.rid]); } catch (e) {}
        continue;
      }
      try { dbModule.run(`UPDATE ${table} SET ${dateCol} = ? WHERE ${idCol} = ?`, [fixed, row.rid]); } catch (e) {}
    }
  }

  // Readings become YYYY-MM-DD inside the 25-30 window of their own month/year. Older builds
  // stored DD/MM/YYYY, which strftime cannot read either.
  try {
    const rows = dbModule.all('SELECT id, date, month, year FROM readings WHERE date IS NOT NULL AND TRIM(date) <> \'\'');
    for (const row of rows) {
      const fixed = normalizeReadingDate(row.date, row.month, row.year);
      if (fixed && fixed !== String(row.date).trim()) {
        dbModule.run('UPDATE readings SET date = ? WHERE id = ?', [fixed, row.id]);
      }
    }
  } catch (e) { /* table may not exist yet on a brand new database */ }
}

module.exports = { getDb, initDatabase, canonicalizePricingAmperes, hashStoredPasswords, repairLegacyReceiptRows };
