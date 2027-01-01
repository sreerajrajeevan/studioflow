'use strict';
const {test} = require('node:test');
const assert = require('node:assert/strict');
const {createHmac,randomBytes} = require('node:crypto');
const w = require('../lib/whatsapp');
const now = Date.parse('2026-12-29T10:00:00Z');
const bill = () => ({id:'b1',status:'FINALIZED',customerName:'Test Customer',customerPhone:'9876543210',
  studioSnapshot:{businessName:'Test Studio',address:'Test Street'},createdAt:'2026-12-29T09:59:00Z',
  prefix:'INV',year:'2026',serial:1,currency:'INR',totalMinor:25000,subtotalMinor:25000,discountMinor:0,taxMinor:0,
  lines:[{serviceName:'Haircut',quantity:1,priceMinor:25000}],payments:[{id:'p1',amountMinor:25000,status:'PENDING'}],
  whatsapp:{phone:'919876543210',country:'IN',receipt:true,offers:'optIn',capturedAt:'2026-12-29T09:58:00Z'}});
const template = (receipt=false) => ({name:receipt?'studio_receipt':'studio_offer',status:'APPROVED',
  category:receipt?'UTILITY':'MARKETING',language:'en',components:[
    ...(receipt?[{type:'HEADER',format:'DOCUMENT'}]:[]),
    {type:'BODY',text:receipt?'Hi {{1}}, your bill from {{2}}. Invoice {{3}}. Total {{4}}. {{5}}. Thank you for visiting.':'Offer {{1}} for {{2}}.'},
    {type:'BUTTONS',buttons:[{type:'QUICK_REPLY',text:'Stop messages'}]},
  ]});

test('Indian local, trunk and international number forms normalize consistently',()=>{
  for (const raw of ['9876543210','09876543210','+91 98765 43210','919876543210']) assert.equal(w.phoneNumber(raw),'919876543210');
  assert.equal(w.phoneNumber('+44 7700 900123',''),'447700900123');
  for (const raw of ['+00 123456789','9876543210ext1','',null,'+91+9876543210','555']) assert.equal(w.phoneNumber(raw),null);
});
test('historical bills and mismatched phones do not grant consent',()=>{
  const b=bill(); delete b.whatsapp; assert.equal(w.consentForBill(b,now),null);
  b.whatsapp=bill().whatsapp; b.customerPhone='9123456789'; assert.equal(w.consentForBill(b,now),null);
});
test('malformed and future consent does not authorize messages',()=>{
  for (const patch of [{capturedAt:'invalid'},{capturedAt:'2030-01-01'},{offers:'anything'}]) {
    assert.equal(w.consentForBill({...bill(),whatsapp:{...bill().whatsapp,...patch}},now),null);
  }
});
test('receipt consent does not subscribe a customer to offers',()=>{
  const b=bill(); b.whatsapp.offers='unchanged';
  const c=w.contactFromBill(b,{},now); assert.notEqual(c.marketing,true);
  assert.equal(w.canSend({kind:'marketing',phone:c.phone},c,b,{enabled:true},now).ok,false);
});
test('an older offline opt-in cannot override a newer unsubscribe',()=>{
  const c=w.contactFromBill(bill(),{marketing:false,blocked:true,preferenceAt:'2026-12-29T09:59:00Z'},now);
  assert.equal(c.marketing,false); assert.equal(c.blocked,true);
});
test('a fresh explicit offer opt-in can supersede an older unsubscribe',()=>{
  const c=w.contactFromBill(bill(),{marketing:false,blocked:true,preferenceAt:'2026-12-28T00:00:00Z'},now);
  assert.equal(c.marketing,true); assert.equal(c.blocked,false);
});
test('a fresh receipt request after STOP allows that invoice only',()=>{
  const b=bill(), c={blocked:true,marketing:false,preferenceAt:'2026-12-29T09:57:00Z'};
  assert.equal(w.canSend({kind:'receipt',phone:b.whatsapp.phone},c,b,{enabled:true},now).ok,true);
  assert.equal(w.canSend({kind:'marketing',phone:b.whatsapp.phone},c,b,{enabled:true},now).ok,false);
});
test('STOP, pause, void and withdrawn receipt permission suppress a queued receipt',()=>{
  const b=bill(),job={kind:'receipt',phone:b.whatsapp.phone};
  assert.equal(w.canSend(job,{blocked:true,preferenceAt:'2026-12-29T09:59:00Z'},b,{enabled:true},now).ok,false);
  assert.equal(w.canSend(job,{},b,{enabled:false},now).ok,false);
  assert.equal(w.canSend(job,{}, {...b,status:'VOIDED'},{enabled:true},now).ok,false);
  assert.equal(w.canSend(job,{}, {...b,whatsapp:{...b.whatsapp,receipt:false}},{enabled:true},now).ok,false);
});
test('campaign recipients are unique and exclude non-consenting or stopped customers',()=>{
  const contacts=[{phone:'919876543210',marketing:true},{phone:'919123456789',marketing:true,blocked:true},{phone:'919999999999',marketing:false}];
  assert.deepEqual(w.recipients(contacts,['919876543210','919876543210','919123456789','919999999999']),['919876543210']);
  assert.throws(()=>w.recipients(contacts,[]),w.InputError);
  assert.throws(()=>w.recipients(contacts,Array(1001).fill('919876543210')),w.InputError);
});
test('only approved templates with the correct category and supported components can be used',()=>{
  assert.equal(w.approvedTemplate(template(),'marketing'),true);
  assert.equal(w.approvedTemplate(template(true),'receipt'),true);
  for (const patch of [{status:'PAUSED'},{status:'REJECTED'},{category:'UTILITY'}]) assert.equal(w.approvedTemplate({...template(),...patch},'marketing'),false);
  assert.equal(w.approvedTemplate(template(),'receipt'),false);
  const t=template(); t.components[0].text='Hi {{name}}'; assert.equal(w.approvedTemplate(t,'marketing'),false);
  t.components[0].text='Hi {{2}}'; assert.equal(w.approvedTemplate(t,'marketing'),false);
});
test('dynamic URL buttons and unsupported document marketing headers are rejected',()=>{
  const t=template(); t.components[1].buttons=[{type:'URL',url:'https://example.com/{{1}}'}];
  assert.equal(w.approvedTemplate(t,'marketing'),false);
  t.components=[{type:'HEADER',format:'DOCUMENT'},...template().components];
  assert.equal(w.approvedTemplate(t,'marketing'),false);
});
test('campaign payload validates exact text slots and uses approved text',()=>{
  assert.deepEqual(w.campaignPayload(template(),{values:['20% off','Monday']}).components[0].parameters,
    [{type:'text',text:'20% off'},{type:'text',text:'Monday'}]);
  for (const values of [[],['a'],['a',''],['a\nb','c'],['a'.repeat(501),'c']]) assert.throws(()=>w.campaignPayload(template(),{values}),w.InputError);
});
test('image campaigns accept HTTPS and reject credential-bearing or unsafe links',()=>{
  const t=template(); t.components.unshift({type:'HEADER',format:'IMAGE'});
  const input={values:['Offer','Today'],imageUrl:'https://example.com/offer.jpg'};
  assert.equal(w.campaignPayload(t,input).components[0].parameters[0].image.link,input.imageUrl);
  for (const imageUrl of ['http://example.com/x','file:///etc/passwd','javascript:alert(1)','https://user:pass@example.com/a']) {
    assert.throws(()=>w.campaignPayload(t,{...input,imageUrl}),w.InputError);
  }
});
test('receipt uses official invoice, PDF media ID, exact total and honest payment status',()=>{
  const b=bill(),payload=w.receiptPayload(b,template(true),'media-test');
  assert.equal(payload.components[0].parameters[0].document.id,'media-test');
  assert.deepEqual(payload.components[1].parameters.map(p=>p.text),['Test Customer','Test Studio','INV-2026-000001','INR 250.00','Payment pending']);
  b.confirmed={p1:{by:'owner'}}; assert.equal(w.paymentLabel(b),'Payment confirmed');
  b.payments[0].status=undefined; b.confirmed={}; assert.equal(w.paymentLabel(b),'Payment pending');
});
test('receipt PDF is generated without a public invoice URL',async()=>{
  const pdf=await w.invoicePdf(bill()); assert.ok(pdf.length>1000); assert.equal(pdf.subarray(0,5).toString(),'%PDF-');
});
test('delivery updates cannot regress a delivered or read receipt',()=>{
  for (const incoming of ['accepted','sent','failed','delivered']) assert.equal(w.deliveryState('read',incoming),'read');
  assert.equal(w.deliveryState('delivered','failed'),'delivered');
  assert.equal(w.deliveryState('unknown','delivered'),'delivered');
  assert.equal(w.deliveryState('accepted','failed'),'failed');
  assert.equal(w.deliveryState('failed','accepted'),'failed');
});
test('webhook signatures must match the unmodified raw bytes',()=>{
  const raw=Buffer.from('{"hello":"world"}'),secret='test-secret';
  const signature='sha256='+createHmac('sha256',secret).update(raw).digest('hex');
  assert.equal(w.verifySignature(raw,signature,secret),true);
  assert.equal(w.verifySignature(Buffer.from('{}'),signature,secret),false);
  assert.equal(w.verifySignature(raw,'sha256=bad',secret),false);
});
test('tokens round-trip only for their studio using the configured encryption key',()=>{
  const key=randomBytes(32).toString('base64'), record=w.sealToken('fake-test-token','studio-a',key);
  assert.equal(w.openToken(record,'studio-a',key),'fake-test-token');
  assert.throws(()=>w.openToken(record,'studio-b',key));
  assert.notEqual(w.sealToken('fake-test-token','studio-a',key).iv,record.iv);
});
test('STOP commands include quick-reply payloads and Malayalam',()=>{
  for (const text of ['STOP','stop.',' Unsubscribe ','Cancel','Stop messages','നിർത്തുക']) assert.equal(w.isStop(text),true);
  for (const text of ['Do not stop','Please stop by','Great service']) assert.equal(w.isStop(text),false);
});

test('offer posters accept PNG and JPEG bytes and reject other or oversized uploads',()=>{
  const png=Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/l2kAAAAASUVORK5CYII=','base64');
  assert.equal(w.offerImage(png.toString('base64')).type,'image/png');
  assert.equal(w.offerImage(Buffer.from([255,216,255,0]).toString('base64')).type,'image/jpeg');
  for(const input of ['',Buffer.from('<svg/>').toString('base64'),'not base64','A'.repeat(8*1024*1024)]) {
    assert.throws(()=>w.offerImage(input),w.InputError);
  }
});

test('the StudioFlow templates pass the same checks as any approved template',()=>{
  const [receipt,offer]=w.standardTemplates('handle').map(t=>({...t,status:'APPROVED'}));
  assert.equal(w.approvedTemplate(receipt,'receipt'),true);
  assert.equal(w.approvedTemplate(offer,'marketing'),true);
  assert.equal(w.isStop(offer.components.at(-1).buttons[0].text),true);
});
test('feedback buttons name their own bill, and other templates get none',()=>{
  const payload=w.receiptPayload(bill(),w.standardTemplates('h')[0],'media');
  const buttons=payload.components.filter(c=>c.type==='button');
  assert.deepEqual(buttons.map(b=>w.feedbackReply(b.parameters[0].payload)),
    ['great','okay','bad'].map(rating=>({rating,jobId:'receipt_b1'})));
  assert.equal(w.receiptPayload(bill(),template(true),'media').components.some(c=>c.type==='button'),false);
  for (const bad of ['feedback:great:../x','feedback:best:receipt_b1','Great',null]) assert.equal(w.feedbackReply(bad),null);
});
test('a bill is paid only when confirmed payments cover it',()=>{
  const b=bill(); assert.equal(w.isPaid(b),false);
  b.confirmed={p1:{by:'Owner'}}; assert.equal(w.isPaid(b),true);
  b.payments[0].amountMinor=20000; assert.equal(w.isPaid(b),false);
});
