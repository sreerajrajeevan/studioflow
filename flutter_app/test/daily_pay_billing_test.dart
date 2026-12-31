import 'package:drift/native.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studioflow/branding/studio_branding.dart';
import 'package:studioflow/core/daily_pay_engine.dart';
import 'package:studioflow/data/cloud/cloud_store.dart';
import 'package:studioflow/data/cloud/firestore_api.dart';
import 'package:studioflow/data/daily_pay.dart';
import 'package:studioflow/data/database.dart';

void main(){
  test('real Firebase bill path credits net service sales and package-only grooming once',() async {
    final local=AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(local.close);
    final db=FakeFirebaseFirestore();
    final api=FirestoreApi(CloudStore(local),database:db,uid:'owner',email:'owner@example.com');
    final registration=await api.googleRegister(idToken:'',studioName:'Studio',profile:genericStudioBranding.toCloudJson());
    await api.bindLocal(registration,fresh:true,opening:true);
    await api.store.saveAccount(const CloudAccount(serverUrl:firebaseEndpoint,email:'owner@example.com',studioId:'owner',studioName:'Studio',ownerName:'Owner'));
    await api.put('/employees/e',{'name':'Junior','active':true,'salaryMinor':0,'salaryType':'DAILY'});
    final daily=DailyPayRepository(db,'owner');
    await daily.saveSetup('e','junior',false);
    final now=DateTime.now().toUtc(),fields=payDateFields(DateTime.now());
    final date=fields['payDate'] as String,period=fields['payPeriod'] as int;
    await api.put('/attendance/$date/e',{'status':'PRESENT'});
    Future<Map<String,dynamic>> balance()async=>(await db.doc('studios/owner/salaryBalances/e_$period').get()).data()!;
    Map<String,dynamic> bill(String id,int price,{bool grooming=false})=>{
      'id':id,'billingEmployeeId':'e','createdAt':now.toIso8601String(),
      'lines':[{'priceMinor':price,'quantity':1,'serviceId':grooming?'groom':'cut','serviceName':grooming?'Grooming package':'Services'}],
      'discountPercent':grooming?0:10,'flatDiscountMinor':0,'taxBasisPoints':grooming?0:1800,
      'totalMinor':grooming?price:531000,
      'payments':[{'id':'${id}_p','status':'CONFIRMED_MANUAL','method':'CASH','amountMinor':grooming?price:531000}],
      if(grooming)'groomingRequest':{'packagePrice':350000,'kmHundredths':1250,'halfHours':2},
    };
    await expectLater(api.post('/bills',bill('disabled',350000,grooming:true)),throwsStateError);
    await api.post('/bills',bill('regular',500000));
    expect((await balance())['base'],130500);
    await daily.saveSetup('e','junior',true);
    final quote=await api.post('/bills',bill('groom',350000,grooming:true)) as Map;
    expect(quote['totalMinor'],350000);
    expect(quote['grooming']['travel'],3125);
    expect(quote['grooming']['extraTime'],10000);
    expect((await balance())['base'],193625);
    await daily.saveRates(const GroomingRates(perKm:300,perHalfHour:7500));
    final retry=await api.post('/bills',bill('groom',350000,grooming:true)) as Map;
    expect(retry['invoiceNumber'],quote['invoiceNumber']);
    expect(retry['grooming']['perKm'],250);
    expect((await balance())['base'],193625);
    await api.post('/bills/regular/void',{'reason':'Cancelled'});
    expect((await balance())['base'],158125);
    await api.post('/bills/regular/void',{'reason':'Cancelled'});
    expect((await balance())['base'],158125);
    await daily.refreshMonth('e',period);
    expect((await balance())['base'],158125);
    await api.post('/bills/groom/void',{'reason':'Cancelled'});
    expect((await balance())['base'],95000);
  });
}
