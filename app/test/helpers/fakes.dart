import 'dart:async';
import 'dart:typed_data';

import 'package:gamedrop/data/api/direct_store_api.dart';
import 'package:gamedrop/data/models/game_offer.dart';
import 'package:gamedrop/data/services/push_service.dart';
import 'package:gamedrop/data/services/store_link_launcher.dart';

/// Fake push service for tests: records calls, drives streams manually.
class FakePushService implements PushService {
  final StreamController<PushMessage> foreground =
      StreamController<PushMessage>.broadcast();
  final StreamController<PushMessage> opened =
      StreamController<PushMessage>.broadcast();
  final List<String> permissionRequests = [];
  final Map<String, bool> topics = {};
  bool granted = true;
  PushMessage? initial;
  String? token = 'fake-token';

  @override
  bool get isConfigured => true;

  @override
  Future<void> initialize() async {}

  @override
  Future<bool> requestPermission() async {
    permissionRequests.add('request');
    return granted;
  }

  @override
  Future<bool> get permissionGranted async => granted;

  @override
  Future<String?> getToken() async => token;

  @override
  Future<void> setStoreEnabled(String storeId, bool enabled) async {
    topics[storeId] = enabled;
  }

  @override
  Stream<PushMessage> get onForegroundMessage => foreground.stream;

  @override
  Stream<PushMessage> get onMessageOpened => opened.stream;

  @override
  Future<PushMessage?> getInitialMessage() async => initial;
}

/// Records opened URLs instead of touching the platform channel.
class FakeStoreLinkLauncher implements StoreLinkLauncher {
  final List<String> opened = [];
  bool result = true;

  @override
  Future<bool> open(String url) async {
    opened.add(url);
    return result;
  }
}

/// Deterministic direct store source for widget tests.
///
/// [failures] simulates individual stores being down while the others
/// still answer — exactly what the real scanner reports.
class FakeDirectStoreApi extends DirectStoreApi {
  FakeDirectStoreApi(this.offers, {this.failures = const {}});
  final List<GameOffer> offers;

  /// source name -> failure detail, surfaced through [DirectScanResult].
  final Map<String, String> failures;
  int calls = 0;

  @override
  Future<DirectScanResult> fetchOffers() async {
    calls++;
    final reports = <SourceReport>[
      SourceReport('Test store',
          state: SourceState.ok, offerCount: offers.length),
      for (final entry in failures.entries)
        SourceReport(entry.key,
            state: SourceState.failed, detail: entry.value),
    ];
    return DirectScanResult(offers: offers, reports: reports);
  }
}

/// A direct source where every store fails (offline simulation).
class FailingDirectStoreApi extends DirectStoreApi {
  int calls = 0;

  @override
  Future<DirectScanResult> fetchOffers() async {
    calls++;
    return const DirectScanResult(offers: [], reports: [
      SourceReport('Epic Games Store',
          state: SourceState.failed, detail: 'network unreachable'),
      SourceReport('Steam',
          state: SourceState.failed, detail: 'network unreachable'),
      SourceReport('GOG',
          state: SourceState.failed, detail: 'network unreachable'),
    ]);
  }
}

/// Bytes used by the fake image HTTP layer in screenshot tests.
typedef CoverBytes = Map<String, Uint8List>;
