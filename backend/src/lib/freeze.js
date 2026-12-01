const { billingPeriod } = require('../utils/period');

// Per-month freeze ------------------------------------------------------------
// A freeze is recorded against the billing period it was applied to. subscribers.is_active is
// only a cache meaning "frozen in the period collectors are working in right now": the collector
// roster, the zone dashboards and the debts list never name a month, so they keep reading the
// column, while a screen showing a past month asks subscriber_freezes for that month instead.
// Without this, freezing someone today also removed them from every month already published.

function resolvePeriod(month, year) {
  const m = parseInt(month, 10);
  const y = parseInt(year, 10);
  if (m >= 1 && m <= 12 && y > 2000) return { month: m, year: y };
  return billingPeriod();
}

// SQL half of the freeze test. The JS half (frozenSet + isFrozenFor) must stay in step with it.
function notFrozenSql(alias, period, current) {
  const row = `NOT EXISTS (SELECT 1 FROM subscriber_freezes f
      WHERE f.subscriber_id = ${alias}.id AND f.month = ? AND f.year = ?)`;
  // Only the current period may also lean on the cached column, so that a subscriber switched off
  // by a route that predates this table still reads as frozen right now and as normal in the past.
  if (period.month !== current.month || period.year !== current.year) return row;
  return `${alias}.is_active = 1 AND ${row}`;
}

// The freeze test against a reading's own month rather than one chosen period, for queries that
// span readings (billing). A subscriber frozen (مجمد) for that month is not billed at all, not even
// the monthly subscription. The cached is_active column only speaks for the current period.
// Returns the SQL and the parameters for its placeholders, in order.
function notFrozenForReadingSql(sAlias, rAlias, current = billingPeriod()) {
  return {
    sql: `NOT EXISTS (SELECT 1 FROM subscriber_freezes f
            WHERE f.subscriber_id = ${sAlias}.id AND f.month = ${rAlias}.month AND f.year = ${rAlias}.year)
          AND NOT (${rAlias}.month = ? AND ${rAlias}.year = ? AND ${sAlias}.is_active = 0)`,
    params: [current.month, current.year],
  };
}

function frozenSet(db, period) {
  const set = new Set();
  for (const r of db.all('SELECT subscriber_id FROM subscriber_freezes WHERE month = ? AND year = ?', [period.month, period.year])) {
    set.add(r.subscriber_id);
  }
  return set;
}

// JS half of the same test, used for the is_active value we return so a client's own status tabs
// agree with the WHERE clause that selected the row.
function isFrozenFor(sub, frozen, period, current) {
  if (frozen.has(sub.id)) return true;
  if (period.month !== current.month || period.year !== current.year) return false;
  return Number(sub.is_active) === 0;
}

// Writes one subscriber's freeze for one period, and refreshes the cache when that period is the
// one collectors are working in. Freezing ايلول must not switch the subscriber off for October.
function applyFreeze(db, subscriberId, frozen, period) {
  const current = billingPeriod();
  if (frozen) {
    db.run('INSERT OR IGNORE INTO subscriber_freezes (subscriber_id, month, year) VALUES (?, ?, ?)',
      [subscriberId, period.month, period.year]);
  } else {
    db.run('DELETE FROM subscriber_freezes WHERE subscriber_id = ? AND month = ? AND year = ?',
      [subscriberId, period.month, period.year]);
  }
  if (period.month === current.month && period.year === current.year) {
    db.run('UPDATE subscribers SET is_active = ? WHERE id = ?', [frozen ? 0 : 1, subscriberId]);
  }
  return current;
}

// The single-subscriber routes are not period scoped: تفعيل puts the subscriber back everywhere
// and تعطيل takes them out of the period being worked, so they reset the whole record.
function cacheFrozenNow(db, subscriberId, frozen) {
  const p = billingPeriod();
  if (frozen) {
    db.run('INSERT OR IGNORE INTO subscriber_freezes (subscriber_id, month, year) VALUES (?, ?, ?)',
      [subscriberId, p.month, p.year]);
  } else {
    db.run('DELETE FROM subscriber_freezes WHERE subscriber_id = ?', [subscriberId]);
  }
  db.run('UPDATE subscribers SET is_active = ? WHERE id = ?', [frozen ? 0 : 1, subscriberId]);
}

module.exports = { resolvePeriod, notFrozenSql, notFrozenForReadingSql, frozenSet, isFrozenFor, applyFreeze, cacheFrozenNow };
