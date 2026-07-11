fetch('http://localhost:3000/api/payments', {
  method:'POST',
  headers:{'Content-Type':'application/json','Authorization':'Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6Miwicm9sZSI6ImFkbWluIiwibmFtZSI6ItmF2K_ZitixINin2YTZhti42KfZhSIsImlhdCI6MTc4MTk5ODM5NywiZXhwIjoxNzg0NTkwMzk3fQ.biFyaiFiFMYvGtVvZ0zxmgK6n9Sjl4mRdpiB_uPkYtk'},
  body: JSON.stringify({invoice_id:3, subscriber_id:4, amount:10})
}).then(async r => {
  const text = await r.text();
  console.log('STATUS:', r.status, '| BODY:', text);
}).catch(e => console.log('FETCH ERROR:', e.message));
