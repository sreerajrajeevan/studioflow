"""Run only against an empty local Firestore emulator. No live credentials."""
import base64
import datetime
import json
import time
from urllib.request import Request, urlopen
from urllib.error import HTTPError

project = 'demo-studioflow'
root = f'projects/{project}/databases/(default)/documents'
url = 'http://127.0.0.1:8891/v1/' + root
now = object()
today = (datetime.datetime.now(datetime.timezone.utc)+datetime.timedelta(minutes=330)).strftime('%Y-%m-%d')


def token(uid):
    def part(obj):
        return base64.urlsafe_b64encode(json.dumps(obj).encode()).decode().rstrip('=')
    claims = dict(sub=uid, user_id=uid, aud=project, email=uid+'@example.com',
                  email_verified=True, iat=int(time.time()), exp=int(time.time())+3600,
                  iss='https://securetoken.google.com/'+project,
                  firebase=dict(sign_in_provider='google.com'))
    return part(dict(alg='none', typ='JWT'))+'.'+part(claims)+'.'


def call(uid, path, body=None, denied=False):
    request = Request(url+path, data=json.dumps(body).encode() if body else None,
                      headers={'Content-Type':'application/json'})
    if uid:
        request.add_header('Authorization', 'Bearer '+token(uid))
    try:
        with urlopen(request, timeout=20) as result:
            assert not denied, (uid, path, 'unexpected access')
            return json.load(result)
    except HTTPError as exc:
        if denied and exc.code == 403:
            return
        print(uid, path, exc.code, exc.read().decode())
        raise


def encode(value):
    if value is None: return {'nullValue': None}
    if isinstance(value, bool): return {'booleanValue':value}
    if isinstance(value, int): return {'integerValue':str(value)}
    if isinstance(value, list): return {'arrayValue':{'values':[encode(v) for v in value]}}
    if isinstance(value, dict): return {'mapValue':{'fields':{k:encode(v) for k,v in value.items()}}}
    return {'stringValue':value}


def write(path, **data):
    doc = root+'/'+path
    stamps = [dict(fieldPath=k, setToServerValue='REQUEST_TIME') for k,v in data.items() if v is now]
    fields = {k:encode(v) for k,v in data.items() if v is not now}
    return dict(update=dict(name=doc,fields=fields),updateTransforms=stamps)


def drop(path):
    return {'delete':root+'/'+path}


def commit(uid, *writes, denied=False):
    call(uid, ':commit', dict(writes=writes), denied)


def main():
    s = 'studios/owner'
    emp = s+'/employees/'
    slot = s+'/access/e1'
    invite = 'invites/one'
    link = dict(role='STAFF',studioId='owner',employeeId='e1')
    marker = write(s+'/meta/changes',updated=now)
    commit('owner',write('accounts/owner',role='OWNER',studioId='owner',employeeId=''),
           write(s,name='Demo',profile=dict(advancePolicy=dict(staffCanRequest=True)),invoicePrefix='INV',updated=now),marker)
    commit('owner',*[write(emp+e,id=e,name=e,active=True,updated=now) for e in ('e1','e2')],marker)
    commit('owner',write(slot,code='one',uid='',issued=now),
           write(invite,studioId='owner',employeeId='e1',issued=now))
    call('employee','/'+invite)
    call('employee','/invites',denied=True)
    call('employee','/'+slot,denied=True)
    call('','/'+s,denied=True)
    call('','/'+emp+'e1',denied=True)
    call('owner','/'+emp+'e1')
    call('other','/'+emp+'e1',denied=True)
    call('other','/accounts/owner',denied=True)
    commit('employee',write('accounts/employee',**link),denied=True)
    commit('other',write('accounts/other',role='OWNER',studioId='owner',employeeId=''),denied=True)


    def join(uid, denied=False):
        claim = write(slot,uid=uid,email=uid+'@example.com',claimed=now,code='one')
        claim['updateMask'] = {'fieldPaths':['uid','email','code']}
        commit(uid,write('accounts/'+uid,**link),claim,drop(invite),denied=denied)


    join('employee')
    join('other',denied=True)
    call('employee','/'+s)
    call('employee','/'+emp+'e1')
    call('employee','/'+emp+'e2',denied=True)
    call('other','/'+s,denied=True)
    commit('employee',write(s+'/services/item',id='item',updated=now),denied=True)
    commit('employee',write(emp+'e1',id='e1',salaryMinor=999,updated=now),denied=True)
    records = s+'/records/'
    att = dict(kind='attendance',date=today,status='PRESENT',markedBy='employee',updated=now)
    commit('employee',write(records+'att_'+today+'_e1',employeeId='e1',**att),marker)
    commit('employee',write(records+'att_'+today+'_e2',employeeId='e2',**att),denied=True)
    adv = dict(kind='advances',employeeId='e1',date='2026-12-25',amountMinor=100,
               recordedAt='2026-12-25',method='CASH',decidedAt=None,decidedBy=None,decisionNote=None,
               reversalOfId=None,source='STAFF',status='PENDING',id='req',updated=now)
    commit('employee',write(records+'adv_req',**adv),marker)
    adv['status']='APPROVED'
    commit('employee',write(records+'adv_req',**adv),denied=True)
    commit('owner',write(records+'adv_req',**adv),marker)
    seq = s+'/sequences/2026'
    bill = dict(id='b',kind='bills',employeeId='e1',billingEmployeeId='e1',status='FINALIZED',
                serial=1,year='2026',prefix='INV',discountPercent=0,flatDiscountMinor=0,discountMinor=0,
                totalMinor=100,subtotalMinor=100,taxMinor=0,lines=[dict(priceMinor=100,quantity=1)],
                payments=[],confirmed={},updated=now)
    commit('employee',write(records+'bill_b',**bill),denied=True)
    commit('employee',write(seq,serial=1,bill='bill_b'),write(records+'bill_b',**bill),marker)
    commit('employee',write(seq,serial=2,bill='bill_b'),denied=True)
    commit('employee',write(records+'bill_b',**dict(bill,totalMinor=900)),denied=True)
    commit('employee',write(records+'bill_b',**dict(bill,status='VOIDED')),denied=True)
    commit('employee',write(records+'bill_b',**dict(bill,confirmed={'cash':dict(by='staff')})),marker)
    query = {'from':[dict(collectionId='records')], 'where':{'fieldFilter':dict(
        field=dict(fieldPath='employeeId'),op='EQUAL',value=encode('e1'))}}
    def records_since(uid, employee, denied=False):
        filters = [dict(fieldFilter=dict(field=dict(fieldPath='updated'),op='GREATER_THAN',
                                         value={'timestampValue':'1970-01-01T00:00:00Z'}))]
        if employee:
            filters.append(dict(fieldFilter=dict(field=dict(fieldPath='employeeId'),
                                                  op='EQUAL',value=encode(employee))))
        sync = {'from':query['from'], 'where':dict(compositeFilter=dict(op='AND', filters=filters)),
                'orderBy':[dict(field=dict(fieldPath='updated'),direction='ASCENDING')], 'limit':250}
        return call(uid,'/'+s+':runQuery',dict(structuredQuery=sync),denied)


    call('employee','/'+s+':runQuery',dict(structuredQuery=query))
    commit('owner',write(records+'att_'+today+'_e2',employeeId='e2',**att),marker)
    def ids(rows):
        return {row['document']['name'].rsplit('/',1)[-1] for row in rows if 'document' in row}


    mine = {'att_'+today+'_e1','bill_b','adv_req'}
    assert ids(records_since('employee','e1')) == mine
    assert ids(records_since('owner',None)) == mine | {'att_'+today+'_e2'}
    records_since('employee','e2',denied=True)
    records_since('other','e1',denied=True)
    call('employee','/'+records.rstrip('/'),denied=True)
    commit('owner',drop('accounts/employee'),drop(slot))
    records_since('employee','e1',denied=True)
    call('employee','/'+s,denied=True)
    print('PASS: studio isolation, invite claim and replay, staff scope, pay, billing, serials, revocation')


if __name__ == '__main__':
    main()
