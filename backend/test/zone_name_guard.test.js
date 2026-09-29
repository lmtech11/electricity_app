// Tests that the boot migration never invents a zone out of a blank zone name.
//
// The office account ("المكتب") is a bookkeeping collector that belongs to no zone, so it is
// created with an empty users.zone. The migration that copies zone text into zone_id used to test
// only "zone IS NOT NULL", which an empty string passes, so it inserted a zone row named '' and
// pointed the office account at it. The app then showed a third, nameless zone. A blank name is
// never a real zone, so the migration must skip it and clean up any row left by the old behaviour.
const assert = require('node:assert');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

const TMP_DB = path.join(os.tmpdir(), `electricity_zone_name_test_${process.pid}.db`);
process.env.ELECTRICITY_DB = TMP_DB;

const { initDatabase } = require('../src/database');

const cases = [];
const testCase = (name, fn) => cases.push([name, fn]);

const TABLES = [
  'receipt_payments', 'collector_settlements', 'collector_balances', 'client_operations',
  'reading_corrections', 'discounts', 'invoices', 'debts', 'debt_settlements', 'readings',
  'subscribers', 'pricing', 'users', 'zones',
];

const db = () => require('../src/database').getDb();
const zoneNames = () => db().all('SELECT name FROM zones ORDER BY id').map(r => r.name);
const officeZoneId = () => {
  const row = db().get("SELECT zone_id FROM users WHERE name = 'المكتب'");
  return row ? row.zone_id : undefined;
};

const teardown = () => { try { fs.unlinkSync(TMP_DB); } catch (e) { /* best effort */ } };

function clearTables() {
  for (const t of TABLES) { try { db().run(`DELETE FROM ${t}`); } catch (e) { /* absent */ } }
}

/** Restarts the app against the same file, which is what re-runs the migration. */
async function restart() {
  for (const k of Object.keys(require.cache)) {
    if (k.includes(`${path.sep}src${path.sep}`) || k.includes(`${path.sep}test${path.sep}`)) delete require.cache[k];
  }
  await require('../src/database').initDatabase();
  return db();
}

/** The office account exactly as getOfficeId creates it: a collector with an empty zone string. */
function seedOffice() {
  db().run("INSERT INTO users (id, name, phone, role, password, zone, is_office) VALUES (9, 'المكتب', '00999999', 'collector', 'x', '', 1)");
}

const seedRealZones = () => {
  db().run("INSERT INTO zones (id, name) VALUES (1, 'الباروك')");
  db().run("INSERT INTO zones (id, name) VALUES (2, 'بيصور')");
};

// ---------------------------------------------------------------------------

testCase('the office account does not create a zone', async () => {
  seedRealZones();
  seedOffice();
  await restart();
  assert.deepStrictEqual(zoneNames(), ['الباروك', 'بيصور'], 'still only the two real zones');
  assert.strictEqual(officeZoneId(), null, 'the office account has no zone of its own');
});

testCase('restarting does not grow a nameless zone', async () => {
  seedRealZones();
  seedOffice();
  const before = zoneNames().length;
  for (let i = 0; i < 3; i++) await restart();
  assert.strictEqual(zoneNames().length, before, 'no zone is added by any restart');
  assert.ok(!zoneNames().includes(''), 'and none of them is blank');
});

testCase('a whitespace-only zone is skipped too', async () => {
  db().run("INSERT INTO zones (id, name) VALUES (1, 'الباروك')");
  db().run("INSERT INTO users (id, name, phone, role, password, zone) VALUES (9, 'Odd', '00999999', 'collector', 'x', '   ')");
  await restart();
  assert.ok(!zoneNames().some(n => !n || !n.trim()), 'whitespace is not turned into a zone');
});

testCase('a stray nameless zone from the old behaviour is cleaned up on boot', async () => {
  seedRealZones();
  // The exact damage the old migration did: a zone row named '' that a user points at.
  db().run("INSERT INTO zones (id, name) VALUES (4, '')");
  db().run("INSERT INTO users (id, name, phone, role, password, zone, zone_id, is_office) VALUES (9, 'المكتب', '00999999', 'collector', 'x', '', 4, 1)");
  assert.deepStrictEqual(zoneNames(), ['الباروك', 'بيصور', ''], 'the stray zone is there to begin with');

  await restart();
  assert.deepStrictEqual(zoneNames(), ['الباروك', 'بيصور'], 'the restart removed it');
  assert.strictEqual(officeZoneId(), null, 'and the office account is no longer attached to it');
});

testCase('a real new zone name is still migrated, and only once', async () => {
  db().run("INSERT INTO zones (id, name) VALUES (1, 'الباروك')");
  db().run("INSERT INTO users (id, name, phone, role, password, zone) VALUES (9, 'New', '00999999', 'collector', 'x', 'الز Martini')");
  await restart();

  assert.ok(zoneNames().includes('الز Martini'), 'a genuine zone name is still created');
  assert.ok(db().get('SELECT zone_id FROM users WHERE id = 9').zone_id, 'and the user is attached to it');

  const count = zoneNames().filter(n => n === 'الز Martini').length;
  await restart();
  assert.strictEqual(zoneNames().filter(n => n === 'الز Martini').length, count, 'never duplicated');
});

testCase('subscribers keep their zone while the office account exists', async () => {
  seedRealZones();
  db().run("INSERT INTO subscribers (id, name, zone, zone_id, ampere, is_active) VALUES (1, 'Sub', 'بيصور', 2, '10A', 1)");
  seedOffice();
  await restart();
  assert.strictEqual(db().get('SELECT zone_id FROM subscribers WHERE id = 1').zone_id, 2,
    'a real subscriber keeps its zone');
  assert.deepStrictEqual(zoneNames(), ['الباروك', 'بيصور']);
});

async function main() {
  let failed = 0;
  await initDatabase();
  for (const [name, fn] of cases) {
    try {
      clearTables();
      await fn();
      console.log('  PASS  ' + name);
    } catch (err) {
      failed++;
      console.log('  FAIL  ' + name);
      console.log('        ' + String(err && err.message));
    }
  }
  teardown();
  console.log('\n' + (cases.length - failed) + '/' + cases.length + ' passed');
  process.exit(failed ? 1 : 0);
}
main().catch(err => { console.error(err); teardown(); process.exit(1); });
