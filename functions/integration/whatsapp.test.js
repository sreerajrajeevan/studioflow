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
process.env.WHATSAPP_CONFIG_ID='987654321';
const f=require('../index');
const {getFirestore} = require('firebase-admin/firestore');
const db=getFirestore();
const calls=[];
const created=[];
let numbers=null;
let providerFailure=null;
const receipt={name:'studio_receipt',language:'en',category:'UTILITY',status:'APPROVED',components:[
  {type:'HEADER',format:'DOCUMENT'},{type:'BODY',text:'Hi {{1}}, your bill from {{2}} is {{3}}, total {{4}}. {{5}}. Thank you for visiting.'},
  {type:'BUTTONS',buttons:['Great','Okay','Not good'].map(text=>({type:'QUICK_REPLY',text}))}]};
const offer={name:'studio_deal',language:'en',category:'MARKETING',status:'APPROVED',components:[
  {type:'BODY',text:'Our offer {{1}}.'},{type:'BUTTONS',buttons:[{type:'QUICK_REPLY',text:'Stop messages'}]}]};
const originalFetch=global.fetch;
global.fetch=async (url,options={})=>{
  assert.ok(String(url).startsWith('https://graph.facebook.com/'),'No network requests to other providers.');
  calls.push({url,options});
  if (String(url).includes('/oauth/access_token')) return String(url).includes('code=good-code')
    ? Response.json({access_token:'fake-business-token-from-signup'}) : Response.json({error:{code:100}},{status:400});
  if (String(url).includes('/uploads?')) return Response.json({id:'upload:session'});
  if (String(url).endsWith('/upload:session')) return Response.json({h:'sample-handle'});
  if (String(url).endsWith('/register')) return Response.json({success:true});
  if (String(url).includes('/phone_numbers') && numbers) return Response.json({data:numbers});
  if (String(url).includes('/phone_numbers')) return Response.json({data:[
    {id:'111111111',display_phone_number:'+15550000001'},{id:'222222222',display_phone_number:'+15550000002'}]});
  if (String(url).endsWith('/message_templates') && options.method==='POST') { created.push(JSON.parse(options.body)); return Response.json({id:'1'}); }
  if (String(url).includes('/message_templates')) return Response.json({data:[receipt,offer,...created.map(t=>({...t,status:'PENDING'}))]});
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
// Confirms the payment the way the app does, and delivers the update event.
async function pay(ref,id) {
  const before=await ref.get();
  await ref.update({confirmed:{p:{by:'Owner',at:new Date().toISOString()}}});
  await f.whatsappBillPaid.run({data:{before,after:await ref.get()},params:{studioId:owner,recordId:id}});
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
    confirmed:{},payments:[{id:'p',amountMinor:10000,status:'PENDING'}],lines:[{serviceName:'Haircut',priceMinor:10000,quantity:1}],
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
  await t.test('one receipt is queued once payment is confirmed, despite trigger replay',async()=>{
    await documentEvent(ref,f.whatsappBillCreated,event);
    assert.equal((await s.collection('whatsappMessages').get()).size,0);
    assert.equal((await admin(owner,{action:'receiptStatus',billId:'one'})).message.state,'waiting');
    await pay(ref,'bill_one');
    await documentEvent(ref,f.whatsappBillCreated,event);
    assert.equal((await s.collection('whatsappMessages').get()).size,1);
    assert.equal((await s.collection('whatsappContacts').doc('15550000003').get()).data().marketing,true);
  });
  await t.test('PDF upload and receipt submission happen once under concurrent events',async()=>{
    await Promise.all([jobEvent('receipt_one'),jobEvent('receipt_one')]);
    assert.equal(sends().length,1);
    const data=JSON.parse(sends()[0].options.body);
    assert.equal(data.to,'15550000003'); assert.equal(data.template.components[0].parameters[0].document.id,'fake-media');
    assert.equal(data.template.components[1].parameters.at(-1).text,'Payment confirmed');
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
  await t.test('a tapped rating and typed comment are saved on that bill only',async()=>{
    const at=Math.floor(Date.now()/1000), button={payload:'feedback:bad:receipt_one',text:'Not good'};
    await webhook({messages:[{from:'15550000009',timestamp:String(at),type:'button',button}]});
    assert.equal((await admin(owner,{action:'overview'})).feedback.length,0);
    await webhook({messages:[{from:'15550000003',timestamp:String(at),type:'button',button}]});
    await webhook({messages:[{from:'15550000003',timestamp:String(at),type:'text',text:{body:'Waited too long'}}]});
    await webhook({messages:[{from:'15550000003',timestamp:String(at-60),type:'button',button:{payload:'feedback:great:receipt_one'}}]});
    const [entry]=(await admin(owner,{action:'overview'})).feedback;
    assert.deepEqual([entry.id,entry.rating,entry.comment],['receipt_one','bad','Waited too long']);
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
  await t.test('send to everyone covers all agreeing customers beyond one page and nobody else',async()=>{
    const batch=db.batch(), contacts=s.collection('whatsappContacts');
    for(let i=0;i<450;i++) batch.set(contacts.doc(`1666${1000000+i}`),{phone:`1666${1000000+i}`,name:'C',marketing:true});
    batch.set(contacts.doc('16670000001'),{phone:'16670000001',marketing:false});
    batch.set(contacts.doc('16670000002'),{phone:'16670000002',marketing:true,blocked:true});
    await batch.commit();
    const before=(await s.collection('whatsappMessages').get()).size;
    const preview=await admin(owner,{action:'previewCampaign',everyone:true,templateName:offer.name,language:'en',values:['20 percent off']});
    assert.equal(preview.count,451);
    const sent=await Promise.all([1,2].map(()=>admin(owner,{action:'sendCampaign',campaignId:preview.id})));
    assert.equal(sent[0].count,451);
    assert.equal((await s.collection('whatsappMessages').get()).size,before+451);
    await admin(owner,{action:'cancelCampaign',campaignId:preview.id});
    await assert.rejects(admin(staff,{action:'previewCampaign',everyone:true,templateName:offer.name,language:'en',values:['x']}),e=>e.code==='permission-denied');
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
    await documentEvent(ref,f.whatsappBillCreated,{studioId:owner,recordId:'bill_two'}); await pay(ref,'bill_two');
    providerFailure='timeout'; await jobEvent('receipt_two'); providerFailure=null;
    assert.equal((await s.collection('whatsappMessages').doc('receipt_two').get()).data().state,'unknown');
    const count=sends().length; await jobEvent('receipt_two'); assert.equal(sends().length,count);
  });
  await t.test('changing the sender number cannot redirect a queued receipt',async()=>{
    const b=bill('three'); b.whatsapp.capturedAt=new Date(Date.now()+1000).toISOString();
    const ref=s.collection('records').doc('bill_three'); await ref.set(b);
    await documentEvent(ref,f.whatsappBillCreated,{studioId:owner,recordId:'bill_three'}); await pay(ref,'bill_three');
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
  await t.test('the owner can connect by approving in Meta, without handling a token',async()=>{
    const page=async(method,body)=>{
      let code=200,result;
      const res={set(){return this;},status(n){code=n;return this;},type(){return this;},sendStatus(n){code=n;return this;},
        send(v){result=v;return this;},json(v){result=v;return this;}};
      await f.whatsappConnect({method,body},res);
      return {code,result};
    };
    await assert.rejects(admin(staff,{action:'startConnect'}),e=>e.code==='permission-denied');
    const start=async()=>new URL((await admin(other,{action:'startConnect'})).url).hash.slice(1);
    await db.collection('studios').doc(other).set({name:'Other Studio'});
    const ticket=await start();
    const html=(await page('GET')).result;
    assert.ok(html.includes("config_id:'987654321'") && !html.includes('fake-app-secret'));
    assert.equal((await page('POST',{ticket:'x'.repeat(43)})).code,403);
    assert.equal((await page('POST',{ticket})).result.studio,'Other Studio');
    const finish={ticket,code:'good-code',businessAccountId:'444444444',phoneNumberId:'555555555'};
    numbers=[{id:'666666666',display_phone_number:'+15550000006'}];
    assert.equal((await page('POST',{...finish,code:'bad-code'})).code,502);
    assert.equal((await page('POST',finish)).code,400,'A number the token cannot see is refused.');
    numbers=[{id:'555555555',display_phone_number:'+15550000005',platform_type:'CLOUD_API'}];
    assert.deepEqual((await page('POST',finish)).result,{ok:true,phone:'15550000005',templatesSubmitted:true});
    assert.equal(calls.some(c=>String(c.url).endsWith('/register')),false,'An active number is not registered again.');
    assert.deepEqual(created.map(t=>t.name),['studio_bill_feedback','studio_offer']);
    assert.equal((await page('POST',finish)).code,403,'A ticket works once.');
    const view=await admin(other,{action:'overview'});
    assert.equal(view.phone,'15550000005'); assert.equal(view.settings.enabled,false);
    numbers=[{id:'555555555',display_phone_number:'+15550000005',platform_type:'NOT_APPLICABLE'}];
    assert.equal((await page('POST',{...finish,ticket:await start()})).code,200);
    assert.equal(calls.filter(c=>String(c.url).endsWith('/register')).length,1);
    assert.equal(created.length,2,'Existing templates are not submitted twice.');
    numbers=[{id:'111111111',display_phone_number:'+15550000001',platform_type:'CLOUD_API'}];
    assert.equal((await page('POST',{...finish,phoneNumberId:'111111111',ticket:await start()})).code,409,"Another studio's number.");
    const expired=await start();
    const {hash}=require('../lib/whatsapp');
    await db.collection('whatsappConnectTickets').doc(hash(expired)).update({expiresAt:new Date(Date.now()-1)});
    assert.equal((await page('POST',{...finish,ticket:expired})).code,403);
    numbers=null;
  });
});
