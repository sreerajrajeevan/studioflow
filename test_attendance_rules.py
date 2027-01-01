"""Attendance and leave authorization. Local emulator only."""
import datetime
from test_firestore import commit, write, drop, now

owner='leaveOwner'; staff='leaveStaff'; s='studios/'+owner; records=s+'/records/'
utc=datetime.datetime.now(datetime.timezone.utc)
ist=datetime.timedelta(minutes=330)
def day(offset): return (utc+ist+datetime.timedelta(days=offset)).strftime('%Y-%m-%d')
def stamp(t): return t.isoformat().replace('+00:00','Z')

commit(owner,write('accounts/'+owner,role='OWNER',studioId=owner,employeeId=''),
       write(s,invoicePrefix='INV',profile={},updated=now))
commit(owner,*[write(s+'/employees/'+e,id=e,name=e,active=True,updated=now) for e in ('e','other')])
commit(owner,write(s+'/access/e',code='leaveInvite',uid='',issued=now),
       write('invites/leaveInvite',studioId=owner,employeeId='e',issued=now))
claim=write(s+'/access/e',uid=staff,email=staff+'@example.com',claimed=now)
claim['updateMask']={'fieldPaths':['uid','email']}
commit(staff,write('accounts/'+staff,role='STAFF',studioId=owner,employeeId='e'),claim,drop('invites/leaveInvite'))


def attend(uid,offset,status='PRESENT',e='e',at=None,denied=False,**extra):
    local=utc+ist+datetime.timedelta(days=offset)
    midnight=local.replace(hour=0,minute=0,second=0,microsecond=0)-ist
    data=dict(kind='attendance',employeeId=e,date=day(offset),status=status,markedBy=uid,updated=now,
              payDate=day(offset),payPeriod=local.year*100+local.month,
              payDay=int((midnight.timestamp()+19800)//86400),**extra)
    if at is not None: data['receivedAt']=now
    doc=write(records+'att_'+day(offset)+'_'+e,**data)
    doc['update']['fields']['payAt']={'timestampValue':stamp(midnight)}
    if at is not None: doc['update']['fields']['checkInAt']={'timestampValue':stamp(at)}
    commit(uid,doc,denied=denied)


def leave(uid,offset,status,denied=False,e='e',asked='2027-01-01T00:00:00.000Z',cancel=None,by=None,**extra):
    data=dict(kind='leaves',id=day(offset)+'_'+e,employeeId=e,date=day(offset),status=status,reason=None,
              requestedAt=asked,requestedBy='Staff: e',cancelRequestedAt=cancel,decidedBy=by,
              decidedAt='2027-01-01T01:00:00.000Z' if by else None,updated=now)
    data.update(extra)
    commit(uid,write(records+'leave_'+day(offset)+'_'+e,**data),denied=denied)


# --- Login: today only, once, present only ---
attend(staff,-1,denied=True)                       # a forgotten day is the owner's to add
attend(staff,0,status='ABSENT',denied=True)
attend(staff,0,status='HALF_DAY',denied=True)
attend(staff,0,e='other',denied=True)
attend(staff,0,at=utc-datetime.timedelta(days=1),denied=True)    # login time on another date
attend(staff,0,at=utc+datetime.timedelta(hours=1),denied=True)   # login time in the future
attend(staff,0,denied=True,note='x')
attend(staff,0,at=utc)
attend(staff,0,at=utc,denied=True)                 # the first login time stands
# The hole this closes: absent set by the owner, flipped back by staff.
attend(owner,0,status='ABSENT')
attend(staff,0,at=utc,denied=True)
attend(owner,-1,status='ABSENT')
attend(staff,-1,denied=True)
attend(owner,-1)

# --- Leave: today to 30 days ahead, approved by the owner only ---
leave(staff,-1,'PENDING',denied=True)
leave(staff,31,'PENDING',denied=True)
leave(staff,5,'APPROVED',denied=True)
leave(staff,5,'PENDING',denied=True,by='Owner')
leave(staff,5,'PENDING',denied=True,e='other')
leave(staff,5,'PENDING',denied=True,id='wrong')
leave(staff,5,'PENDING',denied=True,wage=1)
leave(staff,0,'PENDING',e='e'); leave(staff,30,'PENDING'); leave(staff,5,'PENDING')
leave(staff,5,'APPROVED',denied=True,by='Owner')
leave(staff,5,'WITHDRAWN'); leave(staff,5,'PENDING')
leave(owner,5,'APPROVED',by='Owner')
# --- Cancelling approved leave needs the owner too ---
at='2027-01-01T02:00:00.000Z'
leave(staff,5,'WITHDRAWN',denied=True)
leave(staff,5,'CANCELLED',denied=True,by='Owner',cancel=at)
leave(staff,5,'CANCEL_PENDING',denied=True,by='Someone',cancel=at)   # can't rewrite the decision
leave(staff,5,'CANCEL_PENDING',by='Owner',cancel=at)
leave(staff,5,'CANCELLED',denied=True,by='Owner',cancel=at)
leave(staff,5,'PENDING',denied=True)
leave(owner,5,'CANCELLED',by='Owner',cancel=at)
leave(staff,5,'PENDING',asked='2027-01-01T03:00:00.000Z')
# Approved leave today blocks a login until the cancellation is approved.
commit(owner,write(s+'/employees/two',id='two',name='two',active=True,updated=now))

commit(owner,write('invites/leaveInvite2',studioId=owner,employeeId='two',issued=now),
       write(s+'/access/two',code='leaveInvite2',uid='',issued=now))
staff2='leaveStaffTwo'
claim=write(s+'/access/two',uid=staff2,email=staff2+'@example.com',claimed=now)
claim['updateMask']={'fieldPaths':['uid','email']}
commit(staff2,write('accounts/'+staff2,role='STAFF',studioId=owner,employeeId='two'),claim,drop('invites/leaveInvite2'))
leave(staff2,0,'PENDING',e='two')
leave(owner,0,'APPROVED',e='two',by='Owner')
attend(staff2,0,e='two',at=utc,denied=True)
leave(staff2,0,'CANCEL_PENDING',e='two',by='Owner',cancel=at)
attend(staff2,0,e='two',at=utc,denied=True)
leave(owner,0,'CANCELLED',e='two',by='Owner',cancel=at)
attend(staff2,0,e='two',at=utc)
print('PASS: staff log in once for today only, owner-set days stand, leave window, owner-only approval and cancellation, leave blocks login')
