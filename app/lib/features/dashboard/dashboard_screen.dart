import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/app_theme.dart';
import '../../core/format.dart';
import '../../data/models/game_offer.dart';
import '../../data/offer_repository.dart';
import '../app_scope.dart';
import '../details/game_details_screen.dart';
import 'widgets/offer_card.dart';

/// Home dashboard: active giveaways, newly discovered, upcoming offers,
/// store filters, search and live countdowns.
class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  final TextEditingController _search = TextEditingController();
  GameStore? _storeFilter;
  String? _sourceFilter; // null = all sources
  Timer? _ticker;
  DateTime _now = AppClock.now();
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() => _now = AppClock.now());
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    final repo = AppScope.of(context).repository;
    final result = await repo.refresh();
    if (!mounted) return;
    setState(() => _refreshing = false);
    if (result.offers.isEmpty && result.errors.isNotEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result.anySourceOk
                ? 'Stores answered, but no qualifying giveaways right now.'
                : 'No data source reachable — tap retry or check your connection.',
          ),
          duration: const Duration(seconds: 4),
        ),
      );
    }
  }

  List<GameOffer> get _filtered {
    final repo = AppScope.of(context).repository;
    final query = _search.text.trim().toLowerCase();
    return repo.offers.where((offer) {
      if (_storeFilter != null && offer.store != _storeFilter) return false;
      if (_sourceFilter != null && !_matchesSource(offer, _sourceFilter!)) {
        return false;
      }
      if (query.isNotEmpty && !offer.title.toLowerCase().contains(query)) {
        return false;
      }
      return true;
    }).toList();
  }

  static bool _matchesSource(GameOffer offer, String source) {
    if (source == 'direct') {
      return const ['epic', 'steam', 'gog'].contains(offer.source.id) ||
          offer.discoverySources.any(const ['epic', 'steam', 'gog'].contains);
    }
    return offer.source.id == source ||
        offer.discoverySources.contains(source);
  }

  void _openDetails(GameOffer offer) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => GameDetailsScreen(offer: offer),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final repo = AppScope.of(context).repository;
    final offers = _filtered;
    final active = offers
        .where((o) =>
            o.status == OfferStatus.active &&
            (o.endsAt == null || !o.isExpiredAt(_now)))
        .toList();
    final upcoming =
        offers.where((o) => o.status == OfferStatus.upcoming).toList();
    final recent = List<GameOffer>.from(offers)
      ..sort((a, b) => b.discoveredAt.compareTo(a.discoveredAt));
    final recentNew = recent.take(6).toList();
    final recentlyExpired = offers
        .where((o) =>
            o.status == OfferStatus.expired &&
            o.endsAt != null &&
            o.endsAt!.isAfter(_now.subtract(const Duration(days: 7))))
        .toList()
      ..sort((a, b) => (b.endsAt ?? _now).compareTo(a.endsAt ?? _now));

    return Scaffold(
      body: SafeArea(
        child: RefreshIndicator(
          color: AppTheme.accent,
          onRefresh: _refresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              _Header(
                repo: repo,
                now: _now,
                refreshing: _refreshing,
                onRefresh: _refresh,
              ),
              if (repo.lastErrors.isNotEmpty && offers.isNotEmpty) ...[
                const SizedBox(height: 12),
                _SourceErrorBanner(errors: repo.lastErrors, onRetry: _refresh),
              ],
              const SizedBox(height: 14),
              _SearchField(controller: _search, onChanged: (_) => setState(() {})),
              const SizedBox(height: 14),
              _StoreFilterBar(
                selected: _storeFilter,
                onSelected: (store) =>
                    setState(() => _storeFilter = store),
              ),
              const SizedBox(height: 10),
              _SourceFilterBar(
                selected: _sourceFilter,
                onSelected: (source) =>
                    setState(() => _sourceFilter = source),
              ),
              const SizedBox(height: 10),
              if (offers.isEmpty)
                _EmptyState(
                  refreshing: _refreshing,
                  errors: repo.lastErrors,
                  filtered: _search.text.trim().isNotEmpty ||
                      _storeFilter != null ||
                      _sourceFilter != null,
                  onRetry: _refresh,
                )
              else ...[
                if (active.isNotEmpty) ...[
                  _SectionHeader(
                    title: 'Active giveaways',
                    subtitle: '${active.length} free to keep right now',
                  ),
                  const SizedBox(height: 12),
                  GridView.count(
                    crossAxisCount: 2,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    mainAxisSpacing: 12,
                    crossAxisSpacing: 12,
                    childAspectRatio: 0.66,
                    children: [
                      for (final offer in active)
                        OfferCard(
                          offer: offer,
                          now: _now,
                          onTap: () => _openDetails(offer),
                        ),
                    ],
                  ),
                  const SizedBox(height: 24),
                ],
                if (recentNew.isNotEmpty) ...[
                  const _SectionHeader(
                    title: 'New giveaways',
                    subtitle: 'Freshly discovered giveaways and announcements',
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 158,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: recentNew.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 12),
                      itemBuilder: (context, index) {
                        final offer = recentNew[index];
                        return SizedBox(
                          width: 168,
                          child: Card(
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: () => _openDetails(offer),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  OfferCover(offer: offer, height: 92),
                                  Padding(
                                    padding: const EdgeInsets.all(10),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          offer.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                        const SizedBox(height: 6),
                                        StoreBadge(
                                            store: offer.store, compact: true),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 24),
                ],
                if (upcoming.isNotEmpty) ...[
                  _SectionHeader(
                    title: 'Upcoming offers',
                    subtitle: 'Scheduled free-to-keep promotions',
                  ),
                  const SizedBox(height: 12),
                  for (final offer in upcoming)
                    OfferTile(
                      offer: offer,
                      now: _now,
                      onTap: () => _openDetails(offer),
                    ),
                  const SizedBox(height: 24),
                ],
                if (recentlyExpired.isNotEmpty) ...[
                  _SectionHeader(
                    title: 'Recently expired',
                    subtitle: 'Offers that just left the store',
                  ),
                  const SizedBox(height: 12),
                  for (final offer in recentlyExpired.take(6))
                    OfferTile(
                      offer: offer,
                      now: _now,
                      onTap: () => _openDetails(offer),
                    ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.repo,
    required this.now,
    required this.refreshing,
    required this.onRefresh,
  });

  final OfferRepository repo;
  final DateTime now;
  final bool refreshing;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: AppTheme.accentDim,
            borderRadius: BorderRadius.circular(11),
          ),
          child: const Icon(Icons.videogame_asset_rounded,
              color: AppTheme.accent, size: 22),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'GameDrop',
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.2,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '${repo.sourceLabel} · ${repo.lastRefresh == null ? 'not yet refreshed' : 'updated ${Format.relative(repo.lastRefresh, now: now)}'}',
                style: const TextStyle(
                  color: AppTheme.textSecondary,
                  fontSize: 11.5,
                ),
              ),
              Text(
                repo.lastSuccessfulScan == null
                    ? 'No successful scan yet'
                    : 'Last successful scan: ${Format.relative(repo.lastSuccessfulScan, now: now)}',
                style: const TextStyle(
                  color: AppTheme.textSecondary,
                  fontSize: 11.5,
                ),
              ),
            ],
          ),
        ),
        if (repo.fromCache && repo.offers.isEmpty)
          const SizedBox.shrink()
        else if (repo.fromCache)
          const Tooltip(
            message: 'Showing cached data',
            child: Icon(Icons.cloud_off_outlined,
                color: AppTheme.textSecondary, size: 20),
          )
        else
          const Tooltip(
            message: 'Live data',
            child: Icon(Icons.cloud_done_outlined,
                color: AppTheme.accent, size: 20),
          ),
        const SizedBox(width: 4),
        // Manual refresh: always available, no gesture required.
        refreshing
            ? const Padding(
                padding: EdgeInsets.all(10),
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            : IconButton(
                tooltip: 'Refresh giveaways',
                onPressed: onRefresh,
                icon: const Icon(Icons.refresh_rounded),
                color: AppTheme.accent,
              ),
      ],
    );
  }
}

/// Shown when the feed has content but one or more sources failed on the
/// last scan — names the stores and offers a one-tap retry.
class _SourceErrorBanner extends StatelessWidget {
  const _SourceErrorBanner({required this.errors, required this.onRetry});

  final List<String> errors;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    final shown = errors.take(2).toList();
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 6),
      decoration: BoxDecoration(
        color: AppTheme.accentDim,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.warning_amber_rounded,
              size: 18, color: AppTheme.accent),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final line in shown)
                  Text(
                    line,
                    style: const TextStyle(
                        fontSize: 11.5, height: 1.4),
                  ),
                if (errors.length > shown.length)
                  Text(
                    '+${errors.length - shown.length} more source issue(s)',
                    style: const TextStyle(
                        fontSize: 11.5, color: AppTheme.textSecondary),
                  ),
              ],
            ),
          ),
          TextButton(onPressed: onRetry, child: const Text('Retry')),
        ],
      ),
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({required this.controller, required this.onChanged});

  final TextEditingController controller;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      onChanged: onChanged,
      style: const TextStyle(color: AppTheme.textPrimary, fontSize: 14),
      cursorColor: AppTheme.accent,
      decoration: AppTheme.inputDecoration(
        hint: 'Search games…',
        prefixIcon: const Icon(Icons.search, size: 20),
      ),
    );
  }
}

class _StoreFilterBar extends StatelessWidget {
  const _StoreFilterBar({required this.selected, required this.onSelected});

  final GameStore? selected;
  final ValueChanged<GameStore?> onSelected;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 36,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          _chip('All stores', selected == null, () => onSelected(null)),
          const SizedBox(width: 8),
          for (final store in GameStore.values) ...[
            _chip(store.label, selected == store, () => onSelected(store)),
            const SizedBox(width: 8),
          ],
        ],
      ),
    );
  }

  Widget _chip(String label, bool isSelected, VoidCallback onTap) {
    return FilterChip(
      label: Text(
        label,
        style: TextStyle(
          color: isSelected ? AppTheme.accent : AppTheme.textSecondary,
          fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
        ),
      ),
      selected: isSelected,
      onSelected: (_) => onTap(),
      selectedColor: AppTheme.accentDim,
      backgroundColor: AppTheme.card,
      side: BorderSide(
        color: isSelected ? AppTheme.accent : AppTheme.outline,
      ),
      showCheckmark: false,
      visualDensity: VisualDensity.compact,
    );
  }
}

class _SourceFilterBar extends StatelessWidget {
  const _SourceFilterBar({required this.selected, required this.onSelected});

  final String? selected;
  final ValueChanged<String?> onSelected;

  static const _sources = <(String, String)>[
    ('All sources', ''),
    ('Direct stores', 'direct'),
    ('IsThereAnyDeal', 'isthereanydeal'),
    ('Store news', 'store-news-rss'),
    ('Cloud', 'cloud'),
  ];

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 36,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          for (final (label, id) in _sources) ...[
            _chip(
              label,
              selected == (id.isEmpty ? null : id),
              () => onSelected(id.isEmpty ? null : id),
            ),
            const SizedBox(width: 8),
          ],
        ],
      ),
    );
  }

  Widget _chip(String label, bool isSelected, VoidCallback onTap) {
    return FilterChip(
      label: Text(
        label,
        style: TextStyle(
          color: isSelected ? AppTheme.accent : AppTheme.textSecondary,
          fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
        ),
      ),
      selected: isSelected,
      onSelected: (_) => onTap(),
      selectedColor: AppTheme.accentDim,
      backgroundColor: AppTheme.card,
      side: BorderSide(
        color: isSelected ? AppTheme.accent : AppTheme.outline,
      ),
      showCheckmark: false,
      visualDensity: VisualDensity.compact,
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, this.subtitle});

  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.2,
          ),
        ),
        if (subtitle != null) ...[
          const SizedBox(height: 3),
          Text(
            subtitle!,
            style: const TextStyle(
              color: AppTheme.textSecondary,
              fontSize: 12,
            ),
          ),
        ],
      ],
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.refreshing,
    required this.errors,
    required this.filtered,
    required this.onRetry,
  });

  final bool refreshing;
  final List<String> errors;
  final bool filtered;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    final hasErrors = errors.isNotEmpty;
    final String title;
    final String detail;
    if (refreshing) {
      title = 'Scanning stores for free games…';
      detail = 'GameDrop only lists full games that can be permanently\n'
          'added to your account for free.';
    } else if (filtered) {
      title = 'No matching giveaways';
      detail = 'Try a different search or store filter.';
    } else if (hasErrors) {
      title = 'Stores could not be reached';
      detail = 'Cached offers (if any) are still shown above.\n'
          'Check your connection and tap Retry.';
    } else {
      title = 'No qualifying giveaways right now';
      detail = 'The stores were checked successfully — free-to-keep\n'
          'deals will appear here as soon as they are found.';
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 64),
      child: Column(
        children: [
          Icon(
            hasErrors
                ? Icons.cloud_off_outlined
                : filtered
                    ? Icons.search_off_outlined
                    : Icons.sports_esports_outlined,
            size: 56,
            color: AppTheme.textSecondary,
          ),
          const SizedBox(height: 16),
          Text(
            title,
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            detail,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: AppTheme.textSecondary,
              fontSize: 12.5,
              height: 1.5,
            ),
          ),
          if (hasErrors) ...[
            const SizedBox(height: 12),
            for (final line in errors.take(3))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(
                  line,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      color: AppTheme.textSecondary, fontSize: 11.5),
                ),
              ),
          ],
          const SizedBox(height: 18),
          OutlinedButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh, size: 18),
            label: const Text('Retry'),
          ),
        ],
      ),
    );
  }
}
