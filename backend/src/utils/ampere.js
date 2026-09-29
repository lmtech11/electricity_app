// One canonical spelling for every meter rating, shared by the subscriber table, the pricing
// table and both apps.
//
// The canonical three-phase form uses U+00D7 MULTIPLICATION SIGN ("3×20A"). A pricing tier
// stored as "3x20A" (ASCII letter x) does not match a subscriber stored as "3×20A", because
// the pricing lookup is an exact string match. Keeping a single form here is what stops a
// three-phase subscriber from silently billing at the wrong rate.

const CANONICAL_THREE_PHASE = ['3×10A', '3×16A', '3×20A', '3×32A', '3×40A', '3×50A', '3×60A', '3×80A', '3×100A'];
const CANONICAL_SINGLE_PHASE = ['6A', '10A', '16A', '20A', '25A', '32A', '35A', '40A', '50A'];
const CANONICAL_AMPRES = [...CANONICAL_SINGLE_PHASE, ...CANONICAL_THREE_PHASE];

/**
 * Normalises any spelling of a meter rating to its canonical form.
 * "3x20" / "3X20A" / "3*32" / "3x32" all become "3×20A" / "3×32A".
 * Returns null when the value cannot be read as a rating at all.
 */
function canonicalAmpere(value) {
  if (value === undefined || value === null) return null;
  const current = String(value).trim();
  if (!current) return null;
  if (CANONICAL_AMPRES.includes(current)) return current;

  let t = current.toUpperCase().replace(/[أإآ]/g, 'ا');
  // "3 phase" / "3ph" / "3طور" -> "3X"
  t = t.replace(/3[\s\-_/.]*(?:PHASE|PH|P|طور|ف)[\s\-_/.]*/i, '3X');
  t = t.replace(/[^\d.X×*A]/g, '');

  const m3 = /^3[X×*](\d+(?:\.\d+)?)A?$/.exec(t);
  if (m3) {
    const amps = Math.round(parseFloat(m3[1]));
    return CANONICAL_THREE_PHASE.includes('3×' + amps + 'A') ? '3×' + amps + 'A' : '3×' + amps + 'A';
  }
  const m1 = /^(\d+(?:\.\d+)?)A?$/.exec(t);
  if (m1) return Math.round(parseFloat(m1[1])) + 'A';
  return null;
}

/** Every spelling that should resolve to the same canonical rating, for tolerant lookups. */
function ampereLookupVariants(value) {
  const canonical = canonicalAmpere(value);
  const variants = new Set();
  if (canonical) {
    variants.add(canonical);
    // The ASCII "x" and "X" spellings that older rows still use.
    variants.add(canonical.replace('×', 'x'));
    variants.add(canonical.replace('×', 'X'));
    if (canonical.endsWith('A')) {
      const bare = canonical.slice(0, -1);
      variants.add(bare);
      if (bare.startsWith('3×')) {
        variants.add(bare.replace('×', 'x'));
        variants.add(bare.replace('×', 'X'));
      }
    }
  }
  const raw = String(value ?? '').trim();
  if (raw) variants.add(raw);
  return [...variants];
}

module.exports = {
  CANONICAL_THREE_PHASE,
  CANONICAL_SINGLE_PHASE,
  CANONICAL_AMPRES,
  canonicalAmpere,
  ampereLookupVariants,
};
