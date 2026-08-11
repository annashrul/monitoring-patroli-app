import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';
import '../models.dart';

/// Service REST API (singleton) sesuai CONTRACT.md.
class ApiService {
  ApiService._internal();

  static final ApiService instance = ApiService._internal();

  Dio? _dio;

  static const String _keyToken = 'auth_token';
  static const String _keyUser = 'auth_user';
  static const String _keyDeviceId = 'device_id';

  /// Mendapatkan instance Dio dengan baseUrl terbaru dari RemoteConfig.
  Dio get dio {
    final currentBase = '${RemoteConfig.instance.apiBaseUrl}/api';
    if (_dio == null || _dio!.options.baseUrl != currentBase) {
      _dio = Dio(
        BaseOptions(
          baseUrl: currentBase,
          connectTimeout: const Duration(seconds: 10),
          receiveTimeout: const Duration(seconds: 15),
          headers: {'Content-Type': 'application/json'},
        ),
      );

      // Semua request (selain login) membawa Authorization: Bearer <jwt>.
      _dio!.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) async {
            final token = await getToken();
            if (token != null && token.isNotEmpty) {
              options.headers['Authorization'] = 'Bearer $token';
            }
            handler.next(options);
          },
        ),
      );
    }
    return _dio!;
  }

  // ---------------------------------------------------------------------------
  // Penyimpanan sesi lokal
  // ---------------------------------------------------------------------------

  Future<String?> getToken() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keyToken);
  }

  Future<User?> getSavedUser() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_keyUser);
    if (raw == null) return null;
    try {
      return User.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  Future<void> saveSession(String token, User user) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyToken, token);
    await prefs.setString(_keyUser, jsonEncode(user.toJson()));
  }

  Future<void> clearSession() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_keyToken);
    await prefs.remove(_keyUser);
  }

  // ---------------------------------------------------------------------------
  // Endpoint
  // ---------------------------------------------------------------------------

  Future<String> _getDeviceId() async {
    final prefs = await SharedPreferences.getInstance();
    String? id = prefs.getString(_keyDeviceId);
    if (id == null || id.isEmpty) {
      id = '${DateTime.now().millisecondsSinceEpoch}_${(DateTime.now().microsecondsSinceEpoch % 100000)}';
      await prefs.setString(_keyDeviceId, id);
    }
    return id;
  }

  /// POST /api/auth/login → { token, user }
  Future<User> login(String username, String password) async {
    try {
      final deviceId = await _getDeviceId();
      final res = await dio.post(
        '/auth/login',
        data: {'username': username, 'password': password, 'device_id': deviceId},
      );
      final data = res.data['data'] as Map<String, dynamic>;
      final token = data['token']?.toString() ?? '';
      final user = User.fromJson(data['user'] as Map<String, dynamic>);
      await saveSession(token, user);
      return user;
    } on DioException catch (e) {
      throw Exception(_extractMessage(e, fallback: 'Login gagal'));
    }
  }

  /// GET /api/auth/me → data user terbaru (warna, site)
  Future<User> getMe() async {
    try {
      final res = await dio.get('/auth/me');
      final data = res.data['data'] as Map<String, dynamic>;
      return User.fromJson(data);
    } on DioException catch (e) {
      throw Exception(_extractMessage(e, fallback: 'Gagal memuat data user'));
    }
  }

  /// GET /api/sites
  Future<List<Site>> getSites() async {
    try {
      final res = await dio.get('/sites');
      final list = (res.data['data'] as List<dynamic>?) ?? const [];
      return list.map((e) => Site.fromJson(e as Map<String, dynamic>)).toList();
    } on DioException catch (e) {
      throw Exception(_extractMessage(e, fallback: 'Gagal memuat data site'));
    }
  }

  /// GET /api/sites/:siteId/posts
  Future<List<Post>> getPosts(String siteId) async {
    try {
      final res = await dio.get('/sites/$siteId/posts');
      final list = (res.data['data'] as List<dynamic>?) ?? const [];
      return list.map((e) => Post.fromJson(e as Map<String, dynamic>)).toList();
    } on DioException catch (e) {
      throw Exception(_extractMessage(e, fallback: 'Gagal memuat data pos'));
    }
  }

  /// GET /api/shifts/current → { shift, period }
  Future<CurrentShift> getCurrentShift() async {
    try {
      final res = await dio.get('/shifts/current');
      return CurrentShift.fromJson(res.data['data'] as Map<String, dynamic>);
    } on DioException catch (e) {
      throw Exception(_extractMessage(e, fallback: 'Gagal memuat shift aktif'));
    }
  }

  /// POST /api/scan  body { qr_token, latitude, longitude }
  Future<ScanResult> scan(String qrToken, double lat, double lng) async {
    try {
      final res = await dio.post(
        '/scan',
        data: {'qr_token': qrToken, 'latitude': lat, 'longitude': lng},
      );
      return ScanResult.fromJson(res.data['data'] as Map<String, dynamic>);
    } on DioException catch (e) {
      throw Exception(_extractMessage(e, fallback: 'Scan gagal'));
    }
  }

  /// POST /api/upload/foto — unggah foto bukti (multipart), return URL publik.
  Future<String> uploadFoto(String filePath) async {
    try {
      final form = FormData.fromMap({
        'foto': await MultipartFile.fromFile(filePath),
      });
      final res = await dio.post(
        '/upload/foto',
        data: form,
        options: Options(contentType: 'multipart/form-data'),
      );
      return res.data['data']?['url']?.toString() ?? '';
    } on DioException catch (e) {
      throw Exception(_extractMessage(e, fallback: 'Gagal mengunggah foto'));
    }
  }

  /// PUT /api/scan-logs/:id/report — kirim laporan patroli untuk satu scan.
  Future<void> submitReport({
    required String scanLogId,
    required String kondisi,
    required List<Map<String, dynamic>> checklist,
    String? catatan,
    String? fotoUrl,
  }) async {
    try {
      await dio.put(
        '/scan-logs/$scanLogId/report',
        data: {
          'kondisi': kondisi,
          'checklist': checklist,
          'catatan': catatan,
          'foto_url': fotoUrl,
        },
      );
    } on DioException catch (e) {
      throw Exception(_extractMessage(e, fallback: 'Gagal menyimpan laporan'));
    }
  }

  // ---------------------------------------------------------------------------
  // Util
  // ---------------------------------------------------------------------------

  /// Ambil pesan error dari response server ({ "message": "..." }).
  String _extractMessage(DioException e, {required String fallback}) {
    final data = e.response?.data;
    if (data is Map<String, dynamic> && data['message'] != null) {
      return data['message'].toString();
    }
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return 'Koneksi ke server timeout. Coba lagi.';
      case DioExceptionType.connectionError:
        return 'Tidak dapat terhubung ke server. '
            'Periksa alamat server & koneksi jaringan.';
      default:
        return fallback;
    }
  }
}
