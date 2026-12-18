/// Pure notification-event computation — mirrors the backend dispatcher.
///
/// Four categories, each de-duplicated per offer via persistent seen keys:
/// * `new`       — a new qualifying giveaway appeared (active, verified)
/// * `revealed`  — a mystery giveaway's real title was revealed
/// * `expiring`  — a giveaway with a *confirmed* end date closes within 24 h
/// * `claimable` — a previously upcoming/unavailable offer became claimable
///
/// Verified-only: unverified records (aggregator or RSS hints) never
/// notify. Deadlines are never invented — `expiring` requires a real
/// `endsAt`.
library;

import '../local/local_store.dart';
import '../models/game_offer.dart';

class NotificationCategories {
  static const newGiveaways = 'new';
  static const mysteryReveals = 'revealed';
  static const expiringSoon = 'expiring';
  static const claimableNow = 'claimable';

  static const all = [
    newGiveaways,
    mysteryReveals,
    expiringSoon,
    claimableNow,
  ];

  static String label(String category) => switch (category) {
        newGiveaways => 'New giveaways',
        mysteryReveals => 'Mystery game reveals',
        expiringSoon => 'Ending soon',
        claimableNow => 'Now claimable',
        _ => category,
      };
}

class AppNotificationEvent {
  const AppNotificationEvent({
    required this.kind,
    required this.offer,
    this.detail = '',
  });

  final String kind;
  final GameOffer offer;
  final String detail;

  String get title => switch (kind) {
        NotificationCategories.newGiveaways =>
          'Free to keep: ${offer.displayTitle}',
        NotificationCategories.mysteryReveals =>
          'Mystery game revealed: ${offer.displayTitle}',
        NotificationCategories.expiringSoon =>
          'Ending soon: ${offer.displayTitle}',
        NotificationCategories.claimableNow =>
          'Now claimable: ${offer.displayTitle}',
        _ => offer.displayTitle,
      };

  String get body {
    final storeName = offer.store.label;
    switch (kind) {
      case NotificationCategories.expiringSoon:
        return '$storeName: ${offer.displayTitle} leaves soon. Tap to claim.';
      case NotificationCategories.mysteryReveals:
        return 'The mystery giveaway is ${offer.title} on $storeName. Tap to claim.';
      case NotificationCategories.claimableNow:
        return '${offer.displayTitle} can now be claimed on $storeName.';
      default:
        final end = offer.endsAt;
        if (end != null) {
          return '${offer.displayTitle} is free to keep on $storeName '
              'until ${end.toUtc().toIso8601String().split('T').first} UTC. Tap to claim.';
        }
        return '${offer.displayTitle} is free to keep on $storeName '
            'for a limited time. Tap to claim.';
    }
  }

  /// Persistent de-duplication key (per category + offer).
  String get seenKey => '$kind|${offer.fingerprint}';
}

class NotificationEngine {
  const NotificationEngine({this.expiringWithin = const Duration(hours: 24)});

  final Duration expiringWithin;

  /// Events to deliver given the previous state and the freshly merged
  /// offers. Deterministic and side-effect free.
  List<AppNotificationEvent> compute({
    required List<GameOffer> previous,
    required List<GameOffer> offers,
    required Set<String> notifiedKeys,
    required LocalStore prefs,
    required DateTime now,
  }) {
    final previousByFingerprint = {
      for (final offer in previous) offer.fingerprint: offer,
    };
    final events = <AppNotificationEvent>[];
    final seen = <String>{};

    for (final offer in offers) {
      if (!offer.isPushable) continue; // verified + not expired only
      if (!prefs.isStoreEnabled(offer.store)) continue;

      final prev = previousByFingerprint[offer.fingerprint];
      final wasMystery = prev?.mystery ?? false;
      final wasStatus = prev?.status;

      // 1. New qualifying giveaway: brand-new to us (or previously only
      // an unverified hint now confirmed by store data). A known active
      // offer never re-announces itself.
      if (offer.status == OfferStatus.active) {
        if (prev == null || !prev.isVerified) {
          _maybeAdd(events, seen, notifiedKeys, prefs,
              NotificationCategories.newGiveaways, offer);
        } else if (wasStatus == OfferStatus.upcoming) {
          _maybeAdd(events, seen, notifiedKeys, prefs,
              NotificationCategories.claimableNow, offer);
        }
      }

      // 2. Mystery reveal.
      if (wasMystery && !offer.mystery) {
        _maybeAdd(events, seen, notifiedKeys, prefs,
            NotificationCategories.mysteryReveals, offer);
      }

      // 3. Claimable: upcoming (or expired) -> active.
      if (offer.status == OfferStatus.active &&
          (wasStatus == OfferStatus.upcoming ||
              wasStatus == OfferStatus.expired)) {
        _maybeAdd(events, seen, notifiedKeys, prefs,
            NotificationCategories.claimableNow, offer);
      }

      // 4. Expiring soon — only with a confirmed end date.
      final end = offer.endsAt;
      if (end != null && offer.status == OfferStatus.active) {
        final remaining = end.toUtc().difference(now.toUtc());
        if (!remaining.isNegative && remaining <= expiringWithin) {
          _maybeAdd(events, seen, notifiedKeys, prefs,
              NotificationCategories.expiringSoon, offer);
        }
      }
    }
    return events;
  }

  void _maybeAdd(
    List<AppNotificationEvent> events,
    Set<String> seen,
    Set<String> notifiedKeys,
    LocalStore prefs,
    String kind,
    GameOffer offer,
  ) {
    if (!prefs.isCategoryEnabled(kind)) return;
    final key = '$kind|${offer.fingerprint}';
    if (seen.contains(key) || notifiedKeys.contains(key)) return;
    seen.add(key);
    events.add(AppNotificationEvent(kind: kind, offer: offer));
  }
}
