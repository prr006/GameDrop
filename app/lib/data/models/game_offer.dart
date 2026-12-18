/// Core data models: offers, notification history entries.
library;

import 'package:flutter/foundation.dart';

import '../../core/format.dart';

enum GameStore {
  epic('epic'),
  steam('steam'),
  gog('gog'),
  humble('humble'),
  fanatical('fanatical'),
  itch('itch'),
  indiegala('indiegala'),
  ubisoft('ubisoft'),
  ea('ea');

  const GameStore(this.id);
  final String id;

  String get label => Format.storeName(id);

  static GameStore? parse(String? value) {
    for (final store in GameStore.values) {
      if (store.id == value) return store;
    }
    return null;
  }
}

enum OfferStatus { active, upcoming, expired }

enum VerificationStatus { verified, unverified, failed }

/// Where an offer record was discovered (never where it is claimed).
enum OfferOrigin {
  epic('epic'),
  steam('steam'),
  gog('gog'),
  ggdeals('ggdeals'),
  itad('isthereanydeal'),
  rss('store-news-rss'),
  cloud('cloud');

  const OfferOrigin(this.id);
  final String id;

  static OfferOrigin parse(String? value) {
    for (final origin in OfferOrigin.values) {
      if (origin.id == value) return origin;
    }
    return OfferOrigin.cloud;
  }
}

/// A single free-to-keep giveaway offer.
@immutable
class GameOffer {
  const GameOffer({
    required this.fingerprint,
    required this.store,
    required this.title,
    required this.claimUrl,
    required this.source,
    required this.discoveredAt,
    this.externalId = '',
    this.coverUrl,
    this.description,
    this.startsAt,
    this.endsAt,
    this.status = OfferStatus.active,
    this.verification = VerificationStatus.unverified,
    this.verificationSource = 'none',
    this.verificationDetail = '',
    this.qualificationSummary = '',
    this.sourceUrl,
    this.discoverySources = const [],
    this.lastCheckedAt,
    this.mystery = false,
  });

  final String fingerprint;
  final GameStore store;
  final String title;
  final String claimUrl;
  final OfferOrigin source;
  final String externalId;
  final String? coverUrl;
  final String? description;
  final DateTime? startsAt;
  final DateTime? endsAt;
  final OfferStatus status;
  final VerificationStatus verification;
  final String verificationSource;
  final String verificationDetail;
  final String qualificationSummary;
  final DateTime discoveredAt;

  /// Original discovery-source page (attribution), e.g. the IsThereAnyDeal
  /// giveaway page. Never used as the claim target.
  final String? sourceUrl;

  /// Every discovery source that reported this offer (dedupe merges lists).
  final List<String> discoverySources;

  /// Last time a live source confirmed the record.
  final DateTime? lastCheckedAt;

  /// True while the official store hides the real title (mystery games).
  final bool mystery;

  /// User-facing title. Mystery games stay undisclosed until revealed.
  String get displayTitle =>
      mystery ? 'Undisclosed — Mystery Giveaway' : title;

  bool get isVerified => verification == VerificationStatus.verified;

  bool get isPushable => isVerified && status != OfferStatus.expired;

  bool isExpiredAt(DateTime now) =>
      endsAt != null && endsAt!.toUtc().isBefore(now.toUtc());

  Duration? timeLeft(DateTime now) {
    final end = endsAt;
    if (end == null) return null;
    final diff = end.toUtc().difference(now.toUtc());
    return diff.isNegative ? Duration.zero : diff;
  }

  String countdown(DateTime now) => Format.countdown(endsAt, now: now);

  GameOffer copyWith({
    OfferStatus? status,
    VerificationStatus? verification,
    String? verificationSource,
    String? verificationDetail,
    String? title,
    bool? mystery,
    List<String>? discoverySources,
    DateTime? lastCheckedAt,
  }) {
    return GameOffer(
      fingerprint: fingerprint,
      store: store,
      title: title ?? this.title,
      claimUrl: claimUrl,
      source: source,
      discoveredAt: discoveredAt,
      externalId: externalId,
      coverUrl: coverUrl,
      description: description,
      startsAt: startsAt,
      endsAt: endsAt,
      status: status ?? this.status,
      verification: verification ?? this.verification,
      verificationSource: verificationSource ?? this.verificationSource,
      verificationDetail: verificationDetail ?? this.verificationDetail,
      qualificationSummary: qualificationSummary,
      sourceUrl: sourceUrl,
      discoverySources: discoverySources ?? this.discoverySources,
      lastCheckedAt: lastCheckedAt ?? this.lastCheckedAt,
      mystery: mystery ?? this.mystery,
    );
  }

  factory GameOffer.fromJson(Map<String, dynamic> json) {
    return GameOffer(
      fingerprint: json['fingerprint'] as String? ?? '',
      store: GameStore.parse(json['store'] as String?) ?? GameStore.epic,
      title: json['title'] as String? ?? '',
      claimUrl: json['claim_url'] as String? ?? '',
      source: OfferOrigin.parse(json['source'] as String?),
      externalId: json['external_id'] as String? ?? '',
      coverUrl: json['cover_url'] as String?,
      description: json['description'] as String?,
      startsAt: _parseDate(json['starts_at']),
      endsAt: _parseDate(json['ends_at']),
      status: _parseStatus(json['status'] as String?),
      verification: _parseVerification(json['verification_status'] as String?),
      verificationSource: json['verification_source'] as String? ?? 'none',
      verificationDetail: json['verification_detail'] as String? ?? '',
      qualificationSummary: json['qualification_summary'] as String? ?? '',
      discoveredAt: _parseDate(json['discovered_at']) ?? DateTime.now().toUtc(),
      sourceUrl: json['source_url'] as String?,
      discoverySources: [
        ...?((json['discovery_sources'] as List<dynamic>?) ?? const [])
            .map((e) => '$e'),
      ],
      lastCheckedAt: _parseDate(json['last_checked_at']),
      mystery: json['mystery'] as bool? ?? false,
    );
  }

  Map<String, dynamic> toJson() => {
        'fingerprint': fingerprint,
        'store': store.id,
        'title': title,
        'claim_url': claimUrl,
        'source': source.id,
        'external_id': externalId,
        'cover_url': coverUrl,
        'description': description,
        'starts_at': startsAt?.toIso8601String(),
        'ends_at': endsAt?.toIso8601String(),
        'status': status.name,
        'verification_status': verification.name,
        'verification_source': verificationSource,
        'verification_detail': verificationDetail,
        'qualification_summary': qualificationSummary,
        'discovered_at': discoveredAt.toIso8601String(),
        'source_url': sourceUrl,
        'discovery_sources': discoverySources,
        'last_checked_at': lastCheckedAt?.toIso8601String(),
        'mystery': mystery,
      };

  static DateTime? _parseDate(dynamic value) {
    if (value is! String || value.isEmpty) return null;
    return DateTime.tryParse(value)?.toUtc();
  }

  static OfferStatus _parseStatus(String? value) {
    switch (value) {
      case 'upcoming':
        return OfferStatus.upcoming;
      case 'expired':
        return OfferStatus.expired;
      default:
        return OfferStatus.active;
    }
  }

  static VerificationStatus _parseVerification(String? value) {
    switch (value) {
      case 'verified':
        return VerificationStatus.verified;
      case 'failed':
        return VerificationStatus.failed;
      default:
        return VerificationStatus.unverified;
    }
  }
}

/// A push notification received (or dispatched) for an offer.
@immutable
class NotificationEntry {
  const NotificationEntry({
    required this.fingerprint,
    required this.title,
    required this.body,
    required this.store,
    required this.claimUrl,
    required this.receivedAt,
    this.opened = false,
  });

  final String fingerprint;
  final String title;
  final String body;
  final GameStore store;
  final String claimUrl;
  final DateTime receivedAt;
  final bool opened;

  NotificationEntry copyWith({bool? opened}) => NotificationEntry(
        fingerprint: fingerprint,
        title: title,
        body: body,
        store: store,
        claimUrl: claimUrl,
        receivedAt: receivedAt,
        opened: opened ?? this.opened,
      );

  factory NotificationEntry.fromJson(Map<String, dynamic> json) {
    return NotificationEntry(
      fingerprint: json['fingerprint'] as String? ?? '',
      title: json['title'] as String? ?? '',
      body: json['body'] as String? ?? '',
      store: GameStore.parse(json['store'] as String?) ?? GameStore.epic,
      claimUrl: json['claim_url'] as String? ?? '',
      receivedAt:
          GameOffer._parseDate(json['received_at']) ?? DateTime.now().toUtc(),
      opened: json['opened'] as bool? ?? false,
    );
  }

  Map<String, dynamic> toJson() => {
        'fingerprint': fingerprint,
        'title': title,
        'body': body,
        'store': store.id,
        'claim_url': claimUrl,
        'received_at': receivedAt.toIso8601String(),
        'opened': opened,
      };
}
