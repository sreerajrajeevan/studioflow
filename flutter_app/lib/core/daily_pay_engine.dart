/// Daily wages and grooming earnings. Money is integer paise.
library;

int payRound(int numerator, int denominator) {
  if (numerator < 0 || denominator <= 0) throw ArgumentError('Invalid pay amount.');
  return (numerator * 2 + denominator) ~/ (denominator * 2);
}

class DailyPayProfile {
  const DailyPayProfile({required this.id, required this.name,
    required this.thresholds, required this.wages,
    this.incentiveTarget = 400000, this.incentiveBp = 1000,
    this.groomingFees = const {350000:50000,600000:100000,1000000:150000,1500000:200000}});
  final String id, name;
  final List<int> thresholds, wages;
  final int incentiveTarget, incentiveBp;
  final Map<int,int> groomingFees;
  static const superSenior = DailyPayProfile(id:'super_senior',name:'Super Senior',
    thresholds:[0,700000,800000,900000,1000000,1110000],
    wages:[105000,130000,145000,155000,165000,175000]);
  static const senior = DailyPayProfile(id:'senior',name:'Senior',
    thresholds:[0,700000,800000],wages:[105000,120000,130000]);
  static const junior = DailyPayProfile(id:'junior',name:'Junior',
    thresholds:[0],wages:[95000]);
  static const profiles = [superSenior,senior,junior];

  void validate() {
    if (id.isEmpty || name.trim().isEmpty || thresholds.isEmpty || thresholds.length > 6 ||
        wages.length != thresholds.length || thresholds[0] != 0 ||
        incentiveTarget < 0 || incentiveBp < 0 || incentiveBp > 10000) {
      throw ArgumentError('Invalid pay profile.');
    }
    for (var i=0;i<thresholds.length;i++) {
      if (wages[i] < 0 || wages[i] > incentiveTarget || thresholds[i] < 0 ||
          (i>0 && thresholds[i] <= thresholds[i-1])) {
        throw ArgumentError('Invalid daily wage band.');
      }
    }
  }
  int wageFor(int sales) {
    validate();
    if (sales<0) throw ArgumentError('Sales cannot be negative.');
    for(var i=thresholds.length-1;i>=0;i--){if(sales>=thresholds[i])return wages[i];}
    return wages[0];
  }
}

class DailyEarnings {
  const DailyEarnings({required this.sales,required this.fullDayWage,required this.wage,required this.incentive});
  final int sales,fullDayWage,wage,incentive;
  int get total=>wage+incentive;
}
DailyEarnings dailyEarnings(DailyPayProfile profile,int sales,{int attendanceUnits=10000}) {
  if(!const [0,5000,10000].contains(attendanceUnits))throw ArgumentError('Invalid attendance.');
  final full=profile.wageFor(sales);
  final wage=payRound(full*attendanceUnits,10000);
  // Half days halve the fixed wage; the daily target and incentive stay unchanged.
  final incentive=attendanceUnits==0||sales<profile.incentiveTarget ? 0 :
    payRound((sales-full)*profile.incentiveBp,10000);
  return DailyEarnings(sales:sales,fullDayWage:full,wage:wage,incentive:incentive);
}
int attendancePayUnits(String? status)=>switch(status?.toUpperCase()) {
  'PRESENT'=>10000,'HALF_DAY'||'HALFDAY'=>5000,_=>0,
};
bool defaultGroomingEnabled(DailyPayProfile profile)=>profile.id!='junior';

class GroomingRates {
  const GroomingRates({this.perKm=250,this.perHalfHour=5000});
  final int perKm,perHalfHour;
  Map<String,dynamic> toJson()=>{'perKm':perKm,'perHalfHour':perHalfHour};
  factory GroomingRates.fromJson(Map<String,dynamic>? m)=>GroomingRates(
    perKm:m?['perKm'] as int? ?? 250,perHalfHour:m?['perHalfHour'] as int? ?? 5000);
}
class GroomingEarnings {
  const GroomingEarnings({required this.packagePrice,required this.fee,
    required this.kmHundredths,required this.halfHours,required this.rates});
  final int packagePrice,fee,kmHundredths,halfHours;
  final GroomingRates rates;
  int get travel=>payRound(kmHundredths*rates.perKm,100);
  int get extraTime=>halfHours*rates.perHalfHour;
  int get employeeTotal=>fee+travel+extraTime;
  int get customerTotal=>packagePrice;
  Map<String,dynamic> toJson()=>{'packagePrice':packagePrice,'fee':fee,
    'kmHundredths':kmHundredths,'halfHours':halfHours,...rates.toJson(),
    'travel':travel,'extraTime':extraTime,'employeeTotal':employeeTotal};
}
GroomingEarnings groomingEarnings(DailyPayProfile profile,GroomingRates rates,
    {required int packagePrice,required int kmHundredths,required int halfHours}) {
  profile.validate();
  final fee=profile.groomingFees[packagePrice];
  if(fee==null||kmHundredths<0||halfHours<0||rates.perKm<0||rates.perHalfHour<0) {
    throw ArgumentError('Select a valid grooming package, distance and extra time.');
  }
  return GroomingEarnings(packagePrice:packagePrice,fee:fee,kmHundredths:kmHundredths,halfHours:halfHours,rates:rates);
}
