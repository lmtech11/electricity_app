const express = require('express');
const { getDb } = require('../database');
const { auth } = require('../middleware/auth');
const multer = require('multer');
const XLSX = require('xlsx');
const fs = require('fs');

const upload = multer({ dest: 'uploads/' });
const router = express.Router();

router.post('/import-excel', auth, upload.single('file'), (req, res) => {
  try {
    const db = getDb();
    const { ampere, zone } = req.body;
    if (!req.file) return res.status(400).json({ error: 'الملف مطلوب' });
    if (!ampere) return res.status(400).json({ error: 'الأمبير مطلوب' });
    if (!zone) return res.status(400).json({ error: 'المنطقة مطلوبة' });

    const zoneRow = db.get('SELECT id FROM zones WHERE name = ?', [zone]);
    if (!zoneRow) return res.status(400).json({ error: 'المنطقة غير موجودة' });
    const zoneId = zoneRow.id;

    const wb = XLSX.readFile(req.file.path);
    const ws = wb.Sheets[wb.SheetNames[0]];
    const data = XLSX.utils.sheet_to_json(ws, { defval: '' });
    fs.unlinkSync(req.file.path);

    if (data.length === 0) return res.json({ imported: 0, errors: [], message: 'الملف فارغ' });

    const cols = Object.keys(data[0]);
    console.log('Excel columns:', cols);

    // Map column names or positions
    const getVal = (row, idx, ...keys) => {
      for (const k of keys) if (row[k] !== undefined && row[k] !== '') return String(row[k]).trim();
      if (cols[idx] !== undefined && row[cols[idx]] !== undefined && row[cols[idx]] !== '') return String(row[cols[idx]]).trim();
      const vals = Object.values(row);
      return idx < vals.length ? String(vals[idx]).trim() : '';
    };

    const month = new Date().getMonth() + 1;
    const year = new Date().getFullYear();
    let imported = 0;
    const errors = [];

    for (let i = 0; i < data.length; i++) {
      const row = data[i];
      const letter = getVal(row, 0, 'letter', 'Letter', 'الحرف', 'حرف');
      const numCode = getVal(row, 1, 'number code', 'number_code', 'numCode', 'NumCode', 'رقم الكود', 'كود');
      const name = getVal(row, 2, 'name', 'Name', 'NAME', 'الاسم', 'اسم');
      const pastCounter = parseFloat(getVal(row, 3, 'past counter', 'past_counter', 'Past_Counter', 'العداد القديم', 'old counter').replace(/[^0-9.]/g, '')) || 0;
      const newCounter = parseFloat(getVal(row, 4, 'new counter', 'new_counter', 'New_Counter', 'العداد الجديد', 'new Counter').replace(/[^0-9.]/g, '')) || 0;
      const debts = parseFloat(getVal(row, 5, 'debts', 'Debts', 'الديون', 'دين', 'debt').replace(/[^0-9.]/g, '')) || 0;

      if (!letter || !numCode || !name) {
        errors.push(`الصف ${i + 2}: الحرف ورقم الكود والاسم مطلوبان`);
        continue;
      }

      const fullCode = letter + '/' + numCode;

      const initialReading = newCounter > 0 ? newCounter : pastCounter;

      const subId = db.insert(
        `INSERT INTO subscribers (name, address, zone, zone_id, ampere, neighborhood, meter_number, initial_reading)
         VALUES (?, '', ?, ?, ?, ?, ?, ?)`,
        [name, zone, zoneId, ampere, fullCode, fullCode, initialReading]
      );

      if (debts > 0) {
        db.insert(
          `INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year)
           VALUES (?, ?, 0, ?, ?)`,
          [subId, debts, month, year]
        );
      }

      imported++;
    }

    res.json({ imported, errors, message: `تم استيراد ${imported} مشترك${errors.length > 0 ? ' مع ' + errors.length + ' خطأ' : ''}` });
  } catch (err) {
    console.error('Import error:', err);
    if (req.file && fs.existsSync(req.file.path)) fs.unlinkSync(req.file.path);
    res.status(500).json({ error: 'خطأ داخلي' });
  }
});

function toNum(v) {
  if (v == null) return 0;
  if (typeof v === 'number') return v;
  const n = parseFloat(v);
  return isNaN(n) ? 0 : n;
}

function ampToStr(v) {
  if (typeof v === 'number') {
    return Math.round(v) + 'A';
  }
  if (typeof v === 'string' && v.trim()) {
    return v.trim();
  }
  return '0A';
}

function castSubscriber(sub) {
  if (!sub) return sub;
  return {
    ...sub,
    ampere: ampToStr(sub.ampere),
    monthly_rate: toNum(sub.monthly_rate),
    is_active: toNum(sub.is_active),
    initial_reading: toNum(sub.initial_reading),
  };
}

function castReading(r) {
  if (!r) return r;
  return {
    ...r,
    old_reading: toNum(r.old_reading),
    new_reading: toNum(r.new_reading),
    consumption: toNum(r.consumption),
    amount_due: toNum(r.amount_due),
    month: parseInt(r.month, 10) || 0,
    year: parseInt(r.year, 10) || 0,
  };
}

function castInvoice(i) {
  if (!i) return i;
  return {
    ...i,
    total: toNum(i.total),
    paid: toNum(i.paid),
    remaining: toNum(i.remaining),
    month: parseInt(i.month, 10) || 0,
    year: parseInt(i.year, 10) || 0,
  };
}

function castDebt(d) {
  if (!d) return d;
  return {
    ...d,
    amount: toNum(d.amount),
    settled: toNum(d.settled),
    original_month: parseInt(d.original_month, 10) || 0,
    original_year: parseInt(d.original_year, 10) || 0,
  };
}

router.get('/', auth, (req, res) => {
  try {
    const db = getDb();
    const { zone, status, search, neighborhood } = req.query;
    let sql = 'SELECT s.* FROM subscribers s WHERE 1=1';
    const params = [];
    if (zone) { sql += ' AND s.zone = ?'; params.push(zone); }
    if (status === 'active') { sql += ' AND s.is_active = 1'; }
    if (status === 'inactive') { sql += ' AND s.is_active = 0'; }
    if (status === 'debt') { sql += ' AND s.id IN (SELECT DISTINCT d.subscriber_id FROM debts d WHERE d.settled = 0)'; }
    if (search) { sql += ' AND s.name LIKE ?'; params.push(`%${search}%`); }
    if (neighborhood) { sql += ' AND s.neighborhood LIKE ?'; params.push(`%${neighborhood}%`); }
    sql += ' ORDER BY s.name';

    const subscribers = db.all(sql, params);
    const enriched = subscribers.map(sub => {
      const pricingZone = sub.zone === 'barouk' ? 'الباروك' : sub.zone === 'baissour' ? 'بيصور' : sub.zone;
      const ampereStr = ampToStr(sub.ampere);
      const pricing = db.get('SELECT monthly_rate FROM pricing WHERE zone = ? AND ampere = ?', [pricingZone, ampereStr]);
      const debtTotal = toNum(db.get('SELECT COALESCE(SUM(amount), 0) as total FROM debts WHERE subscriber_id = ? AND settled = 0', [sub.id]).total);
      const lastReading = db.get('SELECT * FROM readings WHERE subscriber_id = ? ORDER BY id DESC LIMIT 1', [sub.id]);
      return { ...castSubscriber(sub), monthly_rate: pricing ? pricing.monthly_rate : 0, debtTotal, lastReading: lastReading ? castReading(lastReading) : null };
    });
    res.json(enriched);
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

router.get('/zone/:zone', auth, (req, res) => {
  try {
    const db = getDb();
    const { zone } = req.params;
    let sql = 'SELECT s.* FROM subscribers s WHERE s.zone = ? AND s.is_active = 1';
    const params = [zone];
    const hoodInput = req.query.neighborhood || (req.user.role === 'collector' ? req.user.neighborhood : '');
    if (hoodInput) {
      const hoods = String(hoodInput).split(',').map(h => h.trim()).filter(Boolean);
      if (hoods.length > 0) {
        const col = "substr(coalesce(s.neighborhood, s.meter_number, ''), 1, instr(coalesce(s.neighborhood, s.meter_number, ''), '/') - 1)";
        sql += hoods.length === 1 ? ` AND ${col} = ?` : ` AND ${col} IN (${hoods.map(() => '?').join(',')})`;
        params.push(...hoods);
      }
    }
    sql += ' ORDER BY s.name';
    const subscribers = db.all(sql, params);
    const enriched = subscribers.map(sub => {
      const pricingZone = sub.zone === 'barouk' ? 'الباروك' : sub.zone === 'baissour' ? 'بيصور' : sub.zone;
      const ampereStr = ampToStr(sub.ampere);
      const pricing = db.get('SELECT monthly_rate FROM pricing WHERE zone = ? AND ampere = ?', [pricingZone, ampereStr]);
      const hasReading = db.get('SELECT id FROM readings WHERE subscriber_id = ? AND month = ? AND year = ?', [sub.id, new Date().getMonth() + 1, new Date().getFullYear()]);
      const lastReading = db.get('SELECT * FROM readings WHERE subscriber_id = ? ORDER BY id DESC LIMIT 1', [sub.id]);
      const debtTotal = toNum(db.get('SELECT COALESCE(SUM(amount), 0) as total FROM debts WHERE subscriber_id = ? AND settled = 0', [sub.id]).total);
      return { ...castSubscriber(sub), monthly_rate: pricing ? pricing.monthly_rate : 0, hasReadingThisMonth: !!hasReading, lastReading: lastReading ? castReading(lastReading) : null, debtTotal };
    });
    res.json(enriched);
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

router.get('/hoods', auth, (req, res) => {
  try {
    const db = getDb();
    const { zone } = req.query;
    const rows = db.all(`
      SELECT DISTINCT substr(coalesce(s.neighborhood, s.meter_number, ''), 1, instr(coalesce(s.neighborhood, s.meter_number, ''), '/') - 1) as hood
      FROM subscribers s
      WHERE ${zone ? 's.zone = ? AND' : ''} coalesce(s.neighborhood, s.meter_number, '') LIKE '%/%'
    `, zone ? [zone] : []);
    const hoods = rows.map(r => r.hood).filter(Boolean).sort();
    res.json({ hoods });
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

router.get('/:id', auth, (req, res) => {
  try {
    const db = getDb();
    const sub = db.get('SELECT s.* FROM subscribers s WHERE s.id = ?', [req.params.id]);
    if (!sub) return res.status(404).json({ error: 'المشترك غير موجود' });

    const pricingZone = sub.zone === 'barouk' ? 'الباروك' : sub.zone === 'baissour' ? 'بيصور' : sub.zone;
    const ampereStr = ampToStr(sub.ampere);
    const pricing = db.get('SELECT monthly_rate FROM pricing WHERE zone = ? AND ampere = ?', [pricingZone, ampereStr]);
    const monthlyRateFromPricing = pricing ? pricing.monthly_rate : 0;

    const zoneName = sub.zone === 'barouk' ? 'الباروك' : sub.zone === 'baissour' ? 'بيصور' : sub.zone;

    const readings = db.all('SELECT * FROM readings WHERE subscriber_id = ? ORDER BY id DESC', [sub.id]).map(castReading);
    const invoices = db.all(`SELECT i.*, r.month, r.year, (SELECT COALESCE(SUM(amount), 0) FROM discounts WHERE invoice_id = i.id) as discount_amount FROM invoices i JOIN readings r ON i.reading_id = r.id WHERE i.subscriber_id = ? ORDER BY i.id DESC`, [sub.id]).map(castInvoice);
    const debts = db.all('SELECT d.* FROM debts d WHERE d.subscriber_id = ? ORDER BY d.id DESC', [sub.id]).map(castDebt);
    const debtTotal = toNum(db.get('SELECT COALESCE(SUM(amount), 0) as total FROM debts WHERE subscriber_id = ? AND settled = 0', [sub.id]).total);

    res.json({
      id: sub.id,
      name: sub.name,
      ampere: ampereStr,
      address: sub.address,
      neighborhood: sub.neighborhood,
      zone_name: zoneName,
      initial_reading: toNum(sub.initial_reading),
      monthly_rate: monthlyRateFromPricing,
      total_debt: debtTotal,
      is_active: toNum(sub.is_active),
      readings,
      invoices,
      debts,
      debtTotal,
    });
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

router.post('/', auth, (req, res) => {
  try {
    const db = getDb();
    const { name, address, zone, ampere, neighborhood, initial_reading, meter_number } = req.body;
    if (!name || !zone || !ampere || !address) return res.status(400).json({ error: 'الاسم والمنطقة والأمبير والعنوان مطلوبة' });
    const reading = toNum(initial_reading);
    if (initial_reading !== undefined && (reading < 0 || isNaN(reading))) return res.status(400).json({ error: 'الرجاء إدخال قراءة العداد الابتدائية' });

    const baseName = (neighborhood || '').trim();
    let finalNeighborhood = baseName;
    let meterNumber = '';

    if (baseName) {
      // Extract a number the admin may have provided (letter/number) -> otherwise auto-assign
      const m = /^[\u0600-\u06FF]+\s*[\/\\]\s*(\d+)\s*$/.exec((meter_number || '').trim());
      const requestedNumber = m ? parseInt(m[1], 10) : null;

      let number = null;
      if (requestedNumber !== null) {
        const dup = db.get('SELECT id FROM subscribers WHERE zone = ? AND meter_number = ?', [zone, baseName + '/' + requestedNumber]);
        if (dup) return res.status(400).json({ error: 'هذا الرقم محجوز مسبقاً في الحي ' + baseName });
        number = requestedNumber;
      } else {
        // Auto: next number = max number of the series + 1 (admin can fill gaps manually)
        const maxRow = db.get(
          "SELECT COALESCE(MAX(CAST(substr(meter_number, instr(meter_number, '/') + 1) AS INTEGER) + 1), 1) as m FROM subscribers WHERE zone = ? AND meter_number LIKE ?",
          [zone, baseName + '/%']
        );
        number = maxRow?.m || 1;
      }

      meterNumber = baseName + '/' + number;
      finalNeighborhood = baseName + '/' + number;
    }

    let zoneId = null;
    const z = db.get('SELECT id FROM zones WHERE name = ?', [zone]);
    if (z) zoneId = z.id;

    const id = db.insert('INSERT INTO subscribers (name, address, zone, zone_id, ampere, monthly_rate, neighborhood, initial_reading, meter_number) VALUES (?, ?, ?, ?, ?, 0, ?, ?, ?)', [name, address, zone, zoneId, ampere, finalNeighborhood, reading, meterNumber]);
    res.json({ id, name, neighborhood: finalNeighborhood, meter_number: meterNumber, message: 'تمت الإضافة - الحي: ' + finalNeighborhood });
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

router.put('/:id', auth, (req, res) => {
  try {
    const db = getDb();
    const { id } = req.params;
    const { name, address, zone, ampere, monthly_rate, is_active, neighborhood, initial_reading, meter_number } = req.body;
    let zoneId = null;
    if (zone) {
      const z = db.get('SELECT id FROM zones WHERE name = ?', [zone]);
      if (z) zoneId = z.id;
    }
    if (meter_number) {
      if (!/^[\u0600-\u06FF]+\/\d+$/.test(meter_number)) return res.status(400).json({ error: 'رقم العداد يجب أن يكون بصيغة حرف عربي/رقم (مثال: ج/3)' });
      const dup = db.get('SELECT id FROM subscribers WHERE meter_number = ? AND zone = ? AND id != ?', [meter_number, zone, id]);
      if (dup) return res.status(400).json({ error: 'رقم العداد موجود مسبقاً لهذه المنطقة' });
    }
    db.run('UPDATE subscribers SET name=?, address=?, zone=?, zone_id=?, ampere=?, monthly_rate=?, is_active=?, neighborhood=?, initial_reading=?, meter_number=? WHERE id=?', [name, address, zone, zoneId, ampere, monthly_rate, is_active ?? 1, neighborhood || '', toNum(initial_reading), meter_number || '', id]);
    res.json({ message: 'تم التحديث' });
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

router.delete('/:id', auth, (req, res) => {
  try {
    const db = getDb();
    const id = req.params.id;
    const openDebt = db.get('SELECT COUNT(*) as count FROM debts WHERE subscriber_id = ? AND settled = 0', [id]);
    if (openDebt.count > 0) {
      return res.status(400).json({ error: 'لا يمكن حذف مشترك له ديون مفتوحة' });
    }
    db.run('DELETE FROM subscribers WHERE id = ?', [id]);
    res.json({ message: 'تم الحذف' });
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

router.put('/:id/deactivate', auth, (req, res) => {
  try {
    getDb().run('UPDATE subscribers SET is_active = 0 WHERE id = ?', [req.params.id]);
    res.json({ message: 'تم التعطيل' });
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

router.put('/:id/activate', auth, (req, res) => {
  try {
    getDb().run('UPDATE subscribers SET is_active = 1 WHERE id = ?', [req.params.id]);
    res.json({ message: 'تم التفعيل' });
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

module.exports = router;
