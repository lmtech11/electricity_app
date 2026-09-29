const { getDb } = require('../database');

// Exactly-once semantics for writes that may be replayed from a collector's offline outbox.
// A queued op carries a client-generated op_id; the first execution stores its response and
// every later replay returns that same stored response instead of applying the effect twice.
function replayOf(opId) {
  if (!opId) return undefined;
  const row = getDb().get('SELECT response FROM client_operations WHERE op_id = ?', [opId]);
  if (!row) return undefined;
  try { return JSON.parse(row.response); } catch (e) { return undefined; }
}

function rememberOp(opId, kind, userId, response) {
  if (!opId) return;
  try {
    getDb().run(
      'INSERT OR REPLACE INTO client_operations (op_id, kind, user_id, response) VALUES (?, ?, ?, ?)',
      [opId, kind || null, userId || null, JSON.stringify(response === undefined ? null : response)]
    );
  } catch (e) {
    console.error('rememberOp failed:', e && e.message);
  }
}

module.exports = { replayOf, rememberOp };
