// Date normalization: the admin should be able to type "1" instead of "01" (or "2026-9-1", or
// "1/9/2026") and have it read normally, instead of storing a string that silently disappears
// from every report because strftime() cannot parse it.
const assert = require('node:assert');
const {
  normalizeDate,
  normalizeReadingDate,
  isBadDateInput,
  readingWindowDays,
  clampToReadingWindow,
  daysInMonth,
} = require('../src/utils/date');

const cases = [];
const testCase = (name, fn) => cases.push([name, fn]);

testCase('canonical ISO dates pass through unchanged', () => {
  assert.strictEqual(normalizeDate('2026-09-01'), '2026-09-01');
  assert.strictEqual(normalizeDate('2026-12-31'), '2026-12-31');
  assert.strictEqual(normalizeDate('  2026-09-01  '), '2026-09-01');
});

testCase('a single digit day or month is padded, not rejected', () => {
  assert.strictEqual(normalizeDate('2026-9-1'), '2026-09-01');
  assert.strictEqual(normalizeDate('2026-9-12'), '2026-09-12');
  assert.strictEqual(normalizeDate('2026-12-1'), '2026-12-01');
  assert.strictEqual(normalizeDate('1/9/2026'), '2026-09-01');
  assert.strictEqual(normalizeDate('01/09/2026'), '2026-09-01');
  assert.strictEqual(normalizeDate('1-9-2026'), '2026-09-01');
  assert.strictEqual(normalizeDate('2026/9/1'), '2026-09-01');
});

testCase('a timestamp suffix is ignored', () => {
  assert.strictEqual(normalizeDate('2026-09-01 10:20'), '2026-09-01');
  assert.strictEqual(normalizeDate('2026-09-01T10:20:00Z'), '2026-09-01');
});

testCase('a Date object is accepted', () => {
  assert.strictEqual(normalizeDate(new Date(2026, 8, 1)), '2026-09-01');
});

testCase('empty and missing values stay empty', () => {
  assert.strictEqual(normalizeDate(''), null);
  assert.strictEqual(normalizeDate('   '), null);
  assert.strictEqual(normalizeDate(null), null);
  assert.strictEqual(normalizeDate(undefined), null);
});

testCase('unreadable values are rejected instead of stored', () => {
  assert.strictEqual(normalizeDate('tomorrow'), null);
  assert.strictEqual(normalizeDate('2026-13-01'), null);
  assert.strictEqual(normalizeDate('2026-02-30'), null);
  assert.strictEqual(normalizeDate('2026-00-10'), null);
  assert.strictEqual(normalizeDate('9/2026'), null);
});

testCase('isBadDateInput only complains about values that look like a date', () => {
  assert.strictEqual(isBadDateInput('2026-9-1', normalizeDate('2026-9-1')), false);
  assert.strictEqual(isBadDateInput('1/9/2026', normalizeDate('1/9/2026')), false);
  assert.strictEqual(isBadDateInput('2026-13-45', normalizeDate('2026-13-45')), true);
  assert.strictEqual(isBadDateInput('', null), false);
  assert.strictEqual(isBadDateInput('   ', null), false);
  assert.strictEqual(isBadDateInput(undefined, null), false);
  assert.strictEqual(isBadDateInput(null, null), false);
});

testCase('reading window is 25 to 30 and respects short months', () => {
  assert.deepStrictEqual(readingWindowDays(2026, 9), [25, 26, 27, 28, 29, 30]);
  assert.deepStrictEqual(readingWindowDays(2026, 1), [25, 26, 27, 28, 29, 30]);
  assert.deepStrictEqual(readingWindowDays(2026, 4), [25, 26, 27, 28, 29, 30]);
  // February 2026 has 28 days
  assert.deepStrictEqual(readingWindowDays(2026, 2), [25, 26, 27, 28]);
  // February 2028 is a leap year
  assert.deepStrictEqual(readingWindowDays(2028, 2), [25, 26, 27, 28, 29]);
  assert.strictEqual(daysInMonth(2026, 2), 28);
  assert.strictEqual(daysInMonth(2028, 2), 29);
});

testCase('a reading date inside the window is kept as YYYY-MM-DD', () => {
  assert.strictEqual(normalizeReadingDate('28/09/2026', 9, 2026), '2026-09-28');
  assert.strictEqual(normalizeReadingDate('2026-09-25', 9, 2026), '2026-09-25');
  assert.strictEqual(normalizeReadingDate('2026-9-30', 9, 2026), '2026-09-30');
  assert.strictEqual(normalizeReadingDate('5/9/2026', 9, 2026), '2026-09-25', 'day 5 is read, then pulled up to 25');
});

testCase('a reading date outside the window is pulled into it', () => {
  assert.strictEqual(normalizeReadingDate('1/9/2026', 9, 2026), '2026-09-25', 'too early -> 25');
  assert.strictEqual(normalizeReadingDate('15/9/2026', 9, 2026), '2026-09-25');
  assert.strictEqual(normalizeReadingDate('31/9/2026', 9, 2026), '2026-09-30', 'too late -> 30');
  assert.strictEqual(clampToReadingWindow(1, 2026, 9), 25);
  assert.strictEqual(clampToReadingWindow(31, 2026, 9), 30);
  assert.strictEqual(clampToReadingWindow(30, 2026, 2), 28, 'February has no 30th');
});

testCase('the reading month/year always wins over the day in the date', () => {
  // A backdated month picked in the app, with a stale "today" date string from the client.
  assert.strictEqual(normalizeReadingDate('28/09/2026', 8, 2026), '2026-08-28');
  assert.strictEqual(normalizeReadingDate('2026-09-28', 7, 2026), '2026-07-28');
});

testCase('a missing reading date still lands inside the window', () => {
  const d = normalizeReadingDate(null, 9, 2026);
  assert.ok(/^2026-09-(2[5-9]|30)$/.test(d), `expected a day in the window, got ${d}`);
  const feb = normalizeReadingDate(undefined, 2, 2026);
  assert.ok(/^2026-02-(2[5-8])$/.test(feb), `expected a day in the window, got ${feb}`);
});

testCase('an invalid period yields no date', () => {
  assert.strictEqual(normalizeReadingDate('28/09/2026', 13, 2026), null);
  assert.strictEqual(normalizeReadingDate('28/09/2026', 0, 2026), null);
  assert.strictEqual(normalizeReadingDate('28/09/2026', 'x', 2026), null);
});

async function main() {
  let failed = 0;
  for (const [name, fn] of cases) {
    try {
      await fn();
      console.log('  PASS  ' + name);
    } catch (err) {
      failed++;
      console.log('  FAIL  ' + name);
      console.log('        ' + String(err && err.message).split('\n').join('\n        '));
    }
  }
  console.log('\n' + (cases.length - failed) + '/' + cases.length + ' passed');
  process.exit(failed ? 1 : 0);
}
main().catch(err => { console.error(err); process.exit(1); });
