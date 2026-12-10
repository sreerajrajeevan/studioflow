import 'package:drift/drift.dart';

import '../../branding/business_type.dart';
import '../../data/database.dart';
import '../../data/repositories_impl.dart';
import '../../domain/models.dart';
import '../../domain/repositories.dart';

/// Starter menus — a sensible first catalog for each kind of studio so a
/// new owner can bill within a minute of installing. These are ordinary,
/// fully editable services (not demo data): rename, re-price or
/// deactivate any of them from the Services screen.
///
/// Prices are written in INR and converted for other currencies with a
/// deliberately rough factor, then rounded to a friendly number — they
/// are placeholders for the owner to adjust, never a price
/// recommendation.
class StarterItem {
  const StarterItem(this.name, this.priceInr, this.minutes);

  final String name;
  final int priceInr;
  final int minutes;
}

class StarterCategory {
  const StarterCategory(this.name, this.items);

  final String name;
  final List<StarterItem> items;
}

List<StarterCategory> starterMenuFor(BusinessType type) => switch (type) {
      BusinessType.mensParlour => const [
          StarterCategory('Hair', [
            StarterItem('Haircut', 250, 30),
            StarterItem('Kids Haircut', 150, 20),
            StarterItem('Hair Wash', 100, 15),
            StarterItem('Hair Colour', 600, 45),
            StarterItem('Hair Spa', 700, 40),
          ]),
          StarterCategory('Beard', [
            StarterItem('Beard Trim', 100, 15),
            StarterItem('Clean Shave', 100, 20),
            StarterItem('Beard Styling', 200, 20),
            StarterItem('Beard Colour', 300, 30),
          ]),
          StarterCategory('Skin', [
            StarterItem('Face Cleanup', 500, 30),
            StarterItem('Facial', 1000, 45),
            StarterItem('De-tan', 600, 30),
          ]),
          StarterCategory('Massage', [
            StarterItem('Head Massage', 250, 20),
          ]),
        ],
      BusinessType.ladiesParlour => const [
          StarterCategory('Hair', [
            StarterItem('Haircut', 400, 30),
            StarterItem('Hair Wash & Blow-dry', 300, 30),
            StarterItem('Hair Colour', 1800, 90),
            StarterItem('Hair Spa', 1000, 45),
            StarterItem('Keratin Treatment', 4500, 150),
          ]),
          StarterCategory('Threading', [
            StarterItem('Eyebrow Threading', 50, 10),
            StarterItem('Upper Lip Threading', 30, 5),
            StarterItem('Full Face Threading', 200, 20),
          ]),
          StarterCategory('Skin', [
            StarterItem('Cleanup', 600, 30),
            StarterItem('Facial', 1200, 60),
            StarterItem('De-tan', 600, 30),
          ]),
          StarterCategory('Waxing', [
            StarterItem('Waxing — Full Arms', 400, 20),
            StarterItem('Waxing — Full Legs', 600, 30),
          ]),
          StarterCategory('Hands & Feet', [
            StarterItem('Manicure', 500, 30),
            StarterItem('Pedicure', 700, 40),
          ]),
          StarterCategory('Bridal', [
            StarterItem('Bridal Makeup', 12000, 180),
            StarterItem('Saree Draping', 500, 20),
          ]),
        ],
      BusinessType.unisexParlour => const [
          StarterCategory('Hair', [
            StarterItem("Men's Haircut", 300, 30),
            StarterItem("Women's Haircut", 450, 40),
            StarterItem('Kids Haircut', 200, 20),
            StarterItem('Hair Wash', 150, 15),
            StarterItem('Hair Colour', 1500, 60),
            StarterItem('Hair Spa', 1000, 45),
          ]),
          StarterCategory('Beard', [
            StarterItem('Beard Trim', 150, 15),
            StarterItem('Clean Shave', 150, 20),
          ]),
          StarterCategory('Skin', [
            StarterItem('Eyebrow Threading', 50, 10),
            StarterItem('Cleanup', 600, 30),
            StarterItem('Facial', 1200, 60),
          ]),
          StarterCategory('Hands & Feet', [
            StarterItem('Manicure', 500, 30),
            StarterItem('Pedicure', 700, 40),
          ]),
        ],
      BusinessType.beautySpa => const [
          StarterCategory('Facials', [
            StarterItem('Classic Facial', 1200, 60),
            StarterItem('Hydrating Facial', 2000, 60),
            StarterItem('Cleanup', 600, 30),
          ]),
          StarterCategory('Massage', [
            StarterItem('Swedish Massage (60 min)', 2500, 60),
            StarterItem('Deep Tissue (60 min)', 3000, 60),
            StarterItem('Foot Reflexology', 1200, 30),
          ]),
          StarterCategory('Body', [
            StarterItem('Body Scrub', 1800, 45),
            StarterItem('Waxing — Full Arms', 500, 20),
          ]),
        ],
      BusinessType.nails => const [
          StarterCategory('Manicure', [
            StarterItem('Classic Manicure', 600, 30),
            StarterItem('Gel Manicure', 1200, 45),
          ]),
          StarterCategory('Pedicure', [
            StarterItem('Classic Pedicure', 800, 40),
            StarterItem('Spa Pedicure', 1400, 60),
          ]),
          StarterCategory('Nail Art', [
            StarterItem('Gel Extensions', 2500, 90),
            StarterItem('Nail Art (per nail)', 100, 10),
            StarterItem('Removal', 300, 20),
          ]),
        ],
      BusinessType.makeup => const [
          StarterCategory('Makeup', [
            StarterItem('Party Makeup', 3000, 60),
            StarterItem('Bridal Makeup', 15000, 180),
            StarterItem('Engagement Makeup', 8000, 120),
          ]),
          StarterCategory('Add-ons', [
            StarterItem('Hairstyling', 1500, 45),
            StarterItem('Saree Draping', 800, 20),
            StarterItem('Lash Application', 600, 15),
          ]),
        ],
      BusinessType.tattoo => const [
          StarterCategory('Tattoo', [
            StarterItem('Small Tattoo', 2500, 60),
            StarterItem('Medium Tattoo', 6000, 120),
            StarterItem('Hourly Session', 4000, 60),
            StarterItem('Touch-up', 1000, 30),
          ]),
          StarterCategory('Piercing', [
            StarterItem('Ear Lobe', 800, 15),
            StarterItem('Helix', 1200, 20),
            StarterItem('Nose', 1200, 20),
          ]),
        ],
      BusinessType.fitness => const [
          StarterCategory('Memberships', [
            StarterItem('Monthly Membership', 2000, 0),
            StarterItem('Quarterly Membership', 5500, 0),
            StarterItem('Annual Membership', 18000, 0),
            StarterItem('Day Pass', 300, 0),
          ]),
          StarterCategory('Training', [
            StarterItem('Personal Training Session', 800, 60),
            StarterItem('PT Pack — 12 Sessions', 8500, 0),
            StarterItem('Diet Consultation', 1000, 30),
          ]),
        ],
      BusinessType.yoga => const [
          StarterCategory('Classes', [
            StarterItem('Drop-in Class', 400, 60),
            StarterItem('10-Class Pack', 3500, 0),
            StarterItem('Monthly Unlimited', 3000, 0),
          ]),
          StarterCategory('Private', [
            StarterItem('Private Session', 1500, 60),
            StarterItem('Workshop', 1200, 120),
          ]),
        ],
      BusinessType.dance => const [
          StarterCategory('Classes', [
            StarterItem('Trial Class', 0, 60),
            StarterItem('Monthly Fee — Beginner', 2000, 0),
            StarterItem('Monthly Fee — Advanced', 2800, 0),
          ]),
          StarterCategory('Other', [
            StarterItem('Private Lesson', 1200, 60),
            StarterItem('Registration Fee', 500, 0),
            StarterItem('Studio Hire (per hour)', 1000, 60),
          ]),
        ],
      BusinessType.photography => const [
          StarterCategory('Shoots', [
            StarterItem('Passport Photos', 200, 10),
            StarterItem('Portrait Session', 3000, 60),
            StarterItem('Family Session', 5000, 90),
            StarterItem('Product Shoot (per hour)', 4000, 60),
          ]),
          StarterCategory('Prints & Edits', [
            StarterItem('Extra Edited Photo', 300, 0),
            StarterItem('A4 Print', 250, 0),
            StarterItem('Framed Print', 1500, 0),
          ]),
        ],
      BusinessType.petGrooming => const [
          StarterCategory('Grooming', [
            StarterItem('Bath & Dry — Small', 800, 45),
            StarterItem('Bath & Dry — Large', 1200, 60),
            StarterItem('Full Groom', 1800, 90),
            StarterItem('Haircut & Styling', 1200, 60),
          ]),
          StarterCategory('Add-ons', [
            StarterItem('Nail Clipping', 300, 15),
            StarterItem('Ear Cleaning', 300, 15),
            StarterItem('Tick & Flea Treatment', 600, 20),
          ]),
        ],
      BusinessType.clinic => const [
          StarterCategory('Consultations', [
            StarterItem('Consultation', 600, 20),
            StarterItem('Follow-up', 300, 15),
          ]),
          StarterCategory('Treatments', [
            StarterItem('Physiotherapy Session', 800, 45),
            StarterItem('Skin Treatment', 2500, 45),
            StarterItem('Therapy Session', 1500, 50),
          ]),
        ],
      BusinessType.other => const [
          StarterCategory('Services', [
            StarterItem('Standard Service', 500, 30),
            StarterItem('Premium Service', 1000, 60),
            StarterItem('Consultation', 300, 15),
          ]),
          StarterCategory('Products', [
            StarterItem('Product Sale', 250, 0),
          ]),
        ],
    };

/// Rough INR -> currency factor (units of currency per 100 INR) used only
/// to make placeholder prices look sensible.
const _per100Inr = <String, double>{
  'INR': 100,
  'USD': 1.2,
  'EUR': 1.1,
  'GBP': 0.95,
  'AED': 4.4,
  'SAR': 4.5,
  'QAR': 4.4,
  'AUD': 1.8,
  'CAD': 1.65,
  'NZD': 2.0,
  'SGD': 1.6,
  'MYR': 5.5,
  'LKR': 360,
  'NPR': 160,
  'PKR': 335,
  'BDT': 145,
  'ZAR': 22,
  'NGN': 1800,
  'KES': 155,
  'PHP': 68,
  'THB': 42,
  'CHF': 1.05,
  'SEK': 12.5,
};

/// Converts a starter INR price to [currencyCode] minor units, rounded
/// to a friendly step.
int starterPriceMinor(int priceInr, String currencyCode) {
  if (priceInr == 0) return 0;
  final factor = _per100Inr[currencyCode] ?? 100;
  final major = priceInr * factor / 100;
  final int step;
  if (major < 10) {
    step = 1;
  } else if (major < 100) {
    step = 5;
  } else if (major < 1000) {
    step = 10;
  } else {
    step = 50;
  }
  var rounded = ((major / step).round() * step);
  if (rounded < 1) rounded = 1;
  return rounded * 100;
}

/// Writes the starter menu for [type] into the catalog. Existing
/// categories/services are left as they are (same ids are skipped), so
/// running it twice never duplicates.
Future<int> seedStarterMenu(
  AppDatabase db,
  BusinessType type, {
  required String currencyCode,
}) async {
  final repo = DriftServiceRepository(db);
  final existingIds = {
    for (final s in await db.select(db.services).get()) s.id,
  };
  final existingCategories = await db.select(db.serviceCategories).get();
  var nextCategoryOrder = existingCategories.isEmpty
      ? 0
      : existingCategories
              .map((c) => c.sortOrder)
              .reduce((a, b) => a > b ? a : b) +
          10;
  var added = 0;
  for (final category in starterMenuFor(type)) {
    final categoryId = categoryIdFor(category.name);
    if (!existingCategories.any((c) => c.id == categoryId)) {
      await db.into(db.serviceCategories).insertOnConflictUpdate(
            ServiceCategoriesCompanion(
              id: Value(categoryId),
              name: Value(category.name),
              sortOrder: Value(nextCategoryOrder),
            ),
          );
      nextCategoryOrder += 10;
    }
    for (var i = 0; i < category.items.length; i++) {
      final item = category.items[i];
      final id = 'svc_${categoryId}_${categoryIdFor(item.name)}';
      if (existingIds.contains(id)) continue;
      try {
        await repo.upsert(
          ServiceItem(
            id: id,
            name: item.name,
            category: category.name,
            categoryId: categoryId,
            pricePaise: starterPriceMinor(item.priceInr, currencyCode),
            durationMinutes: item.minutes,
            sortOrder: i * 10,
          ),
        );
        added++;
      } on CatalogValidationException {
        // A same-named active service already exists in that category —
        // the owner's version wins; skip the starter copy.
      }
    }
  }
  return added;
}
