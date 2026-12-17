import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/game_offer.dart';

/// Reads the GameDrop cloud feed from Supabase (PostgREST).
class SupabaseOfferApi {
  SupabaseOfferApi({
    required this.baseUrl,
    required this.anonKey,
    http.Client? client,
  }) : _client = client ?? http.Client();

  final String baseUrl;
  final String anonKey;
  final http.Client _client;

  /// Fetches verified/upcoming offers exposed by the `active_offers` view.
  Future<List<GameOffer>> fetchOffers() async {
    final uri = Uri.parse(
      '${baseUrl.replaceAll(RegExp(r'/+$'), '')}/rest/v1/active_offers?select=*&limit=200',
    );
    final response = await _client.get(
      uri,
      headers: {
        'apikey': anonKey,
        'Authorization': 'Bearer $anonKey',
        'Accept': 'application/json',
      },
    ).timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      throw Exception('Supabase feed returned HTTP ${response.statusCode}');
    }
    final list = jsonDecode(response.body) as List<dynamic>;
    return list
        .map((e) => GameOffer.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Registers this device for push notifications (best-effort).
  Future<void> registerDevice(String fcmToken) async {
    if (fcmToken.isEmpty) return;
    final uri = Uri.parse(
      '${baseUrl.replaceAll(RegExp(r'/+$'), '')}/rest/v1/devices?on_conflict=fcm_token',
    );
    await _client.post(
      uri,
      headers: {
        'apikey': anonKey,
        'Authorization': 'Bearer $anonKey',
        'Content-Type': 'application/json',
        'Prefer': 'resolution=merge-duplicates,return=minimal',
      },
      body: jsonEncode({
        'fcm_token': fcmToken,
        'platform': 'android',
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }),
    ).timeout(const Duration(seconds: 20));
  }
}
