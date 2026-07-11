const token = 'Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6Miwicm9sZSI6ImFkbWluIiwibmFtZSI6ItmF2K_ZitixINin2YTZhti42KfZhSIsImlhdCI6MTc4MTk5ODM5NywiZXhwIjoxNzg0NTkwMzk3fQ.biFyaiFiFMYvGtVvZ0zxmgK6n9Sjl4mRdpiB_uPkYtk';
fetch('http://localhost:3000/api/payments', {
  method: 'POST',
  headers: { 'Authorization': token, 'Content-Type': 'application/json' },
  body: JSON.stringify({ invoice_id: 3, subscriber_id: 4, amount: 10 })
}).then(async r => {
  console.log('STATUS:', r.status);
  const text = await r.text();
  console.log('BODY:', text);
  console.log('BODY LENGTH:', text.length);
}).catch(e => console.log('ERROR:', e.message));
