import 'package:flutter_test/flutter_test.dart';
import 'package:studioflow/core/daily_pay_engine.dart';
void main(){
  test('all supplied Super Senior examples match exactly',(){
    const examples={4000:1345,4500:1395,5000:1445,5500:1495,7000:1870,7500:1920,
      8000:2105,8500:2155,9000:2295,9500:2345,10000:2485,10500:2535,11100:2685};
    for(final e in examples.entries){expect(dailyEarnings(DailyPayProfile.superSenior,e.key*100).total,e.value*100);}
  });
  test('Senior and Junior use their own daily wage bands',(){
    const senior={4000:1345,4500:1395,5000:1445,5500:1495,7000:1780,7500:1830,8000:1970,8500:2020};
    const junior={4000:1255,4500:1305,5000:1355,5500:1405};
    for(final e in senior.entries){expect(dailyEarnings(DailyPayProfile.senior,e.key*100).total,e.value*100);}
    for(final e in junior.entries){expect(dailyEarnings(DailyPayProfile.junior,e.key*100).total,e.value*100);}
    expect(dailyEarnings(DailyPayProfile.senior,1000000).fullDayWage,130000);
    expect(dailyEarnings(DailyPayProfile.junior,1000000).fullDayWage,95000);
  });
  test('actual daily sales are used between thresholds, with no incentive below 4000',(){
    for(final p in DailyPayProfile.profiles){
      expect(dailyEarnings(p,399900).total,p.wages.first);
      expect(dailyEarnings(p,399999).incentive,0);
    }
    expect(dailyEarnings(DailyPayProfile.superSenior,620000).total,156500);
    expect(dailyEarnings(DailyPayProfile.superSenior,1100000).fullDayWage,165000);
    expect(dailyEarnings(DailyPayProfile.superSenior,1110000).fullDayWage,175000);
  });
  test('half days halve only wage, and no attendance earns no regular pay',(){
    final e=dailyEarnings(DailyPayProfile.senior,400000,attendanceUnits:5000);
    expect(e.wage,52500);expect(e.incentive,29500);expect(e.total,82000);
    for(final status in ['ABSENT','LEAVE',null]){
      expect(dailyEarnings(DailyPayProfile.senior,700000,attendanceUnits:attendancePayUnits(status)).total,0);
    }
    expect(attendancePayUnits('HALFDAY'),5000);
    expect(attendancePayUnits('PRESENT'),10000);
    expect(dailyEarnings(DailyPayProfile.senior,0).total,105000);
  });
  test('grooming fees are identical across grades, and junior defaults off',(){
    const expected={350000:50000,600000:100000,1000000:150000,1500000:200000};
    for(final p in DailyPayProfile.profiles){
      expect(defaultGroomingEnabled(p),p.id!='junior');
      for(final e in expected.entries){
        final quote=groomingEarnings(p,const GroomingRates(),packagePrice:e.key,kmHundredths:1000,halfHours:2);
        expect(quote.fee,e.value);expect(quote.travel,2500);expect(quote.extraTime,10000);
        expect(quote.customerTotal,e.key);expect(quote.employeeTotal,e.value+12500);
      }
    }
  });
  test('fractional travel rounds in paise; final quotes retain rates',(){
    final old=groomingEarnings(DailyPayProfile.senior,const GroomingRates(),packagePrice:350000,kmHundredths:125,halfHours:1);
    final newer=groomingEarnings(DailyPayProfile.junior,const GroomingRates(perKm:300,perHalfHour:7500),packagePrice:350000,kmHundredths:125,halfHours:1);
    expect(old.travel,313);expect(old.employeeTotal,55313);
    expect(newer.travel,375);expect(newer.extraTime,7500);expect(old.extraTime,5000);
  });
  test('invalid amounts, attendance and wage bands are rejected',(){
    expect(()=>dailyEarnings(DailyPayProfile.senior,-1),throwsArgumentError);
    expect(()=>dailyEarnings(DailyPayProfile.senior,400000,attendanceUnits:2500),throwsArgumentError);
    expect(()=>groomingEarnings(DailyPayProfile.senior,const GroomingRates(),packagePrice:1,kmHundredths:0,halfHours:0),throwsArgumentError);
    expect(()=>groomingEarnings(DailyPayProfile.senior,const GroomingRates(),packagePrice:350000,kmHundredths:-1,halfHours:0),throwsArgumentError);
    const invalid=DailyPayProfile(id:'invalid',name:'Invalid',thresholds:[0,1],wages:[500000,600000]);
    expect(invalid.validate,throwsArgumentError);
  });
}
