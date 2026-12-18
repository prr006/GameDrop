import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gamedrop/data/api/supabase_api.dart';
import 'package:gamedrop/data/local/local_store.dart';
import 'package:gamedrop/data/models/game_offer.dart';
import 'package:gamedrop/data/offer_repository.dart';
import 'package:http/testing.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fakes.dart';
import '../helpers/fixtures.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<LocalStore> freshLocal() async => LocalStore.load();

  group('OfferRepository.refresh', () {
    test('merges cloud + direct offers, dedupes by store+title', () async {
      final local = await freshLocal();
      final cloud = SupabaseOfferApi(
        baseUrl: 'https://demo.supabase.co',
        anonKey: 'anon',
        client: MockClient((request) async {
          return http.Response('[${_row(celestia)},${_row(echoes)}]', 200);
        }),
      );
      final direct = FakeDirectStoreApi([
        celestia, // duplicate of the cloud record
        driftland,
        starfall,
      ]);
      final repo =
          OfferRepository(local: local, cloudApi: cloud, directApi: direct);

      final result = await repo.refresh();
      expect(result.cloudAvailable, isTrue);
      expect(result.offers.length, 4); // celestia, echoes, driftland, starfall
      expect(result.errors, isEmpty);
      expect(repo.offers.length, 4);
    });

    test('prefers verified records when merging duplicates', () async {
      final local = await freshLocal();
      final unverified = celestia.copyWith(
        verification: VerificationStatus.unverified,
        verificationSource: 'none',
      );
      final repo = OfferRepository(
        local: local,
        directApi: FakeDirectStoreApi([unverified, celestia]),
      );
      final result = await repo.refresh();
      final merged =
          result.offers.firstWhere((o) => o.title == celestia.title);
      expect(merged.verification, VerificationStatus.verified);
    });

    test('cloud failure falls back to direct scan and reports it', () async {
      final local = await freshLocal();
      final cloud = SupabaseOfferApi(
        baseUrl: 'https://demo.supabase.co',
        anonKey: 'anon',
        client: MockClient((request) async => http.Response('boom', 500)),
      );
      final repo = OfferRepository(
        local: local,
        cloudApi: cloud,
        directApi: FakeDirectStoreApi([celestia]),
      );
      final result = await repo.refresh();
      expect(result.cloudAvailable, isFalse);
      expect(result.errors, isNotEmpty);
      expect(result.offers.length, 1);
      expect(repo.sourceLabel, 'Direct store scan');
    });

    test('total failure yields offline status and reports every source',
        () async {
      final local = await freshLocal();
      final repo =
          OfferRepository(local: local, directApi: FailingDirectStoreApi());
      final result = await repo.refresh();
      expect(result.offers, isEmpty);
      expect(repo.sourceLabel, 'Offline');
      expect(result.anySourceOk, isFalse);
      expect(result.errors.length, 3); // Epic, Steam, GOG each named
      expect(result.errors.join(' | '), contains('network unreachable'));
    });

    test('cached offers survive when every live source fails', () async {
      final local = await freshLocal();
      final repo =
          OfferRepository(local: local, directApi: FakeDirectStoreApi([celestia]));
      await repo.refresh();
      expect(repo.offers.length, 1);

      // Second scan: the network is gone. The feed must not be wiped.
      final offline = FailingDirectStoreApi();
      final repo2 = OfferRepository(local: local, directApi: offline);
      repo2.loadFromCache();
      final result = await repo2.refresh();
      expect(result.offers.length, 1, reason: 'cache preserved on failure');
      expect(result.offers.first.title, celestia.title);
      expect(result.anySourceOk, isFalse);
      expect(result.errors, isNotEmpty);
    });

    test('partial source failure keeps other sources and names the failure',
        () async {
      final local = await freshLocal();
      final direct = FakeDirectStoreApi(
        [celestia],
        failures: {'Steam': 'store unavailable (HTTP 503)'},
      );
      final repo = OfferRepository(local: local, directApi: direct);
      final result = await repo.refresh();
      expect(result.anySourceOk, isTrue);
      expect(result.offers.length, 1);
      expect(result.errors, ['Steam: store unavailable (HTTP 503)']);
    });

    test('checked-but-empty is not an error', () async {
      final local = await freshLocal();
      final repo = OfferRepository(local: local, directApi: FakeDirectStoreApi([]));
      final result = await repo.refresh();
      expect(result.offers, isEmpty);
      expect(result.errors, isEmpty);
      expect(result.anySourceOk, isTrue);
    });

    test('works without Supabase entirely (direct scan only)', () async {
      final local = await freshLocal();
      final repo = OfferRepository(
        local: local,
        cloudApi: null, // Supabase not configured — the normal APK case
        directApi: FakeDirectStoreApi([celestia, driftland]),
      );
      final result = await repo.refresh();
      expect(result.offers.length, 2);
      expect(result.anySourceOk, isTrue);
      expect(result.errors, isEmpty);
      expect(repo.sourceLabel, 'Direct store scan');
    });

    test('caches offers to local storage and reloads them', () async {
      final local = await freshLocal();
      final repo =
          OfferRepository(local: local, directApi: FakeDirectStoreApi([celestia]));
      await repo.refresh();

      final repo2 =
          OfferRepository(local: local, directApi: FakeDirectStoreApi([]));
      repo2.loadFromCache();
      expect(repo2.offers.length, 1);
      expect(repo2.offers.first.title, celestia.title);
      expect(repo2.fromCache, isTrue);
    });

    test('skips failed-verification records entirely', () async {
      final local = await freshLocal();
      final bad = celestia.copyWith(verification: VerificationStatus.failed);
      final repo = OfferRepository(local: local, directApi: FakeDirectStoreApi([bad]));
      final result = await repo.refresh();
      expect(result.offers, isEmpty);
    });
  });

  group('LocalStore', () {
    test('notification history roundtrip', () async {
      final local = await freshLocal();
      await local.addNotification(NotificationEntry(
        fingerprint: 'steam:777001',
        title: 'Free to keep: Driftland',
        body: 'body',
        store: GameStore.steam,
        claimUrl: 'https://store.steampowered.com/app/777001/',
        receivedAt: DateTime.utc(2026, 12, 17, 10),
      ));
      final history = local.loadNotificationHistory();
      expect(history.length, 1);
      expect(history.first.title, 'Free to keep: Driftland');

      await local.markNotificationOpened('steam:777001');
      expect(local.loadNotificationHistory().first.opened, isTrue);
    });

    test('duplicate suppression via seen fingerprints', () async {
      final local = await freshLocal();
      expect(local.wasNotificationSeen('steam:777001'), isFalse);
      await local.markNotificationSeen('steam:777001');
      expect(local.wasNotificationSeen('steam:777001'), isTrue);
    });

    test('store preferences default to enabled', () async {
      final local = await freshLocal();
      expect(local.isStoreEnabled(GameStore.epic), isTrue);
      await local.setStoreEnabled(GameStore.epic, false);
      expect(local.isStoreEnabled(GameStore.epic), isFalse);
      expect(local.isStoreEnabled(GameStore.steam), isTrue);
    });
  });
}

String _row(GameOffer offer) {
  final json = offer.toJson();
  final entries = json.entries.map((e) => '"${e.key}": ${_val(e.value)}');
  return '{${entries.join(', ')}}';
}

String _val(dynamic value) {
  if (value is List) return jsonEncode(value);
  if (value is Map) return jsonEncode(value);
  if (value == null) return 'null';
  if (value is bool) return value.toString();
  if (value is num) return value.toString();
  return '"${value.toString().replaceAll('"', r'\"')}"';
}
