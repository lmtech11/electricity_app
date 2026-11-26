const express = require('express');
const cors = require('cors');
const path = require('path');
const { initDatabase } = require('./database');
const { scheduleCarryOver } = require('./lib/carry_over');

const authRoutes = require('./routes/auth');
const { compressJson } = require('./middleware/compress');
const { jsonErrorHandler } = require('./middleware/errors');
const userRoutes = require('./routes/users');
const subscriberRoutes = require('./routes/subscribers');
const readingRoutes = require('./routes/readings');
const invoiceRoutes = require('./routes/invoices');
const paymentRoutes = require('./routes/payments');
const debtRoutes = require('./routes/debts');
const dashboardRoutes = require('./routes/dashboard');
const zoneRoutes = require('./routes/zones');
const discountRoutes = require('./routes/discounts');
const pricingRoutes = require('./routes/pricing');
const expenseRoutes = require('./routes/expenses');
const generatorRoutes = require('./routes/generators');
const generalExpenseRoutes = require('./routes/general_expenses');
const annualSubscriberRoutes = require('./routes/annual_subscribers');
const annualReportRoutes = require('./routes/annual_report');
const annualEntryRoutes = require('./routes/annual_entries');
const exchangeRateRoutes = require('./routes/exchange_rate');

async function main() {
  const db = await initDatabase();

  // Ensure both zones exist
  const zones = [
    { id: 1, name: 'الباروك' },
    { id: 2, name: 'بيصور' }
  ];
  for (const zone of zones) {
    const existing = db.get('SELECT id FROM zones WHERE name = ?', [zone.name]);
    if (!existing) {
      db.insert('INSERT INTO zones (name) VALUES (?)', [zone.name]);
    }
  }
  console.log('Zones verified:', db.all('SELECT * FROM zones'));

  // Seed generators
  const generatorSeeds = [
    { zone_id: 1, name: 'المستوصف' },
    { zone_id: 1, name: 'الساحة' },
    { zone_id: 1, name: 'النبع' },
    { zone_id: 2, name: 'شطرة' },
    { zone_id: 2, name: 'الرادار' },
    { zone_id: 2, name: 'الحيارة' },
  ];
  for (const g of generatorSeeds) {
    const existing = db.get('SELECT id FROM generators WHERE zone_id = ? AND name = ?', [g.zone_id, g.name]);
    if (!existing) {
      db.insert('INSERT INTO generators (zone_id, name) VALUES (?, ?)', [g.zone_id, g.name]);
    }
  }

  // Migrate existing users and subscribers to fill missing zone_id
  try {
    const orphanUsers = db.all('SELECT id, zone FROM users WHERE zone IS NOT NULL AND (zone_id IS NULL OR zone_id = 0)');
    for (const u of orphanUsers) {
      const z = db.get('SELECT id FROM zones WHERE name = ?', [u.zone]);
      if (z) db.run('UPDATE users SET zone_id = ? WHERE id = ?', [z.id, u.id]);
    }
    const orphanSubs = db.all('SELECT id, zone FROM subscribers WHERE zone IS NOT NULL AND (zone_id IS NULL OR zone_id = 0)');
    for (const s of orphanSubs) {
      const z = db.get('SELECT id FROM zones WHERE name = ?', [s.zone]);
      if (z) db.run('UPDATE subscribers SET zone_id = ? WHERE id = ?', [z.id, s.id]);
    }
  } catch (e) { console.log('zone_id migration:', e.message); }

  // Remove old ampere tiers that no longer exist
  const oldAmperes = ['1A', '2A', '3A', '5A'];
  for (const zone of ['الباروك', 'بيصور']) {
    for (const ampere of oldAmperes) {
      db.run('DELETE FROM pricing WHERE zone = ? AND ampere = ?', [zone, ampere]);
    }
  }

  // Ensure default pricing exists for both zones
  const defaultSinglePhase = ['6A','10A','16A','20A','25A','32A','35A','40A','50A'];
  const defaultThreePhase = ['3×10A','3×16A','3×20A','3×32A','3×40A','3×50A','3×60A','3×80A','3×100A'];
  const defaultAmperes = [...defaultSinglePhase, ...defaultThreePhase];
  for (const zone of ['الباروك', 'بيصور']) {
    for (const ampere of defaultAmperes) {
      db.run('INSERT OR IGNORE INTO pricing (zone, ampere, monthly_rate, kwh_rate) VALUES (?, ?, 0, 0)', [zone, ampere]);
    }
  }

  // Ensure admin user exists
  const admin = db.get("SELECT id FROM users WHERE role = 'admin' LIMIT 1");
  if (!admin) {
    // Only on a brand-new database. The password comes from ADMIN_INITIAL_PASSWORD, or is random
    // and printed once so the first login is possible; change it from the admin app straight away.
    const { hashPassword, randomPassword } = require('./lib/passwords');
    const phone = process.env.ADMIN_INITIAL_PHONE || '03900705';
    const initial = process.env.ADMIN_INITIAL_PASSWORD || randomPassword();
    db.insert("INSERT INTO users (name, phone, role, password) VALUES (?, ?, ?, ?)", ['مدير النظام', phone, 'admin', hashPassword(initial)]);
    console.log(`Admin user created for phone ${phone}.` + (process.env.ADMIN_INITIAL_PASSWORD ? '' : ` Initial password: ${initial}`));
  }

  scheduleCarryOver(db);

  const app = express();
  const PORT = process.env.PORT || 3000;

  app.use(cors());
  app.use(express.json());

  // Force JSON content type on all API responses
  app.use('/api', (req, res, next) => {
    res.setHeader('Content-Type', 'application/json');
    next();
  });

  // Gzip the large list payloads (see middleware/compress.js for why this matters here).
  // Registered after the content-type header so res.json() is the express implementation.
  app.use('/api', compressJson);

  // Log every API request
  app.use('/api', (req, res, next) => {
    console.log(`${req.method} ${req.originalUrl}`);
    next();
  });

  app.use('/uploads', express.static(path.join(__dirname, '..', 'uploads')));

  app.get('/', (req, res) => {
    res.sendFile(path.join(__dirname, '..', 'public', 'index.html'));
  });
  app.use('/downloads', express.static(path.join(__dirname, '..', 'downloads')));

  app.use('/api/auth', authRoutes);
  app.use('/api', userRoutes);
  app.use('/api/subscribers', subscriberRoutes);
  app.use('/api/readings', readingRoutes);
  app.use('/api/invoices', invoiceRoutes);
  app.use('/api/payments', paymentRoutes);
  app.use('/api/debts', debtRoutes);
  app.use('/api/zones', zoneRoutes);
  app.use('/api/dashboard', dashboardRoutes);
  app.use('/api/discounts', discountRoutes);
  app.use('/api/pricing', pricingRoutes);
  app.use('/api/expenses', expenseRoutes);
  app.use('/api/generators', generatorRoutes);
  app.use('/api/general-expenses', generalExpenseRoutes);
  app.use('/api/annual-subscribers', annualSubscriberRoutes);
  app.use('/api/annual-report', annualReportRoutes);
  app.use('/api/annual-entries', annualEntryRoutes);
  app.use('/api/exchange-rate', exchangeRateRoutes);

  // 404 handler - always return JSON
  app.use((req, res) => {
    res.status(404).json({ error: 'المسار غير موجود' });
  });

  // Error handler - always return JSON
  // Error handler - always return JSON, and never log request bodies (see middleware/errors.js).
  app.use(jsonErrorHandler);

  app.listen(PORT, '0.0.0.0', () => {
    console.log(`Server running on port ${PORT}`);
  });
}

main().catch(console.error);
