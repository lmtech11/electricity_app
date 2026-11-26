/**
 * The last error handler, always answering JSON.
 *
 * It never logs the error object itself: a request that fails to parse carries its raw body on the
 * error, and a failed login body is a phone number and a password in plain text. That is how the
 * admin password ended up in the server's error log.
 */
function jsonErrorHandler(err, req, res, next) {
  if (err && err.type === 'entity.parse.failed') {
    console.error(`Bad JSON body on ${req.method} ${req.originalUrl}`);
    return res.status(400).json({ error: 'صيغة الطلب غير صحيحة' });
  }
  if (err && err.type === 'entity.too.large') {
    console.error(`Body too large on ${req.method} ${req.originalUrl}`);
    return res.status(413).json({ error: 'حجم الطلب كبير جداً' });
  }
  console.error(`Error on ${req.method} ${req.originalUrl}: ${err && err.message ? err.message : err}`);
  if (err && err.stack) console.error(err.stack.split('\n').slice(1, 6).join('\n'));
  res.status(500).json({ error: 'خطأ داخلي في الخادم' });
}

module.exports = { jsonErrorHandler };
