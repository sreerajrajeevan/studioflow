'use strict';

// Notification text comes from the validated salary ledger, never a client
// request to send arbitrary messages or a token supplied by an employee.
function salaryNotice(entry) {
  if (!entry || entry.source !== 'STAFF' || !['advance','overtime'].includes(entry.type)) return null;
  if (entry.status !== 'PENDING' && !(entry.type === 'advance' && entry.status === 'APPROVED' && entry.automatic === true)) return null;
  const who = String(entry.employeeName || 'An employee').slice(0,80);
  const amount = Number.isSafeInteger(entry.amount) && entry.amount > 0 ? (entry.amount/100).toFixed(2) : null;
  if (!amount) return null;
  return {
    title: entry.type === 'overtime' ? 'Overtime pay requested' : entry.status === 'PENDING' ? 'Salary advance requested' : 'Advance auto approved',
    body: entry.type === 'overtime' ? `${who} requested ₹${amount} in overtime pay. Review the reason in StudioFlow.`
      : entry.status === 'PENDING' ? `${who} requested ₹${amount}. Review and record payment in StudioFlow.`
      : `${who} recorded ₹${amount} taken. It has been deducted from their salary balance.`,
  };
}

async function deliverSalaryNotice({db,messaging,studioId,eventId,entry}) {
  const notice=salaryNotice(entry);
  if(!notice)return;
  const studio=db.collection('studios').doc(studioId);
  const receipt=studio.collection('salaryNotificationDeliveries').doc(eventId);
  const claimed=await db.runTransaction(async tx=>{
    const old=(await tx.get(receipt)).data();
    if(old?.state==='sent')return false;
    if(old?.startedAt && Date.now()-old.startedAt<120000)throw new Error('Notification delivery is already in progress.');
    tx.set(receipt,{state:'sending',startedAt:Date.now()});return true;
  });
  if(!claimed)return;
  try {
    const devices=(await studio.collection('pushDevices').get()).docs
      .filter(d=>d.data().ownerUid===studioId&&d.data().notifyAdvances===true&&typeof d.data().fcmToken==='string');
    for(let i=0;i<devices.length;i+=500){
      const batch=devices.slice(i,i+500);
      const result=await messaging.sendEachForMulticast({tokens:batch.map(d=>d.data().fcmToken),notification:notice,
        data:{type:'salary_activity',eventId,employeeId:entry.employeeId},
        android:{priority:'high',notification:{tag:`salary-${eventId}`}}});
      let retry=false;
      for(let j=0;j<result.responses.length;j++) {
        const error=result.responses[j].error;
        if(!error)continue;
        if(['messaging/registration-token-not-registered','messaging/invalid-registration-token'].includes(error.code))await batch[j].ref.delete();
        else retry=true;
      }
      if(retry)throw new Error('Notification provider temporarily unavailable.');
    }
    await receipt.set({state:'sent',finishedAt:Date.now(),devices:devices.length});
  }catch(error){await receipt.set({state:'retry',startedAt:0});throw error;}
}
module.exports={salaryNotice,deliverSalaryNotice};
