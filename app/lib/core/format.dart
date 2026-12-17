/// Date, countdown and relative-time formatting helpers.
///
/// Deliberately dependency-free (no intl) to keep the build small and
/// deterministic.
class Format {
  Format._();

  static const List<String> _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  /// "17 Dec 2026" (UTC).
  static String date(DateTime? time) {
    if (time == null) return 'Unknown';
    final t = time.toUtc();
    return '${t.day} ${_months[t.month - 1]} ${t.year}';
  }

  /// "17 Dec 2026, 18:30 UTC".
  static String dateTime(DateTime? time) {
    if (time == null) return 'Unknown';
    final t = time.toUtc();
    final hh = t.hour.toString().padLeft(2, '0');
    final mm = t.minute.toString().padLeft(2, '0');
    return '${date(t)}, $hh:$mm UTC';
  }

  /// Countdown text: "6d 4h left", "3h 12m left", "22m left", "Ended".
  static String countdown(DateTime? endsAt, {DateTime? now}) {
    if (endsAt == null) return 'End date unconfirmed';
    final reference = (now ?? DateTime.now().toUtc());
    final diff = endsAt.toUtc().difference(reference.toUtc());
    if (diff.isNegative) return 'Ended';
    final days = diff.inDays;
    final hours = diff.inHours % 24;
    final minutes = diff.inMinutes % 60;
    if (days > 0) return '${days}d ${hours}h left';
    if (hours > 0) return '${hours}h ${minutes}m left';
    if (minutes > 0) return '${minutes}m left';
    return 'Ending now';
  }

  /// "2 days ago", "5 minutes ago", "just now".
  static String relative(DateTime? time, {DateTime? now}) {
    if (time == null) return 'Unknown';
    final reference = (now ?? DateTime.now().toUtc());
    final diff = reference.toUtc().difference(time.toUtc());
    if (diff.inMinutes < 1) return 'just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes} minute${diff.inMinutes == 1 ? '' : 's'} ago';
    if (diff.inHours < 24) return '${diff.inHours} hour${diff.inHours == 1 ? '' : 's'} ago';
    if (diff.inDays < 30) return '${diff.inDays} day${diff.inDays == 1 ? '' : 's'} ago';
    return date(time);
  }

  static String storeName(String store) {
    switch (store) {
      case 'epic':
        return 'Epic Games Store';
      case 'steam':
        return 'Steam';
      case 'gog':
        return 'GOG';
      default:
        return store;
    }
  }
}
