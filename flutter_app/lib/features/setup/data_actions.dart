import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/state.dart';
import '../../data/providers.dart';
import '../../data/repositories_impl.dart';
import 'starter_menus.dart';

/// Re-reads every cached list (catalog, team, attendance) after the
/// catalog or team was changed in bulk — setup, starter menus, demo data.
Future<void> reloadStudioData(WidgetRef ref) async {
  await ref.read(catalogProvider.notifier).refreshFromRepository();
  await ref.read(catalogAdminProvider.notifier).load();
  await ref.read(employeesAdminProvider.notifier).refresh();
  ref.invalidate(staffListProvider);
  await ref.read(attendanceProvider.notifier).load();
}

/// Adds the starter menu for the studio's business type (skipping
/// anything already present). Returns how many services were added.
Future<int> addStarterMenu(WidgetRef ref) async {
  final branding = ref.read(brandingProvider);
  final added = await seedStarterMenu(
    ref.read(appDatabaseProvider),
    branding.businessType,
    currencyCode: branding.currencyCode,
  );
  await reloadStudioData(ref);
  return added;
}

/// Loads the demo catalog + demo team — only into an EMPTY catalog, so
/// demo data can never mix into a studio's real menu.
Future<bool> loadDemoData(WidgetRef ref) async {
  final db = ref.read(appDatabaseProvider);
  final existing = await db.select(db.serviceCategories).get();
  if (existing.isNotEmpty) return false;
  await seedSampleDataIfEmpty(db);
  await reloadStudioData(ref);
  return true;
}
