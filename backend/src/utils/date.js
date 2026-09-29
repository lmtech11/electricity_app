// Date normalization shared by every route that stores a date as free-form TEXT.
//
// Reports filter with `strftime('%m', date)`, which silently returns NULL for anything that is
// not exactly YYYY-MM-DD. An admin typing "1" instead of "01" (or "2026-9-1", or "1/9/2026")
// used to store a string that then vanished from every monthly summary, the annual report and
// the printed PDF. Everything now goes through normalizeDate() first.

/** Meter readings are taken in the last few days of the billing month. */
const READING_WINDOW_START = 25;
const READING_WINDOW_END = 30;

function pad2(n) {
  return String(n).padStart(2, '0');
}

function isRealDate(y, m, d) {
  if (!Number.isInteger(y) || !Number.isInteger(m) || !Number.isInteger(d)) return false;
  if (m < 1 || m > 12 || d < 1 || d > 31) return false;
  if (y < 1900 || y > 2200) return false;
  const dt = new Date(Date.UTC(y, m - 1, d));
  return dt.getUTCFullYear() === y && dt.getUTCMonth() === m - 1 && dt.getUTCDate() === d;
}

function toIso(y, m, d) {
  return `${y}-${pad2(m)}-${pad2(d)}`;
}

/**
 * Parses the shapes a human actually types and returns canonical YYYY-MM-DD.
 * Accepts: 2026-09-01, 2026-9-1, 2026/9/1, 01/09/2026, 1/9/2026, 1-9-2026, "2026-09-01 10:20".
 * A leading 4-digit number means year-first (Y-M-D); otherwise day-first (D/M/Y), which is the
 * local convention. Returns null when the value is empty or cannot be read as a real date.
 */
function normalizeDate(value) {
  if (value === undefined || value === null) return null;
  if (value instanceof Date && !isNaN(value.getTime())) {
    return toIso(value.getFullYear(), value.getMonth() + 1, value.getDate());
  }
  const raw = String(value).trim();
  if (!raw) return null;

  // Keep only the leading date part, so "2026-09-01 10:20:00" still reads.
  const head = raw.split(/[T\s]/)[0];
  const parts = head.split(/[-/.]/).map(p => p.trim());
  if (parts.length !== 3 || parts.some(p => !/^\d+$/.test(p))) return null;

  const nums = parts.map(Number);
  let y;
  let m;
  let d;
  if (nums[0] > 31) {
    [y, m, d] = nums; // year first: 2026-9-1
  } else {
    [d, m, y] = nums; // day first: 1/9/2026 or 1-9-2026
  }
  if (!isRealDate(y, m, d)) return null;
  return toIso(y, m, d);
}

function daysInMonth(year, month) {
  return new Date(Date.UTC(year, month, 0)).getUTCDate();
}

/** The selectable reading days for a period, e.g. Feb 2026 -> [25, 26, 27, 28]. */
function readingWindowDays(year, month) {
  const last = Math.min(READING_WINDOW_END, daysInMonth(year, month));
  const days = [];
  for (let d = READING_WINDOW_START; d <= last; d++) days.push(d);
  return days;
}

function clampToReadingWindow(day, year, month) {
  const allowed = readingWindowDays(year, month);
  if (allowed.length === 0) return null;
  const first = allowed[0];
  const last = allowed[allowed.length - 1];
  const n = Number(day);
  // No usable day: fall back to the last selectable day of the window.
  if (!Number.isFinite(n)) return last;
  if (n < first) return first;
  if (n > last) return last;
  return Math.trunc(n);
}

/**
 * Pulls just the day component out of a date-shaped string, without requiring the whole date to
 * be real. Lets "31/09/2026" (September has 30 days) still contribute the day 31, which the
 * reading window then clamps to 30, instead of being discarded as unreadable.
 */
function readDayNumber(value) {
  if (value === undefined || value === null) return null;
  if (value instanceof Date && !isNaN(value.getTime())) return value.getDate();
  const raw = String(value).trim();
  if (!raw) return null;
  const head = raw.split(/[T\s]/)[0];
  const parts = head.split(/[-/.]/).map(p => p.trim());
  if (parts.length !== 3 || parts.some(p => !/^\d+$/.test(p))) return null;
  const nums = parts.map(Number);
  const day = nums[0] > 31 ? nums[2] : nums[0];
  return day >= 1 && day <= 31 ? day : null;
}

/**
 * Coerces a reading date into YYYY-MM-DD, inside the 25-30 window of the reading's own
 * month/year. This deliberately *clamps* instead of rejecting: collector phones may still be
 * running an older build that posts today's raw date, and those readings must not be rejected
 * or the offline outbox would never drain.
 */
function normalizeReadingDate(value, month, year) {
  const m = Number(month);
  const y = Number(year);
  if (!Number.isInteger(m) || m < 1 || m > 12 || !Number.isInteger(y)) return null;

  const parsed = normalizeDate(value);
  let day;
  if (parsed) {
    // Prefer an explicitly supplied day, even if its month/year disagrees with the period.
    day = Number(parsed.slice(8, 10));
  } else {
    // Out of range (e.g. 31/09) but still date-shaped: keep the day and clamp it below.
    const explicitDay = readDayNumber(value);
    if (explicitDay !== null) {
      day = explicitDay;
    } else {
      // Nothing usable: today when the period is the current month, else the last day of the window.
      const now = new Date();
      const samePeriod = now.getFullYear() === y && now.getMonth() + 1 === m;
      day = samePeriod ? now.getDate() : null;
    }
  }
  return toIso(y, m, clampToReadingWindow(day, y, m));
}

/**
 * True when the caller supplied something that looks like a date but cannot be read as one.
 * An empty/absent field is fine (stored as NULL), because that is how "no date" is expressed.
 */
function isBadDateInput(raw, normalized) {
  if (raw === undefined || raw === null) return false;
  if (String(raw).trim() === '') return false;
  return normalized === null;
}

/**
 * True when [day] is a day a meter may actually be read on: day 25-30 of the month, clamped to
 * the real month length. This is the business rule enforced when a collector submits a reading.
 */
function isReadingDayAllowed(year, month, day) {
  const y = Number(year);
  const m = Number(month);
  if (!Number.isInteger(y) || !Number.isInteger(m) || m < 1 || m > 12) return false;
  return readingWindowDays(y, m).includes(Number(day));
}

module.exports = {
  READING_WINDOW_START,
  READING_WINDOW_END,
  normalizeDate,
  normalizeReadingDate,
  isBadDateInput,
  isReadingDayAllowed,
  readDayNumber,
  readingWindowDays,
  clampToReadingWindow,
  daysInMonth,
  pad2,
};
