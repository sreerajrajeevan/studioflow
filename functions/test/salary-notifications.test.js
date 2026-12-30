'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const {salaryNotice,deliverSalaryNotice}=require('../lib/salary-notifications');
const entry={source:'STAFF',type:'advance',status:'PENDING',amount:50000,employeeId:'e',employeeName:'Arun'};
test('requested and auto-approved advances both notify the owner',()=>{
  assert.match(salaryNotice(entry).title,/requested/);
  const auto=salaryNotice({...entry,status:'APPROVED',automatic:true});
  assert.match(auto.title,/auto approved/);assert.match(auto.body,/deducted/);
});
test('overtime requests notify; rejected, owner and unrelated events do not',()=>{
  assert.match(salaryNotice({...entry,type:'overtime'}).title,/Overtime/);
  for(const changed of [{source:'OWNER'},{status:'DECLINED'},{status:'APPROVED'},{type:'payment'},{amount:-1}]){
    assert.equal(salaryNotice({...entry,...changed}),null);
  }
});
test('a retried function does not send an already completed event again',async()=>{
  let sent=0;
  const receipt={};
  const db={collection:()=>({doc:()=>({collection:()=>({doc:()=>receipt})})}),runTransaction:async fn=>fn({get:async()=>({data:()=>({state:'sent'})})})};
  await deliverSalaryNotice({db,messaging:{sendEachForMulticast:async()=>{sent++;}},studioId:'s',eventId:'n',entry});
  assert.equal(sent,0);
});
