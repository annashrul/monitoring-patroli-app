import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Konfigurasi Supabase (stabil, jarang berubah).
const String _supabaseUrl = 'https://dccqzrilkqkkryfyjqmd.supabase.co';
const String _supabaseAnonKey =
    'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImRjY3F6cmlsa3Fra3J5ZnlqcW1kIiwicm9sZSI6ImFub24iLCJpYXQiOjE3ODQ4NTc5NDcsImV4cCI6MjEwMDQzMzk0N30.TxBleQCAAaxENJYFgaRGTQKyRDelgYQmIRP-uUVwW5U';

/// Fallback base URL jika gagal mengambil dari database.
const String _fallbackBaseUrl =
    'https://monitoring-patroli-backend.onrender.com';

/// Konfigurasi MQTT (HiveMQ Cloud) — untuk live tracking lokasi satpam.
const String mqttHost = 'b1d6e3472357440fbe31591a8c65ccf7.s1.eu.hivemq.cloud';
const int mqttPort = 8883;
const String mqttUsername = 'tsp';
const String mqttPassword = 'Acuy040697!@';
const String mqttTopicPrefix = 'patroli/satpam';

/// Key untuk SharedPreferences.
const String _prefKeyApiBaseUrl = 'remote_api_base_url';

/// Singleton pengelola konfigurasi remote.
///
/// Alur:
/// 1. Saat app start, panggil [RemoteConfig.init] untuk mengambil
///    `api_base_url` dari tabel `app_config` di Supabase.
/// 2. Nilai disimpan di SharedPreferences agar app tetap bisa jalan
///    meskipun offline (pakai cache terakhir).
/// 3. Jika fetch gagal DAN tidak ada cache, pakai [_fallbackBaseUrl].
class RemoteConfig {
  RemoteConfig._();

  static final RemoteConfig instance = RemoteConfig._();

  String _apiBaseUrl = _fallbackBaseUrl;

  /// Base URL API yang aktif (tanpa trailing slash).
  String get apiBaseUrl => _apiBaseUrl;

  /// Inisialisasi: ambil config dari Supabase, cache di SharedPreferences.
  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();

    // Coba ambil dari Supabase REST API (tabel app_config).
    try {
      final dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 5),
          receiveTimeout: const Duration(seconds: 5),
        ),
      );

      final response = await dio.get(
        '$_supabaseUrl/rest/v1/app_config',
        queryParameters: {'key': 'eq.api_base_url', 'select': 'value'},
        options: Options(
          headers: {
            'apikey': _supabaseAnonKey,
            'Authorization': 'Bearer $_supabaseAnonKey',
          },
        ),
      );

      if (response.statusCode == 200) {
        final list = response.data as List<dynamic>?;
        if (list != null && list.isNotEmpty) {
          final value = (list[0] as Map<String, dynamic>)['value']?.toString();
          if (value != null && value.isNotEmpty) {
            _apiBaseUrl = value.endsWith('/')
                ? value.substring(0, value.length - 1)
                : value;
            await prefs.setString(_prefKeyApiBaseUrl, _apiBaseUrl);
            return;
          }
        }
      }
    } catch (_) {
      // Gagal fetch — lanjut pakai cache atau fallback.
    }

    // Fallback: pakai cache dari SharedPreferences.
    final cached = prefs.getString(_prefKeyApiBaseUrl);
    if (cached != null && cached.isNotEmpty) {
      _apiBaseUrl = cached;
    }
    // Jika tidak ada cache juga, _apiBaseUrl tetap = _fallbackBaseUrl.
  }
}

/// Getter global agar kode lama tetap bisa pakai `apiBaseUrl`.
String get apiBaseUrl => RemoteConfig.instance.apiBaseUrl;
