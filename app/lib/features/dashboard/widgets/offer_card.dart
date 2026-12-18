import 'package:material_ui/material_ui.dart';

import '../../../core/app_theme.dart';
import '../../../core/format.dart';
import '../../../data/models/game_offer.dart';

/// Small pill: store name with accent dot.
class StoreBadge extends StatelessWidget {
  const StoreBadge({super.key, required this.store, this.compact = false});

  final GameStore store;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(
            color: switch (store) {
              GameStore.epic => AppTheme.info,
              GameStore.steam => AppTheme.accent,
              GameStore.gog => const Color(0xFFB686FF),
              GameStore.humble => const Color(0xFFCC2929),
              GameStore.fanatical => const Color(0xFFFFB100),
              GameStore.itch => const Color(0xFFFA5C5C),
              GameStore.indiegala => const Color(0xFF3E7BFA),
              GameStore.ubisoft => const Color(0xFF00BFFF),
              GameStore.ea => const Color(0xFFFF4747),
            },
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 6),
        Text(
          compact ? store.id.toUpperCase() : store.label,
          style: const TextStyle(
            color: AppTheme.textSecondary,
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.4,
          ),
        ),
      ],
    );
  }
}

/// Expiry/starting indicator. Never invents deadlines: unknown end dates
/// are displayed as such.
class CountdownChip extends StatelessWidget {
  const CountdownChip({super.key, required this.offer, required this.now});

  final GameOffer offer;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final String label;
    final Color color;
    if (offer.status == OfferStatus.upcoming) {
      label = 'Starts ${Format.date(offer.startsAt)}';
      color = AppTheme.info;
    } else if (offer.endsAt == null) {
      label = 'End date unconfirmed';
      color = AppTheme.textSecondary;
    } else if (offer.isExpiredAt(now)) {
      label = 'Ended';
      color = AppTheme.danger;
    } else {
      final left = offer.timeLeft(now) ?? Duration.zero;
      label = Format.countdown(offer.endsAt, now: now);
      color = left.inHours < 24 ? AppTheme.warning : AppTheme.accent;
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withAlpha(26),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withAlpha(90)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            offer.status == OfferStatus.upcoming
                ? Icons.schedule
                : Icons.timer_outlined,
            size: 13,
            color: color,
          ),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: color,
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.2,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Verification chip for details/history rows.
class VerificationChip extends StatelessWidget {
  const VerificationChip({super.key, required this.status, this.source = ''});

  final VerificationStatus status;
  final String source;

  @override
  Widget build(BuildContext context) {
    final (label, color, icon) = switch (status) {
      VerificationStatus.verified => (
          'Verified',
          AppTheme.accent,
          Icons.verified_outlined
        ),
      VerificationStatus.unverified => (
          'Unverified',
          AppTheme.warning,
          Icons.help_outline
        ),
      VerificationStatus.failed => (
          'Not eligible',
          AppTheme.danger,
          Icons.block_outlined
        ),
    };
    return Tooltip(
      message: source.isEmpty ? label : '$label — $source',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: color.withAlpha(26),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 13, color: color),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                color: color,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Cover art with graceful placeholder (no broken-image boxes).
class OfferCover extends StatelessWidget {
  const OfferCover({super.key, required this.offer, this.height = 120});

  final GameOffer offer;
  final double height;

  @override
  Widget build(BuildContext context) {
    final url = offer.coverUrl;
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(13)),
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: url == null || url.isEmpty
            ? _Placeholder(title: offer.title)
            : Image.network(
                url,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => _Placeholder(title: offer.title),
                loadingBuilder: (context, child, progress) {
                  if (progress == null) return child;
                  // Static placeholder (no animation) so the tree settles
                  // deterministically in tests and on slow connections.
                  return _Placeholder(title: offer.title);
                },
              ),
      ),
    );
  }
}

class _Placeholder extends StatelessWidget {
  const _Placeholder({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final trimmed = title.trim();
    final initial = trimmed.isEmpty ? '?' : trimmed.substring(0, 1).toUpperCase();
    return Container(
      color: AppTheme.cardHover,
      alignment: Alignment.center,
      child: Text(
        initial,
        style: const TextStyle(
          color: AppTheme.textSecondary,
          fontSize: 34,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}

/// Grid card used for active giveaways.
class OfferCard extends StatelessWidget {
  const OfferCard({
    super.key,
    required this.offer,
    required this.now,
    required this.onTap,
  });

  final GameOffer offer;
  final DateTime now;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            OfferCover(offer: offer, height: 104),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        StoreBadge(store: offer.store, compact: true),
                        const Spacer(),
                        if (offer.isVerified)
                          const Icon(Icons.verified_outlined,
                              size: 14, color: AppTheme.accent)
                        else
                          const Icon(Icons.help_outline,
                              size: 14, color: AppTheme.warning),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Expanded(
                      child: Text(
                        offer.title,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14,
                          height: 1.25,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    CountdownChip(offer: offer, now: now),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Compact row used for upcoming offers and history lists.
class OfferTile extends StatelessWidget {
  const OfferTile({
    super.key,
    required this.offer,
    required this.now,
    required this.onTap,
    this.trailing,
  });

  final GameOffer offer;
  final DateTime now;
  final VoidCallback onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(
                  width: 84,
                  height: 56,
                  child: offer.coverUrl == null
                      ? _Placeholder(title: offer.title)
                      : Image.network(
                          offer.coverUrl!,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) =>
                              _Placeholder(title: offer.title),
                        ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      offer.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        StoreBadge(store: offer.store, compact: true),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            offer.status == OfferStatus.upcoming
                                ? 'Starts ${Format.date(offer.startsAt)}'
                                : Format.countdown(offer.endsAt, now: now),
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: offer.isExpiredAt(now)
                                  ? AppTheme.danger
                                  : AppTheme.textSecondary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (trailing != null) ...[
                const SizedBox(width: 8),
                trailing!,
              ] else
                const Icon(Icons.chevron_right, color: AppTheme.textSecondary),
            ],
          ),
        ),
      ),
    );
  }
}
