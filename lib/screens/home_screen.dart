import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../models.dart';
import '../services/api_service.dart';
import '../services/mqtt_service.dart';
import '../services/socket_service.dart';
import '../theme.dart';
import 'login_screen.dart';
import 'scanner_screen.dart';
import 'temuan_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final ApiService _api = ApiService.instance;
  final SocketService _socket = SocketService.instance;
  final MapController _mapController = MapController();

  final List<StreamSubscription<Map<String, dynamic>>> _subs = [];

  // Lokasi satpam saat ini (titik biru di peta)
  Position? _myPosition;
  // Posisi stabil terakhir — untuk menahan jitter GPS saat diam (meter).
  Position? _lastStablePosition;
  StreamSubscription<Position>? _positionSub;

  List<Site> _sites = [];
  Site? _selectedSite;
  List<Post> _posts = [];
  User? _user;
  Map<String, dynamic> _statusLabels = {};

  bool _loadingInitial = true;
  bool _refreshing = false;
  bool _mapReady = false;
  String? _errorMessage;
  int _colorVersion = 0;
  final Map<String, Map<String, dynamic>> _otherSatpams = {};

  int get _scannedCount => _posts.where((p) => p.currentStatus != 'red').length;

  Timer? _statusTimer;

  @override
  void initState() {
    super.initState();
    _init();
    _statusTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _statusTimer?.cancel();
    _positionSub?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    MqttService.instance.disconnect();
    _socket.disconnect();
    super.dispose();
  }

  Future<void> _init() async {
    _user = await _api.getSavedUser();
    _api.getStatusLabels().then((labels) {
      if (mounted) setState(() => _statusLabels = labels);
    });
    await _loadInitial();
    // Mulai pelacakan lokasi satpam (tidak perlu ditunggu).
    _startLocationTracking();

    // Koneksi socket realtime (setelah token dipastikan ada).
    final token = await _api.getToken();
    if (token != null) {
      _socket.connect(token);
    }

    // Koneksi MQTT untuk live tracking lokasi satpam.
    final userId = _user?.id;
    if (userId != null && userId.isNotEmpty) {
      MqttService.instance.connect(userId);
    }

    // Laporan terkirim (dari device manapun) → ubah pin jadi HIJAU tanpa refetch.
    _subs.add(
      _socket.onPostReported.listen((payload) {
        final postId = payload['post_id']?.toString();
        if (postId == null) return;
        final scannedBy = payload['scanned_by'];
        setState(() {
          for (final post in _posts) {
            if (post.id == postId) {
              post.status = 'green';
              post.lastScan = LastScan(
                scannedAt: payload['scanned_at'] != null
                    ? DateTime.tryParse(payload['scanned_at'].toString())
                    : DateTime.now(),
                scannedByName: scannedBy is Map
                    ? scannedBy['name']?.toString() ?? ''
                    : '',
              );
            }
          }
        });
      }),
    );

    // Perubahan data posts/site → refetch posts site terkait.
    _subs.add(
      _socket.onPostsChanged.listen((payload) {
        final siteId = payload['site_id']?.toString();
        if (siteId != null && siteId == _selectedSite?.id) {
          _refreshPosts();
        }
      }),
    );

    // Admin melepas sesi → auto logout
    _subs.add(
      _socket.onSessionReleased.listen((_) {
        _logout();
      }),
    );

    // Site berubah → refresh daftar site
    _subs.add(
      _socket.onSitesChanged.listen((_) {
        _refreshSites();
      }),
    );

    // Admin ubah data user (warna, site) → update lokal
    _subs.add(
      _socket.onUserUpdated.listen((data) {
        debugPrint('🔴 user:updated received: $data');
        final newColor = data['color']?.toString();
        if (newColor != null && _user != null) {
          setState(() {
            _user = User(
              id: _user!.id,
              username: _user!.username,
              name: _user!.name,
              role: _user!.role,
              color: newColor,
            );
          });
          debugPrint('🔴 User color updated to: $newColor');
          _colorVersion++;
        }
      }),
    );

    // Satpam lain di site yang sama — muncul di map
    _subs.add(
      _socket.onOtherSatpamLocation.listen((data) {
        final id = data['id']?.toString();
        if (id != null && id != _user?.id) {
          setState(() {
            _otherSatpams[id] = data;
          });
        }
      }),
    );
    _subs.add(
      _socket.onOtherSatpamOffline.listen((data) {
        final id = data['id']?.toString();
        if (id != null) {
          setState(() {
            _otherSatpams.remove(id);
          });
        }
      }),
    );
  }

  Future<void> _loadInitial() async {
    setState(() {
      _loadingInitial = true;
      _errorMessage = null;
    });
    try {
      final results = await Future.wait([_api.getSites()]);
      final sites = results[0] as List<Site>;

      List<Post> posts = [];
      Site? selected;
      if (sites.isNotEmpty) {
        selected = sites.first;
        posts = await _api.getPosts(selected.id);
      }

      if (!mounted) return;
      setState(() {
        _sites = sites;
        _selectedSite = selected;
        _posts = posts;
        _loadingInitial = false;
      });
      _fitCameraToSite();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = e.toString().replaceFirst('Exception: ', '');
        _loadingInitial = false;
      });
    }
  }

  Future<void> _refreshPosts() async {
    final site = _selectedSite;
    if (site == null) return;
    setState(() => _refreshing = true);
    try {
      final posts = await _api.getPosts(site.id);
      if (!mounted) return;
      setState(() => _posts = posts);
    } catch (e) {
      if (!mounted) return;
      _showSnack(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _refreshSites() async {
    try {
      final sites = await _api.getSites();
      if (!mounted) return;
      final currentId = _selectedSite?.id;
      final stillExists = sites.any((s) => s.id == currentId);
      setState(() {
        _sites = sites;
        if (!stillExists) {
          _selectedSite = sites.isNotEmpty ? sites.first : null;
          _posts = [];
        }
      });
      if (_selectedSite != null && _posts.isEmpty) {
        _refreshPosts();
      }
    } catch (_) {}
  }

  Future<void> _refreshAll() async {
    setState(() => _refreshing = true);
    try {
      final results = await Future.wait([
        _api.getMe(),
        if (_selectedSite != null) _api.getPosts(_selectedSite!.id),
      ]);
      final user = results[0] as User;
      final posts = results.length > 1 ? results[1] as List<Post> : _posts;
      if (!mounted) return;
      setState(() {
        _user = user;
        _posts = posts;
      });
    } catch (e) {
      if (!mounted) return;
      _showSnack(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _onSiteChanged(Site? site) async {
    if (site == null || site.id == _selectedSite?.id) return;
    setState(() {
      _selectedSite = site;
      _posts = [];
      _refreshing = true;
    });
    try {
      final posts = await _api.getPosts(site.id);
      if (!mounted) return;
      setState(() => _posts = posts);
      _fitCameraToSite();
    } catch (e) {
      if (!mounted) return;
      _showSnack(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  /// Lacak lokasi satpam secara realtime agar terlihat di peta
  /// apakah sudah berada di dalam radius pos atau belum.
  Future<void> _startLocationTracking() async {
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        if (mounted) {
          _showSnack('GPS tidak aktif. Titik lokasi Anda tidak ditampilkan.');
        }
        return;
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        if (mounted) {
          _showSnack(
            'Izin lokasi ditolak. Titik lokasi Anda tidak ditampilkan.',
          );
        }
        return;
      }

      // Posisi awal cepat dari cache, agar titik langsung muncul.
      final last = await Geolocator.getLastKnownPosition();
      if (last != null && mounted) {
        _lastStablePosition = last;
        setState(() => _myPosition = last);
      }

      // Stream posisi realtime. `forceLocationManager` memaksa geolocator
      // memakai LocationManager Android, bukan FusedLocationProvider yang
      // menerapkan batching update (bisa delay ~1 menit saat masuk/keluar radius).
      // `foregroundNotificationConfig` membuat lokasi tetap jalan di latar
      // belakang (layar mati / app diminimize) lewat foreground service.
      _positionSub =
          Geolocator.getPositionStream(
            locationSettings: AndroidSettings(
              accuracy: LocationAccuracy.best,
              distanceFilter: 0,
              intervalDuration: const Duration(seconds: 1),
              forceLocationManager: true,
              foregroundNotificationConfig: const ForegroundNotificationConfig(
                notificationTitle: 'Patroli aktif',
                notificationText: 'Lokasi Anda sedang dipantau untuk patroli',
                notificationChannelName: 'Pelacakan Lokasi Patroli',
                notificationIcon: AndroidResource(
                  name: 'ic_stat_location',
                  defType: 'drawable',
                ),
                enableWakeLock: true,
                setOngoing: true,
              ),
            ),
          ).listen((pos) {
            if (!mounted) return;

            // Tahan jitter GPS: abaikan jika berpindah < 5 m dari posisi stabil.
            final stable = _lastStablePosition;
            if (stable != null) {
              final d = _distanceMeters(
                LatLng(stable.latitude, stable.longitude),
                LatLng(pos.latitude, pos.longitude),
              );
              if (d < 5.0) return;
            }
            _lastStablePosition = pos;

            setState(() => _myPosition = pos);
            try {
              MqttService.instance.publishLocation(
                pos.latitude,
                pos.longitude,
                _user?.name ?? 'Satpam',
                _user?.color ?? '#3B82F6',
                accuracy: pos.accuracy,
              );
            } catch (e) {
              debugPrint('publish location error: $e');
            }
          }, onError: (_) {});
    } catch (_) {
      // GPS tidak tersedia: aplikasi tetap jalan tanpa titik lokasi.
    }
  }

  /// Jarak dua titik dalam meter (haversine), konsisten dengan backend.
  double _distanceMeters(LatLng a, LatLng b) {
    const r = 6371000.0;
    double toRad(double d) => d * math.pi / 180;
    final dLat = toRad(b.latitude - a.latitude);
    final dLng = toRad(b.longitude - a.longitude);
    final lat1 = toRad(a.latitude);
    final lat2 = toRad(b.latitude);
    final h = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(lat1) * math.cos(lat2) * math.sin(dLng / 2) * math.sin(dLng / 2);
    return 2 * r * math.asin(math.sqrt(h));
  }

  /// Cari pos yang sudah dimasuki radius saat ini. Prioritas: pos terdekat.
  Post? _findNearestInRadius() {
    final pos = _myPosition;
    if (pos == null) return null;
    final myPoint = LatLng(pos.latitude, pos.longitude);
    Post? nearest;
    double nearestDistance = double.infinity;
    for (final post in _posts) {
      if (!post.isActive) continue;
      final distance = _distanceMeters(myPoint, post.point);
      if (distance <= post.radiusM && distance < nearestDistance) {
        nearest = post;
        nearestDistance = distance;
      }
    }
    return nearest;
  }

  Color _parseColor(String hex) {
    hex = hex.replaceFirst('#', '');
    if (hex.length == 6) hex = 'FF$hex';
    return Color(int.parse(hex, radix: 16));
  }

  Widget _legendRow(String hexColor, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(
            color: _parseColor(hexColor),
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: const TextStyle(
            fontSize: 11,
            color: AppColors.textPrimary,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }

  void _goToMyLocation() {
    final pos = _myPosition;
    if (pos == null || !_mapReady) return;
    _mapController.move(LatLng(pos.latitude, pos.longitude), 18);
  }

  void _fitCameraToSite() {
    if (!_mapReady) return;
    final points = <LatLng>[
      if (_selectedSite != null) ..._selectedSite!.polygon,
      ..._posts.map((p) => p.point),
    ];
    if (points.isEmpty) return;
    if (points.length == 1) {
      _mapController.move(points.first, 18);
      return;
    }
    final bounds = LatLngBounds.fromPoints(points);
    _mapController.fitCamera(
      CameraFit.bounds(bounds: bounds, padding: const EdgeInsets.all(48)),
    );
  }

  Future<void> _logout() async {
    MqttService.instance.disconnect();
    _socket.disconnect();
    await _api.clearSession();
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginScreen()),
      (route) => false,
    );
  }

  Future<void> _openScanner() async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const ScannerScreen()));
    if (mounted) _refreshPosts();
  }

  Future<void> _openTemuan() async {
    final pos = _myPosition;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => TemuanScreen(
          siteId: _selectedSite?.id,
          lat: pos?.latitude,
          lng: pos?.longitude,
        ),
      ),
    );
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: SizedBox(
                    width: 24,
                    height: 24,
                    child: Image.asset('logo-t-putih.png', fit: BoxFit.cover),
                  ),
                ),
                SizedBox(width: 8),
                Text('TOTAL SECURITY'),
              ],
            ),
            // Text(
            //   _selectedSite?.name ?? 'Pilih Area',
            //   style: const TextStyle(
            //       fontSize: 12,
            //       color: AppColors.textMuted,
            //       fontWeight: FontWeight.w500),
            // ),
          ],
        ),
        actions: [
          ValueListenableBuilder<bool>(
            valueListenable: _socket.connected,
            builder: (_, connected, __) {
              return Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Center(
                  child: Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: connected ? AppColors.success : AppColors.danger,
                    ),
                  ),
                ),
              );
            },
          ),
          IconButton(
            tooltip: 'Lapor Temuan',
            icon: const Icon(Icons.report_problem, color: AppColors.danger),
            onPressed: () => _openTemuan(),
          ),
          IconButton(
            tooltip: 'Keluar',
            icon: const Icon(Icons.logout, color: AppColors.textMuted),
            onPressed: _logout,
          ),
        ],
      ),
      body: _buildBody(),
      // Tombol scan: aksen neo-brutalist kuning (UI.md bagian Buttons)
      floatingActionButton: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: BrutalButton(
          onPressed: _loadingInitial ? null : _openScanner,
          child: const Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.qr_code_scanner, size: 22),
              SizedBox(width: 10),
              Text('SCAN QR POS'),
            ],
          ),
        ),
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
    );
  }

  Widget _buildBody() {
    if (_loadingInitial) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_errorMessage != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(
                Icons.cloud_off_outlined,
                size: 64,
                color: AppColors.textMuted,
              ),
              const SizedBox(height: 16),
              Text(
                _errorMessage!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: AppColors.textMuted),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _loadInitial,
                icon: const Icon(Icons.refresh),
                label: const Text('Coba Lagi'),
              ),
            ],
          ),
        ),
      );
    }
    if (_sites.isEmpty) {
      return const Center(
        child: Text(
          'Belum ada site yang terdaftar.\nHubungi admin.',
          textAlign: TextAlign.center,
          style: TextStyle(color: AppColors.textMuted),
        ),
      );
    }

    return Column(
      children: [
        _buildHeader(),
        _buildRadiusBanner(),
        Expanded(child: _buildMap()),
        _buildSummary(),
      ],
    );
  }

  /// Banner yang memberitahu satpam apakah sudah masuk radius suatu pos.
  /// Jarak ditampilkan dari fix GPS perangkat ini sendiri — akurasi GPS juga
  /// ditampilkan agar kualitas fix terlihat (2 HP di tempat sama bisa beda fix).
  Widget _buildRadiusBanner() {
    final pos = _myPosition;
    if (pos == null) {
      return _radiusBanner(
        icon: Icons.location_searching,
        text: 'Menunggu lokasi GPS...',
        color: AppColors.textMuted,
        borderColor: AppColors.border,
      );
    }

    final accuracyText =
        pos.accuracy > 0 ? 'Akurasi GPS: ±${pos.accuracy.round()} m' : null;

    final nearest = _findNearestInRadius();
    if (nearest == null) {
      return _radiusBanner(
        icon: Icons.location_off_outlined,
        text: 'Anda belum berada di dalam radius pos mana pun',
        subtitle: accuracyText,
        color: AppColors.danger,
        borderColor: AppColors.danger,
      );
    }

    final myPoint = LatLng(pos.latitude, pos.longitude);
    final distance = _distanceMeters(myPoint, nearest.point);
    return _radiusBanner(
      icon: Icons.check_circle_outline,
      text:
          'Sudah dalam radius "${nearest.name}" (±${distance.round()} m dari pos)',
      subtitle: accuracyText,
      color: AppColors.success,
      borderColor: AppColors.success,
    );
  }

  Widget _radiusBanner({
    required IconData icon,
    required String text,
    String? subtitle,
    required Color color,
    required Color borderColor,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        border: Border(
          bottom: BorderSide(color: borderColor.withValues(alpha: 0.5), width: 1),
        ),
      ),
      child: Row(
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  text,
                  style: TextStyle(
                    color: color,
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(
                      color: color.withValues(alpha: 0.8),
                      fontWeight: FontWeight.w600,
                      fontSize: 11,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader() {
    return Container(
      decoration: const BoxDecoration(
        color: AppColors.sidebar,
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          const Icon(Icons.location_city, color: AppColors.primary),
          const SizedBox(width: 8),
          if (_sites.length > 1)
            Expanded(
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  isExpanded: true,
                  value: _selectedSite?.id,
                  items: _sites
                      .map(
                        (s) => DropdownMenuItem(
                          value: s.id,
                          child: Text(s.name, overflow: TextOverflow.ellipsis),
                        ),
                      )
                      .toList(),
                  onChanged: (id) {
                    if (id == null) return;
                    final site = _sites.firstWhere((s) => s.id == id);
                    _onSiteChanged(site);
                  },
                ),
              ),
            )
          else
            Expanded(
              child: Text(
                _selectedSite?.name ?? '',
                style: const TextStyle(fontWeight: FontWeight.bold),
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildMap() {
    final site = _selectedSite;
    final initialCenter = site != null && site.polygon.isNotEmpty
        ? site.polygon.first
        : const LatLng(-6.2, 106.816); // fallback Jakarta
    final myPos = _myPosition;
    final myPoint = myPos != null
        ? LatLng(myPos.latitude, myPos.longitude)
        : null;

    return Stack(
      children: [
        Container(
          color: const Color(0xFF0B0F14),
          child: FlutterMap(
            mapController: _mapController,
            options: MapOptions(
              backgroundColor: const Color(0xFF0B0F14),
              initialCenter: initialCenter,
              initialZoom: 17,
              onMapReady: () {
                _mapReady = true;
                _fitCameraToSite();
              },
            ),
            children: [
              TileLayer(
                urlTemplate:
                    'https://{s}.basemaps.cartocdn.com/dark_all/{z}/{x}/{y}.png',
                subdomains: const ['a', 'b', 'c', 'd'],
                userAgentPackageName: 'com.patroli.patroli_app',
              ),
              if (site != null && site.polygon.length >= 3)
                PolygonLayer(
                  polygons: [
                    Polygon(
                      points: site.polygon,
                      color: AppColors.info.withValues(alpha: 0.15),
                      borderColor: AppColors.info,
                      borderStrokeWidth: 2,
                    ),
                  ],
                ),
              CircleLayer(
                circles: [
                  // Lingkaran radius tiap pos (merah/hijau)
                  ..._posts.map(
                    (p) => CircleMarker(
                      point: p.point,
                      radius: p.radiusM.toDouble(),
                      useRadiusInMeter: true,
                      color:
                          (p.currentStatus == 'green'
                                  ? AppColors.success
                                  : p.currentStatus == 'yellow'
                                  ? AppColors.warning
                                  : AppColors.danger)
                              .withValues(alpha: 0.12),
                      borderColor: (p.currentStatus == 'green'
                          ? AppColors.success
                          : p.currentStatus == 'yellow'
                          ? AppColors.warning
                          : AppColors.danger),
                      borderStrokeWidth: 1.5,
                    ),
                  ),
                  // Lingkaran akurasi GPS satpam
                  if (myPoint != null && myPos != null && myPos.accuracy > 0)
                    CircleMarker(
                      point: myPoint,
                      radius: myPos.accuracy.clamp(3, 60).toDouble(),
                      useRadiusInMeter: true,
                      color: _parseColor(
                        _user?.color ?? '#3B82F6',
                      ).withValues(alpha: 0.10),
                      borderColor: _parseColor(
                        _user?.color ?? '#3B82F6',
                      ).withValues(alpha: 0.35),
                      borderStrokeWidth: 1,
                    ),
                ],
              ),
              MarkerLayer(
                markers: [
                  ..._posts.map(_buildPostMarker),
                  // Titik biru lokasi satpam (selalu di atas)
                  if (myPoint != null)
                    Marker(
                      key: ValueKey('satpam_$_colorVersion'),
                      point: myPoint,
                      width: 22,
                      height: 22,
                      child: Container(
                        decoration: BoxDecoration(
                          color: _parseColor(_user?.color ?? '#3B82F6'),
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 3),
                          boxShadow: const [
                            BoxShadow(color: Colors.black54, blurRadius: 4),
                          ],
                        ),
                      ),
                    ),
                  // Satpam lain di site yang sama
                  ..._otherSatpams.values.map((s) {
                    final color = _parseColor(
                      s['color']?.toString() ?? '#3B82F6',
                    );
                    final lat = (s['latitude'] as num?)?.toDouble();
                    final lng = (s['longitude'] as num?)?.toDouble();
                    if (lat == null || lng == null) return null;
                    final name = s['name']?.toString() ?? 'Satpam';
                    return Marker(
                      point: LatLng(lat, lng),
                      width: 18,
                      height: 18,
                      child: GestureDetector(
                        onTap: () => _showSnack(name),
                        child: Container(
                          width: 18,
                          height: 18,
                          decoration: BoxDecoration(
                            color: color,
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 2),
                          ),
                        ),
                      ),
                    );
                  }).whereType<Marker>(),
                ],
              ),
            ],
          ),
        ), // Container
        // Legend
        Positioned(
          right: 12,
          top: 12,
          child: Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: AppColors.card.withValues(alpha: 0.9),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: AppColors.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                _legendRow(
                  _statusLabels['green']?['color']?.toString() ?? '#16a34a',
                  _statusLabels['green']?['label']?.toString() ?? 'Aman',
                ),
                const SizedBox(height: 4),
                _legendRow(
                  _statusLabels['yellow']?['color']?.toString() ?? '#f59e0b',
                  _statusLabels['yellow']?['label']?.toString() ?? 'Scan Ulang',
                ),
                const SizedBox(height: 4),
                _legendRow(
                  _statusLabels['red']?['color']?.toString() ?? '#dc2626',
                  _statusLabels['red']?['label']?.toString() ?? 'Belum',
                ),
              ],
            ),
          ),
        ),
        // Tombol pusatkan ke lokasi saya
        Positioned(
          right: 12,
          bottom: 12,
          child: FloatingActionButton.small(
            heroTag: 'myLocation',
            tooltip: 'Lokasi saya',
            backgroundColor: AppColors.card,
            foregroundColor: AppColors.primary,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: const BorderSide(color: AppColors.border, width: 2),
            ),
            onPressed: myPoint == null ? null : _goToMyLocation,
            child: const Icon(Icons.my_location),
          ),
        ),
      ],
    );
  }

  Marker _buildPostMarker(Post post) {
    final color = post.currentStatus == 'green'
        ? AppColors.success
        : post.currentStatus == 'yellow'
        ? AppColors.warning
        : AppColors.danger;
    return Marker(
      point: post.point,
      width: 110,
      height: 76,
      alignment: Alignment.topCenter,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 2),
              boxShadow: const [
                BoxShadow(color: Colors.black54, blurRadius: 4),
              ],
            ),
            padding: const EdgeInsets.all(6),
            child: Icon(
              post.currentStatus == 'green'
                  ? Icons.check
                  : post.currentStatus == 'yellow'
                  ? Icons.warning_amber
                  : Icons.security,
              color: Colors.white,
              size: 18,
            ),
          ),
          const SizedBox(height: 2),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
            decoration: BoxDecoration(
              color: AppColors.card.withValues(alpha: 0.95),
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: AppColors.border),
            ),
            child: Text(
              post.name,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.bold,
                color: AppColors.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSummary() {
    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        color: AppColors.sidebar,
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Angka font-extrabold ala mission control
                      RichText(
                        text: TextSpan(
                          children: [
                            TextSpan(
                              text: '$_scannedCount',
                              style: const TextStyle(
                                fontSize: 24,
                                fontWeight: FontWeight.w800,
                                color: AppColors.primary,
                                letterSpacing: -0.5,
                              ),
                            ),
                            TextSpan(
                              text: ' / ${_posts.length} pos dipatroli',
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: AppColors.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (_user != null)
                        Text(
                          'Petugas: ${_user!.name}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.textMuted,
                          ),
                        ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Refresh',
                  onPressed: _refreshing ? null : _refreshAll,
                  icon: _refreshing
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh, color: AppColors.textMuted),
                ),
              ],
            ),
            const SizedBox(height: 8),
            LinearProgressIndicator(
              value: _posts.isEmpty ? 0 : _scannedCount / _posts.length,
              minHeight: 8,
              borderRadius: BorderRadius.circular(4),
            ),
            // Ruang agar konten tidak tertutup tombol scan.
            const SizedBox(height: 64),
          ],
        ),
      ),
    );
  }
}
