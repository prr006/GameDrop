import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/game_offer.dart';

/// Local caching, notification history and user preferences
/// (backed by shared_preferences).
class LocalStore {
  LocalStore(this._prefs);

  final SharedPreferences _prefs;

  static const String _kOffers = 'gamedrop.offers.v1';
  static const String _kOffersAt = 'gamedrop.offers.at';
  static const String _kHistory = 'gamedrop.notification_history.v1';
  static const String _kSeen = 'gamedrop.seen_notifications.v1';
  static const String _kPrefs = 'gamedrop.store_prefs.v1';
  static const String _kEvents = 'gamedrop.notif_events.v1';
  static const String _kCategories = 'gamedrop.notif_categories.v1';
  static const String _kLastScan = 'gamedrop.last_scan.v1';
  static const String _kItadKey = 'gamedrop.itad_key.v1';

  static Future<LocalStore> load() async {
    return LocalStore(await SharedPreferences.getInstance());
  }

  // -- offer cache --------------------------------------------------

  Future<void> saveOffers(List<GameOffer> offers) async {
    final encoded = jsonEncode(offers.map((o) => o.toJson()).toList());
    await _prefs.setString(_kOffers, encoded);
    await _prefs.setString(_kOffersAt, DateTime.now().toUtc().toIso8601String());
  }

  List<GameOffer> loadOffers() {
    final raw = _prefs.getString(_kOffers);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .map((e) => GameOffer.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  DateTime? get offersCachedAt {
    final raw = _prefs.getString(_kOffersAt);
    return raw == null ? null : DateTime.tryParse(raw)?.toUtc();
  }

  // -- notification history ----------------------------------------

  Future<void> addNotification(NotificationEntry entry) async {
    final history = loadNotificationHistory();
    history.insert(0, entry);
    if (history.length > 200) history.removeRange(200, history.length);
    await _prefs.setString(
      _kHistory,
      jsonEncode(history.map((e) => e.toJson()).toList()),
    );
  }

  List<NotificationEntry> loadNotificationHistory() {
    final raw = _prefs.getString(_kHistory);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .map((e) => NotificationEntry.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> markNotificationOpened(String fingerprint) async {
    final history = loadNotificationHistory();
    final updated = history
        .map((e) => e.fingerprint == fingerprint ? e.copyWith(opened: true) : e)
        .toList();
    await _prefs.setString(
      _kHistory,
      jsonEncode(updated.map((e) => e.toJson()).toList()),
    );
  }

  // -- duplicate suppression ---------------------------------------

  bool wasNotificationSeen(String fingerprint) {
    if (fingerprint.isEmpty) return false;
    final seen = _prefs.getStringList(_kSeen) ?? [];
    return seen.contains(fingerprint);
  }

  Future<void> markNotificationSeen(String fingerprint) async {
    if (fingerprint.isEmpty) return;
    final seen = _prefs.getStringList(_kSeen) ?? [];
    if (!seen.contains(fingerprint)) {
      seen.insert(0, fingerprint);
      if (seen.length > 500) seen.removeRange(500, seen.length);
      await _prefs.setStringList(_kSeen, seen);
    }
  }

  // -- notification preferences by store ---------------------------

  bool isStoreEnabled(GameStore store) {
    final raw = _prefs.getString(_kPrefs);
    if (raw == null) return true; // default: all stores enabled
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return map[store.id] as bool? ?? true;
    } catch (_) {
      return true;
    }
  }

  Future<void> setStoreEnabled(GameStore store, bool enabled) async {
    final raw = _prefs.getString(_kPrefs);
    Map<String, dynamic> map = {};
    if (raw != null && raw.isNotEmpty) {
      try {
        map = jsonDecode(raw) as Map<String, dynamic>;
      } catch (_) {
        map = {};
      }
    }
    map[store.id] = enabled;
    await _prefs.setString(_kPrefs, jsonEncode(map));
  }

  // ---- notification events (per kind+offer de-duplication) ----------

  Set<String> loadNotifiedEvents() {
    final raw = _prefs.getStringList(_kEvents) ?? const [];
    return raw.toSet();
  }

  Future<void> markEventNotified(String eventKey) async {
    final all = loadNotifiedEvents()..add(eventKey);
    await _prefs.setStringList(_kEvents, all.toList());
  }

  // ---- notification category switches ------------------------------

  bool isCategoryEnabled(String category) {
    final map = _prefs.getStringList(_kCategories);
    if (map == null) return true; // default on
    return !map.contains('off:$category');
  }

  Future<void> setCategoryEnabled(String category, bool enabled) async {
    final off = (_prefs.getStringList(_kCategories) ?? const [])
        .where((e) => e != 'off:$category')
        .toList();
    if (!enabled) off.add('off:$category');
    await _prefs.setStringList(_kCategories, off);
  }

  // ---- scan bookkeeping ---------------------------------------------

  DateTime? get lastSuccessfulScan {
    final raw = _prefs.getString(_kLastScan);
    return raw == null ? null : DateTime.tryParse(raw)?.toUtc();
  }

  Future<void> markScanSucceeded(DateTime when) async {
    await _prefs.setString(_kLastScan, when.toUtc().toIso8601String());
  }

  // ---- optional IsThereAnyDeal API key ------------------------------

  String get itadApiKey => _prefs.getString(_kItadKey) ?? '';

  Future<void> setItadApiKey(String key) async {
    await _prefs.setString(_kItadKey, key.trim());
  }
}
