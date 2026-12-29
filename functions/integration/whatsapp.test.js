'use strict';
const {test,after} = require('node:test');
const assert = require('node:assert/strict');
const {createHmac,randomBytes} = require('node:crypto');
assert.ok(process.env.FIRESTORE_EMULATOR_HOST,'Run integration tests only against the demo Firestore emulator.');
assert.equal(process.env.GCLOUD_PROJECT,'demo-studioflow');
process.env.WHATSAPP_TOKEN_KEY=randomBytes(32).toString('base64');
process.env.WHATSAPP_APP_SECRET='fake-app-secret';
process.env.WHATSAPP_VERIFY_TOKEN='fake-verify-token';
process.env.WHATSAPP_APP_ID='123456789';
const f=require('../index');
const {getFirestore} = require('firebase-admin/firestore');
const db=getFirestore();
const calls=[];
let providerFailure=null;
const receipt={name:'studio_receipt',language:'en',category:'UTILITY',status:'APPROVED',components:[
  {type:'HEADER',format:'DOCUMENT'},{type:'BODY',text:'Hi {{1}}, your bill from {{2}} is {{3}}, total {{4}}. {{5}}. Thank you for visiting.'}]};
const offer={name:'studio_offer',language:'en',category:'MARKETING',status:'APPROVED',components:[
  {type:'BODY',text:'Our offer {{1}}.'},{type:'BUTTONS',buttons:[{type:'QUICK_REPLY',text:'Stop messages'}]}]};
const originalFetch=global.fetch;
global.fetch=async (url,options={})=>{
  assert.ok(String(url).startsWith('https://graph.facebook.com/'),'No network requests to other providers.');
  calls.push({url,options});
  if (String(url).includes('/phone_numbers')) return Response.json({data:[
    {id:'111111111',display_phone_number:'+15550000001'},{id:'222222222',display_phone_number:'+15550000002'}]});
  if (String(url).includes('/message_templates')) return Response.json({data:[receipt,offer]});
  if (String(url).endsWith('/subscribed_apps')) return Response.json({data:[{whatsapp_business_api_data:{id:'123456789'}}]});
  if (String(url).endsWith('/media')) return Response.json({id:'fake-media'});
  if (String(url).endsWith('/messages')) {
    if (providerFailure==='timeout') throw new Error('Mocked timeout after send.');
    if (providerFailure==='rejected') return Response.json({error:{code:131047}},{status:400});
    return Response.json({messages:[{id:`wamid.test${calls.length}`}]});
  }
  throw new Error('Unmocked provider path.');
};
after(async()=>{global.fetch=originalFetch;await db.terminate();});
const owner='wa-owner',other='wa-other',staff='wa-staff',employee='e1';
const s=db.collection('studios').doc(owner);
const auth=uid=>({uid,token:{email_verified:true,firebase:{sign_in_provider:'google.com'}}});
const admin=(uid,data)=>f.whatsappAdmin.run({auth:auth(uid),data});
const sends=()=>calls.filter(c=>String(c.url).endsWith('/messages'));
async function documentEvent(ref,fn,params) {
  const snap=await ref.get();
  await fn.run({data:snap,params});
}
async function jobEvent(id) {
  await documentEvent(s.collection('whatsappMessages').doc(id),f.whatsappMessageCreated,{studioId:owner,messageId:id});
}
async function webhook(value) {
  const body={object:'whatsapp_business_account',entry:[{id:'333333333',changes:[{value:{
    metadata:{phone_number_id:'111111111'},...value}}]}]};
  const rawBody=Buffer.from(JSON.stringify(body));
  let code;
  const req={method:'POST',body,rawBody,get:()=>`sha256=${createHmac('sha256','fake-app-secret').update(rawBody).digest('hex')}`};
  const res={status(n){code=n;return this;},sendStatus(n){code=n;return this;},send(){return this;}};
  await f.whatsappWebhook(req,res);
  assert.equal(code,200);
}
function bill(id) {
  return {id,kind:'bills',employeeId:employee,status:'FINALIZED',customerName:'Test Customer',customerPhone:'+15550000003',
    studioSnapshot:{businessName:'Test Studio'},prefix:'INV',year:'2026',serial:1,createdAt:new Date().toISOString(),
    currency:'INR',subtotalMinor:10000,discountMinor:0,taxMinor:0,totalMinor:10000,
    payments:[{id:'p',amountMinor:10000,status:'PENDING'}],lines:[{serviceName:'Haircut',priceMinor:10000,quantity:1}],
    whatsapp:{phone:'15550000003',country:'',receipt:true,offers:'optIn',capturedAt:new Date(Date.now()-1000).toISOString()}};
}

test('owner connection, receipts, campaigns and webhook remain isolated and replay safe',async t=>{
  await db.collection('accounts').doc(owner).set({role:'OWNER',studioId:owner,employeeId:''});
  await db.collection('accounts').doc(other).set({role:'OWNER',studioId:other,employeeId:''});
  await db.collection('accounts').doc(staff).set({role:'STAFF',studioId:owner,employeeId:employee});
  await s.collection('access').doc(employee).set({uid:staff});
  await s.collection('employees').doc(employee).set({active:true});
  await t.test('staff cannot manage owner campaigns or connect numbers',async()=>{
    await assert.rejects(admin(staff,{action:'overview'}),e=>e.code==='permission-denied');
    await assert.rejects(admin(staff,{action:'connectNumber'}),e=>e.code==='permission-denied');
  });
  const setup={action:'connectNumber',phone:'+15550000001',phoneNumberId:'111111111',businessAccountId:'333333333',accessToken:'fake-system-user-token-for-studio'};
  await t.test('number is verified, encrypted and starts paused',async()=>{
    await admin(owner,setup);
    const saved=(await db.collection('whatsappConnections').doc(owner).get()).data();
    assert.equal(saved.phone,'15550000001'); assert.equal(saved.accessToken,undefined);
    assert.ok(saved.token.ciphertext); assert.equal((await admin(owner,{action:'overview'})).settings.enabled,false);
  });
  await t.test('another studio cannot claim this business number',async()=>{
    await assert.rejects(admin(other,setup),e=>e.code==='already-exists');
    const foreign=await admin(other,{action:'overview'}); assert.equal(foreign.connected,false);
    assert.deepEqual(foreign.messages,[]);
  });
  await admin(owner,{action:'saveSettings',enabled:true,autoReceipts:true,receiptTemplate:receipt.name,receiptLanguage:'en'});
  const b=bill('one'),ref=s.collection('records').doc('bill_one');
  await ref.set(b);
  const event={studioId:owner,recordId:'bill_one'};
  await t.test('one receipt is queued from the consented bill despite trigger replay',async()=>{
    await documentEvent(ref,f.whatsappBillCreated,event);
    await documentEvent(ref,f.whatsappBillCreated,event);
    assert.equal((await s.collection('whatsappMessages').get()).size,1);
    assert.equal((await s.collection('whatsappContacts').doc('15550000003').get()).data().marketing,true);
  });
  await t.test('PDF upload and receipt submission happen once under concurrent events',async()=>{
    await Promise.all([jobEvent('receipt_one'),jobEvent('receipt_one')]);
    assert.equal(sends().length,1);
    const data=JSON.parse(sends()[0].options.body);
    assert.equal(data.to,'15550000003'); assert.equal(data.template.components[0].parameters[0].document.id,'fake-media');
    assert.equal(data.template.components[1].parameters.at(-1).text,'Payment pending');
    assert.equal((await s.collection('whatsappMessages').doc('receipt_one').get()).data().state,'accepted');
  });
  await t.test('staff can see their own receipt status and lose access on revocation',async()=>{
    assert.equal((await admin(staff,{action:'receiptStatus',billId:'one'})).message.state,'accepted');
    await s.collection('access').doc(employee).update({uid:'revoked'});
    await assert.rejects(admin(staff,{action:'receiptStatus',billId:'one'}),e=>e.code==='permission-denied');
    await s.collection('access').doc(employee).update({uid:staff});
  });
  await t.test('preview performs no sends and send confirmation is idempotent',async()=>{
    const preview=await admin(owner,{action:'previewCampaign',phones:['15550000003'],templateName:offer.name,language:'en',values:['20 percent off']});
    assert.equal(preview.count,1); assert.equal(sends().length,1);
    await Promise.all([admin(owner,{action:'sendCampaign',campaignId:preview.id}),admin(owner,{action:'sendCampaign',campaignId:preview.id})]);
    assert.equal((await s.collection('whatsappMessages').get()).size,2);
    await jobEvent(`${preview.id}_15550000003`); assert.equal(sends().length,2);
  });
  await t.test('signed delivery webhooks can arrive out of order without regressing read state',async()=>{
    const job=(await s.collection('whatsappMessages').doc('receipt_one').get()).data();
    for(const status of ['read','sent','failed']) await webhook({statuses:[{id:job.providerMessageId,recipient_id:job.phone,
      biz_opaque_callback_data:`${owner}/receipt_one`,status}]});
    assert.equal((await s.collection('whatsappMessages').doc('receipt_one').get()).data().state,'read');
  });
  await t.test('STOP also maps a known business-scoped user ID to the consenting customer',async()=>{
    const job=(await s.collection('whatsappMessages').doc('receipt_one').get()).data();
    await webhook({statuses:[{id:job.providerMessageId,recipient_user_id:'TEST.USER.123',
      biz_opaque_callback_data:`${owner}/receipt_one`,status:'delivered'}]});
    await webhook({messages:[{from_user_id:'TEST.USER.123',timestamp:String(Math.floor(Date.now()/1000)),
      type:'text',text:{body:'STOP'}}]});
    assert.equal((await s.collection('whatsappContacts').doc('15550000003').get()).data().blocked,true);
    await s.collection('whatsappContacts').doc('15550000003').update({marketing:true,blocked:false,preferenceAt:new Date(Date.now()-2000).toISOString()});
  });
  await t.test('STOP suppresses an already queued campaign and cannot be undone by old offline consent',async()=>{
    const preview=await admin(owner,{action:'previewCampaign',phones:['15550000003'],templateName:offer.name,language:'en',values:['Another offer']});
    await admin(owner,{action:'sendCampaign',campaignId:preview.id});
    await webhook({messages:[{from:'15550000003',timestamp:String(Math.floor(Date.now()/1000)),type:'text',text:{body:'STOP'}}]});
    await jobEvent(`${preview.id}_15550000003`); assert.equal(sends().length,2);
    assert.equal((await s.collection('whatsappMessages').doc(`${preview.id}_15550000003`).get()).data().state,'skipped');
    await documentEvent(ref,f.whatsappBillCreated,event);
    assert.equal((await s.collection('whatsappContacts').doc('15550000003').get()).data().blocked,true);
  });
  await t.test('a timeout after a send is recorded as unknown and never automatically resent',async()=>{
    const b=bill('two'); b.whatsapp.offers='unchanged'; b.whatsapp.capturedAt=new Date(Date.now()+1000).toISOString();
    const ref=s.collection('records').doc('bill_two'); await ref.set(b);
    await documentEvent(ref,f.whatsappBillCreated,{studioId:owner,recordId:'bill_two'});
    providerFailure='timeout'; await jobEvent('receipt_two'); providerFailure=null;
    assert.equal((await s.collection('whatsappMessages').doc('receipt_two').get()).data().state,'unknown');
    const count=sends().length; await jobEvent('receipt_two'); assert.equal(sends().length,count);
  });
  await t.test('changing the sender number cannot redirect a queued receipt',async()=>{
    const b=bill('three'); b.whatsapp.capturedAt=new Date(Date.now()+1000).toISOString();
    const ref=s.collection('records').doc('bill_three'); await ref.set(b);
    await documentEvent(ref,f.whatsappBillCreated,{studioId:owner,recordId:'bill_three'});
    await admin(owner,{...setup,phone:'+15550000002',phoneNumberId:'222222222'});
    await admin(owner,{action:'saveSettings',enabled:true,autoReceipts:true,receiptTemplate:receipt.name,receiptLanguage:'en'});
    const count=sends().length; await jobEvent('receipt_three'); assert.equal(sends().length,count);
    assert.equal((await s.collection('whatsappMessages').doc('receipt_three').get()).data().state,'skipped');
  });
  await t.test('owners can replace a broken stored token without first decrypting it',async()=>{
    await db.collection('whatsappConnections').doc(owner).update({'token.ciphertext':'invalid'});
    await admin(owner,setup);
    assert.equal((await admin(owner,{action:'overview'})).connected,true);
  });
});
