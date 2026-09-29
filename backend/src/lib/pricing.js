const { ampereLookupVariants } = require('../utils/ampere');

/**
 * Finds the pricing tier for a zone and a meter rating.
 *
 * The pricing lookup is an exact string match, so a subscriber stored as "3×20A" silently
 * missed a tier saved as "3x20A" and billed at nothing. Trying every spelling of the rating
 * means a rating always finds its tier, whichever form the row happens to use.
 */
function findPricing(db, zone, ampere, columns = '*') {
  const variants = ampereLookupVariants(ampere);
  for (const variant of variants) {
    const row = db.get(`SELECT ${columns} FROM pricing WHERE zone = ? AND ampere = ?`, [zone, variant]);
    if (row) return row;
  }
  return null;
}

module.exports = { findPricing };
