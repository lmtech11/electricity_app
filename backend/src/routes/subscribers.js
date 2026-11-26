const express = require('express');
const { getDb } = require('../database');
const { auth, adminOnly } = require('../middleware/auth');
const { billingPeriod } = require('../utils/period');
const { findPricing } = require('../lib/pricing');
const { resolvePeriod, notFrozenSql, frozenSet, isFrozenFor, applyFreeze, cacheFrozenNow } = require('../lib/freeze');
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
      // Ampere column: named headers only. A bare phase-count ("phases" / "الطور") is NOT ampere.
      const rowAmpere = getVal(row, 6, 'ampere', 'Ampere', 'AMPERE', 'Amp', 'Amps', 'الأمبير', 'أمبير', 'الحمولة', 'الامبير');
      // Separate phase-count column, used to build "3xN" when ampere has no phase marker.
      const rowPhases = getVal(row, 7, 'phases', 'Phases', 'phase', 'الطور', 'طور', 'أطوار', 'الطوار');
      const pastCounter = parseFloat(getVal(row, 3, 'past counter', 'past_counter', 'Past_Counter', 'العداد القديم', 'old counter').replace(/[^0-9.]/g, '')) || 0;
      const newCounter = parseFloat(getVal(row, 4, 'new counter', 'new_counter', 'New_Counter', 'العداد الجديد', 'new Counter').replace(/[^0-9.]/g, '')) || 0;
      const debts = parseFloat(getVal(row, 5, 'debts', 'Debts', 'الديون', 'دين', 'debt').replace(/[^0-9.]/g, '')) || 0;

      if (!letter || !numCode || !name) {
        errors.push(`الصف ${i + 2}: الحرف ورقم الكود والاسم مطلوبان`);
        continue;
      }

      // Prefer the row's own ampere from Excel. If it carries no phase marker but the row declares
      // a three-phase count, build "3xN" from the row ampere; otherwise from the selected default.
      let finalAmpere = normAmpere(rowAmpere);
      const isThreePhase = /^(3|ثلاثي|ثلاثية|ثلاث\b)/i.test(String(rowPhases).trim());
      if (!finalAmpere && isThreePhase) {
        const base = normAmpere(rowAmpere);
        if (base) finalAmpere = '3×' + base;
      }
      if (!finalAmpere) {
        const base = normAmpere(ampere);
        if (base) finalAmpere = isThreePhase && !/^3[×x*]/.test(base) ? '3×' + base : base;
      }
      if (!finalAmpere) {
        errors.push(`الصف ${i + 2}: الأمبير مطلوب (أضف عمود أمبير أو اختر الأمبير الافتراضي)`);
        continue;
      }

      const fullCode = letter + '/' + numCode;

      const initialReading = newCounter > 0 ? newCounter : pastCounter;

      const subId = db.insert(
        `INSERT INTO subscribers (name, address, zone, zone_id, ampere, neighborhood, meter_number, initial_reading)
         VALUES (?, '', ?, ?, ?, ?, ?, ?)`,
        [name, zone, zoneId, finalAmpere, fullCode, fullCode, initialReading]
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

function normAmpere(v) {
  if (v == null) return '';
  const s = String(v).trim();
  if (!s) return '';
  // Sanitized form: uppercase, Arabic alef normalized, keep only digits and phase markers.
  let t = s.toUpperCase().replace(/[أإآ]/g, 'ا');
  // Expand written phase forms BEFORE stripping letters, otherwise the digits merge:
  // "3 phase 16A", "3-PH-16", "3طور16" -> "3X16"
  t = t.replace(/3[\s\-_/.]*(?:PHASE|PH|P|طور|ف)[\s\-_/.]*/i, '3X');
  t = t.replace(/[^\d.X×*A]/g, '');
  if (!t) return '';
  // Three-phase must be matched FIRST so "3x10" / "3X10A" / "3*10" never collapses into "10A".
  const m3 = /^3[X×*](\d+(?:\.\d+)?)A?$/.exec(t);
  if (m3) return '3×' + Math.round(parseFloat(m3[1])) + 'A';
  // Single phase: plain number, optionally suffixed with A ("10", "10A", "16 A").
  const m1 = /^(\d+(?:\.\d+)?)A?$/.exec(t);
  if (m1) return Math.round(parseFloat(m1[1])) + 'A';
  // Unrecognized text: return '' so the caller falls back to the default ampere instead of
  // storing junk that would never match a pricing tier.
  return '';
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

// --- list performance -------------------------------------------------------
// The list routes used to run 3-4 queries PER SUBSCRIBER, which meant ~4,600 round trips
// through the sql.js bridge for a single zone page and a 1.7-2.0s load. Everything below
// collapses that into a constant number of set-based queries.

// The pricing table is tiny (one row per zone x ampere), so load it once and index it,
// instead of querying it once per subscriber.
function pricingIndex(db) {
  const index = new Map();
  for (const row of db.all('SELECT zone, ampere, monthly_rate FROM pricing')) {
    index.set(row.zone + '|' + row.ampere, toNum(row.monthly_rate));
  }
  return index;
}

function pricingZoneOf(zone) {
  return zone === 'barouk' ? 'الباروك' : zone === 'baissour' ? 'بيصور' : zone;
}

// LEFT JOIN that replaces the per-subscriber "SUM of unpaid debts" query.
const DEBT_JOIN = `
  LEFT JOIN (
    SELECT subscriber_id, COALESCE(SUM(amount), 0) AS total
    FROM debts WHERE settled = 0 AND invoice_id IS NULL GROUP BY subscriber_id
  ) d ON d.subscriber_id = s.id`;

const INJECT_KEYS = ['debtTotal', 'hasReadingThisMonth', 'x_rid'];

// The main list query carries the subscriber row, the aggregated debt total, an optional
// "already read this period" flag, and the id of the most recent reading. The reading itself
// is fetched separately (see lastReadingIndex) so that EVERY readings column survives -- an
// explicit column list would silently drop fields such as client_op_id.
function buildListQuery(where, params, wantHasReading, period) {
  let sql = `SELECT s.*, d.total AS debtTotal, lr.id AS x_rid
     FROM subscribers s
     ${DEBT_JOIN}
     LEFT JOIN (
       SELECT id, subscriber_id, ROW_NUMBER() OVER (PARTITION BY subscriber_id ORDER BY id DESC) AS rn
       FROM readings
     ) lr ON lr.subscriber_id = s.id AND lr.rn = 1`;
  if (wantHasReading) {
    sql += ` LEFT JOIN (SELECT DISTINCT subscriber_id FROM readings WHERE month = ? AND year = ?) hr
             ON hr.subscriber_id = s.id`;
    sql = sql.replace('d.total AS debtTotal', 'd.total AS debtTotal, hr.subscriber_id AS hasReadingThisMonth');
    params = [period.month, period.year, ...params];
  }
  sql += where;
  return { sql, params };
}

// Most recent reading per subscriber for the same subscriber set, in one query.
// Scoped with a sub-select rather than a big IN (...) list to stay well under
// SQLite's bound-parameter limit.
function lastReadingIndex(db, where, params) {
  const index = new Map();
  const sql = `SELECT * FROM (
      SELECT r.*, ROW_NUMBER() OVER (PARTITION BY r.subscriber_id ORDER BY r.id DESC) AS rn
      FROM readings r
    ) WHERE rn = 1
      AND subscriber_id IN (SELECT s.id FROM subscribers s ${where})`;
  for (const r of db.all(sql, params)) {
    const reading = { ...r };
    delete reading.rn;
    index.set(r.subscriber_id, castReading(reading));
  }
  return index;
}

function mapSubscriberRow(row, pricing, lastReadings, wantHasReading) {
  const sub = { ...row };
  const debtTotal = toNum(sub.debtTotal);
  const hasReadingThisMonth = !!sub.hasReadingThisMonth;
  for (const k of INJECT_KEYS) delete sub[k];

  const out = castSubscriber(sub);
  const rate = pricing.get(pricingZoneOf(sub.zone) + '|' + ampToStr(sub.ampere));
  out.monthly_rate = rate === undefined ? 0 : rate;
  out.debtTotal = debtTotal;
  out.lastReading = lastReadings.get(sub.id) || null;
  if (wantHasReading) out.hasReadingThisMonth = hasReadingThisMonth;
  return out;
}

// One-shot list load: 3 queries total regardless of subscriber count.
function loadSubscriberList(db, where, params, order, wantHasReading, period) {
  const q = buildListQuery(where, params, wantHasReading, period);
  const rows = db.all(q.sql + order, q.params);
  const lastReadings = lastReadingIndex(db, where, params);
  const pricing = pricingIndex(db);
  return rows.map(r => mapSubscriberRow(r, pricing, lastReadings, wantHasReading));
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
    const { zone, status, search, neighborhood, month, year } = req.query;
    // Which month the caller means. With none, the current billing period, so callers that never
    // knew about freezes (the collector app, older clients) see exactly what they saw before.
    const current = billingPeriod();
    const period = resolvePeriod(month, year);
    const frozenSql = notFrozenSql('s', period, current);
    let where = ' WHERE 1=1';
    const params = [];
    if (zone) { where += ' AND s.zone = ?'; params.push(zone); }
    if (status === 'active') { where += ' AND (' + frozenSql + ')'; params.push(period.month, period.year); }
    if (status === 'inactive') { where += ' AND NOT (' + frozenSql + ')'; params.push(period.month, period.year); }
    if (status === 'debt') { where += ' AND s.id IN (SELECT DISTINCT subscriber_id FROM debts d WHERE d.settled = 0)'; }
    if (search) { where += ' AND s.name LIKE ?'; params.push(`%${search}%`); }
    if (neighborhood) { where += ' AND s.neighborhood LIKE ?'; params.push(`%${neighborhood}%`); }

    const rows = loadSubscriberList(db, where, params, ' ORDER BY s.name', false, null);
    // Return is_active for the asked-for month rather than for "now", so the client's status tabs
    // and its bulk actions both line up with the period it is displaying.
    const frozen = frozenSet(db, period);
    res.json(rows.map(r => ({ ...r, is_active: isFrozenFor(r, frozen, period, current) ? 0 : 1 })));
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

router.get('/zone/:zone', auth, (req, res) => {
  try {
    const db = getDb();
    const { zone } = req.params;
    let where = ` WHERE s.zone = ?
      AND (s.is_active = 1 OR s.id IN (SELECT DISTINCT subscriber_id FROM debts WHERE settled = 0))`;
    const params = [zone];
    const hoodInput = req.query.neighborhood || (req.user.role === 'collector' ? req.user.neighborhood : '');
    if (hoodInput) {
      const hoods = String(hoodInput).split(',').map(h => h.trim()).filter(Boolean);
      if (hoods.length > 0) {
        const col = "substr(coalesce(s.neighborhood, s.meter_number, ''), 1, instr(coalesce(s.neighborhood, s.meter_number, ''), '/') - 1)";
        where += hoods.length === 1 ? ` AND ${col} = ?` : ` AND ${col} IN (${hoods.map(() => '?').join(',')})`;
        params.push(...hoods);
      }
    }
    const rows = loadSubscriberList(db, where, params, ' ORDER BY s.name', true, billingPeriod());
    // The roster is always about the period being read, never about a month someone picked.
    const period = billingPeriod();
    const frozen = frozenSet(db, period);
    res.json(rows.map(r => ({ ...r, is_active: isFrozenFor(r, frozen, period, period) ? 0 : 1 })));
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

router.get('/totals', auth, (req, res) => {
  try {
    const db = getDb();
    const { zone, month, year } = req.query;
    const m = parseInt(month, 10);
    const y = parseInt(year, 10);
    const current = billingPeriod();
    const requested = m >= 1 && m <= 12 && y > 2000;
    const scopeZone = zone ? ' AND s.zone = ?' : '';
    const scopeArgs = zone ? [zone] : [];
    // The all-time figure and the "which period has data" probe still follow the roster as it
    // stands: they describe facts already recorded, not who is frozen for the month on screen.
    const scope = ' FROM readings r JOIN subscribers s ON r.subscriber_id = s.id WHERE s.is_active = 1';
    const cumulative = toNum(db.get('SELECT COALESCE(SUM(r.consumption), 0) as c' + scope + scopeZone, scopeArgs).c);

    let cm = requested ? m : null;
    let cy = requested ? y : null;
    if (!cm || !cy) {
      // Default to the current billing period (the one collectors are reading into).
      const hasCurrent = db.get(
        'SELECT 1 as ok' + scope + ' AND r.month = ? AND r.year = ?' + scopeZone + ' LIMIT 1',
        [current.month, current.year, ...scopeArgs]
      );
      if (hasCurrent) {
        cm = current.month;
        cy = current.year;
      } else {
        // Nothing collected yet for this period: show the newest period that has readings.
        const latest = db.get('SELECT r.month as m, r.year as y' + scope + scopeZone + ' ORDER BY r.year DESC, r.month DESC LIMIT 1', scopeArgs);
        if (latest) { cm = latest.m; cy = latest.y; }
      }
    }
    if (!cm || !cy) { cm = current.month; cy = current.year; }
    const period = { month: cm, year: cy };

    // Everything from here on is scoped to that one period. Freezing a subscriber for another
    // month used to remove them from this month's figures too, which is the bleed.
    const periodActive = notFrozenSql('s', period, current);
    const subs = db.all(
      'SELECT s.id, s.zone, s.ampere, s.monthly_rate FROM subscribers s WHERE 1=1' +
      scopeZone + ' AND (' + periodActive + ')',
      [...scopeArgs, period.month, period.year]
    );
    // One pricing lookup for the whole page instead of one per subscriber.
    const pricing = pricingIndex(db);
    let fee = 0;
    for (const s of subs) {
      const rate = pricing.get(pricingZoneOf(s.zone) + '|' + ampToStr(s.ampere));
      fee += rate === undefined ? toNum(s.monthly_rate) : rate;
    }

    // الكيلوات المستهلكة must follow what the collector actually recorded, not stay 0 just
    // because no month/year was requested. With no period, fall back to the newest period
    // that has readings; also expose the all-time total.
    let consumption = 0;
    let withReadings = 0;
    const row = db.get(
      'SELECT COALESCE(SUM(r.consumption), 0) as c, COUNT(*) as n' +
      ' FROM readings r JOIN subscribers s ON r.subscriber_id = s.id WHERE (' + periodActive + ')' +
      ' AND r.month = ? AND r.year = ?' + scopeZone,
      [period.month, period.year, cm, cy, ...scopeArgs]
    );
    consumption = toNum(row.c);
    withReadings = row.n;
    const round2 = (v) => Math.round(v * 100) / 100;
    res.json({
      counted: subs.length,
      total_monthly_rate: round2(fee),
      total_consumption: round2(consumption),
      cumulative_consumption: round2(cumulative),
      with_readings: withReadings,
      month: cm || null,
      year: cy || null,
      requested_month: m || null,
      requested_year: y || null,
    });
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

router.get('/:id', auth, (req, res) => {
  try {
    const db = getDb();
    const sub = db.get('SELECT s.* FROM subscribers s WHERE s.id = ?', [req.params.id]);
    if (!sub) return res.status(404).json({ error: 'المشترك غير موجود' });

    const pricingZone = sub.zone === 'barouk' ? 'الباروك' : sub.zone === 'baissour' ? 'بيصور' : sub.zone;
    const ampereStr = ampToStr(sub.ampere);
    const pricing = findPricing(db, pricingZone, ampereStr, 'monthly_rate');
    const monthlyRateFromPricing = pricing ? pricing.monthly_rate : 0;

    const zoneName = sub.zone === 'barouk' ? 'الباروك' : sub.zone === 'baissour' ? 'بيصور' : sub.zone;

    const readings = db.all('SELECT * FROM readings WHERE subscriber_id = ? ORDER BY id DESC', [sub.id]).map(castReading);
    const invoices = db.all(`SELECT i.*, r.month, r.year, (SELECT COALESCE(SUM(amount), 0) FROM discounts WHERE invoice_id = i.id) as discount_amount FROM invoices i JOIN readings r ON i.reading_id = r.id WHERE i.subscriber_id = ? ORDER BY i.id DESC`, [sub.id]).map(castInvoice);
    // A debt tied to an invoice is that invoice's unpaid remainder, and the invoice below already
    // carries it as `remaining`. Totalling the row as well made a part-paid bill read as two months
    // of arrears on this screen, which is the figure the office chases the customer on.
    const openDebtWhere = 'subscriber_id = ? AND settled = 0 AND invoice_id IS NULL';
    const debts = db.all(`SELECT d.* FROM debts d WHERE d.subscriber_id = ? ORDER BY d.id DESC`, [sub.id]).map(castDebt);
    const total_debt = toNum(db.get(`SELECT COALESCE(SUM(amount), 0) as total FROM debts WHERE ${openDebtWhere}`, [sub.id]).total);

    res.json({
      id: sub.id,
      name: sub.name,
      ampere: ampereStr,
      phone: sub.phone || '',
      address: sub.address,
      neighborhood: sub.neighborhood,
      zone_name: zoneName,
      initial_reading: toNum(sub.initial_reading),
      monthly_rate: monthlyRateFromPricing,
      total_debt,
      is_active: toNum(sub.is_active),
      installation_value: toNum(sub.installation_value),
      installation_paid: toNum(sub.installation_paid),
      readings,
      invoices,
      debts,
      debtTotal: total_debt,
    });
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

router.post('/', auth, (req, res) => {
  try {
    const db = getDb();
    const { name, address, zone, ampere, neighborhood, initial_reading, meter_number, phone, installation_value, installation_paid } = req.body;
    if (!name || !zone || !ampere) return res.status(400).json({ error: 'الاسم والمنطقة والأمبير مطلوبة' });
    const reading = toNum(initial_reading);
    if (initial_reading !== undefined && (reading < 0 || isNaN(reading))) return res.status(400).json({ error: 'الرجاء إدخال قراءة العداد الابتدائية' });

    // The client may send the neighborhood either as the bare letter ("ح") or already composed
    // ("ح/56"). Strip any trailing "/<digits>" so the code is composed exactly once below.
    // Without this, a fully composed neighborhood produced "ح/56/56".
    const rawBase = (neighborhood || '').trim();
    const baseName = rawBase.replace(/\s*[\/\\]\s*\d+\s*$/, '').trim();
    let finalNeighborhood = baseName;
    let meterNumber = '';

    if (baseName) {
      // Extract a number the admin may have provided (letter/number) -> otherwise auto-assign.
      // Accept both the composed form and a bare number, since the admin may type either.
      const supplied = (meter_number || '').trim();
      const m = /^[\u0600-\u06FF]+\s*[\/\\]\s*(\d+)\s*$/.exec(supplied) || /^\s*(\d+)\s*$/.exec(supplied);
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

    const id = db.insert('INSERT INTO subscribers (name, address, zone, zone_id, ampere, monthly_rate, neighborhood, initial_reading, meter_number, phone, installation_value, installation_paid) VALUES (?, ?, ?, ?, ?, 0, ?, ?, ?, ?, ?, ?)', [name, address || '', zone, zoneId, normAmpere(ampere) || '10A', finalNeighborhood, reading, meterNumber, phone || '', toNum(installation_value), installation_paid === undefined ? 1 : (installation_paid ? 1 : 0)]);
    res.json({ id, name, neighborhood: finalNeighborhood, meter_number: meterNumber, message: 'تمت الإضافة - الحي: ' + finalNeighborhood });
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

router.put('/bulk-status', auth, (req, res) => {
  try {
    const db = getDb();
    const { ids, is_active, month, year } = req.body;
    if (!Array.isArray(ids) || ids.length === 0 || ids.length > 500) {
      return res.status(400).json({ error: 'قائمة المشتركين مطلوبة' });
    }
    if (is_active === undefined || is_active === null) {
      return res.status(400).json({ error: 'الحالة مطلوبة' });
    }
    const statusVal = is_active ? 1 : 0;
    // The freeze applies to the month the caller is looking at. With no month given it means the
    // period being collected right now, which is what every older client means by "frozen".
    const period = resolvePeriod(month, year);
    for (const id of ids) {
      const n = parseInt(id, 10);
      if (isNaN(n)) continue;
      applyFreeze(db, n, statusVal === 0, period);
    }
    res.json({ success: true, updated: ids.length, is_active: statusVal, month: period.month, year: period.year });
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

router.put('/:id', auth, (req, res) => {
  try {
    const db = getDb();
    const { id } = req.params;
    const { name, address, zone, ampere, monthly_rate, is_active, neighborhood, initial_reading, meter_number, phone, installation_value, installation_paid } = req.body;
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
    if (installation_value !== undefined) {
      db.run('UPDATE subscribers SET installation_value = ? WHERE id = ?', [toNum(installation_value), id]);
    }
    if (installation_paid !== undefined) {
      db.run('UPDATE subscribers SET installation_paid = ? WHERE id = ?', [installation_paid ? 1 : 0, id]);
    }
    // Partial update: only the fields actually sent are written, so a caller that just wants to
    // change العداد الحالي cannot wipe the subscriber's name, zone, phone, etc.
    const sets = [];
    const params = [];
    const put = (col, value) => { sets.push(col + ' = ?'); params.push(value); };
    if (name !== undefined) put('name', name);
    if (address !== undefined) put('address', address);
    if (zone !== undefined) { put('zone', zone); put('zone_id', zoneId); }
      if (ampere !== undefined) put('ampere', normAmpere(ampere) || '10A');
    if (monthly_rate !== undefined) put('monthly_rate', monthly_rate);
    if (neighborhood !== undefined) put('neighborhood', neighborhood || '');
    if (initial_reading !== undefined) put('initial_reading', toNum(initial_reading));
    if (meter_number !== undefined) put('meter_number', meter_number || '');
    if (phone !== undefined) put('phone', phone || '');
    if (sets.length > 0) {
      db.run('UPDATE subscribers SET ' + sets.join(', ') + ' WHERE id = ?', [...params, id]);
    }
    // Explicit on/off is not month scoped: تفعيل brings the subscriber back everywhere and
    // تعطيل takes them out of the period being worked, so the freeze record follows the column.
    if (is_active !== undefined) cacheFrozenNow(db, parseInt(id, 10), !is_active);
    res.json({ message: 'تم التحديث' });
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

router.put('/:id/phone', auth, (req, res) => {
  try {
    const db = getDb();
    const { id } = req.params;
    const { phone } = req.body;
    const sub = db.get('SELECT id FROM subscribers WHERE id = ?', [id]);
    if (!sub) return res.status(404).json({ error: 'المشترك غير موجود' });
    db.run('UPDATE subscribers SET phone = ? WHERE id = ?', [String(phone || '').trim(), id]);
    res.json({ message: 'تم تحديث رقم الهاتف', phone: String(phone || '').trim() });
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

/**
 * Admin-only "تصفير العداد": sets the running meter counter back to zero.
 *
 * The collector app derives the next reading's "العداد السابق" from the newest reading's
 * new_reading (or initial_reading when the meter has never been read), so zeroing the counter means
 * setting initial_reading to 0 and, when a reading already exists, setting that reading's counter to
 * 0 as the new baseline.
 *
 * The already-billed amount is deliberately left alone: consumption, amount_due, the linked invoice
 * and any debt are not recomputed, because the periods before the reset were really consumed and
 * already charged. Only the baseline the next reading starts from changes.
 */
router.put('/:id/reset-counter', auth, adminOnly, (req, res) => {
  try {
    const db = getDb();
    const id = req.params.id;
    const sub = db.get('SELECT * FROM subscribers WHERE id = ?', [id]);
    if (!sub) return res.status(404).json({ error: 'المشترك غير موجود' });

    db.run('UPDATE subscribers SET initial_reading = 0 WHERE id = ?', [id]);

    const latest = db.get(
      'SELECT * FROM readings WHERE subscriber_id = ? ORDER BY year DESC, month DESC, id DESC LIMIT 1',
      [id]
    );

    if (latest) {
      const prevOld = Number(latest.old_reading) || 0;
      db.run('UPDATE readings SET old_reading = 0, new_reading = 0 WHERE id = ?', [latest.id]);
      db.insert(
        `INSERT INTO reading_corrections
            (reading_id, subscriber_id, old_reading, new_reading, old_consumption, new_consumption, reason, corrected_by, corrected_by_name, invoice_adjusted, was_old_reading, now_old_reading)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
        [latest.id, Number(id), Number(latest.new_reading) || 0, 0,
          Number(latest.consumption) || 0, Number(latest.consumption) || 0,
          'تصفير العداد', req.user.id, req.user.name || null, 0, prevOld, 0]
      );
    }

    res.json({
      message: 'تم تصفير العداد',
      initial_reading: 0,
      reset_reading_id: latest ? latest.id : null,
    });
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
    cacheFrozenNow(getDb(), parseInt(req.params.id, 10), true);
    res.json({ message: 'تم التعطيل' });
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

router.put('/:id/activate', auth, (req, res) => {
  try {
    cacheFrozenNow(getDb(), parseInt(req.params.id, 10), false);
    res.json({ message: 'تم التفعيل' });
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

module.exports = router;
