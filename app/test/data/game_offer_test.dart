import 'package:flutter_test/flutter_test.dart';
import 'package:gamedrop/data/models/game_offer.dart';

import '../helpers/fixtures.dart';

void main() {
  group('GameOffer JSON', () {
    test('roundtrips through json', () {
      final offer = celestia;
      final decoded = GameOffer.fromJson(offer.toJson());
      expect(decoded.fingerprint, offer.fingerprint);
      expect(decoded.title, offer.title);
      expect(decoded.store, GameStore.epic);
      expect(decoded.claimUrl, offer.claimUrl);
      expect(decoded.endsAt, offer.endsAt);
      expect(decoded.status, OfferStatus.active);
      expect(decoded.verification, VerificationStatus.verified);
    });

    test('parses supabase row shape', () {
      final offer = GameOffer.fromJson({
        'fingerprint': 'steam:777001',
        'store': 'steam',
        'title': 'Driftland: The Magic Revival',
        'claim_url': 'https://store.steampowered.com/app/777001/',
        'source': 'steam',
        'ends_at': '2026-12-18T18:00:00+00:00',
        'status': 'active',
        'verification_status': 'verified',
        'verification_source': 'steam appdetails',
      });
      expect(offer.store, GameStore.steam);
      expect(offer.status, OfferStatus.active);
      expect(offer.verification, VerificationStatus.verified);
      expect(offer.endsAt, DateTime.utc(2026, 12, 18, 18));
    });

    test('tolerates missing fields', () {
      final offer = GameOffer.fromJson(const {});
      expect(offer.title, '');
      expect(offer.endsAt, null);
      expect(offer.verification, VerificationStatus.unverified);
    });
  });

  group('GameOffer behaviour', () {
    test('isPushable requires verification and non-expired', () {
      expect(celestia.isPushable, isTrue);
      expect(expiredOffer.isPushable, isFalse);
      final unverified = celestia.copyWith(
          verification: VerificationStatus.unverified);
      expect(unverified.isPushable, isFalse);
    });

    test('timeLeft computes against reference clock', () {
      final left = driftland.timeLeft(fixtureNow);
      expect(left, const Duration(hours: 30));
    });

    test('expired check', () {
      expect(expiredOffer.isExpiredAt(fixtureNow), isTrue);
      expect(celestia.isExpiredAt(fixtureNow), isFalse);
    });

    test('countdown text', () {
      expect(celestia.countdown(fixtureNow), '5d 4h left');
    });
  });

  group('NotificationEntry JSON', () {
    test('roundtrips', () {
      final entry = NotificationEntry(
        fingerprint: 'steam:777001',
        title: 'Free to keep: Driftland',
        body: 'Driftland is free to keep on Steam',
        store: GameStore.steam,
        claimUrl: 'https://store.steampowered.com/app/777001/',
        receivedAt: DateTime.utc(2026, 12, 17, 10),
      );
      final decoded = NotificationEntry.fromJson(entry.toJson());
      expect(decoded.fingerprint, entry.fingerprint);
      expect(decoded.store, GameStore.steam);
      expect(decoded.opened, isFalse);
      expect(decoded.receivedAt, entry.receivedAt);
    });
  });
}
