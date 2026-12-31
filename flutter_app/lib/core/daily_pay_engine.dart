/// Daily wages, sales incentives and grooming reimbursements. Money stays
/// in integer paise; distance is hundredths of a kilometre.
library;

int payRound(int numerator, int denominator) {
  if (numerator < 0 || denominator <= 0)
    throw ArgumentError('Invalid pay amount.');
  return (numerator * 2 + denominator) ~/ (denominator * 2);
}

class DailyPayProfile {
  const DailyPayProfile({
    required this.id,
    required this.name,
    required this.thresholds,
    required this.wages,
    this.incentiveTarget = 400000,
    this.incentiveBp = 1000,
    this.groomingFees = const {
      350000: 50000,
      600000: 100000,
      1000000: 150000,
      1500000: 200000,
    },
  });
  final String id, name;
  final List<int> thresholds, wages;
  final int incentiveTarget, incentiveBp;
  final Map<int, int> groomingFees;

  static const superSenior = DailyPayProfile(
    id: 'super_senior',
    name: 'Super Senior',
    thresholds: [0, 700000, 800000, 900000, 1000000, 1110000],
    wages: [105000, 130000, 145000, 155000, 165000, 175000],
    incentiveTarget: 400000,
  );
  static const senior = DailyPayProfile(
    id: 'senior',
    name: 'Senior',
    thresholds: [0, 700000, 800000],
    wages: [105000, 120000, 130000],
    incentiveTarget: 400000,
  );
  static const junior = DailyPayProfile(
    id: 'junior',
    name: 'Junior',
    thresholds: [0],
    wages: [95000],
    incentiveTarget: 400000,
  );
  static const profiles = [superSenior, senior, junior];

  void validate() {
    if (id.isEmpty ||
        name.trim().isEmpty ||
        thresholds.isEmpty ||
        thresholds.length > 6 ||
        wages.length != thresholds.length ||
        thresholds[0] != 0 ||
        incentiveTarget < wages.reduce((a, b) => a > b ? a : b) ||
        incentiveBp < 0 ||
        incentiveBp > 10000) {
      throw ArgumentError('A pay profile needs one to six sorted wage bands.');
    }
    for (var i = 0; i < thresholds.length; i++) {
      if (wages[i] < 0 ||
          thresholds[i] < 0 ||
          (i > 0 && thresholds[i] <= thresholds[i - 1])) {
        throw ArgumentError('Invalid daily wage band.');
      }
    }
    if (groomingFees.entries.any((e) => e.key <= 0 || e.value < 0))
      throw ArgumentError('Invalid grooming fee.');
  }

  int wageFor(int sales) {
    validate();
    if (sales < 0) throw ArgumentError('Sales cannot be negative.');
    for (var i = thresholds.length - 1; i >= 0; i--) {
      if (sales >= thresholds[i]) return wages[i];
    }
    return wages[0];
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    'target': incentiveTarget,
    'incentiveBp': incentiveBp,
    'bandCount': thresholds.length,
    for (var i = 0; i < 6; i++)
      'threshold$i': i < thresholds.length ? thresholds[i] : 1000000000000 + i,
    for (var i = 0; i < 6; i++)
      'wage$i': i < wages.length ? wages[i] : wages.last,
    for (final price in groomingFees.keys) 'groom$price': groomingFees[price],
  };
  factory DailyPayProfile.fromJson(String id, Map<String, dynamic> m) {
    final count = m['bandCount'] as int? ?? 6;
    final value = DailyPayProfile(
      id: id,
      name: m['name'] as String,
      thresholds: [for (var i = 0; i < count; i++) m['threshold$i'] as int],
      wages: [for (var i = 0; i < count; i++) m['wage$i'] as int],
      incentiveTarget: m['target'] as int,
      incentiveBp: m['incentiveBp'] as int,
      groomingFees: {
        for (final p in const [350000, 600000, 1000000, 1500000])
          p: m['groom$p'] as int? ?? 0,
      },
    );
    value.validate();
    return value;
  }
}

class DailyEarnings {
  const DailyEarnings({
    required this.sales,
    required this.fullDayWage,
    required this.wage,
    required this.incentive,
  });
  final int sales, fullDayWage, wage, incentive;
  int get total => wage + incentive;
}

DailyEarnings dailyEarnings(
  DailyPayProfile profile,
  int sales, {
  int attendanceUnits = 10000,
}) {
  if (!const [0, 5000, 10000].contains(attendanceUnits))
    throw ArgumentError('Invalid attendance.');
  final full = profile.wageFor(sales);
  final wage = payRound(full * attendanceUnits, 10000);
  // Targets and the incentive formula are DAILY. A half day reduces only
  // the fixed wage; it does not lower the target or change the wage band.
  final incentive = attendanceUnits == 0 || sales < profile.incentiveTarget
      ? 0
      : payRound((sales - full) * profile.incentiveBp, 10000);
  return DailyEarnings(
    sales: sales,
    fullDayWage: full,
    wage: wage,
    incentive: incentive,
  );
}

int attendancePayUnits(String? status) => switch (status?.toUpperCase()) {
  'PRESENT' => 10000,
  'HALF_DAY' || 'HALFDAY' => 5000,
  _ => 0,
};

class GroomingRates {
  const GroomingRates({this.perKm = 250, this.perHalfHour = 5000});
  final int perKm, perHalfHour;
  Map<String, dynamic> toJson() => {'perKm': perKm, 'perHalfHour': perHalfHour};
  factory GroomingRates.fromJson(Map<String, dynamic>? m) => GroomingRates(
    perKm: m?['perKm'] as int? ?? 250,
    perHalfHour: m?['perHalfHour'] as int? ?? 5000,
  );
}

class GroomingEarnings {
  const GroomingEarnings({
    required this.packagePrice,
    required this.fee,
    required this.kmHundredths,
    required this.halfHours,
    required this.rates,
  });
  final int packagePrice, fee, kmHundredths, halfHours;
  final GroomingRates rates;
  int get travel => payRound(kmHundredths * rates.perKm, 100);
  int get extraTime => halfHours * rates.perHalfHour;
  int get employeeTotal => fee + travel + extraTime;
  // Reimbursements affect the employee's monthly balance only.
  int get customerTotal => packagePrice;
  Map<String, dynamic> toJson() => {
    'packagePrice': packagePrice,
    'fee': fee,
    'kmHundredths': kmHundredths,
    'halfHours': halfHours,
    ...rates.toJson(),
    'travel': travel,
    'extraTime': extraTime,
    'employeeTotal': employeeTotal,
  };
}

GroomingEarnings groomingEarnings(
  DailyPayProfile profile,
  GroomingRates rates, {
  required int packagePrice,
  required int kmHundredths,
  required int halfHours,
}) {
  final fee = profile.groomingFees[packagePrice];
  if (fee == null ||
      fee < 0 ||
      kmHundredths < 0 ||
      halfHours < 0 ||
      rates.perKm < 0 ||
      rates.perHalfHour < 0) {
    throw ArgumentError(
      'Select a valid grooming package, distance and extra time.',
    );
  }
  return GroomingEarnings(
    packagePrice: packagePrice,
    fee: fee,
    kmHundredths: kmHundredths,
    halfHours: halfHours,
    rates: rates,
  );
}

bool defaultGroomingEnabled(DailyPayProfile profile) => profile.id != 'junior';
