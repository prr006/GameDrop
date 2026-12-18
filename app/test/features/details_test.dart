import 'package:flutter_test/flutter_test.dart';
import 'package:gamedrop/core/format.dart';

import '../helpers/fakes.dart';
import '../helpers/fixtures.dart';
import 'dashboard_test.dart' show appWith, buildRepo, installFakeImageHttp, tapVisible;

void main() {
  installFakeImageHttp();
  testWidgets('details shows dates, countdown and verification', (tester) async {
    final repo = await buildRepo(fixtureOffers);
    await tester.pumpWidget(appWith(repo));
    await tester.pumpAndSettle();

    await tapVisible(tester, find.text('Celestia: Void Runners').first);
    await tester.pumpAndSettle();

    expect(find.text('Offer starts'), findsOneWidget);
    expect(find.text('Offer ends'), findsOneWidget);
    expect(find.text('Time left'), findsOneWidget);
    expect(find.text('Verification'), findsOneWidget);
    expect(find.text('Qualification'), findsOneWidget);
    expect(find.textContaining('Confirmed against Epic Games Store'), findsOneWidget);
    expect(find.textContaining(Format.date(celestia.endsAt)), findsOneWidget);
  });

  testWidgets('unconfirmed end dates are shown as unconfirmed', (tester) async {
    final repo = await buildRepo(fixtureOffers);
    await tester.pumpWidget(appWith(repo));
    await tester.pumpAndSettle();

    await tapVisible(tester, find.text('Echoes of the Deep').first);
    await tester.pumpAndSettle();

    expect(find.textContaining('Unconfirmed'), findsOneWidget);
    expect(find.textContaining('End date unconfirmed'), findsWidgets);
  });

  testWidgets('claim button opens the official store URL', (tester) async {
    final repo = await buildRepo(fixtureOffers);
    final launcher = FakeStoreLinkLauncher();
    await tester.pumpWidget(appWith(repo, launcher: launcher));
    await tester.pumpAndSettle();

    await tapVisible(tester, find.text('Driftland: The Magic Revival').first);
    await tester.pumpAndSettle();

    await tapVisible(tester, find.text('Claim on Steam'));
    await tester.pumpAndSettle();
    expect(launcher.opened.single, driftland.claimUrl);
  });

  testWidgets('claim failure shows an error snackbar', (tester) async {
    final repo = await buildRepo(fixtureOffers);
    final launcher = FakeStoreLinkLauncher()..result = false;
    await tester.pumpWidget(appWith(repo, launcher: launcher));
    await tester.pumpAndSettle();

    await tapVisible(tester, find.text('Celestia: Void Runners').first);
    await tester.pumpAndSettle();
    await tapVisible(tester, find.text('Claim on Epic Games Store'));
    await tester.pumpAndSettle();

    expect(find.text('Could not open the store page.'), findsOneWidget);
  });
}
