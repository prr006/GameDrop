// Generates the app screenshots used in the README and release notes.
//
// Run with: flutter test --update-goldens test/screenshots
// The goldens are produced in an environment with the bundled test fonts
// and cover art, so they render like real screenshots of the app.
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
// ignore: unnecessary_import
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fixtures.dart';
import '../features/dashboard_test.dart' show appWith, buildRepo;
import 'screenshot_support.dart';

/// Compares goldens with a small pixel tolerance.
///
/// The dashboard and history screens render live countdown/relative-time
/// labels from the real clock, so two runs one second apart can differ in
/// a handful of glyph pixels. Real layout breakage moves far more pixels
/// than this threshold.
class _TolerantComparator extends GoldenFileComparator {
  _TolerantComparator(this._inner);

  final GoldenFileComparator _inner;
  static const double _tolerance = 0.005; // 0.5% of all pixels

  @override
  Future<bool> compare(Uint8List imageBytes, Uri golden) async {
    final result = await GoldenFileComparator.compareLists(
      imageBytes,
      await _inner.getGoldenBytes(golden),
    );
    if (result.passed) return true;
    return result.diffPercent <= _tolerance;
  }

  @override
  Future<void> update(Uri golden, Uint8List imageBytes) =>
      _inner.update(golden, imageBytes);
}

void main() {
  goldenFileComparator = _TolerantComparator(goldenFileComparator);
  final images = <String, Uint8List>{
    'https://covers.gamedrop.test/celestia.jpg':
        File('test/covers/celestia.jpg').readAsBytesSync(),
    'https://covers.gamedrop.test/echoes.jpg':
        File('test/covers/echoes.jpg').readAsBytesSync(),
    'https://covers.gamedrop.test/driftland.jpg':
        File('test/covers/driftland.jpg').readAsBytesSync(),
    'https://covers.gamedrop.test/starfall.jpg':
        File('test/covers/starfall.jpg').readAsBytesSync(),
  };

  setUpAll(() async {
    HttpOverrides.global = FakeImageHttpOverrides(images);
    await loadTestFonts();
  });

  tearDownAll(() {
    HttpOverrides.global = null;
  });

  Future<void> pumpPhone(WidgetTester tester, Widget app) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    // Decode covers on the real event loop first so the first build
    // already hits the image cache (no eternal loading placeholders).
    await precacheCovers(tester);
    await tester.pumpWidget(app);
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
  }

  testWidgets('screenshot: dashboard', (tester) async {
    final repo = await buildRepo(fixtureOffers);
    await pumpPhone(tester, appWith(repo));
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/dashboard.png'),
    );
  });

  testWidgets('screenshot: game details', (tester) async {
    final repo = await buildRepo(fixtureOffers);
    await pumpPhone(tester, appWith(repo));
    await tester.tap(find.text('Celestia: Void Runners').first);
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/details.png'),
    );
  });

  testWidgets('screenshot: history', (tester) async {
    final repo = await buildRepo(fixtureOffers);
    await pumpPhone(tester, appWith(repo));
    await tester.tap(find.text('History'));
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/history.png'),
    );
  });

  testWidgets('screenshot: notifications', (tester) async {
    final repo = await buildRepo(fixtureOffers);
    await pumpPhone(tester, appWith(repo));
    await tester.tap(find.text('Alerts'));
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/notifications.png'),
    );
  });

  testWidgets('screenshot: settings', (tester) async {
    final repo = await buildRepo(fixtureOffers);
    await pumpPhone(tester, appWith(repo));
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/settings.png'),
    );
  });
}
