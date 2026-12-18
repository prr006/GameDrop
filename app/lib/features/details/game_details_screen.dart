import 'package:material_ui/material_ui.dart';

import '../../core/app_theme.dart';
import '../../core/format.dart';
import '../../data/models/game_offer.dart';
import '../app_scope.dart';
import '../dashboard/widgets/offer_card.dart';

/// Game details: cover art, store, offer window, verification status and
/// the official Claim button (opens the store page; never automates
/// sign-in or claiming).
class GameDetailsScreen extends StatelessWidget {
  const GameDetailsScreen({super.key, required this.offer});

  final GameOffer offer;

  @override
  Widget build(BuildContext context) {
    final now = AppClock.now();
    return Scaffold(
      appBar: AppBar(
        title: Text(offer.store.label),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: offer.coverUrl == null
                ? Container(
                    height: 200,
                    color: AppTheme.cardHover,
                    alignment: Alignment.center,
                    child: Text(
                      offer.title.isEmpty
                          ? '?'
                          : offer.title.trim().substring(0, 1).toUpperCase(),
                      style: const TextStyle(
                        fontSize: 64,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  )
                : Image.network(
                    offer.coverUrl!,
                    height: 200,
                    width: double.infinity,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => Container(
                      height: 200,
                      color: AppTheme.cardHover,
                      alignment: Alignment.center,
                      child: const Icon(Icons.videogame_asset_outlined,
                          size: 56, color: AppTheme.textSecondary),
                    ),
                  ),
          ),
          const SizedBox(height: 16),
          Text(
            offer.title,
            style: const TextStyle(
              fontSize: 23,
              height: 1.2,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              StoreBadge(store: offer.store),
              const SizedBox(width: 12),
              VerificationChip(
                status: offer.verification,
                source: offer.verificationSource,
              ),
            ],
          ),
          const SizedBox(height: 18),
          _InfoCard(
            children: [
              _InfoRow(
                icon: Icons.event_available_outlined,
                label: 'Offer starts',
                value: Format.dateTime(offer.startsAt),
              ),
              const Divider(height: 20),
              _InfoRow(
                icon: Icons.event_busy_outlined,
                label: 'Offer ends',
                value: offer.endsAt == null
                    ? 'Unconfirmed — check the store page'
                    : Format.dateTime(offer.endsAt),
                valueColor: offer.endsAt == null ? AppTheme.warning : null,
              ),
              const Divider(height: 20),
              _InfoRow(
                icon: Icons.timer_outlined,
                label: 'Time left',
                value: offer.status == OfferStatus.upcoming
                    ? 'Starts ${Format.date(offer.startsAt)}'
                    : Format.countdown(offer.endsAt, now: now),
                valueColor: offer.status == OfferStatus.upcoming
                    ? AppTheme.info
                    : (offer.isExpiredAt(now) ? AppTheme.danger : AppTheme.accent),
              ),
              const Divider(height: 20),
              _InfoRow(
                icon: Icons.travel_explore_outlined,
                label: 'Discovered through',
                value: offer.discoverySources.isEmpty
                    ? Format.sourceName(offer.source.id)
                    : [
                        for (final source in offer.discoverySources)
                          Format.sourceName(source),
                      ].join(', '),
              ),
              if (offer.sourceUrl != null && offer.sourceUrl!.isNotEmpty) ...[
                const Divider(height: 20),
                _InfoRow(
                  icon: Icons.link_outlined,
                  label: 'Source',
                  value: offer.sourceUrl!,
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),
          _InfoCard(
            children: [
              _InfoRow(
                icon: Icons.verified_outlined,
                label: 'Verification',
                value: switch (offer.verification) {
                  VerificationStatus.verified =>
                    'Confirmed against ${Format.storeName(offer.store.id)} store data',
                  VerificationStatus.unverified =>
                    'Not confirmed against official store data',
                  VerificationStatus.failed =>
                    'Official store data marks this as not eligible',
                },
                valueColor: switch (offer.verification) {
                  VerificationStatus.verified => AppTheme.accent,
                  VerificationStatus.unverified => AppTheme.warning,
                  VerificationStatus.failed => AppTheme.danger,
                },
              ),
              if (offer.qualificationSummary.isNotEmpty) ...[
                const Divider(height: 20),
                _InfoRow(
                  icon: Icons.rule_outlined,
                  label: 'Qualification',
                  value: offer.qualificationSummary
                      .replaceAll('_', ' ')
                      .replaceAll(';', ' ·'),
                ),
              ],
              const Divider(height: 20),
              const _InfoRow(
                icon: Icons.info_outline,
                label: 'How claiming works',
                value:
                    'GameDrop never signs in or claims for you. Tap Claim, then add the game to your account on the official store.',
              ),
            ],
          ),
          if (offer.description != null && offer.description!.isNotEmpty) ...[
            const SizedBox(height: 12),
            _InfoCard(
              children: [
                Text(
                  offer.description!,
                  style: const TextStyle(
                    color: AppTheme.textSecondary,
                    fontSize: 13,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 20),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: AppTheme.accent,
              foregroundColor: const Color(0xFF0E1014),
              minimumSize: const Size.fromHeight(52),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
              textStyle: const TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w800,
              ),
            ),
            onPressed: offer.claimUrl.isEmpty
                ? null
                : () async {
                    final launcher = AppScope.of(context).launcher;
                    final ok = await launcher.open(offer.claimUrl);
                    if (!ok && context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Could not open the store page.'),
                        ),
                      );
                    }
                  },
            icon: const Icon(Icons.open_in_new, size: 19),
            label: Text('Claim on ${offer.store.label}'),
          ),
          const SizedBox(height: 8),
          const Center(
            child: Text(
              'Free-to-keep offers must be added to your account\nbefore they expire to keep the game permanently.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: AppTheme.textSecondary,
                fontSize: 11.5,
                height: 1.5,
              ),
            ),
          ),
          ],
        ),
      ),
    );
  }
}

class _InfoCard extends StatelessWidget {
  const _InfoCard({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: children,
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.icon,
    required this.label,
    required this.value,
    this.valueColor,
  });

  final IconData icon;
  final String label;
  final String value;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 17, color: AppTheme.textSecondary),
        const SizedBox(width: 10),
        SizedBox(
          width: 96,
          child: Text(
            label,
            style: const TextStyle(
              color: AppTheme.textSecondary,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: TextStyle(
              color: valueColor ?? AppTheme.textPrimary,
              fontSize: 12.5,
              height: 1.45,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}
