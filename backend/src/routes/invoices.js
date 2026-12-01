const express = require('express');
const { getDb } = require('../database');
const { auth, adminOnly } = require('../middleware/auth');
const { getOfficeId, recordCollection, toNum } = require('../lib/collections');
const { normalizeReadingDate } = require('../utils/date');
const { billingPeriod } = require('../utils/period');
const { findPricing } = require('../lib/pricing');
const { resolvePeriod, notFrozenSql, notFrozenForReadingSql } = require('../lib/freeze');
const { round2, asStored } = require('../utils/money');

const router = express.Router();

// A normal invoice replaced by a special one is retired, not deleted. Its row stays as the record
// of what the collector would otherwise have charged, but it must not reach anybody: not the
// collector chasing the client, and not the reports, which would otherwise count the same period
// twice. Money the collector really did take is untouched, because a collector's balance is built
// from receipt_payments, not from this row.
function supersedeNormalInvoices(db, readingId, subscriberId, month, year, specialInvoiceId) {
  const normals = db.all(
    'SELECT id FROM invoices WHERE reading_id = ? AND subscriber_id = ? AND COALESCE(is_special, 0) = 0 AND superseded_by IS NULL',
    [readingId, subscriberId]
  );
  if (!normals.length) return [];
  for (const n of normals) {
    db.run('UPDATE invoices SET superseded_by = ? WHERE id = ?', [specialInvoiceId, n.id]);
  }
// The period is now billed privately, so the open debt this bill raised goes with it. The special
    // invoice carries the client's outstanding amount instead, and that is the admin's business, not
    // a collector's. Only the superseded bills' own remainders are settled: a debt that merely
    // shares the month is somebody else's money and stays collectable.
    for (const n of normals) {
      db.run('UPDATE debts SET settled = 1 WHERE subscriber_id = ? AND invoice_id = ? AND settled = 0',
        [subscriberId, n.id]);
    }
  return normals.map(n => n.id);
}

/**
 * The zone name a pricing tier is filed under.
 *
 * Some callers still pass the old latin zone ids, and pricing rows are saved under the Arabic
 * name, so an alias is looked up before the tier search or the rate would come back as nothing.
 */
function pricingZoneName(zone) {
  if (zone === 'barouk') return 'الباروك';
  if (zone === 'baissour') return 'بيصور';
  return zone;
}

/**
 * The subscriber's meter rating as a tier label.
 *
 * The rating is a number on some rows and a string on others, and a tier is only ever found by its
 * label, so it is normalised once here rather than in each route that needs it.
 */
function ampereLabel(ampere) {
  if (typeof ampere === 'number') return `${Math.round(ampere)}A`;
  if (typeof ampere === 'string' && ampere.trim()) return ampere.trim();
  return '0A';
}

/**
 * Attaches `kwh_rate` and `monthly_rate` to an invoice row: the prices actually charged for it.
 *
 * A special invoice carries its own prices and deliberately ignores the zone settings, so it shows
 * those. Everything else is billed at the zone's tier for the subscriber's meter rating, with the
 * rate saved on the subscriber as a fallback for a zone with no tier row.
 */
function attachRates(db, invoice) {
  if (!invoice) return invoice;
  invoice.ampere = ampereLabel(invoice.ampere);
  if (Number(invoice.is_special) === 1) {
    invoice.kwh_rate = toNum(invoice.special_kwh_rate);
    invoice.monthly_rate = toNum(invoice.special_subscription);
    return invoice;
  }
  const tier = findPricing(db, pricingZoneName(invoice.zone), invoice.ampere);
  invoice.kwh_rate = tier ? toNum(tier.kwh_rate) : 0;
  // A tier saved as 0 is a tier that was never filled in, so the subscriber's own rate is the
  // better answer than charging nothing.
  invoice.monthly_rate = tier ? toNum(tier.monthly_rate) || toNum(invoice.monthly_rate) : toNum(invoice.monthly_rate);
  return invoice;
}

function attachRatesToAll(db, invoices) {
  for (const inv of invoices) attachRates(db, inv);
  return invoices;
}

router.get('/', auth, (req, res) => {
  try {
    const db = getDb();
    const { month, year, collector_id, collected_by, status, subscriber_id, zone, neighborhood, issued, superseded } = req.query;
    let where = ' WHERE 1=1';
    let summaryWhere = ' WHERE 1=1';
    const params = [];
    const summaryParams = [];
    const add = (clause, val) => { where += clause; params.push(val); summaryWhere += clause; summaryParams.push(val); };
    // A normal invoice replaced by a special one is retired. It is left out of the list and of the
    // money totals so the collector is never still chasing a client the admin has billed privately.
    // The admin can still look at the retired rows with ?superseded=1.
    if (req.user.role === 'collector' || superseded !== '1') {
      where += ' AND i.superseded_by IS NULL';
      summaryWhere += ' AND i.superseded_by IS NULL';
    }
    // Collectors only see invoices released by the admin (issued=1). Admins can filter with ?issued=
    if (req.user.role === 'collector') {
      where += ' AND i.issued = 1';
      summaryWhere += ' AND i.issued = 1';
      // Special invoices ("فواتير خاصة") are raised privately by the admin for an individual
      // account. They are deliberately kept out of the collectors' list and out of the totals
      // they see, so a collector is never shown or asked to collect someone else's private
      // invoice. Admins keep full visibility through the فواتير خاصة tab and this list.
      where += ' AND COALESCE(i.is_special, 0) = 0';
      summaryWhere += ' AND COALESCE(i.is_special, 0) = 0';
      // Nothing is left to collect on a bill whose whole amount moved to the client's debts, and the
      // collector is asking for that money as دين سابق now.
      const notAllCarried = ' AND NOT (COALESCE(i.carried_amount, 0) > 0 AND COALESCE(i.paid, 0) = 0)';
      where += notAllCarried;
      summaryWhere += notAllCarried;
    } else if (issued === '0' || issued === '1') {
      add(' AND i.issued = ?', issued);
    }
    if (month) add(' AND r.month = ?', month);
    if (year) add(' AND r.year = ?', year);
    // collector_id is the meter reader (readings.collector_id). collected_by is the account that
    // actually took the money (receipt_payments.collector_id). They are different people whenever
    // one collector reads and another collects, so the list is filtered on the collector's own
    // receipts: picking a name must answer "what did this collector collect", not "what did he read".
    if (collector_id) add(' AND r.collector_id = ?', collector_id);
    if (collected_by) {
      const clause = ' AND EXISTS (SELECT 1 FROM receipt_payments rp WHERE rp.invoice_id = i.id AND rp.collector_id = ?)';
      where += clause; params.push(collected_by);
      summaryWhere += clause; summaryParams.push(collected_by);
    }
    if (subscriber_id) add(' AND i.subscriber_id = ?', subscriber_id);
    if (zone) add(' AND s.zone = ?', zone);
    if (neighborhood) {
      const hoods = neighborhood.split(',').map(h => h.trim()).filter(Boolean);
      if (hoods.length > 0) {
        const col = "substr(coalesce(s.neighborhood, s.meter_number, ''), 1, instr(coalesce(s.neighborhood, s.meter_number, ''), '/') - 1)";
        const clause = hoods.length === 1 ? ` AND ${col} = ?` : ` AND ${col} IN (${hoods.map(() => '?').join(',')})`;
        where += clause;
        params.push(...hoods);
        summaryWhere += clause;
        summaryParams.push(...hoods);
      }
    }
    if (status) {
      const statuses = status.split(',');
      if (statuses.length === 1) { where += ' AND i.status = ?'; params.push(status); }
      else { where += ` AND i.status IN (${statuses.map(() => '?').join(',')})`; params.push(...statuses); }
    }

    const from = ' FROM invoices i JOIN subscribers s ON i.subscriber_id = s.id JOIN readings r ON i.reading_id = r.id LEFT JOIN users u ON r.collector_id = u.id';

    const summary = {
      paid: db.get(`SELECT COUNT(*) as count, COALESCE(SUM(i.total), 0) as total${from}${summaryWhere} AND i.status = 'paid' AND NOT (COALESCE(i.carried_amount, 0) > 0 AND COALESCE(i.paid, 0) = 0)`, summaryParams),
      // A partially paid invoice's card shows what was actually taken on it, not the bill's face
      // value: the office reads this card as money collected, and SUM(total) would add the still
      // unpaid remainder of every part-paid bill into a figure that is meant to be cash.
      partial: db.get(`SELECT COUNT(*) as count, COALESCE(SUM(i.paid), 0) as total${from}${summaryWhere} AND i.status = 'partial'`, summaryParams),
      unpaid: db.get(`SELECT COUNT(*) as count, COALESCE(SUM(i.total), 0) as total${from}${summaryWhere} AND i.status = 'debt'`, summaryParams),
    };

    // What this collector actually took, counted off the receipt ledger rather than off invoice
    // status. An invoice can sit "debt" while the collector has already taken part of it, and the
    // office asks for collected totals, not invoice statuses. COUNT(DISTINCT) keeps one invoice
    // from counting twice when it was paid in more than one receipt.
    const collectedClause = collected_by ? ' AND rp.collector_id = ?' : '';
    summary.collected = db.get(
      `SELECT COUNT(DISTINCT rp.invoice_id) as count, COALESCE(SUM(rp.amount), 0) as total
       FROM receipt_payments rp JOIN invoices i ON i.id = rp.invoice_id
       JOIN subscribers s ON s.id = i.subscriber_id JOIN readings r ON r.id = i.reading_id
       ${summaryWhere}${collectedClause}`,
      collected_by ? [...summaryParams, collected_by] : summaryParams
    );

    // old_debt_total: what the customer already owed before this bill, so the card can show the
    // two parts separately (this month plus what came before) the way the receipt does.
    // Invoice-linked debts are left out: they are an unpaid invoice's own remainder, which the card
    // already shows as the invoice's remaining, and counting both would bill the same money twice.
    // What is left matches the "دين سابق" the receipt prints, so the card and the paper agree.
    const invoices = db.all(`SELECT i.*, s.name as subscriber_name, s.zone, s.ampere, s.meter_number, s.neighborhood, s.phone as subscriber_phone, s.is_active, s.installation_value, s.installation_paid, u.name as collector_name, r.month, r.year, r.old_reading, r.new_reading, r.consumption, (SELECT COALESCE(SUM(amount), 0) FROM discounts WHERE invoice_id = i.id) as discount_amount,
      (SELECT COALESCE(SUM(d.amount), 0) FROM debts d
        WHERE d.subscriber_id = i.subscriber_id AND d.settled = 0 AND d.invoice_id IS NULL) as old_debt_total,
      (SELECT cu.name FROM receipt_payments rp JOIN users cu ON cu.id = rp.collector_id
        WHERE rp.invoice_id = i.id ORDER BY rp.id DESC LIMIT 1) as collected_by_name
      ${from}${where} ORDER BY i.id DESC`, params);
    attachRatesToAll(db, invoices);

    if (req.query.debtors === 'true' || req.query.debtors === '1' || req.query.frozen === 'true' || req.query.frozen === '1') {
      const hoods = (neighborhood || '').split(',').map(h => h.trim()).filter(Boolean);
      const hoodWhere = hoods.length > 0 ? (() => {
        const col = "substr(coalesce(s.neighborhood, s.meter_number, ''), 1, instr(coalesce(s.neighborhood, s.meter_number, ''), '/') - 1)";
        return hoods.length === 1 ? ` AND ${col} = ?` : ` AND ${col} IN (${hoods.map(() => '?').join(',')})`;
      })() : '';
      // Which month's مجمد tab this is. With no month the answer is the period being collected
      // now, which is the only thing the old `s.is_active = 0` could ever answer, so it also
      // dropped the subscriber from every other month's tab at the same time.
      const freezePeriod = resolvePeriod(month, year);
      const freezeCurrent = billingPeriod();
      const debtorsRaw = db.all(`
        SELECT s.id as subscriber_id, s.name as subscriber_name, s.zone, s.ampere, s.meter_number, s.is_active,
          (SELECT COALESCE(SUM(d.amount), 0) FROM debts d WHERE d.subscriber_id = s.id AND d.settled = 0) as debt_total
        FROM subscribers s
        WHERE s.zone = ? AND NOT (${notFrozenSql('s', freezePeriod, freezeCurrent)})
          AND s.id IN (SELECT DISTINCT subscriber_id FROM debts WHERE settled = 0)
          ${hoodWhere}
        ORDER BY s.name
      `, [zone, freezePeriod.month, freezePeriod.year, ...hoods.length === 1 ? [hoods[0]] : hoods]);
      const debtors = [];
      for (const d of debtorsRaw) {
        const debtTotal = typeof d.debt_total === 'number' ? d.debt_total : 0;
        if (debtTotal <= 0) continue;
        debtors.push({
          subscriber_id: d.subscriber_id,
          subscriber_name: d.subscriber_name,
          zone: d.zone,
          ampere: d.ampere,
          meter_number: d.meter_number || '',
          // Reported as frozen for the displayed month, which is what the subscriber list returns
          // for that month too; the stored column is about the period being collected right now.
          is_active: 0,
          total: debtTotal,
          paid: 0,
          remaining: debtTotal,
          status: 'debt',
          month: month ? parseInt(month, 10) : null,
          year: year ? parseInt(year, 10) : null,
          // The collector app has a tab of its own for مجمد accounts. These rows are the frozen
          // ones, so the flag is what lets that tab show them separately from the plain debtors.
          is_frozen: 1,
          is_debt_only: 1,
          debt_total: debtTotal,
        });
      }
      const debtSum = debtors.reduce((sum, d) => sum + d.debt_total, 0);
      return res.json({ summary: { debtors: { count: debtors.length, total: debtSum } }, invoices: debtors });
    }

    res.json({ summary, invoices });
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

router.get('/subscriber/:subscriberId', auth, (req, res) => {
  try {
    const db = getDb();
    const { month, year } = req.query;
    if (!month || !year) return res.status(400).json({ error: 'الشهر والسنة مطلوبان' });
    // A retired invoice is not this subscriber's statement any more: the admin replaced it with a
    // private special invoice, so it must not be handed to a collector for collection.
    const invoice = db.get(`
      SELECT i.*, s.name as subscriber_name, s.zone, s.ampere, s.address,
             s.installation_value, s.installation_paid,
             r.old_reading, r.new_reading, r.consumption, r.month, r.year, r.amount_due
      FROM invoices i
      JOIN subscribers s ON i.subscriber_id = s.id
      JOIN readings r ON i.reading_id = r.id
      WHERE i.subscriber_id = ? AND r.month = ? AND r.year = ?
        AND (i.superseded_by IS NULL OR ? = 1)
      ORDER BY i.id DESC LIMIT 1
    `, [req.params.subscriberId, month, year, req.user.role === 'admin' && req.query.superseded === '1' ? 1 : 0]);
    if (!invoice) return res.json({ exists: false });
    // Collectors may only collect invoices the admin has issued
    if (req.user.role === 'collector' && (!invoice.issued || invoice.issued !== 1)) {
      return res.json({ exists: false });
    }
    // A special invoice is private to the admin; a collector must not be offered it for
    // collection, so it reads as if this subscriber simply has no invoice for the period.
    if (req.user.role === 'collector' && Number(invoice.is_special) === 1) {
      return res.json({ exists: false });
    }
    attachRates(db, invoice);
    const discount = db.get('SELECT COALESCE(SUM(amount), 0) as total_discount FROM discounts WHERE invoice_id = ?', [invoice.id]);
    invoice.discount = discount ? discount.total_discount : 0;
    invoice.original_amount = invoice.total + invoice.discount;
    const prevDebt = db.get('SELECT COALESCE(SUM(amount), 0) as total FROM debts WHERE subscriber_id = ? AND settled = 0 AND invoice_id IS NULL', [invoice.subscriber_id]);
    invoice.previous_debt = prevDebt ? prevDebt.total : 0;
    res.json({ exists: true, invoice });
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

/**
 * Clients who have a reading for the period but no bill yet.
 *
 * The batch generator skips anyone who already has an invoice, so a client missed by an earlier run
 * (or read after it) has no bill and no obvious way to get one. This lists exactly those, so the
 * admin can flag one and raise it on its own. Declared before `/:id` so it is not read as an id.
 */
router.get('/missing', auth, (req, res) => {
  try {
    const db = getDb();
    const { zone, month, year } = req.query;
    if (!zone) return res.status(400).json({ error: 'المنطقة مطلوبة' });
    // month/year narrow this to a single period; omitted, every period still waiting for a bill is
    // returned, so a client read late in any month can be found by name without picking the month.
    const params = [zone];
    let periodFilter = '';
    if (month && year) {
      periodFilter = ' AND r.month = ? AND r.year = ?';
      params.push(month, year);
    }
    // A subscriber frozen for the reading's month pays no subscription, so a frozen meter that did
    // not move has nothing to bill and is not offered. One that did move is still billed its kWh.
    const notFrozen = notFrozenForReadingSql('s', 'r');
    const rows = db.all(
      `SELECT r.id as reading_id, s.id as subscriber_id, s.name as subscriber_name,
              s.meter_number, s.ampere, s.neighborhood, r.month, r.year
       FROM readings r
       JOIN subscribers s ON r.subscriber_id = s.id
       WHERE s.zone = ?${periodFilter}
         AND r.id NOT IN (SELECT reading_id FROM invoices WHERE reading_id IS NOT NULL)
         AND ((${notFrozen.sql}) OR COALESCE(r.consumption, 0) > 0)
       ORDER BY r.year DESC, r.month DESC, s.name`,
      [...params, ...notFrozen.params]
    );
    res.json(rows);
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

router.get('/:id', auth, (req, res) => {
  try {
    const db = getDb();
    const invoice = db.get(`SELECT i.*, s.name as subscriber_name, s.address, s.zone, s.ampere, s.monthly_rate,
      s.installation_value, s.installation_paid,
      u.name as collector_name, r.old_reading, r.new_reading, r.consumption, r.month, r.year, r.date as reading_date, r.photo_uri, r.amount_due
      FROM invoices i JOIN subscribers s ON i.subscriber_id = s.id
      JOIN readings r ON i.reading_id = r.id
      LEFT JOIN users u ON r.collector_id = u.id WHERE i.id = ?`, [req.params.id]);
    if (!invoice) return res.status(404).json({ error: 'الفاتورة غير موجودة' });
    attachRates(db, invoice);
    // Special invoices stay private to the admin. A collector guessing an id must not be able to
    // open one, so it is reported as not found rather than as forbidden.
    if (req.user.role === 'collector' && Number(invoice.is_special) === 1) {
      return res.status(404).json({ error: 'الفاتورة غير موجودة' });
    }
    // Likewise a retired invoice is not a collector's to open: the admin replaced it.
    if (req.user.role === 'collector' && invoice.superseded_by != null) {
      return res.status(404).json({ error: 'الفاتورة غير موجودة' });
    }

    // The prices are not worked out again here. attachRates above already resolved them, and a
    // second lookup from the zone settings would overwrite a special invoice's own prices.

    const discount = db.get('SELECT COALESCE(SUM(amount), 0) as total_discount FROM discounts WHERE invoice_id = ?', [invoice.id]);
    invoice.discount = discount ? discount.total_discount : 0;
    invoice.original_amount = invoice.total + invoice.discount;

    const prevDebt = db.get(
      'SELECT COALESCE(SUM(amount), 0) as total FROM debts WHERE subscriber_id = ? AND settled = 0 AND invoice_id IS NULL',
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
      'INSERT INTO invoices (reading_id, subscriber_id, total, paid, remaining, status, invoice_number, issued) VALUES (?, ?, ?, 0, ?, ?, ?, 0)',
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

    attachRates(db, invoice);

    const discount = db.get(
      'SELECT COALESCE(SUM(amount), 0) as total_discount FROM discounts WHERE invoice_id = ?',
      [id]
    );
    invoice.discount = discount ? discount.total_discount : 0;
    invoice.original_amount = invoice.total + invoice.discount;

    const prevDebt = db.get(
      'SELECT COALESCE(SUM(amount), 0) as total FROM debts WHERE subscriber_id = ? AND settled = 0 AND invoice_id IS NULL',
      [subscriber_id]
    );
    invoice.previous_debt = prevDebt ? prevDebt.total : 0;

    res.json(invoice);
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

/**
 * What a reading is billed: the electricity used (consumption × kWh rate) plus the monthly
 * subscription. A subscriber frozen (مجمد) for the month pays no subscription, only electricity
 * actually used, so a frozen meter that did not move costs nothing. With no price tier on file the
 * reading's own figure is used, and for a frozen meter that did not move that is nothing too.
 */
function priceReading(pricing, consumption, fallbackAmount, frozen) {
  const used = toNum(consumption);
  let amount;
  if (pricing) {
    const kwhRate = toNum(pricing.kwh_rate);
    const energy = kwhRate > 0 ? used * kwhRate : 0;
    amount = energy + (frozen ? 0 : toNum(pricing.monthly_rate));
  } else {
    amount = frozen && used <= 0 ? 0 : toNum(fallbackAmount);
  }
  return Math.round(amount * 100) / 100;
}

router.post('/generate-batch', auth, (req, res) => {
  try {
    const db = getDb();
    const { zone, month, year, subscriber_id } = req.body;
    if (!zone || !month || !year) return res.status(400).json({ error: 'المنطقة والشهر والسنة مطلوبون' });

    // With a subscriber_id the same run is narrowed to that one client, which is how the admin
    // raises a single bill for someone the batch missed. Without it, it is the whole zone as before.
    const subFilter = subscriber_id ? ' AND r.subscriber_id = ?' : '';
    const subParams = subscriber_id ? [subscriber_id] : [];

    // A subscriber frozen (مجمد) for the month pays no monthly subscription. Electricity actually
    // used is still charged; with nothing used, no bill is raised at all (see priceReading).
    const notFrozen = notFrozenForReadingSql('s', 'r');
    const readings = db.all(`
      SELECT r.*, s.ampere, s.zone as sub_zone, NOT (${notFrozen.sql}) AS is_frozen
      FROM readings r
      JOIN subscribers s ON r.subscriber_id = s.id
      WHERE s.zone = ? AND r.month = ? AND r.year = ?${subFilter}
        AND r.id NOT IN (SELECT reading_id FROM invoices WHERE reading_id IS NOT NULL)
    `, [...notFrozen.params, zone, month, year, ...subParams]);

    let createdCount = 0;
    let totalAmount = 0;
    let skippedFrozen = 0;

    for (const reading of readings) {
      // The same normalisation the receipt uses, so a bill raised here and a bill printed there
      // are priced off one and the same tier.
      const rating = ampereLabel(reading.ampere);
      const pricing = findPricing(db, pricingZoneName(reading.sub_zone), rating);
      const frozen = Number(reading.is_frozen) === 1;

      const amountDue = priceReading(pricing, reading.consumption, reading.amount_due, frozen);
      // Frozen and nothing used: there is nothing to bill.
      if (frozen && amountDue <= 0) { skippedFrozen++; continue; }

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
        'INSERT INTO invoices (reading_id, subscriber_id, total, paid, remaining, status, invoice_number, issued) VALUES (?, ?, ?, 0, ?, ?, ?, 0)',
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

    res.json({ success: true, created: createdCount, total_amount: totalAmount, skipped_frozen: skippedFrozen });
  } catch (err) { res.status(500).json({ error: err.message }); }
});

// "إصدار الفواتير": flip draft invoices (issued=0) for a zone+month+year to issued=1 so they
// become visible to collectors. Admin-only action.
router.post('/issue-batch', auth, (req, res) => {
  try {
    const db = getDb();
    const { zone, month, year } = req.body;
    if (!zone || !month || !year) return res.status(400).json({ error: 'المنطقة والشهر والسنة مطلوبون' });

    // A retired invoice is never issued, so "إصدار الفواتير" cannot hand a client back to a
    // collector after the admin has already billed them privately.
    const draft = db.get(`
      SELECT COUNT(*) as n FROM invoices i
      JOIN readings r ON i.reading_id = r.id
      JOIN subscribers s ON i.subscriber_id = s.id
      WHERE s.zone = ? AND r.month = ? AND r.year = ? AND i.issued = 0 AND i.superseded_by IS NULL
    `, [zone, month, year]);

    db.run(`
      UPDATE invoices SET issued = 1 WHERE id IN (
        SELECT i.id FROM invoices i
        JOIN readings r ON i.reading_id = r.id
        JOIN subscribers s ON i.subscriber_id = s.id
        WHERE s.zone = ? AND r.month = ? AND r.year = ? AND i.issued = 0 AND i.superseded_by IS NULL
      )
    `, [zone, month, year]);

    res.json({ success: true, issued: draft ? draft.n : 0 });
  } catch (err) { res.status(500).json({ error: err.message }); }
});

/**
 * Deletes an invoice and raises a fresh one from the same reading.
 *
 * The office raises an invoice once and then cannot change it, so a bill made against a wrong
 * price, or against a reading that should never have been billed at all, can only be dealt with by
 * deleting the row by hand. This does both halves in one step: the old invoice goes, and a new one
 * is priced from the reading as it stands today, which is the whole point of asking for it again.
 *
 * Safety rules, because an invoice is money:
 *
 * - Admin only. A collector can neither read nor delete an invoice outside their own work, so this
 *   stays on the admin side with the rest of the billing actions.
 * - Refused once any money has been taken against it. Deleting a paid invoice would erase the
 *   receipt and break the office's own income figures, which are built from receipt_payments. The
 *   money stays either way, but the bill would stop matching it.
 * - The reading is never touched. Regenerating prices the same reading; only the bill is replaced.
 * - Discounts already attached to the invoice are kept and moved onto the new one, so a discount
 *   the office granted is not quietly lost by reissuing the bill. Any discount that does not fit
 *   the new total is capped, never applied past what is owed.
 * - The old invoice is retired rather than deleted outright, the same way a special invoice retires
 *   a normal one. Its row stays as the record of what was billed before, but superseded_by keeps it
 *   out of the reports and away from collectors, so nothing is counted twice.
 */
router.post('/:id/regenerate', auth, adminOnly, (req, res) => {
  try {
    const db = getDb();
    const id = req.params.id;

    const invoice = db.get(
      `SELECT i.*, r.month, r.year, r.consumption, r.old_reading, r.new_reading,
              s.zone AS sub_zone, s.ampere AS sub_ampere
       FROM invoices i
       LEFT JOIN readings r ON i.reading_id = r.id
       LEFT JOIN subscribers s ON i.subscriber_id = s.id
       WHERE i.id = ?`, [id]);
    if (!invoice) return res.status(404).json({ error: 'الفاتورة غير موجودة' });

    if (invoice.superseded_by != null) {
      return res.status(400).json({ error: 'هذه الفاتورة مستبدلة بفاتورة أخرى' });
    }
    // Re-pricing the whole reading would bill again the money now standing as the client's debt.
    if (toNum(invoice.carried_amount) > 0) {
      return res.status(400).json({ error: 'هذه الفاتورة مرحّلة إلى الديون، صحّحها من شاشة الديون' });
    }
    if (toNum(invoice.paid) > 0) {
      return res.status(400).json({ error: 'لا يمكن إعادة إصدار فاتورة عليها دفعة مسجلة' });
    }
    if (!invoice.reading_id) {
      return res.status(400).json({ error: 'الفاتورة الخاصة لا تحتوي على قراءة، لا يمكن إعادة إصدارها' });
    }

    const month = invoice.month, year = invoice.year;
    const subscriberId = invoice.subscriber_id;

    // Anything already raised for this very invoice must not be left orphaned: the old bill is being
    // replaced, so its own remainder goes with it. Settling the whole period here also wiped debts
    // that were never part of this bill, writing off money nobody had paid.
    db.run('UPDATE debts SET settled = 1 WHERE subscriber_id = ? AND invoice_id = ? AND settled = 0',
      [subscriberId, id]);
    db.run(
      `UPDATE debts SET settled = 1, invoice_id = ?
       WHERE subscriber_id = ? AND invoice_id IS NULL AND original_month = ? AND original_year = ?
         AND settled = 0 AND round(amount, 2) = round(?, 2)`,
      [id, subscriberId, month, year, toNum(invoice.total)]);

    // Retire the old row so the reports and the collectors' list both skip it. superseded_by is set
    // to the new invoice's id below, once that id is known.
    const reading = db.get('SELECT * FROM readings WHERE id = ?', [invoice.reading_id]);

    // Price the reading as it stands today, using the same tier search the batch generator uses, so
    // a regenerated bill is not quietly priced by a different rule than an original one.
    const rating = ampereLabel(invoice.sub_ampere);
    const pricing = findPricing(db, pricingZoneName(invoice.sub_zone), rating);

    // A subscriber frozen for the bill's month pays no monthly subscription here either.
    const notFrozen = notFrozenForReadingSql('s', 'r');
    const frozenRow = db.get(
      `SELECT NOT (${notFrozen.sql}) AS is_frozen FROM readings r JOIN subscribers s ON s.id = r.subscriber_id WHERE r.id = ?`,
      [...notFrozen.params, invoice.reading_id]);
    const amountDue = priceReading(pricing, reading?.consumption, reading?.amount_due, Number(frozenRow?.is_frozen) === 1);

    // Discounts the office granted for this period, whether they were already attached to the old
    // invoice or were still waiting to be applied.
    const discounts = db.all(
      `SELECT * FROM discounts
       WHERE subscriber_id = ? AND month = ? AND year = ?
         AND (invoice_id IS NULL OR invoice_id = 0 OR invoice_id = ?)`,
      [subscriberId, month, year, id]);
    let discountTotal = discounts.reduce((s, d) => s + toNum(d.amount), 0);
    // A discount can no longer be bigger than the bill it is applied to. Capping it keeps the
    // invoice arithmetic honest instead of writing a negative total.
    const capped = Math.min(discountTotal, amountDue);
    const finalAmount = Math.round(Math.max(0, amountDue - capped) * 100) / 100;

    const nextNum = db.get(
      `SELECT COALESCE(MAX(i.invoice_number), 0) + 1 as next
       FROM invoices i JOIN subscribers s ON i.subscriber_id = s.id
       WHERE s.zone = ?`, [invoice.sub_zone]);
    const invoiceNumber = nextNum?.next || 1;

    const newId = db.insert(
      `INSERT INTO invoices (reading_id, subscriber_id, total, paid, remaining, status, invoice_number, issued, original_amount)
       VALUES (?, ?, ?, 0, ?, 'debt', ?, ?, ?)`,
      [invoice.reading_id, subscriberId, finalAmount, finalAmount, invoiceNumber,
        toNum(invoice.issued), amountDue]);

    for (const d of discounts) {
      db.run('UPDATE discounts SET invoice_id = ? WHERE id = ?', [newId, d.id]);
    }

    db.run('UPDATE invoices SET superseded_by = ? WHERE id = ?', [newId, id]);

    res.json({
      success: true,
      old_invoice_id: id,
      invoice_id: newId,
      invoice_number: invoiceNumber,
      original_amount: amountDue,
      discount: capped,
      discount_capped: discountTotal > capped ? discountTotal - capped : 0,
      total: finalAmount,
      remaining: finalAmount,
      status: 'debt',
    });
  } catch (err) { res.status(500).json({ error: err.message }); }
});

/**
 * Keep one debt row per invoice, holding exactly what that bill still owes.
 *
 * Matching a debt by month/year instead of by invoice was the cause of bills being counted twice: a
 * debt that merely shared the period got overwritten with this bill's remainder, and the next
 * correction inserted a second row for the same money. So a linked row is only ever touched through
 * its own invoice.
 *
 * `priorDue` is what the bill owed before this change. An unlinked row of the same period holding
 * exactly that figure is this bill's own remainder written before debt rows carried their invoice,
 * so it is adopted rather than left standing as a second bill. An unlinked row of any other amount
 * is somebody else's money and is left completely alone.
 *
 * Returns the number of open debt rows now attached to the invoice.
 */
function ensureInvoiceDebt(db, { subscriberId, invoiceId, month, year, remaining, priorDue }) {
  const open = toNum(db.get(
    'SELECT COUNT(*) as c FROM debts WHERE subscriber_id = ? AND invoice_id = ? AND settled = 0',
    [subscriberId, invoiceId])?.c);
  if (open > 0) return open;

  if (month != null && year != null) {
    const orphan = db.get(
      `SELECT id FROM debts
       WHERE subscriber_id = ? AND invoice_id IS NULL AND original_month = ? AND original_year = ?
         AND settled = 0 AND round(amount, 2) = round(?, 2)`,
      [subscriberId, month, year, priorDue]);
    if (orphan) {
      db.run('UPDATE debts SET invoice_id = ? WHERE id = ?', [invoiceId, orphan.id]);
      return 1;
    }
  }

  db.run(
    `INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year, invoice_id)
     VALUES (?, ?, 0, ?, ?, ?)`,
    [subscriberId, asStored(remaining), month, year, invoiceId]);
  return 1;
}

router.post('/:id/mark-printed', auth, (req, res) => {
  try {
    const db = getDb();
    const invoice = db.get('SELECT id, is_special FROM invoices WHERE id = ?', [req.params.id]);
    if (!invoice) return res.status(404).json({ error: 'الفاتورة غير موجودة' });
    // Printing a special invoice is the admin's business, not the collector's.
    if (req.user.role === 'collector' && Number(invoice.is_special) === 1) {
      return res.status(404).json({ error: 'الفاتورة غير موجودة' });
    }
    const now = new Date().toISOString();
    db.run('UPDATE invoices SET printed = 1, printed_at = ? WHERE id = ?', [now, req.params.id]);
    res.json({ success: true, printed_at: now });
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

/**
 * The admin closes a receipt from the invoices screen.
 *
 * The money is booked to the office account ("المكتب") so it shows up in the collectors list with
 * its own balance and a تسوية button, exactly like a collector's collections. Any unpaid remainder
 * is carried into debts the same way a collector collection is, so the two paths agree.
 */
router.post('/:id/close', auth, adminOnly, (req, res) => {
  try {
    const db = getDb();
    const id = req.params.id;
    const invoice = db.get(
      `SELECT i.*, r.month, r.year, r.subscriber_id as reading_subscriber
       FROM invoices i LEFT JOIN readings r ON i.reading_id = r.id WHERE i.id = ?`, [id]);
    if (!invoice) return res.status(404).json({ error: 'الفاتورة غير موجودة' });

    // Closing has nothing to do here, and its forgiven-bill path would settle the moved debt for free.
    if (toNum(invoice.carried_amount) > 0) {
      return res.status(400).json({ error: 'هذه الفاتورة مرحّلة إلى الديون، صحّحها من شاشة الديون' });
    }

    const due = Math.max(0, toNum(invoice.total) - toNum(invoice.paid));
    // Default to closing the invoice in full; an explicit amount allows a partial receipt.
    const requested = req.body.amount === undefined ? due : Number(req.body.amount);
    if (isNaN(requested) || requested < 0) return res.status(400).json({ error: 'المبلغ غير صالح' });
    if (requested > due + 0.005) {
      return res.status(400).json({ error: 'المبلغ أكبر من المتبقي على الفاتورة' });
    }

    // Nothing is left to take: a discount forgave the whole bill. The receipt still has to be
    // closable, because refusing left the invoice open with no way to settle it. So the invoice is
    // marked settled and its debt is cleared.
    //
    // No collection is booked, and that is deliberate. A forgiven bill is not money received, and a
    // zero row in receipt_payments would be totalled later as income. The discount itself is the
    // record of why the bill was forgiven, so the closing note points back at it.
    if (due <= 0) {
      const m = invoice.month, y = invoice.year;
      db.run("UPDATE invoices SET paid = ?, remaining = 0, status = 'paid' WHERE id = ?",
        [toNum(invoice.total), id]);
      // The bill's own remainder is forgiven with it. A debt that merely shares the month is a
      // different amount the customer still owes, so it is left alone: settling it here wiped out
      // real debt that no collection had ever covered.
      //
      // A leftover period debt that the old code created for this same invoice is adopted first, so
      // a forgiven bill does not leave its own remainder standing as an old debt.
      const ownDebt = db.get(
        'SELECT id FROM debts WHERE subscriber_id = ? AND invoice_id = ? AND settled = 0',
        [invoice.subscriber_id, id]);
      if (ownDebt) {
        db.run('UPDATE debts SET settled = 1 WHERE id = ?', [ownDebt.id]);
      } else {
        const orphan = db.get(
          'SELECT id FROM debts WHERE subscriber_id = ? AND invoice_id IS NULL AND original_month = ? AND original_year = ? AND settled = 0',
          [invoice.subscriber_id, invoice.month, invoice.year]);
        if (orphan) {
          // Same bill, written before debt rows carried their invoice. Tie it to the invoice so it is
          // forgiven with it instead of being chased afterwards.
          db.run('UPDATE debts SET settled = 1, invoice_id = ? WHERE id = ?', [id, orphan.id]);
        }
      }
      return res.json({
        success: true,
        invoice_id: id,
        amount: 0,
        total: toNum(invoice.total),
        paid: toNum(invoice.total),
        remaining: 0,
        status: 'paid',
        fully_discounted: true,
        note: req.body.note || 'أُغلقت بخصم كامل - لا يوجد مبلغ مستحق',
        collector_id: getOfficeId(db),
      });
    }

    // Rounded to the cent before it is stored, so closing a bill whose total is held as
    // 88.30000000000001 does not leave a 1.4e-14 remainder behind and raise a phantom debt.
    const amount = round2(requested > 0 ? requested : due);
    const newPaid = round2(toNum(invoice.paid) + amount);
    const newRemaining = round2(Math.max(0, toNum(invoice.total) - newPaid));
    const status = newRemaining <= 0 ? 'paid' : 'partial';
    db.run('UPDATE invoices SET paid = ?, remaining = ?, status = ? WHERE id = ?', [newPaid, newRemaining, status, id]);

    // The remainder is tracked against the bill that produced it. Matching a debt row by month/year
    // used to overwrite an unrelated debt of the same period, which then reappeared as a second
    // standalone row the next time a reading was corrected.
    if (newRemaining > 0) {
      const own = db.get(
        'SELECT id FROM debts WHERE subscriber_id = ? AND invoice_id = ? AND settled = 0',
        [invoice.subscriber_id, id]);
      if (own) db.run('UPDATE debts SET amount = ? WHERE id = ?', [asStored(newRemaining), own.id]);
      else db.insert(
        `INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year, invoice_id)
         VALUES (?, ?, 0, ?, ?, ?)`,
        [invoice.subscriber_id, asStored(newRemaining), invoice.month, invoice.year, id]);
    } else {
      db.run('UPDATE debts SET settled = 1 WHERE subscriber_id = ? AND invoice_id = ? AND settled = 0',
        [invoice.subscriber_id, id]);
    }

    const officeId = getOfficeId(db);
    recordCollection(db, {
      invoiceId: id,
      subscriberId: invoice.subscriber_id,
      collectorId: officeId,
      amount,
      source: 'admin',
      note: req.body.note || 'إغلاق من الإدارة',
      // This route settles the invoice only, so the whole receipt is the invoice part. Leaving the
      // split off used to write 0/0, which made the office's own closings unreadable in the ledger.
      invoiceAmount: amount,
      debtAmount: 0,
    });

    res.json({
      success: true,
      invoice_id: id,
      amount,
      total: toNum(invoice.total),
      paid: newPaid,
      remaining: newRemaining,
      status,
      collector_id: officeId,
    });
  } catch (err) { res.status(500).json({ error: err.message }); }
});

/**
 * Undoes a mistaken close, putting the invoice back to unpaid.
 *
 * Closing books money, so undoing it has to take the money back out just as carefully as closing put
 * it in: the office receipt is removed, the invoice returns to unpaid, and the period's debt is
 * reopened. The collector balance is derived from the receipt ledger rather than stored, so removing
 * the receipt corrects the balance by itself.
 *
 * Two cases are refused rather than guessed at. A receipt a collector took is real money held by a
 * person, not a bookkeeping entry, so this will not touch it. And a receipt the office has already
 * handed over in a تسوية cannot be pulled back, so if the reversal would push the office balance
 * negative the admin is told the numbers instead of being allowed to bury the difference.
 */
router.post('/:id/unclose', auth, adminOnly, (req, res) => {
  try {
    const db = getDb();
    const id = req.params.id;

    const invoice = db.get(
      `SELECT i.*, r.month, r.year
       FROM invoices i LEFT JOIN readings r ON i.reading_id = r.id WHERE i.id = ?`, [id]);
    if (!invoice) return res.status(404).json({ error: 'الفاتورة غير موجودة' });
    if (invoice.superseded_by != null) {
      return res.status(400).json({ error: 'هذه الفاتورة مستبدلة بفاتورة أخرى' });
    }

    const paid = toNum(invoice.paid);
    const status = invoice.status;
    // A bill that moved with nothing paid only reads as paid. There is no money on it to return.
    if (paid <= 0 && toNum(invoice.carried_amount) > 0) {
      return res.status(400).json({ error: 'هذه الفاتورة مرحّلة إلى الديون، صحّحها من شاشة الديون' });
    }
    if (paid <= 0 && status !== 'paid' && status !== 'partial') {
      return res.status(400).json({ error: 'الفاتورة غير مغلقة، لا يوجد ما يُرجَع' });
    }

    // Why it was closed by mistake is the only thing that will still explain this later, so it is
    // required rather than optional.
    const reason = String(req.body?.reason || '').trim();
    if (!reason) return res.status(400).json({ error: 'سبب الإرجاع مطلوب' });

    const officeId = getOfficeId(db);
    // Receipts can sit against a named collector rather than the office, because a collector closes
    // what they collect. Returning the invoice has to reach those too, otherwise the button only
    // worked for bills the office itself had closed.
    const foreign = db.get(
      `SELECT COUNT(*) as count, COALESCE(SUM(amount), 0) as amount
       FROM receipt_payments WHERE invoice_id = ? AND (collector_id IS NULL OR collector_id <> ?)`,
      [id, officeId]);
    const foreignCount = toNum(foreign?.count);
    const foreignAmount = Math.round(toNum(foreign?.amount) * 100) / 100;

    const officeReceipts = db.get(
      `SELECT COUNT(*) as count, COALESCE(SUM(amount), 0) as amount
       FROM receipt_payments WHERE invoice_id = ? AND collector_id = ?`, [id, officeId]);
    const removed = Math.round(toNum(officeReceipts?.amount) * 100) / 100;

    // What the office balance would become once this receipt is out of the ledger.
    const opening = toNum(db.get(
      'SELECT COALESCE(opening_balance, 0) as bal FROM collector_balances WHERE collector_id = ?',
      [officeId])?.bal);
    const collected = toNum(db.get(
      'SELECT COALESCE(SUM(amount), 0) as sum FROM receipt_payments WHERE collector_id = ?',
      [officeId])?.sum);
    const received = toNum(db.get(
      'SELECT COALESCE(SUM(amount), 0) as sum FROM collector_settlements WHERE collector_id = ?',
      [officeId])?.sum);
    const balance = Math.round((opening + collected - received) * 100) / 100;
    const projected = Math.round((balance - removed) * 100) / 100;

    if (projected < -0.005) {
      return res.status(400).json({
        error: 'حساب المكتب بعد الإرجاع يصبح بالسالب، أي أن المبلغ تم تسليمه فعلياً',
        office_balance: balance,
        removed,
        projected_balance: projected,
      });
    }

    if (removed > 0) {
      db.run('DELETE FROM receipt_payments WHERE invoice_id = ? AND collector_id = ?', [id, officeId]);
    }
    if (foreignCount > 0) {
      db.run('DELETE FROM receipt_payments WHERE invoice_id = ? AND (collector_id IS NULL OR collector_id <> ?)',
        [id, officeId]);
    }

    const total = toNum(invoice.total);
    db.run("UPDATE invoices SET paid = 0, remaining = ?, status = 'debt' WHERE id = ?", [total, id]);

    let reopenedDebts = 0;
    {
      // The bill's own remainder reopens unconditionally: it is this invoice's money, and unclose
      // just put the invoice back to unpaid, so leaving its debt settled would show a bill that
      // looks owed but can never be chased. Linked rows are matched by invoice, never by period,
      // because another bill of the same month is a different amount the customer really paid.
      db.run('UPDATE debts SET settled = 0 WHERE subscriber_id = ? AND invoice_id = ? AND settled = 1',
        [invoice.subscriber_id, id]);

      // A genuine old debt of the same period that closing had settled is reopened at the figure it
      // had. It stays unlinked and keeps its own amount, because it is a separate debt from this
      // bill. A debt_settlements row means the money was really collected, so it stays settled.
      db.run(
        `UPDATE debts SET settled = 0
         WHERE subscriber_id = ? AND invoice_id IS NULL AND original_month = ? AND original_year = ?
           AND settled = 1
           AND NOT EXISTS (SELECT 1 FROM debt_settlements t WHERE t.debt_id = debts.id)`,
        [invoice.subscriber_id, invoice.month, invoice.year]);

      reopenedDebts = ensureInvoiceDebt(db, {
        subscriberId: invoice.subscriber_id,
        invoiceId: id,
        month: invoice.month,
        year: invoice.year,
        remaining: total,
        priorDue: total,
      });
    }

    console.log(`invoice ${id} unclosed by user ${req.user?.id}: removed ${removed} from office ${officeId}, ${foreignAmount} from collector receipts, reason: ${reason}`);

    res.json({
      success: true,
      invoice_id: id,
      removed,
      removed_collector: foreignAmount,
      receipts_deleted: toNum(officeReceipts?.count),
      reopened_debts: reopenedDebts,
      total,
      paid: 0,
      remaining: total,
      status: 'debt',
      office_balance: projected,
      reason,
    });
  } catch (err) { res.status(500).json({ error: err.message }); }
});

/**
 * Removes a wrong invoice outright.
 *
 * This is the correction of last resort for an invoice that should never have existed: a special
 * invoice typed for the wrong subscriber, or a bill raised on a reading that was entered in error.
 * Regenerate cannot cover those cases because it needs a reading to re-price, and a special invoice
 * has none.
 *
 * It is deliberately the strictest route here. Money is the one thing it will not undo:
 *   - an invoice with any money on it, or any receipt in the ledger, is refused. That includes
 *     receipts taken by a collector, not just the office's, because deleting the invoice would leave
 *     the cash with nobody and the collector's balance permanently wrong.
 *   - a retired invoice is refused; it is already out of every report, and deleting it would erase
 *     the record of what was originally billed.
 * Discounts granted against the invoice are released rather than deleted, so reissuing picks them
 * back up instead of silently granting the customer a second discount.
 */
router.delete('/:id', auth, adminOnly, (req, res) => {
  try {
    const db = getDb();
    const id = req.params.id;

    const invoice = db.get(
      `SELECT i.*, r.month, r.year
       FROM invoices i LEFT JOIN readings r ON i.reading_id = r.id
       WHERE i.id = ?`, [id]);
    if (!invoice) return res.status(404).json({ error: 'الفاتورة غير موجودة' });
    if (invoice.superseded_by != null) {
      return res.status(400).json({ error: 'هذه الفاتورة مستبدلة بفاتورة أخرى' });
    }

    // Deleting it would free the reading to be billed again on top of the debt it became.
    if (toNum(invoice.carried_amount) > 0) {
      return res.status(400).json({ error: 'هذه الفاتورة مرحّلة إلى الديون، صحّحها من شاشة الديون' });
    }

    const receipts = db.get(
      'SELECT COUNT(*) as count, COALESCE(SUM(amount), 0) as amount FROM receipt_payments WHERE invoice_id = ?',
      [id]);
    if (toNum(receipts?.count) > 0 || toNum(invoice.paid) > 0) {
      return res.status(400).json({
        error: 'توجد مبالغ مسددة على هذه الفاتورة، أرجعها غير مدفوعة أولاً ثم احذفها',
        paid: toNum(invoice.paid),
        receipts: toNum(receipts?.count),
      });
    }

    // Release the discounts instead of removing them, so a reissue reuses the same allowance.
    const released = db.get('SELECT COUNT(*) as count FROM discounts WHERE invoice_id = ?', [id]);
    db.run('UPDATE discounts SET invoice_id = NULL WHERE invoice_id = ?', [id]);

    db.run('DELETE FROM invoices WHERE id = ?', [id]);

    console.log(`invoice ${id} deleted by user ${req.user?.id} (${invoice.invoice_number}, ${toNum(invoice.total)}, special=${invoice.is_special || 0})`);

    res.json({
      success: true,
      invoice_id: Number(id),
      invoice_number: invoice.invoice_number,
      total: toNum(invoice.total),
      was_special: toNum(invoice.is_special) === 1,
      discounts_released: toNum(released?.count),
    });
  } catch (err) { res.status(500).json({ error: err.message }); }
});

/**
 * Wipes every invoice of one month in one zone, for a month that was billed by mistake.
 *
 * Unlike deleting one invoice, this leaves nothing behind for the month to be counted by: the debts
 * the bills raised go too, and so do retired rows, which would otherwise keep holding their reading
 * and stop "توليد الفواتير" from ever billing it again.
 *
 *   - The whole month is refused if any of it carries money: a receipt, a settlement against one of
 *     its debts, or a paid figure. Erasing those would leave the cash with nobody and a collector's
 *     balance permanently wrong, so those invoices are returned to unpaid first and named here.
 *   - An unlinked debt is only taken when it is exactly a bill's own remainder from before debt rows
 *     carried their invoice. Any other debt of the month is real arrears and stays.
 *   - Readings stay, so the month can be billed again. Discounts are released for the same reason.
 *
 * `dry_run` reports all of this without changing anything, so the admin sees it before agreeing.
 */
router.post('/wipe-period', auth, adminOnly, (req, res) => {
  try {
    const db = getDb();
    const { zone, month, year, dry_run } = req.body;
    if (!zone || !month || !year) return res.status(400).json({ error: 'المنطقة والشهر والسنة مطلوبون' });

    const invoices = db.all(
      `SELECT i.id, i.subscriber_id, i.invoice_number, i.total, i.paid, i.carried_amount, i.superseded_by, s.name as subscriber_name,
              (SELECT COUNT(*) FROM receipt_payments rp WHERE rp.invoice_id = i.id) as receipts,
              (SELECT COUNT(*) FROM debt_settlements t JOIN debts d ON t.debt_id = d.id WHERE d.invoice_id = i.id OR d.carried_from_invoice = i.id) as settlements
       FROM invoices i
       JOIN readings r ON i.reading_id = r.id
       JOIN subscribers s ON i.subscriber_id = s.id
       WHERE s.zone = ? AND r.month = ? AND r.year = ?`, [zone, month, year]);

    const blocked = invoices
      .filter(i => toNum(i.receipts) > 0 || toNum(i.settlements) > 0 || toNum(i.paid) > 0)
      .map(i => ({
        invoice_id: i.id,
        invoice_number: i.invoice_number,
        subscriber_name: i.subscriber_name,
        paid: toNum(i.paid),
        retired: i.superseded_by != null,
      }));

    const ids = invoices.map(i => i.id);
    const marks = ids.map(() => '?').join(',');
    const linkedDebts = ids.length
      ? db.all(`SELECT id FROM debts WHERE invoice_id IN (${marks}) OR carried_from_invoice IN (${marks})`, [...ids, ...ids]).map(d => d.id)
      : [];

    const legacyDebts = [];
    for (const i of invoices) {
      if (i.superseded_by != null) continue;
      const legacy = db.get(
        `SELECT id FROM debts
         WHERE subscriber_id = ? AND invoice_id IS NULL AND original_month = ? AND original_year = ?
           AND settled = 0 AND round(amount, 2) = round(?, 2) AND carried_from_invoice IS NULL
           AND NOT EXISTS (SELECT 1 FROM debt_settlements t WHERE t.debt_id = debts.id)`,
        [i.subscriber_id, month, year, toNum(i.total)]);
      if (legacy) legacyDebts.push(legacy.id);
    }

    const summary = {
      invoices: invoices.length,
      total: round2(invoices.filter(i => i.superseded_by == null).reduce((s, i) => s + toNum(i.total) + toNum(i.carried_amount), 0)),
      debts_removed: linkedDebts.length + legacyDebts.length,
      blocked,
    };
    if (dry_run) return res.json({ success: true, dry_run: true, ...summary });
    if (blocked.length > 0) {
      return res.status(400).json({ error: 'توجد مبالغ مسددة على فواتير هذا الشهر، أرجعها غير مدفوعة أولاً', ...summary });
    }
    if (ids.length === 0) return res.json({ success: true, ...summary, discounts_released: 0 });

    const debtIds = [...linkedDebts, ...legacyDebts];
    if (debtIds.length > 0) {
      db.run(`DELETE FROM debts WHERE id IN (${debtIds.map(() => '?').join(',')})`, debtIds);
    }
    const released = db.get(`SELECT COUNT(*) as count FROM discounts WHERE invoice_id IN (${marks})`, ids);
    db.run(`UPDATE discounts SET invoice_id = NULL WHERE invoice_id IN (${marks})`, ids);
    db.run(`DELETE FROM invoices WHERE id IN (${marks})`, ids);

    console.log(`invoices of ${month}/${year} in ${zone} wiped by user ${req.user?.id}: ${ids.length} invoices, ${debtIds.length} debts`);

    res.json({ success: true, ...summary, discounts_released: toNum(released?.count) });
  } catch (err) { res.status(500).json({ error: err.message }); }
});

/**
 * "فواتير خاصة": a one-off invoice that deliberately ignores the pricing table.
 *
 * The admin picks a subscriber, types the meter reading, then sets the monthly subscription and
 * the kWh rate for this invoice only. The resulting invoice carries its own prices so a later
 * settings change never rewrites it.
 */
router.post('/special', auth, adminOnly, (req, res) => {
  try {
    const db = getDb();
    const {
      subscriber_id, month, year, old_reading, new_reading,
      subscription, kwh_rate, paid, notes,
    } = req.body;
    if (!subscriber_id || !month || !year) {
      return res.status(400).json({ error: 'المشترك والشهر والسنة مطلوبة' });
    }
    const subRate = Number(subscription);
    const rate = kwh_rate === undefined || kwh_rate === null || kwh_rate === '' ? 0 : Number(kwh_rate);
    if (isNaN(subRate) || subRate < 0) return res.status(400).json({ error: 'الاشتراك الشهري غير صالح' });
    if (isNaN(rate) || rate < 0) return res.status(400).json({ error: 'سعر الكيلوواط غير صالح' });
    if (subRate === 0 && rate === 0) {
      return res.status(400).json({ error: 'يجب إدخال الاشتراك الشهري أو سعر الكيلوواط' });
    }

    const subscriber = db.get('SELECT * FROM subscribers WHERE id = ?', [subscriber_id]);
    if (!subscriber) return res.status(404).json({ error: 'المشترك غير موجود' });

    const m = parseInt(month, 10);
    const y = parseInt(year, 10);

    const oldNum = old_reading === undefined || old_reading === null || old_reading === '' ? null : Number(old_reading);
    const newNum = Number(new_reading);
    if (isNaN(newNum) || newNum < 0) return res.status(400).json({ error: 'القراءة الجديدة غير صالحة' });
    if (oldNum !== null && (isNaN(oldNum) || oldNum < 0)) return res.status(400).json({ error: 'القراءة القديمة غير صالحة' });
    const startNum = oldNum !== null ? oldNum : toNum(subscriber.initial_reading);
    if (newNum < startNum) return res.status(400).json({ error: 'القراءة الجديدة أقل من القراءة القديمة' });
    const consumption = newNum - startNum;
    const amount = Math.round((subRate + consumption * rate) * 100) / 100;

    // Reuse the subscriber's period reading when one exists so the invoice links to the normal
    // statement; otherwise record a dedicated reading for this special invoice.
    let readingId = db.get(
      'SELECT id FROM readings WHERE subscriber_id = ? AND month = ? AND year = ?',
      [subscriber_id, m, y])?.id;
    if (readingId) {
      // Keep the stored reading in step with the numbers the admin actually entered.
      db.run(
        'UPDATE readings SET old_reading = ?, new_reading = ?, consumption = ?, amount_due = ? WHERE id = ?',
        [startNum, newNum, consumption, amount, readingId]);
    } else {
      readingId = db.insert(
        `INSERT INTO readings (subscriber_id, collector_id, old_reading, new_reading, consumption, amount_due, month, year, date, photo_uri, client_op_id)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, NULL, NULL)`,
        [subscriber_id, null, startNum, newNum, consumption, amount, m, y,
         normalizeReadingDate(null, m, y)]);
    }

    const existing = db.get(
      'SELECT id, total, paid FROM invoices WHERE reading_id = ? AND subscriber_id = ? AND COALESCE(is_special, 0) = 1',
      [readingId, subscriber_id]);
    const numberRow = db.get('SELECT COALESCE(MAX(invoice_number), 0) + 1 as n FROM invoices');
    const isPaid = paid === true || paid === 1 || paid === '1' || paid === 'true';
    // Only ever re-price an existing special invoice. A normal invoice for the same period must
    // keep its settings-based price, so it is left completely alone.
    const priorPaid = existing ? Number(existing.paid || 0) : 0;

    let invoiceId;
    let newlyCollected = false;
    if (existing) {
      invoiceId = existing.id;
      // Money already collected is never reduced, even if the new price is lower. The excess
      // simply leaves nothing outstanding instead of being written off.
      const remainingAmt = Math.max(amount - priorPaid, 0);
      const status = remainingAmt <= 0.005 ? 'paid' : (priorPaid > 0 ? 'partial' : 'debt');
      newlyCollected = isPaid && amount > priorPaid + 0.005;
      db.run(
        `UPDATE invoices SET total = ?, original_amount = ?, paid = ?, remaining = ?, status = ?,
           special_subscription = ?, special_kwh_rate = ?, issued = 1
         WHERE id = ?`,
        [amount, amount, priorPaid, remainingAmt, status, subRate, rate, invoiceId]);
    } else {
      invoiceId = db.insert(
        `INSERT INTO invoices (reading_id, subscriber_id, total, paid, remaining, status, invoice_number, original_amount, issued, is_special, special_subscription, special_kwh_rate)
         VALUES (?, ?, ?, 0, ?, ?, ?, ?, 1, 1, ?, ?)`,
        [readingId, subscriber_id, amount, amount, 'debt', numberRow.n, amount, subRate, rate]);
      newlyCollected = isPaid;
    }

    let officeId = null;
    if (newlyCollected) {
      const delta = amount - priorPaid;
      db.run('UPDATE invoices SET paid = ?, remaining = 0, status = ? WHERE id = ?', [amount, 'paid', invoiceId]);
      officeId = getOfficeId(db);
      recordCollection(db, {
        invoiceId,
        subscriberId: subscriber_id,
        collectorId: officeId,
        amount: delta,
        source: 'special',
        note: notes || 'فاتورة خاصة',
      });
    }

    // The special invoice is now the client's statement for this period, so the normal one the
    // collector's reading produced is retired instead of being left for the collector to chase.
    const superseded = supersedeNormalInvoices(db, readingId, subscriber_id, m, y, invoiceId);

    res.json({
      success: true,
      invoice_id: invoiceId,
      reading_id: readingId,
      consumption,
      subscription: subRate,
      kwh_rate: rate,
      amount,
      paid: isPaid,
      collector_id: officeId,
      superseded_invoices: superseded,
    });
  } catch (err) { res.status(500).json({ error: err.message }); }
});

// Special invoices, listed for the "فواتير خاصة" tab.
router.get('/special/list', auth, (req, res) => {
  try {
    const db = getDb();
    const { month, year, zone } = req.query;
    let where = 'WHERE COALESCE(i.is_special, 0) = 1';
    const params = [];
    if (month && year) { where += ' AND r.month = ? AND r.year = ?'; params.push(parseInt(month, 10), parseInt(year, 10)); }
    if (zone) { where += ' AND s.zone = ?'; params.push(zone); }
    const rows = db.all(
      `SELECT i.*, s.name as subscriber_name, s.zone, s.meter_number, s.neighborhood, s.ampere, s.phone,
              r.month, r.year, r.date as reading_date, r.old_reading, r.new_reading, r.consumption
       FROM invoices i
       JOIN subscribers s ON i.subscriber_id = s.id
       LEFT JOIN readings r ON i.reading_id = r.id
       ${where}
       ORDER BY i.id DESC`,
      params);
    // A special invoice is billed at its own prices, so the list hands those over under the same
    // two names the receipt reads.
    attachRatesToAll(db, rows);
    res.json(rows);
  } catch (err) { res.status(500).json({ error: err.message }); }
});

module.exports = router;
