const express = require('express');
const { getDb } = require('../database');
const { auth } = require('../middleware/auth');

const router = express.Router();

router.get('/', auth, (req, res) => {
  try {
    const db = getDb();
    const { month, year, collector_id, status, subscriber_id, zone, neighborhood } = req.query;
    let where = ' WHERE 1=1';
    let summaryWhere = ' WHERE 1=1';
    const params = [];
    const summaryParams = [];
    const add = (clause, val) => { where += clause; params.push(val); summaryWhere += clause; summaryParams.push(val); };
    if (month) add(' AND r.month = ?', month);
    if (year) add(' AND r.year = ?', year);
    if (collector_id) add(' AND r.collector_id = ?', collector_id);
    if (subscriber_id) add(' AND i.subscriber_id = ?', subscriber_id);
    if (zone) add(' AND s.zone = ?', zone);
    if (neighborhood) {
      const hoods = neighborhood.split(',').map(h => h.trim()).filter(Boolean);
      if (hoods.length > 0) {
        const col = "substr(coalesce(s.neighborhood, s.meter_number, ''), 1, instr(coalesce(s.neighborhood, s.meter_number, ''), '/') - 1)";
        const clause = hoods.length === 1 ? ` AND ${col} = ?` : ` AND ${col} IN (${hoods.map(() => '?').join(',')})`;
        add(clause, ...hoods.length === 1 ? [hoods[0]] : hoods);
      }
    }
    if (status) {
      const statuses = status.split(',');
      if (statuses.length === 1) { where += ' AND i.status = ?'; params.push(status); }
      else { where += ` AND i.status IN (${statuses.map(() => '?').join(',')})`; params.push(...statuses); }
    }

    const from = ' FROM invoices i JOIN subscribers s ON i.subscriber_id = s.id JOIN readings r ON i.reading_id = r.id LEFT JOIN users u ON r.collector_id = u.id';

    const summary = {
      paid: db.get(`SELECT COUNT(*) as count, COALESCE(SUM(i.total), 0) as total${from}${summaryWhere} AND i.status = 'paid'`, summaryParams),
      partial: db.get(`SELECT COUNT(*) as count, COALESCE(SUM(i.total), 0) as total${from}${summaryWhere} AND i.status = 'partial'`, summaryParams),
      unpaid: db.get(`SELECT COUNT(*) as count, COALESCE(SUM(i.total), 0) as total${from}${summaryWhere} AND i.status = 'debt'`, summaryParams),
    };

    const invoices = db.all(`SELECT i.*, s.name as subscriber_name, s.zone, s.ampere, s.meter_number, u.name as collector_name, r.month, r.year, r.old_reading, r.new_reading, r.consumption, (SELECT COALESCE(SUM(amount), 0) FROM discounts WHERE invoice_id = i.id) as discount_amount${from}${where} ORDER BY i.id DESC`, params);

    res.json({ summary, invoices });
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

router.get('/subscriber/:subscriberId', auth, (req, res) => {
  try {
    const db = getDb();
    const { month, year } = req.query;
    if (!month || !year) return res.status(400).json({ error: 'الشهر والسنة مطلوبان' });
    const invoice = db.get(`
      SELECT i.*, s.name as subscriber_name, s.zone, s.ampere, s.address,
             r.old_reading, r.new_reading, r.consumption, r.month, r.year, r.amount_due
      FROM invoices i
      JOIN subscribers s ON i.subscriber_id = s.id
      JOIN readings r ON i.reading_id = r.id
      WHERE i.subscriber_id = ? AND r.month = ? AND r.year = ?
      ORDER BY i.id DESC LIMIT 1
    `, [req.params.subscriberId, month, year]);
    if (!invoice) return res.json({ exists: false });
    const ampereLabel = (() => {
      const v = invoice.ampere;
      if (typeof v === 'number') return Math.round(v) + 'A';
      if (typeof v === 'string' && v.trim()) return v.trim();
      return '0A';
    })();
    const pricingZone = invoice.zone === 'barouk' ? 'الباروك' : invoice.zone === 'baissour' ? 'بيصور' : invoice.zone;
    const pricing = db.get('SELECT * FROM pricing WHERE zone = ? AND ampere = ?', [pricingZone, ampereLabel]);
    if (pricing) {
      invoice.kwh_rate = pricing.kwh_rate;
      invoice.monthly_rate = pricing.monthly_rate;
    } else {
      invoice.kwh_rate = 0;
    }
    const discount = db.get('SELECT COALESCE(SUM(amount), 0) as total_discount FROM discounts WHERE invoice_id = ?', [invoice.id]);
    invoice.discount = discount ? discount.total_discount : 0;
    invoice.original_amount = invoice.total + invoice.discount;
    const prevDebt = db.get('SELECT COALESCE(SUM(amount), 0) as total FROM debts WHERE subscriber_id = ? AND settled = 0', [invoice.subscriber_id]);
    invoice.previous_debt = prevDebt ? prevDebt.total : 0;
    res.json({ exists: true, invoice });
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

router.get('/:id', auth, (req, res) => {
  try {
    const db = getDb();
    const invoice = db.get(`SELECT i.*, s.name as subscriber_name, s.address, s.zone, s.ampere, s.monthly_rate,
      u.name as collector_name, r.old_reading, r.new_reading, r.consumption, r.month, r.year, r.date as reading_date, r.photo_uri, r.amount_due
      FROM invoices i JOIN subscribers s ON i.subscriber_id = s.id
      JOIN readings r ON i.reading_id = r.id
      LEFT JOIN users u ON r.collector_id = u.id WHERE i.id = ?`, [req.params.id]);
    if (!invoice) return res.status(404).json({ error: 'الفاتورة غير موجودة' });

    function ampToStr(v) {
      if (typeof v === 'number') return Math.round(v) + 'A';
      if (typeof v === 'string' && v.trim()) return v.trim();
      return '0A';
    }
    const ampereLabel = ampToStr(invoice.ampere);
    const pricingZone = invoice.zone === 'barouk' ? 'الباروك' : invoice.zone === 'baissour' ? 'بيصور' : invoice.zone;
    const pricing = db.get('SELECT * FROM pricing WHERE zone = ? AND ampere = ?', [pricingZone, ampereLabel]);
    if (pricing) {
      invoice.kwh_rate = pricing.kwh_rate;
      invoice.monthly_rate = pricing.monthly_rate;
    } else {
      invoice.kwh_rate = 0;
    }

    const discount = db.get('SELECT COALESCE(SUM(amount), 0) as total_discount FROM discounts WHERE invoice_id = ?', [invoice.id]);
    invoice.discount = discount ? discount.total_discount : 0;
    invoice.original_amount = invoice.total + invoice.discount;

    const prevDebt = db.get(
      'SELECT COALESCE(SUM(amount), 0) as total FROM debts WHERE subscriber_id = ? AND settled = 0',
      [invoice.subscriber_id]
    );
    invoice.previous_debt = prevDebt ? prevDebt.total : 0;

    const debts = db.all('SELECT * FROM debts WHERE subscriber_id = ? AND original_month = ? AND original_year = ?', [invoice.subscriber_id, invoice.month, invoice.year]);
    res.json({ ...invoice, debts });
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

router.post('/', auth, (req, res) => {
  try {
    const db = getDb();
    const { reading_id, subscriber_id, total } = req.body;
    if (!reading_id || !subscriber_id || total === undefined) return res.status(400).json({ error: 'جميع الحقول مطلوبة' });
    const existing = db.get('SELECT id FROM invoices WHERE reading_id = ?', [reading_id]);
    if (existing) return res.status(400).json({ error: 'الفاتورة موجودة مسبقاً لهذه القراءة' });

    const sub = db.get('SELECT zone, ampere FROM subscribers WHERE id = ?', [subscriber_id]);
    if (!sub) return res.status(404).json({ error: 'المشترك غير موجود' });

    const nextNum = db.get(
      `SELECT COALESCE(MAX(i.invoice_number), 0) + 1 as next
       FROM invoices i JOIN subscribers s ON i.subscriber_id = s.id
       WHERE s.zone = ?`, [sub.zone]
    );
    const invoiceNumber = nextNum ? nextNum.next : 1;

    const id = db.insert(
      'INSERT INTO invoices (reading_id, subscriber_id, total, paid, remaining, status, invoice_number) VALUES (?, ?, ?, 0, ?, ?, ?)',
      [reading_id, subscriber_id, total, total, 'debt', invoiceNumber]
    );
    db.run('UPDATE invoices SET original_amount = ? WHERE id = ?', [total, id]);

    const invoice = db.get(`
      SELECT i.*, s.name as subscriber_name, s.zone, s.ampere, s.address,
             r.old_reading, r.new_reading, r.consumption, r.month, r.year, r.amount_due
      FROM invoices i
      JOIN subscribers s ON i.subscriber_id = s.id
      JOIN readings r ON i.reading_id = r.id
      WHERE i.id = ?
    `, [id]);

    function ampToStr(v) {
      if (typeof v === 'number') return Math.round(v) + 'A';
      if (typeof v === 'string' && v.trim()) return v.trim();
      return '0A';
    }
    const ampereLabel = ampToStr(sub.ampere);
    const pricingZone = sub.zone === 'barouk' ? 'الباروك' : sub.zone === 'baissour' ? 'بيصور' : sub.zone;
    const pricing = db.get('SELECT * FROM pricing WHERE zone = ? AND ampere = ?', [pricingZone, ampereLabel]);
    if (pricing) {
      invoice.kwh_rate = pricing.kwh_rate;
      invoice.monthly_rate = pricing.monthly_rate;
    } else {
      invoice.kwh_rate = 0;
      invoice.monthly_rate = 0;
    }

    const discount = db.get(
      'SELECT COALESCE(SUM(amount), 0) as total_discount FROM discounts WHERE invoice_id = ?',
      [id]
    );
    invoice.discount = discount ? discount.total_discount : 0;
    invoice.original_amount = invoice.total + invoice.discount;

    const prevDebt = db.get(
      'SELECT COALESCE(SUM(amount), 0) as total FROM debts WHERE subscriber_id = ? AND settled = 0',
      [subscriber_id]
    );
    invoice.previous_debt = prevDebt ? prevDebt.total : 0;

    res.json(invoice);
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

router.post('/generate-batch', auth, (req, res) => {
  try {
    const db = getDb();
    const { zone, month, year } = req.body;
    if (!zone || !month || !year) return res.status(400).json({ error: 'المنطقة والشهر والسنة مطلوبون' });

    const readings = db.all(`
      SELECT r.*, s.ampere, s.zone as sub_zone
      FROM readings r
      JOIN subscribers s ON r.subscriber_id = s.id
      WHERE s.zone = ? AND r.month = ? AND r.year = ?
        AND r.id NOT IN (SELECT reading_id FROM invoices WHERE reading_id IS NOT NULL)
    `, [zone, month, year]);

    let createdCount = 0;
    let totalAmount = 0;

    for (const reading of readings) {
      const ampereLabel = (() => {
        const v = reading.ampere;
        if (typeof v === 'number') return Math.round(v) + 'A';
        if (typeof v === 'string' && v.trim()) return v.trim();
        return '0A';
      })();
      const pricingZone = reading.sub_zone === 'barouk' ? 'الباروك' : reading.sub_zone === 'baissour' ? 'بيصور' : reading.sub_zone;
      const pricing = db.get('SELECT * FROM pricing WHERE zone = ? AND ampere = ?', [pricingZone, ampereLabel]);

      let amountDue = 0;
      if (pricing) {
        if (pricing.kwh_rate > 0 && pricing.monthly_rate > 0)
          amountDue = pricing.monthly_rate + (reading.consumption * pricing.kwh_rate);
        else if (pricing.kwh_rate > 0)
          amountDue = reading.consumption * pricing.kwh_rate;
        else
          amountDue = pricing.monthly_rate;
      } else {
        amountDue = reading.amount_due || 0;
      }

      const pendingDiscount = db.get(`
        SELECT COALESCE(SUM(amount), 0) as total FROM discounts
        WHERE subscriber_id = ? AND month = ? AND year = ?
          AND (invoice_id IS NULL OR invoice_id = 0)
      `, [reading.subscriber_id, month, year]);

      const discountAmount = pendingDiscount?.total || 0;
      const finalAmount = Math.max(0, amountDue - discountAmount);

      const nextNum = db.get(`
        SELECT COALESCE(MAX(i.invoice_number), 0) + 1 as next
        FROM invoices i JOIN subscribers s ON i.subscriber_id = s.id
        WHERE s.zone = ?
      `, [zone]);
      const invoiceNumber = nextNum ? nextNum.next : 1;

      const id = db.insert(
        'INSERT INTO invoices (reading_id, subscriber_id, total, paid, remaining, status, invoice_number) VALUES (?, ?, ?, 0, ?, ?, ?)',
        [reading.id, reading.subscriber_id, finalAmount, finalAmount, 'debt', invoiceNumber]
      );
      db.run('UPDATE invoices SET original_amount = ? WHERE id = ?', [amountDue, id]);

      if (discountAmount > 0) {
        db.run('UPDATE discounts SET invoice_id = ? WHERE subscriber_id = ? AND month = ? AND year = ? AND (invoice_id IS NULL OR invoice_id = 0)',
          [id, reading.subscriber_id, month, year]);
      }

      createdCount++;
      totalAmount += finalAmount;
    }

    res.json({ success: true, created: createdCount, total_amount: totalAmount });
  } catch (err) { res.status(500).json({ error: err.message }); }
});

router.post('/:id/mark-printed', auth, (req, res) => {
  try {
    const db = getDb();
    const invoice = db.get('SELECT id FROM invoices WHERE id = ?', [req.params.id]);
    if (!invoice) return res.status(404).json({ error: 'الفاتورة غير موجودة' });
    const now = new Date().toISOString();
    db.run('UPDATE invoices SET printed = 1, printed_at = ? WHERE id = ?', [now, req.params.id]);
    res.json({ success: true, printed_at: now });
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

module.exports = router;
