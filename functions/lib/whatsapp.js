'use strict';

const {createHash, createHmac, timingSafeEqual, randomBytes, createCipheriv, createDecipheriv} = require('node:crypto');
const PDFDocument = require('pdfkit');

class InputError extends Error {}
const fail = message => { throw new InputError(message); };
const hash = text => createHash('sha256').update(text).digest('hex');

function sealToken(token, studioId, key) {
  const bytes = Buffer.from(key, 'base64');
  if (bytes.length !== 32) throw new Error('Token encryption key must contain 32 bytes.');
  const iv = randomBytes(12);
  const cipher = createCipheriv('aes-256-gcm',bytes,iv,{authTagLength:16});
  cipher.setAAD(Buffer.from(studioId));
  const ciphertext = Buffer.concat([cipher.update(token,'utf8'),cipher.final()]);
  return {version:1,iv:iv.toString('base64'),tag:cipher.getAuthTag().toString('base64'),ciphertext:ciphertext.toString('base64')};
}
function openToken(record, studioId, key) {
  if (record.version !== 1) throw new Error('Unsupported token format.');
  const decipher = createDecipheriv('aes-256-gcm',Buffer.from(key,'base64'),Buffer.from(record.iv,'base64'),{authTagLength:16});
  decipher.setAAD(Buffer.from(studioId));
  decipher.setAuthTag(Buffer.from(record.tag,'base64'));
  return Buffer.concat([decipher.update(Buffer.from(record.ciphertext,'base64')),decipher.final()]).toString('utf8');
}

function phoneNumber(raw, country = 'IN') {
  if (typeof raw !== 'string' || !/^\+?[\d ()\-.]+$/.test(raw.trim())) return null;
  let digits = raw.replace(/[^\d]/g, '');
  if (country === 'IN' && !raw.trim().startsWith('+')) {
    if (/^0[6-9]\d{9}$/.test(digits)) digits = digits.slice(1);
    if (/^[6-9]\d{9}$/.test(digits)) digits = '91' + digits;
  }
  return /^[1-9]\d{6,14}$/.test(digits) ? digits : null;
}

function consentForBill(bill, now = Date.now()) {
  const c = bill.whatsapp;
  if (!c || typeof c !== 'object' || !['unchanged', 'optIn', 'optOut'].includes(c.offers)) return null;
  const phone = phoneNumber(bill.customerPhone, c.country);
  const at = Date.parse(c.capturedAt);
  if (!phone || phone !== c.phone || !Number.isFinite(at) || at > now + 300000) return null;
  return {phone, receipt: c.receipt === true, offers: c.offers, at,
    capturedAt: new Date(at).toISOString(), source: 'checkout', version: 1};
}

function contactFromBill(bill, previous = {}, now = Date.now()) {
  const consent = consentForBill(bill, now);
  if (!consent) return null;
  const previousAt = Date.parse(previous.preferenceAt || '') || 0;
  const changed = consent.offers !== 'unchanged' && consent.at > previousAt;
  const next = {...previous, phone: consent.phone, name: String(bill.customerName || '').slice(0,120),
    lastVisitAt: bill.createdAt, updatedAt: new Date(now).toISOString()};
  if (changed) {
    next.marketing = consent.offers === 'optIn';
    next.preferenceAt = consent.capturedAt;
    next.preferenceSource = 'checkout';
    if (next.marketing) next.blocked = false;
  }
  return next;
}

function canSend(job, contact, bill, config, now = Date.now()) {
  if (!config?.enabled) return {ok:false, reason:'Sending is switched off.'};
  if (job.kind === 'marketing') {
    return contact?.marketing === true && contact.blocked !== true
      ? {ok:true} : {ok:false, reason:'Customer has not opted in to offers or has opted out.'};
  }
  if (bill?.status !== 'FINALIZED') return {ok:false, reason:'Invoice was voided or is unavailable.'};
  const consent = consentForBill(bill, now);
  if (!consent?.receipt || consent.phone !== job.phone) return {ok:false, reason:'No receipt permission for this invoice.'};
  // A new request for this particular invoice can authorize its receipt after
  // an older STOP. It does not re-subscribe the customer to marketing.
  if (contact?.blocked === true && consent.at <= (Date.parse(contact.preferenceAt) || 0)) {
    return {ok:false, reason:'Customer has opted out.'};
  }
  return {ok:true};
}

function approvedTemplate(t, kind) {
  if (t?.status !== 'APPROVED' || t.category !== (kind === 'receipt' ? 'UTILITY' : 'MARKETING')) return false;
  const components = t.components || [];
  const body = components.find(c => c.type === 'BODY');
  const headers = components.filter(c => c.type === 'HEADER');
  if (!body?.text || headers.length > 1 || body.example?.body_text_named_params) return false;
  if (components.some(c => !['HEADER','BODY','FOOTER','BUTTONS'].includes(c.type))) return false;
  const buttons = components.find(c => c.type === 'BUTTONS')?.buttons || [];
  if (buttons.some(b => !['QUICK_REPLY','URL','PHONE_NUMBER'].includes(b.type) || /\{\{/.test(b.url || ''))) return false;
  const tokens = [...body.text.matchAll(/\{\{(.*?)\}\}/g)].map(m => m[1]);
  const slots = [...new Set(tokens)].sort((a,b) => Number(a)-Number(b));
  if (slots.some((s,i) => s !== String(i+1))) return false;
  if (kind === 'receipt') return headers[0]?.format === 'DOCUMENT' && slots.length === 5;
  return (!headers.length || headers[0].format === 'IMAGE' ||
    (headers[0].format === 'TEXT' && !/\{\{/.test(headers[0].text || ''))) && slots.length <= 10;
}

function templateSummary(t) {
  const body = t.components.find(c=>c.type==='BODY');
  return {name:t.name, language:t.language, category:t.category, text:body.text,
    variables:Math.max(0,...[...body.text.matchAll(/\{\{(\d+)\}\}/g)].map(m=>Number(m[1]))),
    header:t.components.find(c=>c.type==='HEADER')?.format || null};
}

function campaignPayload(template, input) {
  if (!approvedTemplate(template, 'marketing')) fail('Choose a supported, approved marketing template.');
  const summary = templateSummary(template);
  const values = input.values;
  if (!Array.isArray(values) || values.length !== summary.variables ||
      values.some(v => typeof v !== 'string' || !v.trim() || v.length > 500 || /[\r\n\t]/.test(v))) {
    fail('Fill in every template field using one line of text.');
  }
  const components = [];
  if (summary.header === 'IMAGE') {
    if (input.uploadedImageId) {
      components.push({type:'header',parameters:[{type:'image',image:{id:input.uploadedImageId}}]});
    } else {
      let image;
      try { image = new URL(input.imageUrl); } catch { fail('Choose an offer image or enter its HTTPS link.'); }
      if (image.protocol !== 'https:' || image.username || image.password) fail('Use a public HTTPS image link.');
      components.push({type:'header', parameters:[{type:'image',image:{link:image.href}}]});
    }
  }
  if (values.length) components.push({type:'body',parameters:values.map(text=>({type:'text',text:text.trim()}))});
  return {name:template.name, language:{code:template.language}, components};
}

const MAX_RECIPIENTS = 1000;
function recipients(contacts, requested) {
  if (!Array.isArray(requested) || !requested.length || requested.length > MAX_RECIPIENTS) fail('Choose 1–1000 customers for this message.');
  const ids = [...new Set(requested)];
  if (ids.some(p=>typeof p!=='string' || !/^[1-9]\d{6,14}$/.test(p))) fail('Invalid customer selection.');
  const byPhone = new Map(contacts.map(c=>[c.phone,c]));
  return ids.filter(phone => {
    const c = byPhone.get(phone);
    return c?.marketing === true && c.blocked !== true;
  });
}

function invoiceNumber(b) {
  if (!/^[0-9]{4}$/.test(b.year) || !Number.isSafeInteger(b.serial) || b.serial < 1) fail('Invoice has not synced.');
  return `${b.prefix}-${b.year}-${String(b.serial).padStart(6,'0')}`;
}
function amount(b) {
  if (!Number.isSafeInteger(b.totalMinor) || b.totalMinor < 0) fail('Invalid invoice total.');
  return `${b.currency || 'INR'} ${(b.totalMinor/100).toFixed(2)}`;
}
function isPaid(b) {
  const confirmed = (b.payments || []).filter(p => ['CONFIRMED_MANUAL','VERIFIED_PROVIDER'].includes(p.status) || b.confirmed?.[p.id])
    .reduce((sum,p)=>sum+p.amountMinor,0);
  return confirmed >= b.totalMinor;
}
const paymentLabel = b => isPaid(b) ? 'Payment confirmed' : 'Payment pending';

// The three feedback buttons of the StudioFlow receipt template. Other approved
// receipt templates keep working, without feedback.
const FEEDBACK = [['great','Great'],['okay','Okay'],['bad','Not good']];
const FEEDBACK_TEMPLATE = 'studio_bill_feedback', OFFER_TEMPLATE = 'studio_offer';
function hasFeedback(template) {
  const buttons = template.components.find(c=>c.type==='BUTTONS')?.buttons || [];
  return buttons.length===FEEDBACK.length && buttons.every((b,i)=>b.type==='QUICK_REPLY' && b.text===FEEDBACK[i][1]);
}
function feedbackReply(payload) {
  const m = /^feedback:(great|okay|bad):(receipt_[a-zA-Z0-9_-]{1,170})$/.exec(typeof payload==='string' ? payload : '');
  return m ? {rating:m[1],jobId:m[2]} : null;
}
function standardTemplates(headerHandle) {
  return [
    {name:FEEDBACK_TEMPLATE,language:'en',category:'UTILITY',components:[
      {type:'HEADER',format:'DOCUMENT',example:{header_handle:[headerHandle]}},
      {type:'BODY',text:'Hi {{1}}, thank you for visiting {{2}}. Your bill {{3}} for {{4}} is attached. Status: {{5}}. How was your visit? Tap a button below to tell us.',
        example:{body_text:[['Anu','Test Studio','INV-2027-000001','INR 250.00','Payment confirmed']]}},
      {type:'FOOTER',text:'Reply STOP to stop messages'},
      {type:'BUTTONS',buttons:FEEDBACK.map(([,text])=>({type:'QUICK_REPLY',text}))},
    ]},
    {name:OFFER_TEMPLATE,language:'en',category:'MARKETING',components:[
      {type:'BODY',text:'Hello from {{1}}! {{2}} We look forward to seeing you again soon.',
        example:{body_text:[['Test Studio','Get 20% off all haircuts this weekend.']]}},
      {type:'FOOTER',text:'Reply STOP to stop messages'},
      {type:'BUTTONS',buttons:[{type:'QUICK_REPLY',text:'Stop messages'}]},
    ]},
  ];
}
function receiptPayload(b, template, mediaId) {
  return {name:template.name, language:{code:template.language}, components:[
    {type:'header',parameters:[{type:'document',document:{id:mediaId,filename:`${invoiceNumber(b)}.pdf`}}]},
    {type:'body',parameters:[b.customerName || 'Customer', b.studioSnapshot?.businessName || 'Our studio',
      invoiceNumber(b),amount(b),paymentLabel(b)].map(v=>({type:'text',text:String(v).replace(/[\r\n\t]/g,' ').slice(0,500)}))},
    ...(hasFeedback(template) ? FEEDBACK.map(([rating],i)=>({type:'button',sub_type:'quick_reply',index:String(i),
      parameters:[{type:'payload',payload:`feedback:${rating}:receipt_${b.id}`}]})) : []),
  ]};
}

function invoicePdf(b) {
  return new Promise((resolve,reject)=>{
    const doc = new PDFDocument({size:'A5',margin:32});
    const chunks = [];
    doc.on('data',b=>chunks.push(b));
    doc.on('error',reject);
    doc.on('end',()=>resolve(Buffer.concat(chunks)));
    doc.fontSize(18).text(b.studioSnapshot?.businessName || 'Studio');
    doc.fontSize(9).text(b.studioSnapshot?.address || '');
    doc.text(b.studioSnapshot?.phone || '');
    if (b.studioSnapshot?.gstin) doc.text(`GSTIN ${b.studioSnapshot.gstin}`);
    doc.moveDown().fontSize(12).text(`Invoice ${invoiceNumber(b)}`);
    doc.fontSize(10).text(`Customer ${b.customerName || 'Customer'}`);
    doc.text(`Issued ${b.createdAt}`);
    doc.moveDown();
    for (const line of b.lines || []) {
      doc.text(`${line.serviceName}  x${line.quantity}  ${(line.priceMinor*line.quantity/100).toFixed(2)}`);
    }
    doc.moveDown().text(`Subtotal ${(b.subtotalMinor/100).toFixed(2)}`);
    doc.text(`Discount ${(b.discountMinor/100).toFixed(2)}`);
    doc.text(`Tax ${(b.taxMinor/100).toFixed(2)}`);
    doc.fontSize(14).text(`Total ${amount(b)}`);
    doc.fontSize(10).text(paymentLabel(b));
    doc.moveDown().text('Thank you for visiting.');
    if (b.studioSnapshot?.invoiceFooter) doc.text(b.studioSnapshot.invoiceFooter);
    doc.end();
  });
}

function verifySignature(raw, signature, secret) {
  if (!Buffer.isBuffer(raw) || !secret || !/^sha256=[a-f0-9]{64}$/i.test(signature || '')) return false;
  return timingSafeEqual(createHmac('sha256',secret).update(raw).digest(),Buffer.from(signature.slice(7),'hex'));
}

function deliveryState(current, incoming) {
  const rank = {queued:0,sending:1,unknown:1,accepted:2,sent:3,failed:3,delivered:4,read:5};
  if (incoming === 'failed') return ['delivered','read'].includes(current) ? current : 'failed';
  return rank[incoming] > (rank[current] ?? -1) ? incoming : current;
}
const isStop = text => /^(stop|unsubscribe|cancel|stop all|stop messages|നിർത്തുക)[.!\s]*$/iu.test(String(text || '').trim());

function offerImage(base64) {
  if (typeof base64!=='string' || base64.length>7*1024*1024 || !/^[A-Za-z0-9+/]+={0,2}$/.test(base64)) fail('Choose a JPEG or PNG image up to 5 MB.');
  const bytes = Buffer.from(base64,'base64');
  if (!bytes.length || bytes.length>5*1024*1024 || bytes.toString('base64')!==base64) fail('Choose a JPEG or PNG image up to 5 MB.');
  const png = bytes.subarray(0,8).equals(Buffer.from([137,80,78,71,13,10,26,10]));
  const jpeg = bytes[0]===255 && bytes[1]===216 && bytes[2]===255;
  if (!png && !jpeg) fail('Choose a JPEG or PNG offer image.');
  return {bytes,type:png?'image/png':'image/jpeg',name:png?'offer.png':'offer.jpg'};
}

module.exports = {InputError,hash,sealToken,openToken,phoneNumber,consentForBill,contactFromBill,canSend,approvedTemplate,
  templateSummary,standardTemplates,FEEDBACK_TEMPLATE,OFFER_TEMPLATE,hasFeedback,feedbackReply,isPaid,MAX_RECIPIENTS,campaignPayload,recipients,invoiceNumber,amount,paymentLabel,receiptPayload,
  invoicePdf,verifySignature,deliveryState,isStop,offerImage};
