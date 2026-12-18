import 'package:material_ui/material_ui.dart';

import '../../core/app_theme.dart';
import '../../core/format.dart';
import '../../data/models/game_offer.dart';
import '../app_scope.dart';
import '../dashboard/widgets/offer_card.dart';
import '../details/game_details_screen.dart';

/// History: previously discovered games and expired giveaways.
class HistoryScreen extends StatelessWidget {
  const HistoryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final now = AppClock.now();
    final repo = AppScope.of(context).repository;
    final all = repo.offers;
    final expired = all
        .where((o) => o.status == OfferStatus.expired || o.isExpiredAt(now))
        .toList();
    final discovered = List<GameOffer>.from(all)
      ..sort((a, b) => b.discoveredAt.compareTo(a.discoveredAt));

    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
          children: [
            const Text(
              'History',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            Text(
              '${discovered.length} games discovered · ${expired.length} expired',
              style: const TextStyle(
                color: AppTheme.textSecondary,
                fontSize: 12.5,
              ),
            ),
            const SizedBox(height: 20),
            if (all.isEmpty)
              const _EmptyHistory()
            else ...[
              if (expired.isNotEmpty) ...[
                const _SectionTitle('Expired giveaways'),
                const SizedBox(height: 10),
                for (final offer in expired)
                  OfferTile(
                    offer: offer,
                    now: now,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => GameDetailsScreen(offer: offer),
                      ),
                    ),
                    trailing: const Icon(Icons.history,
                        color: AppTheme.textSecondary, size: 18),
                  ),
                const SizedBox(height: 16),
              ],
              const _SectionTitle('All previously discovered'),
              const SizedBox(height: 10),
              for (final offer in discovered)
                OfferTile(
                  offer: offer,
                  now: now,
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => GameDetailsScreen(offer: offer),
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    return Text(
      title,
      style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
    );
  }
}

class _EmptyHistory extends StatelessWidget {
  const _EmptyHistory();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 72),
      child: Column(
        children: [
          const Icon(Icons.history, size: 52, color: AppTheme.textSecondary),
          const SizedBox(height: 14),
          const Text(
            'Nothing here yet',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          const Text(
            'Discovered games and expired giveaways\nwill appear here over time.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: AppTheme.textSecondary,
              fontSize: 12.5,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 10),
        ],
      ),
    );
  }
}
