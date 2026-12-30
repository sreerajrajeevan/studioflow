'use strict';

const {randomUUID} = require('node:crypto');
const {initializeApp} = require('firebase-admin/app');
const {getFirestore, FieldValue} = require('firebase-admin/firestore');
const {onCall, onRequest, HttpsError} = require('firebase-functions/v2/https');
const {onDocumentCreated} = require('firebase-functions/v2/firestore');
const {defineSecret} = require('firebase-functions/params');
const {setGlobalOptions} = require('firebase-functions/v2');
const w = require('./lib/whatsapp');

initializeApp();
setGlobalOptions({region:'asia-south1', maxInstances:2});
const db = getFirestore();
// Owner-submitted provider tokens are encrypted for this studio with a key
// stored in Secret Manager. Client SDKs have no access to the stored token.
const tokenKey = defineSecret('WHATSAPP_TOKEN_KEY');
const appSecret = defineSecret('WHATSAPP_APP_SECRET');
const verifyToken = defineSecret('WHATSAPP_VERIFY_TOKEN');
const apiVersion = process.env.WHATSAPP_GRAPH_VERSION || 'v27.0';
const studio = id => db.collection('studios').doc(id);
const iso = () => new Date().toISOString();
const safeId = id => typeof id === 'string' && /^[a-zA-Z0-9_-]{1,180}$/.test(id);

async function connection(id) {
  const c = (await db.collection('whatsappConnections').doc(id).get()).data();
  if (!c?.token) return null;
  return {...c,accessToken:w.openToken(c.token,id,tokenKey.value())};
}

class ProviderError extends Error {
  constructor(code) { super('WhatsApp rejected the request.'); this.code = code; }
}
async function graph(c,path,{body,method='GET'}={}) {
  const headers = {Authorization:`Bearer ${c.accessToken}`};
  let requestBody;
  if (body instanceof FormData) requestBody = body;
  else if (body !== undefined) { headers['Content-Type']='application/json'; requestBody=JSON.stringify(body); }
  const response = await fetch(`https://graph.facebook.com/${apiVersion}/${path}`,{
    method,headers,body:requestBody,signal:AbortSignal.timeout(25000),redirect:'error',
  });
  if (!response.ok) {
    const data = await response.json().catch(()=>({}));
    throw new ProviderError(Number(data.error?.code) || response.status);
  }
  return response.json();
}

async function templates(c) {
  const result = [];
  let path = `${c.businessAccountId}/message_templates?fields=name,status,category,language,components&limit=100`;
  for (let page=0;page<20;page++) {
    const data = await graph(c,path);
    result.push(...(data.data || []));
    if (!data.paging?.next) return result;
    const cursor = data.paging?.cursors?.after;
    if (!cursor) break;
    path = `${c.businessAccountId}/message_templates?fields=name,status,category,language,components&limit=100&after=${encodeURIComponent(cursor)}`;
  }
  throw new HttpsError('resource-exhausted','Too many templates. Contact the integration administrator.');
}

async function identity(request) {
  const auth = request.auth;
  if (!auth?.token.email_verified || auth.token.firebase?.sign_in_provider !== 'google.com') {
    throw new HttpsError('unauthenticated','Sign in with your studio Google account.');
  }
  const account = (await db.collection('accounts').doc(auth.uid).get()).data();
  if (!account || !safeId(account.studioId)) throw new HttpsError('permission-denied','No studio is linked.');
  const s = studio(account.studioId);
  if (account.role === 'OWNER' && account.studioId === auth.uid) return {s,account,uid:auth.uid};
  if (account.role === 'STAFF' && safeId(account.employeeId)) {
    const [slot,emp] = await Promise.all([s.collection('access').doc(account.employeeId).get(),s.collection('employees').doc(account.employeeId).get()]);
    if (slot.data()?.uid === auth.uid && emp.data()?.active === true) return {s,account,uid:auth.uid};
  }
  throw new HttpsError('permission-denied','Studio access has been removed.');
}

function publicJob(d) {
  return {id:d.id,kind:d.kind,phone:d.phone,customerName:d.customerName || '',
    state:d.state,reason:d.reason || null,invoiceNumber:d.invoiceNumber || null,
    createdAt:d.createdAt,updatedAt:d.updatedAt,providerCode:d.providerCode || null};
}

exports.whatsappAdmin = onCall({secrets:[tokenKey],timeoutSeconds:120},async request=>{
  try {
    const who = await identity(request);
    const {s,account,uid} = who;
    const input = request.data || {};
    if (input.action === 'receiptStatus') {
      if (!safeId(input.billId)) throw new w.InputError('Invalid invoice.');
      const bill = (await s.collection('records').doc(`bill_${input.billId}`).get()).data();
      if (!bill || (account.role !== 'OWNER' && bill.employeeId !== account.employeeId)) {
        throw new HttpsError('permission-denied','Invoice is not available to this account.');
      }
      const job = (await s.collection('whatsappMessages').doc(`receipt_${input.billId}`).get()).data();
      return {message:job ? publicJob(job) : null};
    }
    if (account.role !== 'OWNER') throw new HttpsError('permission-denied','Only the owner can manage WhatsApp campaigns.');
    const settings = s.collection('whatsapp').doc('settings');
    if (input.action === 'connectNumber') {
      const phone = w.phoneNumber(input.phone || '', '');
      if (!phone || !String(input.phone).startsWith('+') || !/^\d{5,30}$/.test(input.phoneNumberId || '') ||
        !/^\d{5,30}$/.test(input.businessAccountId || '') || typeof input.accessToken!=='string' ||
        input.accessToken.length<20 || input.accessToken.length>4096) throw new w.InputError('Enter the business number, Meta account IDs and access token.');
      const candidate = {phoneNumberId:input.phoneNumberId,businessAccountId:input.businessAccountId,accessToken:input.accessToken};
      const numbers = await graph(candidate,`${candidate.businessAccountId}/phone_numbers?fields=id,display_phone_number,verified_name&limit=100`);
      const matching = numbers.data?.find(p=>p.id===candidate.phoneNumberId && w.phoneNumber(p.display_phone_number,'')===phone);
      if (!matching) throw new w.InputError('This number does not belong to the selected WhatsApp Business account.');
      await templates(candidate);
      const sealed = w.sealToken(candidate.accessToken,s.id,tokenKey.value());
      await db.runTransaction(async tx=>{
        const route = db.collection('whatsappPhoneRoutes').doc(candidate.phoneNumberId);
        const connectionRef = db.collection('whatsappConnections').doc(s.id);
        const [routeSnapshot,connectionSnapshot] = await Promise.all([tx.get(route),tx.get(connectionRef)]);
        const existing = routeSnapshot.data();
        const previous = connectionSnapshot.data();
        if (existing && existing.studioId!==s.id) throw new HttpsError('already-exists','This number is already linked to another studio.');
        if (previous && previous.phoneNumberId!==candidate.phoneNumberId) tx.delete(db.collection('whatsappPhoneRoutes').doc(previous.phoneNumberId));
        tx.set(route,{studioId:s.id,businessAccountId:candidate.businessAccountId});
        tx.set(connectionRef,{phone,phoneNumberId:candidate.phoneNumberId,
          businessAccountId:candidate.businessAccountId,token:sealed,updatedAt:iso(),updatedBy:uid});
        // A newly connected or changed number starts paused. Existing queued
        // messages must not silently move to a different sender.
        tx.set(settings,{enabled:false,autoReceipts:false,receiptTemplate:'',receiptLanguage:'',updatedAt:iso(),updatedBy:uid});
      });
      return {ok:true,phone};
    }
    const c = await connection(s.id);
    if (input.action === 'overview') {
      const [cfg,msg,campaigns] = await Promise.all([settings.get(),
        s.collection('whatsappMessages').orderBy('createdAt','desc').limit(30).get(),
        s.collection('whatsappCampaigns').orderBy('createdAt','desc').limit(15).get()]);
      return {connected:c !== null,phone:c?.phone || null,settings:cfg.data() || {enabled:false,autoReceipts:false},
        messages:msg.docs.map(d=>publicJob(d.data())),
        campaigns:campaigns.docs.map(d=>{const v=d.data();return {id:d.id,state:v.state,count:v.count,
          templateName:v.templateName,preview:v.preview,createdAt:v.createdAt};}),
      };
    }
    if (input.action === 'contacts') {
      let query = s.collection('whatsappContacts').orderBy('phone').limit(100);
      if (input.after) {
        if (!/^\d{7,15}$/.test(input.after)) throw new w.InputError('Invalid page.');
        query = query.startAfter(input.after);
      }
      const page = await query.get();
      return {contacts:page.docs.map(d=>d.data()),next:page.size===100 ? page.docs.at(-1).id : null};
    }
    if (input.action === 'setContactPreference') {
      if (!/^\d{7,15}$/.test(input.phone || '') || !['stop','marketingOff'].includes(input.preference)) throw new w.InputError('Invalid preference.');
      const ref = s.collection('whatsappContacts').doc(input.phone);
      if (!(await ref.get()).exists) throw new w.InputError('Customer not found.');
      await ref.update({marketing:false,...(input.preference==='stop'?{blocked:true}:{}),
        preferenceAt:iso(),preferenceSource:'owner',recordedBy:uid});
      return {ok:true};
    }
    if (!c) throw new HttpsError('failed-precondition','Connect the studio WhatsApp Business Platform number before enabling messages.');
    if (input.action === 'templates') {
      const all = await templates(c);
      return {templates:all.filter(t=>w.approvedTemplate(t,'receipt') || w.approvedTemplate(t,'marketing')).map(w.templateSummary)};
    }
    if (input.action === 'saveSettings') {
      if (typeof input.enabled !== 'boolean' || typeof input.autoReceipts !== 'boolean') throw new w.InputError('Invalid settings.');
      if (input.enabled) {
        const appId = process.env.WHATSAPP_APP_ID;
        if (!appId) throw new HttpsError('failed-precondition','The StudioFlow Meta app and webhook need to be configured.');
        const subscriptions = await graph(c,`${c.businessAccountId}/subscribed_apps`);
        if (!subscriptions.data?.some(a=>(a.whatsapp_business_api_data?.id || a.id)===appId)) {
          throw new w.InputError('Subscribe this business account to the StudioFlow app webhook before enabling messages.');
        }
      }
      if (input.autoReceipts) {
        const t = (await templates(c)).find(t=>t.name===input.receiptTemplate && t.language===input.receiptLanguage);
        if (!w.approvedTemplate(t,'receipt')) throw new w.InputError('Select an approved receipt template with a PDF header and five body fields.');
      }
      await settings.set({enabled:input.enabled,autoReceipts:input.autoReceipts,
        receiptTemplate:String(input.receiptTemplate || ''),receiptLanguage:String(input.receiptLanguage || ''),updatedAt:iso(),updatedBy:uid});
      return {ok:true};
    }
    if (input.action === 'previewCampaign') {
      if (!Array.isArray(input.phones) || !input.phones.length || input.phones.length>100 || input.phones.some(p=>!/^\d{7,15}$/.test(p))) {
        throw new w.InputError('Choose 1–100 opted-in customers.');
      }
      const cfg = (await settings.get()).data();
      if (!cfg?.enabled) throw new w.InputError('Turn on WhatsApp sending first.');
      const t = (await templates(c)).find(t=>t.name===input.templateName && t.language===input.language);
      let uploadedImageId;
      if (input.imageBase64 && w.approvedTemplate(t,'marketing') && w.templateSummary(t).header==='IMAGE') {
        const image = w.offerImage(input.imageBase64);
        const form = new FormData();
        form.set('messaging_product','whatsapp');form.set('type',image.type);
        form.set('file',new Blob([image.bytes],{type:image.type}),image.name);
        const uploaded = await graph(c,`${c.phoneNumberId}/media`,{method:'POST',body:form});
        if (!uploaded.id) throw new Error('No image media ID.');
        uploadedImageId=uploaded.id;
      }
      const payload = w.campaignPayload(t,{values:input.values,imageUrl:input.imageUrl,uploadedImageId});
      const contacts = await db.getAll(...[...new Set(input.phones)].map(p=>s.collection('whatsappContacts').doc(p)));
      const eligible = w.recipients(contacts.filter(d=>d.exists).map(d=>d.data()),input.phones);
      if (!eligible.length) throw new w.InputError('None of the selected customers currently allow offers.');
      const id = randomUUID();
      const preview = t.components.find(c=>c.type==='BODY').text.replace(/\{\{(\d+)\}\}/g,(_,n)=>input.values[Number(n)-1]);
      await s.collection('whatsappCampaigns').doc(id).create({state:'DRAFT',payload,recipients:eligible,
        senderPhoneNumberId:c.phoneNumberId,templateName:t.name,language:t.language,preview,count:eligible.length,createdAt:iso(),createdBy:uid});
      return {id,count:eligible.length,excluded:input.phones.length-eligible.length,preview};
    }
    if (input.action === 'sendCampaign') {
      if (!safeId(input.campaignId)) throw new w.InputError('Invalid campaign.');
      const ref = s.collection('whatsappCampaigns').doc(input.campaignId);
      return db.runTransaction(async tx=>{
        const snap = await tx.get(ref);
        const draft = snap.data();
        if (!draft || draft.createdBy !== uid) throw new HttpsError('permission-denied','Campaign not found.');
        if (draft.state !== 'DRAFT') return {id:ref.id,count:draft.count,state:draft.state};
        if (draft.senderPhoneNumberId!==c.phoneNumberId) throw new w.InputError('The business number changed. Preview a new campaign.');
        if (Date.now()-Date.parse(draft.createdAt)>3600000) throw new w.InputError('Preview expired. Preview the campaign again.');
        const cfg = (await tx.get(settings)).data();
        if (!cfg?.enabled) throw new w.InputError('WhatsApp sending is switched off.');
        for (const phone of draft.recipients) {
          const id = `${ref.id}_${phone}`;
          tx.create(s.collection('whatsappMessages').doc(id),{id,kind:'marketing',phone,
            senderPhoneNumberId:c.phoneNumberId,campaignId:ref.id,payload:draft.payload,state:'queued',createdAt:iso(),updatedAt:iso(),createdBy:uid});
        }
        tx.update(ref,{state:'QUEUED',sentAt:iso()});
        return {id:ref.id,count:draft.count,state:'QUEUED'};
      });
    }
    if (input.action === 'cancelCampaign') {
      if (!safeId(input.campaignId)) throw new w.InputError('Invalid campaign.');
      await s.collection('whatsappCampaigns').doc(input.campaignId).update({state:'CANCELLED',cancelledAt:iso()});
      return {ok:true};
    }
    throw new w.InputError('Unknown WhatsApp action.');
  } catch (error) {
    if (error instanceof HttpsError) throw error;
    if (error instanceof w.InputError) throw new HttpsError('invalid-argument',error.message);
    if (error instanceof ProviderError) throw new HttpsError('unavailable',`WhatsApp rejected the request (${error.code}). Check the business connection.`);
    // Avoid putting tokens, customer bodies or Graph response payloads in logs.
    throw new HttpsError('unavailable','WhatsApp is unavailable. Please try again.');
  }
});

exports.whatsappBillCreated = onDocumentCreated({document:'studios/{studioId}/records/{recordId}',
  secrets:[tokenKey],retry:true},async event=>{
  const bill = event.data?.data();
  if (bill?.kind !== 'bills' || bill.status !== 'FINALIZED') return;
  const consent = w.consentForBill(bill);
  if (!consent) return;
  const s = studio(event.params.studioId);
  const contactRef = s.collection('whatsappContacts').doc(consent.phone);
  const jobRef = s.collection('whatsappMessages').doc(`receipt_${bill.id}`);
  const settingsRef = s.collection('whatsapp').doc('settings');
  const connected = await connection(s.id);
  await db.runTransaction(async tx=>{
    const [contact,job,cfg] = await Promise.all([tx.get(contactRef),tx.get(jobRef),tx.get(settingsRef)]);
    tx.set(contactRef,w.contactFromBill(bill,contact.data()));
    if (!consent.receipt || job.exists) return;
    const settings = cfg.data();
    const enabled = settings?.enabled === true && settings.autoReceipts === true && connected !== null;
    tx.create(jobRef,{id:jobRef.id,kind:'receipt',billId:bill.id,phone:consent.phone,
      senderPhoneNumberId:connected?.phoneNumberId || '',
      customerName:bill.customerName || '',employeeId:bill.employeeId,
      invoiceNumber:w.invoiceNumber(bill),state:enabled?'queued':'skipped',
      reason:enabled?null:'Automatic receipts were not enabled when this bill synced.',
      templateName:settings?.receiptTemplate || '',language:settings?.receiptLanguage || '',createdAt:iso(),updatedAt:iso()});
  });
});

exports.whatsappMessageCreated = onDocumentCreated({document:'studios/{studioId}/whatsappMessages/{messageId}',
  secrets:[tokenKey],retry:true,concurrency:1,timeoutSeconds:180,memory:'512MiB'},async event=>{
  if (!event.data || event.data.data().state !== 'queued') return;
  const ref = event.data.ref;
  const s = studio(event.params.studioId);
  // A lease is deliberately not re-acquired. After a process crash or network
  // timeout, Meta may already have accepted the message. A replay must not send
  // the same receipt/campaign twice. Webhooks can still resolve that outcome.
  const job = await db.runTransaction(async tx=>{
    const current = (await tx.get(ref)).data();
    if (current?.state !== 'queued') return null;
    tx.update(ref,{state:'sending',updatedAt:iso()});
    return current;
  });
  if (!job) return;
  let sending = false;
  try {
    const c = await connection(s.id);
    if (!c) throw new w.InputError('WhatsApp number is not connected.');
    if (job.senderPhoneNumberId!==c.phoneNumberId) throw new w.InputError('The studio business number changed. This message was not sent.');
    async function check() {
      const [cfg,customer,bill,campaign] = await Promise.all([
        s.collection('whatsapp').doc('settings').get(),s.collection('whatsappContacts').doc(job.phone).get(),
        job.billId ? s.collection('records').doc(`bill_${job.billId}`).get() : null,
        job.campaignId ? s.collection('whatsappCampaigns').doc(job.campaignId).get() : null,
      ]);
      if (campaign?.data()?.state==='CANCELLED') throw new w.InputError('Campaign was cancelled.');
      const allowed = w.canSend(job,customer.data(),bill?.data(),cfg.data());
      if (!allowed.ok) throw new w.InputError(allowed.reason);
      return bill?.data();
    }
    const bill = await check();
    let payload = job.payload;
    if (job.kind==='receipt') {
      const t = (await templates(c)).find(t=>t.name===job.templateName && t.language===job.language);
      if (!w.approvedTemplate(t,'receipt')) throw new w.InputError('Receipt template is unavailable or no longer approved.');
      const pdf = await w.invoicePdf(bill);
      const form = new FormData();
      form.set('messaging_product','whatsapp');
      form.set('type','application/pdf');
      form.set('file',new Blob([pdf],{type:'application/pdf'}),`${w.invoiceNumber(bill)}.pdf`);
      const media = await graph(c,`${c.phoneNumberId}/media`,{method:'POST',body:form});
      if (!media.id) throw new Error('No media ID.');
      payload = w.receiptPayload(bill,t,media.id);
    } else {
      // Meta also checks approval at delivery. Revalidate it before calling the
      // messages endpoint so a paused template cannot be silently replaced.
      const t = (await templates(c)).find(t=>t.name===payload.name && t.language===payload.language.code);
      if (!w.approvedTemplate(t,'marketing')) throw new w.InputError('Marketing template is no longer approved.');
    }
    await check();
    sending = true;
    const response = await graph(c,`${c.phoneNumberId}/messages`,{method:'POST',body:{
      messaging_product:'whatsapp',recipient_type:'individual',to:job.phone,type:'template',template:payload,
      biz_opaque_callback_data:`${s.id}/${ref.id}`,
    }});
    const messageId = response.messages?.[0]?.id;
    if (!messageId) throw new Error('No message ID.');
    const userId = response.contacts?.[0]?.user_id;
    if (typeof userId==='string') await s.collection('whatsappUsers').doc(w.hash(userId)).set({phone:job.phone});
    await db.runTransaction(async tx=>{
      const current = (await tx.get(ref)).data();
      tx.update(ref,{state:w.deliveryState(current.state,'accepted'),providerMessageId:messageId,updatedAt:iso()});
    });
  } catch (error) {
    const state = error instanceof w.InputError ? 'skipped' :
      sending && !(error instanceof ProviderError) ? 'unknown' : 'failed';
    await db.runTransaction(async tx=>{
      const current = (await tx.get(ref)).data();
      if (['sent','delivered','read','failed'].includes(current?.state)) return;
      tx.update(ref,{state,providerCode:error instanceof ProviderError?error.code:null,
        reason:error instanceof w.InputError?error.message:state==='unknown'
          ? 'Delivery outcome is unknown. Check WhatsApp before sending another message.'
          : 'WhatsApp could not accept the message. Check the business connection and template.',updatedAt:iso()});
    });
  }
});

exports.whatsappWebhook = onRequest({secrets:[appSecret,verifyToken],maxInstances:2},async (req,res)=>{
  if (req.method==='GET') {
    if (req.query['hub.mode']==='subscribe' && req.query['hub.verify_token']===verifyToken.value() &&
      typeof req.query['hub.challenge']==='string') return res.status(200).send(req.query['hub.challenge']);
    return res.sendStatus(403);
  }
  if (req.method!=='POST') return res.sendStatus(405);
  if (!req.rawBody || req.rawBody.length>1048576 || !w.verifySignature(req.rawBody,req.get('x-hub-signature-256'),appSecret.value())) {
    return res.sendStatus(403);
  }
  const entries = req.body?.entry;
  if (req.body?.object!=='whatsapp_business_account' || !Array.isArray(entries)) return res.sendStatus(400);
  try {
    for (const entry of entries) for (const change of entry.changes || []) {
      const value = change.value;
      const phoneId = value?.metadata?.phone_number_id;
      if (typeof phoneId!=='string' || !/^\d+$/.test(phoneId)) continue;
      const route = (await db.collection('whatsappPhoneRoutes').doc(phoneId).get()).data();
      const id = route?.studioId;
      if (!id || !safeId(id) || route.businessAccountId!==String(entry.id)) continue;
      const s = studio(id);
      for (const status of value.statuses || []) {
        const parts = String(status.biz_opaque_callback_data || '').split('/');
        if (parts.length!==2 || parts[0]!==id || !safeId(parts[1]) || !['sent','delivered','read','failed'].includes(status.status)) continue;
        const ref = s.collection('whatsappMessages').doc(parts[1]);
        await db.runTransaction(async tx=>{
          const previous = (await tx.get(ref)).data();
          if (!previous || (status.recipient_id && previous.phone!==status.recipient_id) ||
            (previous.providerMessageId && previous.providerMessageId!==status.id)) return;
          if (typeof status.recipient_user_id==='string') {
            tx.set(s.collection('whatsappUsers').doc(w.hash(status.recipient_user_id)),{phone:previous.phone});
          }
          tx.update(ref,{state:w.deliveryState(previous.state,status.status),providerMessageId:status.id,
            providerCode:status.errors?.[0]?.code || null,updatedAt:iso()});
        });
      }
      for (const message of value.messages || []) {
        const text = message.text?.body || message.button?.payload || message.interactive?.button_reply?.id;
        if (!w.isStop(text)) continue;
        let phone = w.phoneNumber(message.from || '', '');
        if (!phone && typeof message.from_user_id==='string') {
          phone = (await s.collection('whatsappUsers').doc(w.hash(message.from_user_id)).get()).data()?.phone;
        }
        if (!phone) continue;
        const ref = s.collection('whatsappContacts').doc(phone);
        await db.runTransaction(async tx=>{
          const previous = (await tx.get(ref)).data();
          // WhatsApp timestamps have second precision. An opt-out wins over
          // a checkout permission captured in that same second.
          const at = new Date(Number(message.timestamp)*1000+999);
          if (!Number.isFinite(at.getTime()) || at.getTime() <= (Date.parse(previous?.preferenceAt || '') || 0)) return;
          tx.set(ref,{phone,name:previous?.name || '',...previous,marketing:false,blocked:true,
            preferenceAt:at.toISOString(),preferenceSource:'whatsapp-stop',updatedAt:iso()});
        });
      }
    }
    return res.sendStatus(200);
  } catch { return res.sendStatus(503); }
});

// Salary push delivery is separate from the optional WhatsApp functions.
exports.salaryActivityNotification = onDocumentCreated({document:'studios/{studioId}/salaryEvents/{eventId}',retry:true}, async event => {
  if (!event.data) return;
  const {getMessaging} = require('firebase-admin/messaging');
  const {deliverSalaryNotice} = require('./lib/salary-notifications');
  await deliverSalaryNotice({db,messaging:getMessaging(),studioId:event.params.studioId,eventId:event.params.eventId,entry:event.data.data()});
});
