import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../models.dart';
import '../services/api_service.dart';
import '../services/socket_service.dart';
import '../theme.dart';
import 'login_screen.dart';
import 'scanner_screen.dart';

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
  StreamSubscription<Position>? _positionSub;

  List<Site> _sites = [];
  Site? _selectedSite;
  List<Post> _posts = [];
  CurrentShift? _currentShift;
  User? _user;

  bool _loadingInitial = true;
  bool _refreshing = false;
  bool _mapReady = false;
  String? _errorMessage;

  int get _scannedCount => _posts.where((p) => p.isScanned).length;

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _positionSub?.cancel();
    for (final sub in _subs) {
      sub.cancel();
    }
    _mapController.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    _user = await _api.getSavedUser();
    await _loadInitial();
    // Mulai pelacakan lokasi satpam (tidak perlu ditunggu).
    _startLocationTracking();

    // Koneksi socket realtime (setelah token dipastikan ada).
    final token = await _api.getToken();
    if (token != null) {
      _socket.connect(token);
    }

    // Scan sukses (dari device manapun) → ubah pin jadi HIJAU tanpa refetch.
    _subs.add(_socket.onPostScanned.listen((payload) {
      final postId = payload['post_id']?.toString();
      if (postId == null) return;
      final scannedBy = payload['scanned_by'];
      setState(() {
        for (final post in _posts) {
          if (post.id == postId) {
            post.status = 'scanned';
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
    }));

    // Perubahan data posts/site → refetch posts site terkait.
    _subs.add(_socket.onPostsChanged.listen((payload) {
      final siteId = payload['site_id']?.toString();
      if (siteId != null && siteId == _selectedSite?.id) {
        _refreshPosts();
      }
    }));

    // Pergantian shift → semua pos kembali MERAH, refetch shift + posts.
    _subs.add(_socket.onShiftChanged.listen((_) {
      _refreshAll();
    }));
  }

  Future<void> _loadInitial() async {
    setState(() {
      _loadingInitial = true;
      _errorMessage = null;
    });
    try {
      final results = await Future.wait([
        _api.getSites(),
        _api.getCurrentShift(),
      ]);
      final sites = results[0] as List<Site>;
      final shift = results[1] as CurrentShift;

      List<Post> posts = [];
      Site? selected;
      if (sites.isNotEmpty) {
        // Jika hanya 1 site → otomatis terpilih.
        selected = sites.first;
        posts = await _api.getPosts(selected.id);
      }

      if (!mounted) return;
      setState(() {
        _sites = sites;
        _selectedSite = selected;
        _posts = posts;
        _currentShift = shift;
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

  Future<void> _refreshAll() async {
    setState(() => _refreshing = true);
    try {
      final shift = await _api.getCurrentShift();
      List<Post> posts = _posts;
      if (_selectedSite != null) {
        posts = await _api.getPosts(_selectedSite!.id);
      }
      if (!mounted) return;
      setState(() {
        _currentShift = shift;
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
              'Izin lokasi ditolak. Titik lokasi Anda tidak ditampilkan.');
        }
        return;
      }

      // Posisi awal cepat dari cache, agar titik langsung muncul.
      final last = await Geolocator.getLastKnownPosition();
      if (last != null && mounted) {
        setState(() => _myPosition = last);
      }

      // Stream posisi akurasi tinggi; update setiap pindah >= 3 meter.
      _positionSub = Geolocator.getPositionStream(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          distanceFilter: 3,
        ),
      ).listen(
        (pos) {
          if (!mounted) return;
          setState(() => _myPosition = pos);
        },
        onError: (_) {},
      );
    } catch (_) {
      // GPS tidak tersedia: aplikasi tetap jalan tanpa titik lokasi.
    }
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
    _socket.disconnect();
    await _api.clearSession();
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginScreen()),
      (route) => false,
    );
  }

  Future<void> _openScanner() async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const ScannerScreen()),
    );
    // Home seharusnya sudah ter-update via socket, tetap refresh untuk jaga-jaga.
    if (mounted) _refreshPosts();
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final shift = _currentShift?.shift;
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.shield, color: AppColors.primary, size: 20),
                SizedBox(width: 8),
                Text('PATROLI'),
              ],
            ),
            Text(
              shift != null
                  ? 'Shift ${shift.name} (${shift.startTime} - ${shift.endTime})'
                  : 'Tidak ada shift aktif',
              style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.textMuted,
                  fontWeight: FontWeight.w500),
            ),
          ],
        ),
        actions: [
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
              const Icon(Icons.cloud_off_outlined,
                  size: 64, color: AppColors.textMuted),
              const SizedBox(height: 16),
              Text(_errorMessage!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: AppColors.textMuted)),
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
        child: Text('Belum ada site yang terdaftar.\nHubungi admin.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.textMuted)),
      );
    }

    return Column(
      children: [
        _buildHeader(),
        Expanded(child: _buildMap()),
        _buildSummary(),
      ],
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
                      .map((s) => DropdownMenuItem(
                            value: s.id,
                            child: Text(s.name,
                                overflow: TextOverflow.ellipsis),
                          ))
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
    final myPoint =
        myPos != null ? LatLng(myPos.latitude, myPos.longitude) : null;

    return Stack(
      children: [
        FlutterMap(
          mapController: _mapController,
          options: MapOptions(
            initialCenter: initialCenter,
            initialZoom: 17,
            onMapReady: () {
              _mapReady = true;
              _fitCameraToSite();
            },
          ),
          children: [
            TileLayer(
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              userAgentPackageName: 'com.patroli.patroli_app',
            ),
            if (site != null && site.polygon.length >= 3)
              PolygonLayer(
                polygons: [
                  Polygon(
                    points: site.polygon,
                    color: Colors.blue.withValues(alpha: 0.15),
                    borderColor: Colors.blue,
                    borderStrokeWidth: 2,
                  ),
                ],
              ),
            CircleLayer(
              circles: [
                // Lingkaran radius tiap pos (merah/hijau)
                ..._posts.map((p) => CircleMarker(
                      point: p.point,
                      radius: p.radiusM.toDouble(),
                      useRadiusInMeter: true,
                      color: (p.isScanned ? Colors.green : Colors.red)
                          .withValues(alpha: 0.12),
                      borderColor: p.isScanned ? Colors.green : Colors.red,
                      borderStrokeWidth: 1.5,
                    )),
                // Lingkaran akurasi GPS satpam
                if (myPoint != null && myPos != null && myPos.accuracy > 0)
                  CircleMarker(
                    point: myPoint,
                    radius: myPos.accuracy.clamp(3, 60).toDouble(),
                    useRadiusInMeter: true,
                    color: Colors.blue.withValues(alpha: 0.10),
                    borderColor: Colors.blue.withValues(alpha: 0.35),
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
                    point: myPoint,
                    width: 22,
                    height: 22,
                    child: Container(
                      decoration: BoxDecoration(
                        color: Colors.blue,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 3),
                        boxShadow: const [
                          BoxShadow(color: Colors.black38, blurRadius: 4),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
        // Tombol pusatkan ke lokasi saya
        Positioned(
          right: 12,
          bottom: 12,
          child: FloatingActionButton.small(
            heroTag: 'myLocation',
            tooltip: 'Lokasi saya',
            onPressed: myPoint == null ? null : _goToMyLocation,
            child: const Icon(Icons.my_location),
          ),
        ),
      ],
    );
  }

  Marker _buildPostMarker(Post post) {
    final color = post.isScanned ? Colors.green : Colors.red;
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
                BoxShadow(color: Colors.black26, blurRadius: 4),
              ],
            ),
            padding: const EdgeInsets.all(6),
            child: Icon(
              post.isScanned ? Icons.check : Icons.security,
              color: Colors.white,
              size: 18,
            ),
          ),
          const SizedBox(height: 2),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.9),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              post.name,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSummary() {
    return Container(
      width: double.infinity,
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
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
                      Text(
                        '$_scannedCount dari ${_posts.length} pos sudah dipatroli',
                        style: const TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 16),
                      ),
                      if (_user != null)
                        Text(
                          'Petugas: ${_user!.name}',
                          style:
                              const TextStyle(fontSize: 12, color: Colors.grey),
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
                      : const Icon(Icons.refresh),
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
