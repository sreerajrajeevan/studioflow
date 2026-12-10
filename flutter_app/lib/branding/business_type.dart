import 'package:flutter/material.dart';

/// The kind of studio running the app. A business type only provides
/// DEFAULTS — terminology, an icon and a starter menu. Every one of
/// them stays editable afterwards, so "Other" is a first-class choice.
enum BusinessType {
  mensParlour,
  ladiesParlour,
  unisexParlour,
  beautySpa,
  nails,
  makeup,
  tattoo,
  fitness,
  yoga,
  dance,
  photography,
  petGrooming,
  clinic,
  other;

  /// Reads a stored type name. Studios saved before the parlour types
  /// existed used `salon` and `barbershop`; they map to the closest new
  /// type so nobody's settings are lost. Unknown names give null.
  static BusinessType? fromName(String? name) {
    switch (name) {
      case 'barbershop':
        return BusinessType.mensParlour;
      case 'salon':
        return BusinessType.unisexParlour;
    }
    for (final t in BusinessType.values) {
      if (t.name == name) return t;
    }
    return null;
  }
}

extension BusinessTypeInfo on BusinessType {
  String get label => switch (this) {
        BusinessType.mensParlour => "Men's beauty parlour",
        BusinessType.ladiesParlour => "Ladies' beauty parlour",
        BusinessType.unisexParlour => 'Unisex beauty parlour',
        BusinessType.beautySpa => 'Beauty & spa',
        BusinessType.nails => 'Nail studio',
        BusinessType.makeup => 'Makeup studio',
        BusinessType.tattoo => 'Tattoo & piercing',
        BusinessType.fitness => 'Gym & fitness',
        BusinessType.yoga => 'Yoga & pilates',
        BusinessType.dance => 'Dance & music',
        BusinessType.photography => 'Photo studio',
        BusinessType.petGrooming => 'Pet grooming',
        BusinessType.clinic => 'Clinic & wellness',
        BusinessType.other => 'Other studio',
      };

  IconData get icon => switch (this) {
        BusinessType.mensParlour => Icons.man_rounded,
        BusinessType.ladiesParlour => Icons.woman_rounded,
        BusinessType.unisexParlour => Icons.content_cut_rounded,
        BusinessType.beautySpa => Icons.spa_outlined,
        BusinessType.nails => Icons.back_hand_outlined,
        BusinessType.makeup => Icons.brush_outlined,
        BusinessType.tattoo => Icons.draw_outlined,
        BusinessType.fitness => Icons.fitness_center_rounded,
        BusinessType.yoga => Icons.self_improvement_rounded,
        BusinessType.dance => Icons.music_note_rounded,
        BusinessType.photography => Icons.photo_camera_outlined,
        BusinessType.petGrooming => Icons.pets_rounded,
        BusinessType.clinic => Icons.medical_services_outlined,
        BusinessType.other => Icons.storefront_outlined,
      };

  /// Icon used for the Services destination.
  IconData get serviceIcon => switch (this) {
        BusinessType.fitness => Icons.fitness_center_outlined,
        BusinessType.yoga => Icons.self_improvement_outlined,
        BusinessType.dance => Icons.music_note_outlined,
        BusinessType.photography => Icons.photo_camera_outlined,
        BusinessType.petGrooming => Icons.pets_outlined,
        BusinessType.clinic => Icons.medical_services_outlined,
        BusinessType.tattoo => Icons.draw_outlined,
        BusinessType.makeup => Icons.brush_outlined,
        BusinessType.beautySpa => Icons.spa_outlined,
        BusinessType.other => Icons.category_outlined,
        _ => Icons.content_cut_outlined,
      };

  String get defaultStaffTerm => switch (this) {
        BusinessType.mensParlour => 'Barber',
        BusinessType.ladiesParlour => 'Beautician',
        BusinessType.unisexParlour => 'Stylist',
        BusinessType.beautySpa => 'Therapist',
        BusinessType.nails => 'Artist',
        BusinessType.makeup => 'Artist',
        BusinessType.tattoo => 'Artist',
        BusinessType.fitness => 'Trainer',
        BusinessType.yoga => 'Instructor',
        BusinessType.dance => 'Instructor',
        BusinessType.photography => 'Photographer',
        BusinessType.petGrooming => 'Groomer',
        BusinessType.clinic => 'Practitioner',
        BusinessType.other => 'Employee',
      };

  String get defaultCustomerTerm => switch (this) {
        BusinessType.fitness => 'Member',
        BusinessType.yoga => 'Member',
        BusinessType.dance => 'Student',
        BusinessType.clinic => 'Patient',
        BusinessType.petGrooming => 'Pet parent',
        BusinessType.other => 'Customer',
        _ => 'Client',
      };

  String get defaultServiceTerm => switch (this) {
        BusinessType.beautySpa => 'Treatment',
        BusinessType.clinic => 'Treatment',
        BusinessType.fitness => 'Session',
        BusinessType.photography => 'Package',
        BusinessType.yoga => 'Class',
        BusinessType.dance => 'Class',
        _ => 'Service',
      };
}

/// Term choices offered in setup and settings. Fixed lists keep plurals
/// and grammar correct on every screen.
const staffTermOptions = <String>[
  'Employee',
  'Staff',
  'Team member',
  'Stylist',
  'Barber',
  'Beautician',
  'Therapist',
  'Artist',
  'Trainer',
  'Instructor',
  'Coach',
  'Photographer',
  'Groomer',
  'Practitioner',
  'Doctor',
];

const customerTermOptions = <String>[
  'Customer',
  'Client',
  'Guest',
  'Member',
  'Student',
  'Patient',
  'Pet parent',
];

const serviceTermOptions = <String>[
  'Service',
  'Treatment',
  'Session',
  'Class',
  'Package',
  'Item',
];

/// Tax presets: name, label of the registration number, and quick-pick
/// rates (basis points).
class TaxPreset {
  const TaxPreset({
    required this.name,
    required this.idLabel,
    required this.ratesBp,
  });

  final String name;
  final String idLabel;
  final List<int> ratesBp;
}

const taxPresets = <TaxPreset>[
  TaxPreset(name: 'GST', idLabel: 'GSTIN', ratesBp: [0, 500, 1200, 1800, 2800]),
  TaxPreset(name: 'VAT', idLabel: 'VAT No.', ratesBp: [0, 500, 1000, 2000]),
  TaxPreset(name: 'Sales tax', idLabel: 'Tax ID', ratesBp: [0, 500, 750, 1000]),
  TaxPreset(name: 'Tax', idLabel: 'Tax ID', ratesBp: [0, 500, 1000, 1500]),
];
