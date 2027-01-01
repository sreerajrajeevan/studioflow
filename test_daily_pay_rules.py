"""Source-linked daily salary authorization. Local emulator only."""
import datetime
from test_firestore import commit, write, drop, call, now

owner='dailyOwner'; staff='dailyStaff'; s='studios/'+owner
at=datetime.datetime.now(datetime.timezone.utc)
local=at+datetime.timedelta(minutes=330)
date=local.strftime('%Y-%m-%d'); period=local.year*100+local.month
day=int((at.timestamp()+19800)//86400)
dates=dict(payAt=at.isoformat().replace('+00:00','Z'),payDate=date,payPeriod=period,payDay=day)
def w(path,**data):
    result=write(path,**data)
    if 'payAt' in data:result['update']['fields']['payAt']={'timestampValue':data['payAt']}
    return result
policy=dict(staffCanRequest=True,approval='automatic',limitPercent=100,dailyLimitMinor=0)
commit(owner,w('accounts/'+owner,role='OWNER',studioId=owner,employeeId=''),
       w(s,invoicePrefix='INV',profile=dict(advancePolicy=policy),updated=now))
commit(owner,w(s+'/employees/e',id='e',name='Employee',salaryMinor=3000000,salaryType='MONTHLY',active=True,updated=now),
       w(s+'/employees/other',id='other',name='Other',salaryMinor=0,salaryType='DAILY',active=True,updated=now))
commit(owner,w(s+'/access/e',code='dailyInvite',uid='',issued=now),w('invites/dailyInvite',studioId=owner,employeeId='e',issued=now))
join=w(s+'/access/e',uid=staff,email=staff+'@example.com',claimed=now);join['updateMask']={'fieldPaths':['uid','email']}
commit(staff,w('accounts/'+staff,role='STAFF',studioId=owner,employeeId='e'),join,drop('invites/dailyInvite'))
# Keep a pre-existing salary payment when the owner switches to daily wages.
balance=dict(employeeId='e',period=period,base=3000000,bonus=0,deductions=0,advances=0,paid=100000,pending=0,day=day,today=0,revision=1,lastEvent='oldPayment',updated=now)
event=dict(employeeId='e',employeeName='Employee',period=period,type='payment',amount=100000,reason='Previously paid',sourceUid=owner,source='OWNER',day=day,created=now,updated=now,automatic=False,status='APPROVED',method='cash')
commit(owner,w(s+'/salaryEvents/oldPayment',**event),w(s+'/salaryBalances/e_'+str(period),**balance))
setup=dict(employeeId='e',grade='senior',groomingEnabled=True,fromDay=day,updated=now)
commit(staff,w(s+'/paySetups/e',**setup),denied=True)
commit(owner,w(s+'/paySetups/e',**setup))
call(staff,'/'+s+'/paySetups/e');call(staff,'/'+s+'/paySetups/other',denied=True)
commit(owner,w(s+'/paySetups/e',**dict(setup,fromDay=day-1)),denied=True)
att=dict(employeeId='e',kind='attendance',date=date,status='PRESENT',markedBy='Employee',updated=now,**dates)
attid='att_'+date+'_e';dayid='e_'+date
commit(staff,w(s+'/records/'+attid,**att))
state=dict(employeeId='e',period=period,date=date,day=day,grade='senior',units=10000,sales=0,wage=105000,incentive=0,grooming=0,travel=0,extraTime=0,total=105000,revision=1,lastSource=attid,operation='attendance',updated=now)
claims={};serial=0

def apply(nextday,claim=None,corrupt=None,denied=False,uid=staff):
    after=dict(balance,mode='DAILY',previousBase=balance.get('previousBase',balance['base']),lastDay=dayid,updated=now,revision=balance['revision']+1)
    daily=balance.get('mode')=='DAILY'
    old=state if balance.get('mode')=='DAILY' else {k:0 for k in ('total','wage','incentive','grooming','travel','extraTime')}
    after['base']=(balance['base'] if daily else 0)+nextday['total']-old['total']
    for k in ('wage','incentive','grooming','travel','extraTime'):after[k]=(balance.get(k,0) if daily else 0)+nextday[k]-old[k]
    if corrupt:after.update(corrupt)
    writes=[w(s+'/payDays/'+dayid,**nextday),w(s+'/salaryBalances/e_'+str(period),**after)]
    if claim:writes.insert(0,w(s+'/payContributions/'+claim['source'],**claim))
    commit(uid,*writes,denied=denied)
    if not denied:balance.update(after);state.update(nextday)

apply(dict(state),corrupt={'base':9999999},denied=True)
apply(dict(state),uid=owner)
assert balance['base']==105000 and balance['paid']==100000 and balance['previousBase']==3000000

def issue(id,sales,groom=None,denied=False):
    global serial
    b=dict(id=id,kind='bills',employeeId='e',billingEmployeeId='e',year=str(local.year),serial=serial+1,prefix='INV',status='FINALIZED',lines=[{}],payments=[],confirmed={},
           discountPercent=0,flatDiscountMinor=0,subtotalMinor=sales,discountMinor=0,taxMinor=0,totalMinor=sales,grooming=groom,updated=now,**dates)
    commit(staff,w(s+'/records/bill_'+id,**b),w(s+'/sequences/'+str(local.year),serial=serial+1,bill='bill_'+id),denied=denied)
    if not denied:serial+=1
    return b

def contribute(b,wage,incentive,sales,groom=0,travel=0,extra=0,active=True,denied=False,corrupt=None):
    source='bill_'+b['id'];g=b['grooming']
    c=dict(employeeId='e',period=period,date=date,day=day,dayId=dayid,source=source,active=active,sales=0 if g else b['subtotalMinor']-b['discountMinor'],
           grooming=g['fee'] if g else 0,travel=g['travel'] if g else 0,extraTime=g['extraTime'] if g else 0,updated=now)
    nextday=dict(state,revision=state['revision']+1,operation='bill',lastSource=source,sales=sales,wage=wage,incentive=incentive,grooming=groom,travel=travel,extraTime=extra,
                 total=wage+incentive+groom+travel+extra,updated=now)
    apply(nextday,c,denied=denied,corrupt=corrupt)
    return c
b=issue('regular',400000)
contribute(b,105000,29500,400000,denied=True,corrupt={'advances':0,'base':999999})
claim=contribute(b,105000,29500,400000)
assert balance['base']==134500
contribute(b,105000,29500,800000,denied=True) # replay cannot credit twice
contribute(b,105000,69500,800000,denied=True) # forged daily sales
# Wrong employee cannot read or mint another employee's pay.
call('unrelated','/'+s+'/salaryBalances/e_'+str(period),denied=True)
commit(staff,w(s+'/payDays/other_'+date,**dict(state,employeeId='other')),denied=True)
# Immutable, owner-configurable rates. Package only on customer invoice.
g=dict(packagePrice=350000,fee=50000,kmHundredths=125,halfHours=2,perKm=250,perHalfHour=5000,travel=313,extraTime=10000,employeeTotal=60313)
issue('forgedGroom',350000,dict(g,travel=99999),denied=True)
gb=issue('groom',350000,g)
contribute(gb,105000,29500,400000,50000,313,10000)
assert balance['base']==194813
commit(staff,w(s+'/paySettings/grooming',perKm=300,perHalfHour=7500,updated=now),denied=True)
commit(owner,w(s+'/paySettings/grooming',perKm=300,perHalfHour=7500,updated=now))
# The existing contribution is unchanged despite the new rates.
contribute(gb,105000,29500,400000,100000,626,20000,denied=True)
# Grooming switch affects NEW invoices; Junior defaults are set by the app.
commit(owner,w(s+'/paySetups/e',**dict(setup,grade='junior',groomingEnabled=False)))
issue('disabledGroom',350000,dict(g,perKm=300,perHalfHour=7500,travel=375,extraTime=15000,employeeTotal=65375),denied=True)
# Existing day retains Senior grade even after reassignment.
# Only the owner corrects a marked day; staff would be setting their own wage.
commit(staff,w(s+'/records/'+attid,**dict(att,status='HALF_DAY')),denied=True)
commit(owner,w(s+'/records/'+attid,**dict(att,status='HALF_DAY')))
half=dict(state,units=5000,wage=52500,total=142313,revision=state['revision']+1,lastSource=attid,operation='attendance')
apply(half)
assert balance['base']==142313 and state['incentive']==29500
# Void reverses the regular contribution once; package earnings are preserved.
void=w(s+'/records/bill_regular',status='VOIDED',voidedAt=at.isoformat(),voidedBy=owner,voidReason='Cancelled',updated=now)
void['updateMask']={'fieldPaths':['status','voidedAt','voidedBy','voidReason']}
commit(staff,void,denied=True);commit(owner,void)
contribute(b,52500,0,0,50000,313,10000,active=False)
assert balance['base']==112813
contribute(b,52500,0,0,50000,313,10000,active=False,denied=True)
# Salary events preserve daily totals and continue to enforce advance limits.
e=dict(event,type='advance',amount=1000,reason='Advance received',sourceUid=staff,source='STAFF',automatic=True)
bb=dict(balance,advances=1000,today=1000,day=day,revision=balance['revision']+1,lastEvent='dailyAdvance')
commit(staff,w(s+'/salaryEvents/dailyAdvance',**e),w(s+'/salaryBalances/e_'+str(period),**bb))
commit(staff,w(s+'/salaryEvents/forgedExtra',**e),w(s+'/salaryBalances/e_'+str(period),**dict(bb,wage=999999,revision=bb['revision']+1,lastEvent='forgedExtra')),denied=True)
print('PASS: daily source arithmetic, migration preserves payments, staff isolation, replay prevention, grooming snapshots/toggle, half day, void reversal and daily advances')
