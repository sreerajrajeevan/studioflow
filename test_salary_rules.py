"""Salary authorization and arithmetic, against the local emulator only."""
import datetime
from test_firestore import commit, write, drop, call, encode, now

s = 'studios/salaryOwner'
owner = 'salaryOwner'
staff = 'salaryStaff'
epoch_day = int((datetime.datetime.now(datetime.timezone.utc).timestamp() + 19800) // 86400)
local = datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(minutes=330)
period = local.year * 100 + local.month
policy = dict(staffCanRequest=True, approval='ownerApproves',limitPercent=50,dailyLimitMinor=0)
commit(owner,write('accounts/'+owner,role='OWNER',studioId=owner,employeeId=''),
       write(s,name='Salary studio',profile=dict(advancePolicy=policy),updated=now))
commit(owner,write(s+'/employees/e',id='e',name='Employee',salaryMinor=3000000,salaryType='MONTHLY',active=True,updated=now),
       write(s+'/employees/other',id='other',name='Other',salaryMinor=1000000,salaryType='MONTHLY',active=True,updated=now))
commit(owner,write(s+'/access/e',code='salaryInvite',uid='',issued=now),
       write('invites/salaryInvite',studioId=owner,employeeId='e',issued=now))
claim=write(s+'/access/e',uid=staff,email=staff+'@example.com',claimed=now)
claim['updateMask']={'fieldPaths':['uid','email']}
commit(staff,write('accounts/'+staff,role='STAFF',studioId=owner,employeeId='e'),claim,drop('invites/salaryInvite'))

balance=dict(employeeId='e',period=period,base=3000000,bonus=0,deductions=0,advances=0,paid=0,pending=0,day=0,today=0,revision=0)
events={}
def save(uid,id,kind,amount,status='APPROVED',denied=False,corrupt=None,decision=False,automatic=False,event_only=False):
    previous=events.get(id)
    if decision:
        event=dict(previous,status=status,decidedDay=epoch_day,decidedBy=uid,updated=now,method='cash')
        event_write=write(s+'/salaryEvents/'+id,status=status,decidedDay=epoch_day,decidedBy=uid,updated=now,method='cash')
        event_write['updateMask']={'fieldPaths':['status','decidedDay','decidedBy','method']}
    else:
        event=dict(employeeId='e',employeeName='Employee',period=period,type=kind,amount=amount,reason='Reviewed reason',
                   sourceUid=uid,source='OWNER' if uid==owner else 'STAFF',day=epoch_day,created=now,updated=now,
                   automatic=automatic,status=status,method='cash')
        event_write=write(s+'/salaryEvents/'+id,**event)
    after=dict(balance,revision=balance['revision']+1,lastEvent=id,updated=now,day=epoch_day,
               today=balance['today'] if balance['day']==epoch_day else 0)
    approved=status=='APPROVED'
    was_pending=previous is not None and previous['status']=='PENDING'
    if kind=='base':after['base']=amount
    if kind in ['bonus','overtime'] and approved:after['bonus']+=amount
    if kind=='payment' and approved:after['paid']+=amount
    if kind=='deduction' and approved:after['deductions']+=amount
    if kind=='advance':
        if approved:after['advances']+=amount
        after['pending']+=amount if status=='PENDING' else -amount if was_pending else 0
        if previous is None or approved and previous['day']!=epoch_day:after['today']+=amount
        if was_pending and not approved and previous['day']==epoch_day:after['today']-=amount
    if corrupt:after.update(corrupt)
    writes=[event_write]
    if not event_only:writes.append(write(s+'/salaryBalances/e_'+str(period),**after))
    commit(uid,*writes,denied=denied)
    if not denied:
        balance.update(after);events[id]=event

# Both documents must be committed and every paise must match the event.
save(staff,'no-balance','advance',100000,'PENDING',denied=True,event_only=True)
save(staff,'forged','advance',100000,'PENDING',denied=True,corrupt={'base':9000000})
save(staff,'self-bonus','bonus',100000,denied=True)
save(staff,'request','advance',100000,'PENDING')
assert balance['advances']==0 and balance['pending']==100000
call(staff,'/'+s+'/salaryBalances/e_'+str(period))
call('unrelated','/'+s+'/salaryBalances/e_'+str(period),denied=True)
call(staff,'/'+s+'/salaryEvents',denied=True)
save(staff,'request','advance',100000,decision=True,denied=True)
save(staff,'excess','advance',1500000,'PENDING',denied=True)
save(owner,'request','advance',100000,decision=True)
assert balance['pending']==0 and balance['advances']==100000
save(owner,'request','advance',100000,decision=True,denied=True)
save(staff,'overtime','overtime',20000,'PENDING')
assert balance['bonus']==0
save(owner,'overtime','overtime',20000,decision=True)
assert balance['bonus']==20000
save(owner,'payment','payment',500000)
save(owner,'pay-excess','payment',3000000,denied=True)
save(owner,'deduction','deduction',10000)
policy.update(approval='automatic',limitPercent=100,dailyLimitMinor=300000)
commit(owner,write(s, name='Salary studio', profile=dict(advancePolicy=policy),updated=now))
save(staff,'auto','advance',200000,automatic=True)
assert balance['advances']==300000
save(staff,'daily-excess','advance',100,automatic=True,denied=True)
save(staff,'manual-under-auto','advance',100,'PENDING',denied=True)
save(staff,'fake-auto-overtime','overtime',100000,automatic=True,denied=True)
save(owner,'raise','bonus',50000)
assert balance['base']==3000000 and balance['bonus']==70000
device=dict(fcmToken='registration-token',platform='android',notifyAdvances=True,ownerUid=owner,updated=now)
commit(owner,write(s+'/pushDevices/phone',**device))
commit(staff,write(s+'/pushDevices/evil',**device),denied=True)
commit(owner,write(s+'/pushDevices/evil',**dict(device,ownerUid=staff)),denied=True)
print('PASS: monthly salary, atomic requests, approval, auto approval, caps, overtime, payments, notifications and staff isolation')
