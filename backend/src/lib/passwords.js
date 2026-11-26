const crypto = require('crypto');

/**
 * Password storage. Passwords used to be kept and compared as plain text, so anyone holding a copy
 * of electricity.db (or any of its backups) could read every account's password. They are now
 * stored as scrypt hashes: `scrypt$<N>$<salt hex>$<hash hex>`.
 *
 * scrypt is built into Node, so this needs no new dependency on the server.
 */

const PREFIX = 'scrypt';
const N = 16384; // CPU/memory cost. ~50 ms per check on the server, fine for a login.
const KEYLEN = 64;

function isHashed(stored) {
  return typeof stored === 'string' && stored.startsWith(PREFIX + '$');
}

function hashPassword(plain) {
  const salt = crypto.randomBytes(16);
  const hash = crypto.scryptSync(String(plain), salt, KEYLEN, { N });
  return `${PREFIX}$${N}$${salt.toString('hex')}$${hash.toString('hex')}`;
}

/** True when [plain] is the password [stored] was made from. */
function verifyPassword(plain, stored) {
  if (plain == null || stored == null) return false;
  if (!isHashed(stored)) {
    // A row not converted yet (the boot migration converts them all). Compare in constant time.
    const a = Buffer.from(String(plain));
    const b = Buffer.from(String(stored));
    return a.length === b.length && crypto.timingSafeEqual(a, b);
  }
  const parts = stored.split('$');
  if (parts.length !== 4) return false;
  const cost = parseInt(parts[1], 10);
  const salt = Buffer.from(parts[2], 'hex');
  const expected = Buffer.from(parts[3], 'hex');
  if (!cost || !salt.length || !expected.length) return false;
  const actual = crypto.scryptSync(String(plain), salt, expected.length, { N: cost });
  return crypto.timingSafeEqual(actual, expected);
}

/** A long random password for accounts nobody logs in to, such as the office account. */
function randomPassword() {
  return crypto.randomBytes(24).toString('base64url');
}

module.exports = { hashPassword, verifyPassword, isHashed, randomPassword };
