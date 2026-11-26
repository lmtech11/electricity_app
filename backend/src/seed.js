const { initDatabase, getDb } = require('./database');
const { hashPassword } = require('./lib/passwords');

async function seed() {
  await initDatabase();
  const db = getDb();

  console.log('Seeding database...');

  db.exec('DELETE FROM fuel_entries');
  db.exec('DELETE FROM oil_changes');
  db.exec('DELETE FROM generators');
  db.exec('DELETE FROM debts');
  db.exec('DELETE FROM invoices');
  db.exec('DELETE FROM readings');
  db.exec('DELETE FROM subscribers');
  db.exec('DELETE FROM users');
  db.exec('DELETE FROM zones');
  db.exec("DELETE FROM sqlite_sequence");

  const now = new Date();
  const m = now.getMonth() + 1;
  const y = now.getFullYear();

  db.exec('DELETE FROM pricing');

  // Create zones
  const zoneBarouk = db.insert('INSERT INTO zones (name) VALUES (?)', ['الباروك']);
  const zoneBaissour = db.insert('INSERT INTO zones (name) VALUES (?)', ['بيصور']);

  // Seed generators
  const generatorSeeds = [
    { zone_id: zoneBarouk, name: 'المستوصف' },
    { zone_id: zoneBarouk, name: 'الساحة' },
    { zone_id: zoneBarouk, name: 'النبع' },
    { zone_id: zoneBaissour, name: 'شطرة' },
    { zone_id: zoneBaissour, name: 'الرادار' },
    { zone_id: zoneBaissour, name: 'الحيارة' },
  ];
  for (const g of generatorSeeds) {
    db.insert('INSERT INTO generators (zone_id, name) VALUES (?, ?)', [g.zone_id, g.name]);
  }

  const defaultSinglePhase = ['6A','10A','16A','20A','25A','32A','35A','40A','50A'];
  const defaultThreePhase = ['3×10A','3×16A','3×20A','3×32A','3×40A','3×50A','3×60A','3×80A','3×100A'];
  const defaultAmperes = [...defaultSinglePhase, ...defaultThreePhase];
  for (const zone of ['الباروك', 'بيصور']) {
    for (const ampere of defaultAmperes) {
      db.insert('INSERT INTO pricing (zone, ampere, monthly_rate, kwh_rate) VALUES (?, ?, 0, 0)', [zone, ampere]);
    }
  }

  db.insert('INSERT INTO users (name, phone, role, password, zone, zone_id) VALUES (?, ?, ?, ?, ?, ?)', ['أحمد المدير', '03900705', 'admin', hashPassword(process.env.SEED_ADMIN_PASSWORD || 'change-me-now'), null, null]);
  db.insert('INSERT INTO users (name, phone, role, password, zone, zone_id) VALUES (?, ?, ?, ?, ?, ?)', ['خالد الجابي', '03000002', 'collector', hashPassword('col123'), 'الباروك', zoneBarouk]);
  db.insert('INSERT INTO users (name, phone, role, password, zone, zone_id) VALUES (?, ?, ?, ?, ?, ?)', ['محمود الجابي', '03000003', 'collector', hashPassword('col123'), 'الباروك', zoneBarouk]);
  db.insert('INSERT INTO users (name, phone, role, password, zone, zone_id) VALUES (?, ?, ?, ?, ?, ?)', ['سامر القابض', '03000004', 'collector', hashPassword('col123'), 'بيصور', zoneBaissour]);
  db.insert('INSERT INTO users (name, phone, role, password, zone, zone_id) VALUES (?, ?, ?, ?, ?, ?)', ['رامي المحصل', '03000005', 'collector', hashPassword('col123'), 'بيصور', zoneBaissour]);

  db.insert('INSERT INTO subscribers (name, address, zone, zone_id, ampere, monthly_rate) VALUES (?, ?, ?, ?, ?, ?)', ['علي حسن', 'شارع الباروك الرئيسي', 'الباروك', zoneBarouk, 10, 25]);
  db.insert('INSERT INTO subscribers (name, address, zone, zone_id, ampere, monthly_rate) VALUES (?, ?, ?, ?, ?, ?)', ['محمد خليل', 'شارع الباروك الجديد', 'الباروك', zoneBarouk, 5, 20]);
  db.insert('INSERT INTO subscribers (name, address, zone, zone_id, ampere, monthly_rate) VALUES (?, ?, ?, ?, ?, ?)', ['سامي نمر', 'شارع الباروك القديم', 'الباروك', zoneBarouk, 10, 25]);
  db.insert('INSERT INTO subscribers (name, address, zone, zone_id, ampere, monthly_rate) VALUES (?, ?, ?, ?, ?, ?)', ['ناديا عون', 'زقاق الباروك', 'الباروك', zoneBarouk, 3, 18]);
  db.insert('INSERT INTO subscribers (name, address, zone, zone_id, ampere, monthly_rate) VALUES (?, ?, ?, ?, ?, ?)', ['جوزيف حنا', 'شارع الباروك الجنوبي', 'الباروك', zoneBarouk, 5, 20]);
  db.insert('INSERT INTO subscribers (name, address, zone, zone_id, ampere, monthly_rate) VALUES (?, ?, ?, ?, ?, ?)', ['كارولين سمعان', 'شارع بيصور الرئيسي', 'بيصور', zoneBaissour, 15, 30]);
  db.insert('INSERT INTO subscribers (name, address, zone, zone_id, ampere, monthly_rate) VALUES (?, ?, ?, ?, ?, ?)', ['حسن مراد', 'شارع بيصور الجديد', 'بيصور', zoneBaissour, 10, 28]);
  db.insert('INSERT INTO subscribers (name, address, zone, zone_id, ampere, monthly_rate) VALUES (?, ?, ?, ?, ?, ?)', ['ريم أبو جودة', 'شارع بيصور الغربي', 'بيصور', zoneBaissour, 5, 22]);
  db.insert('INSERT INTO subscribers (name, address, zone, zone_id, ampere, monthly_rate) VALUES (?, ?, ?, ?, ?, ?)', ['وليد جابر', 'شارع بيصور الشرقي', 'بيصور', zoneBaissour, 10, 28]);
  db.insert('INSERT INTO subscribers (name, address, zone, zone_id, ampere, monthly_rate) VALUES (?, ?, ?, ?, ?, ?)', ['ميرفت صباح', 'شارع بيصور الشمالي', 'بيصور', zoneBaissour, 3, 18]);

  const readingsData = [
    { sub: 1, col: 2, old: 100, new: 180, m: m > 1 ? m - 1 : 12, y: m > 1 ? y : y - 1 },
    { sub: 2, col: 2, old: 200, new: 310, m: m > 1 ? m - 1 : 12, y: m > 1 ? y : y - 1 },
    { sub: 3, col: 2, old: 50, new: 120, m: m > 1 ? m - 1 : 12, y: m > 1 ? y : y - 1 },
    { sub: 6, col: 4, old: 300, new: 420, m: m > 1 ? m - 1 : 12, y: m > 1 ? y : y - 1 },
    { sub: 7, col: 4, old: 150, new: 260, m: m > 1 ? m - 1 : 12, y: m > 1 ? y : y - 1 },
    { sub: 8, col: 4, old: 80, new: 145, m: m > 1 ? m - 1 : 12, y: m > 1 ? y : y - 1 },
  ];

  readingsData.forEach((r, i) => {
    const consumption = r.new - r.old;
    const sub = db.get('SELECT monthly_rate FROM subscribers WHERE id = ?', [r.sub]);
    const amount = consumption * sub.monthly_rate;
    const readingId = db.insert(
      'INSERT INTO readings (subscriber_id, collector_id, old_reading, new_reading, consumption, amount_due, month, year, date) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [r.sub, r.col, r.old, r.new, consumption, amount, r.m, r.y, `${r.m < 10 ? '0' + r.m : r.m}/${r.y}`]
    );

    if (i < 3) {
      db.insert('INSERT INTO invoices (reading_id, subscriber_id, total, paid, remaining, status) VALUES (?, ?, ?, ?, ?, ?)', [readingId, r.sub, amount, amount, 0, 'paid']);
    } else if (i < 5) {
      const partialPaid = amount * 0.5;
      db.insert('INSERT INTO invoices (reading_id, subscriber_id, total, paid, remaining, status) VALUES (?, ?, ?, ?, ?, ?)', [readingId, r.sub, amount, partialPaid, amount - partialPaid, 'partial']);
      db.insert('INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year) VALUES (?, ?, ?, ?, ?)', [r.sub, amount - partialPaid, 0, r.m, r.y]);
    } else {
      db.insert('INSERT INTO invoices (reading_id, subscriber_id, total, paid, remaining, status) VALUES (?, ?, ?, 0, ?, ?)', [readingId, r.sub, amount, amount, 'debt']);
      db.insert('INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year) VALUES (?, ?, ?, ?, ?)', [r.sub, amount, 0, r.m, r.y]);
    }
  });

  console.log('Seed complete!');
  console.log('Admin: 03900705 / ' + (process.env.SEED_ADMIN_PASSWORD ? '(SEED_ADMIN_PASSWORD)' : 'change-me-now'));
  console.log('Collectors: 03000002, 03000003 (الباروك), 03000004, 03000005 (بيصور) / col123');
  process.exit(0);
}

seed().catch(err => { console.error(err); process.exit(1); });
