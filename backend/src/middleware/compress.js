const zlib = require('zlib');

// Gzip JSON responses for clients that advertise support.
//
// Why: the admin list endpoints return ~700 KB of highly repetitive JSON per zone, and the
// link to this VPS measures only ~166 KB/s. Query time was reduced to ~35 ms, so after that
// fix the page load is dominated by TRANSFER, not by the database. These payloads compress
// roughly 8-9x, which removes most of the wait.
//
// zlib is a Node built-in, so this needs no new dependency (npm install on the VPS is not
// guaranteed to have registry access).
const MIN_BYTES = 1024;

function supportsGzip(req) {
  const accept = String(req.headers['accept-encoding'] || '');
  return /\bgzip\b/.test(accept);
}

function compressJson(req, res, next) {
  // Vary is set unconditionally so any cache in front of the app keys on Accept-Encoding.
  res.setHeader('Vary', 'Accept-Encoding');
  if (!supportsGzip(req)) return next();

  const originalJson = res.json.bind(res);
  res.json = function patchedJson(body) {
    let payload;
    try {
      payload = JSON.stringify(body);
    } catch (e) {
      return originalJson(body);
    }
    if (payload === undefined) return originalJson(body);
    const buf = Buffer.from(payload, 'utf8');
    if (buf.length < MIN_BYTES) return originalJson(body);

    const gz = zlib.gzipSync(buf, { level: 6 });
    // Only worth it if compression actually helped.
    if (gz.length >= buf.length) return originalJson(body);

    res.setHeader('Content-Type', 'application/json; charset=utf-8');
    res.setHeader('Content-Encoding', 'gzip');
    res.setHeader('Content-Length', String(gz.length));
    res.removeHeader('ETag');
    return res.end(gz);
  };
  return next();
}

module.exports = { compressJson };
