import 'package:gamedrop/data/models/game_offer.dart';

/// Test fixture offers (deterministic — used only in tests, never shown
/// as live data inside the app).
final DateTime fixtureNow = DateTime.utc(2026, 12, 17, 12);

final GameOffer celestia = GameOffer(
  fingerprint: 'epic:epic-offer-1001',
  store: GameStore.epic,
  title: 'Celestia: Void Runners',
  claimUrl: 'https://store.epicgames.com/p/celestia-void-runners',
  source: OfferOrigin.epic,
  externalId: 'epic-offer-1001',
  coverUrl: 'https://covers.gamedrop.test/celestia.jpg',
  description: 'Command a starship in this critically acclaimed roguelike.',
  startsAt: DateTime.utc(2026, 12, 15, 16),
  endsAt: DateTime.utc(2026, 12, 22, 16),
  status: OfferStatus.active,
  verification: VerificationStatus.verified,
  verificationSource: 'epic freeGamesPromotions',
  verificationDetail: 'official promotion record with 100% discount',
  qualificationSummary: 'full_game; paid_now_free; official_window',
  discoveredAt: DateTime.utc(2026, 12, 15, 16, 5),
);

final GameOffer echoes = GameOffer(
  fingerprint: 'gog:1207658691',
  store: GameStore.gog,
  title: 'Echoes of the Deep',
  claimUrl: 'https://www.gog.com/game/echoes_of_the_deep',
  source: OfferOrigin.gog,
  externalId: '1207658691',
  coverUrl: 'https://covers.gamedrop.test/echoes.jpg',
  description: 'Descend into a sunken world and uncover what the deep remembers.',
  startsAt: DateTime.utc(2026, 12, 16, 9),
  endsAt: null, // GOG does not expose giveaway end dates.
  status: OfferStatus.active,
  verification: VerificationStatus.verified,
  verificationSource: 'gog games ajax',
  verificationDetail: 'paid game priced at zero on official GOG data',
  qualificationSummary: 'full_game; paid_now_free; active_end_unknown',
  discoveredAt: DateTime.utc(2026, 12, 16, 9, 2),
);

final GameOffer driftland = GameOffer(
  fingerprint: 'steam:777001',
  store: GameStore.steam,
  title: 'Driftland: The Magic Revival',
  claimUrl: 'https://store.steampowered.com/app/777001/',
  source: OfferOrigin.steam,
  externalId: '777001',
  coverUrl: 'https://covers.gamedrop.test/driftland.jpg',
  description: 'Build your floating island empire.',
  startsAt: DateTime.utc(2026, 12, 17, 6),
  endsAt: DateTime.utc(2026, 12, 18, 18), // ends in ~30h from fixtureNow
  status: OfferStatus.active,
  verification: VerificationStatus.verified,
  verificationSource: 'steam appdetails',
  verificationDetail: '100% off on official Steam appdetails',
  qualificationSummary: 'full_game; paid_now_free; official_window',
  discoveredAt: DateTime.utc(2026, 12, 17, 6, 10),
);

final GameOffer starfall = GameOffer(
  fingerprint: 'epic:epic-offer-1004',
  store: GameStore.epic,
  title: 'Starfall Tactics',
  claimUrl: 'https://store.epicgames.com/p/starfall-tactics',
  source: OfferOrigin.epic,
  externalId: 'epic-offer-1004',
  coverUrl: 'https://covers.gamedrop.test/starfall.jpg',
  description: 'Turn-based strategy epic.',
  startsAt: DateTime.utc(2026, 12, 22, 16),
  endsAt: DateTime.utc(2026, 12, 29, 16),
  status: OfferStatus.upcoming,
  verification: VerificationStatus.verified,
  verificationSource: 'epic freeGamesPromotions',
  verificationDetail: 'official announced window',
  qualificationSummary: 'full_game; paid_now_free; upcoming_window',
  discoveredAt: DateTime.utc(2026, 12, 15, 16, 7),
);

final GameOffer expiredOffer = GameOffer(
  fingerprint: 'epic:epic-offer-0900',
  store: GameStore.epic,
  title: 'Neon Drift City',
  claimUrl: 'https://store.epicgames.com/p/neon-drift-city',
  source: OfferOrigin.epic,
  externalId: 'epic-offer-0900',
  coverUrl: 'https://covers.gamedrop.test/celestia.jpg',
  description: 'Arcade racing.',
  startsAt: DateTime.utc(2026, 12, 1, 16),
  endsAt: DateTime.utc(2026, 12, 8, 16),
  status: OfferStatus.expired,
  verification: VerificationStatus.verified,
  verificationSource: 'epic freeGamesPromotions',
  verificationDetail: 'official promotion record',
  qualificationSummary: 'full_game; paid_now_free; expired',
  discoveredAt: DateTime.utc(2026, 12, 1, 16, 1),
);

final List<GameOffer> fixtureOffers = [
  celestia,
  echoes,
  driftland,
  starfall,
  expiredOffer,
];
