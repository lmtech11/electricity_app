require('./src/database').initDatabase().then(db => {
  // Check if invoice 3 exists
  var inv = db.get('SELECT * FROM invoices WHERE id = 3');
  console.log('Invoice 3:', JSON.stringify(inv));
  
  // Check subscriber 4
  var sub = db.get('SELECT * FROM subscribers WHERE id = 4');
  console.log('Subscriber 4:', JSON.stringify(sub));
  
  // Try the payment operations manually
  var invoice_id = 3, subscriber_id = 4, amount = 10;
  var invoice = db.get('SELECT * FROM invoices WHERE id = ?', [invoice_id]);
  console.log('Found invoice:', JSON.stringify(invoice));
  
  var newPaid = invoice.paid + Number(amount);
  var newRemaining = invoice.total - newPaid;
  console.log('newPaid:', newPaid, 'newRemaining:', newRemaining);
  
  db.run('UPDATE invoices SET paid = ?, remaining = ?, status = ? WHERE id = ?', [newPaid, Math.max(0, newRemaining), 'partial', invoice_id]);
  console.log('Update done');
  
  // Check debts table structure
  var debtsCols = db.all("SELECT sql FROM sqlite_master WHERE type='table' AND name='debts'");
  console.log('Debts schema:', JSON.stringify(debtsCols));
  
  var m = 6, y = 2026;
  var existingDebt = db.get('SELECT id, amount FROM debts WHERE subscriber_id = ? AND original_month = ? AND original_year = ? AND settled = 0', [subscriber_id, m, y]);
  console.log('Existing debt:', JSON.stringify(existingDebt));
  
  if (existingDebt) {
    db.run('UPDATE debts SET amount = ? WHERE id = ?', [newRemaining, existingDebt.id]);
  } else {
    var id = db.insert('INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year) VALUES (?, ?, 0, ?, ?)', [subscriber_id, newRemaining, m, y]);
    console.log('Inserted debt id:', id);
  }
  
  console.log('Payment operations successful');
})['catch'](e => console.log('ERROR:', e.message, e.stack));
