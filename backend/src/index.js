const express = require('express');
const cors = require('cors');
const path = require('path');
const { initDatabase } = require('./database');

const authRoutes = require('./routes/auth');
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

  // Ensure default pricing exists for both zones
  const defaultPricing = [
    { ampere: '1A', monthly_rate: 5.00 },
    { ampere: '2A', monthly_rate: 8.00 },
    { ampere: '3A', monthly_rate: 12.00 },
    { ampere: '5A', monthly_rate: 20.00 },
    { ampere: '10A', monthly_rate: 35.00 },
  ];
  for (const zone of ['الباروك', 'بيصور']) {
    for (const price of defaultPricing) {
      const existing = db.get('SELECT id FROM pricing WHERE zone = ? AND ampere = ?', [zone, price.ampere]);
      if (!existing) {
        db.insert('INSERT INTO pricing (zone, ampere, monthly_rate, kwh_rate) VALUES (?, ?, ?, 0)', [zone, price.ampere, price.monthly_rate]);
      }
    }
  }

  // Ensure admin user exists
  const admin = db.get("SELECT id FROM users WHERE role = 'admin' LIMIT 1");
  if (!admin) {
    db.insert("INSERT INTO users (name, phone, role, password) VALUES (?, ?, ?, ?)", ['مدير النظام', '03000001', 'admin', 'admin123']);
    console.log('Admin user created: phone=03000001, password=admin123');
  }

  const app = express();
  const PORT = process.env.PORT || 3000;

  app.use(cors());
  app.use(express.json());

  // Force JSON content type on all API responses
  app.use('/api', (req, res, next) => {
    res.setHeader('Content-Type', 'application/json');
    next();
  });

  // Log every API request
  app.use('/api', (req, res, next) => {
    console.log(`${req.method} ${req.originalUrl}`);
    next();
  });

  app.use('/uploads', express.static(path.join(__dirname, '..', 'uploads')));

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

  // 404 handler - always return JSON
  app.use((req, res) => {
    res.status(404).json({ error: 'المسار غير موجود' });
  });

  // Error handler - always return JSON
  app.use((err, req, res, next) => {
    console.error(err);
    res.status(500).json({ error: 'خطأ داخلي في الخادم' });
  });

  app.listen(PORT, '0.0.0.0', () => {
    console.log(`Server running on port ${PORT}`);
  });
}

main().catch(console.error);
