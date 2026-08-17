import 'package:latlong2/latlong.dart';

/// Model data sesuai CONTRACT.md (backend patroli satpam).

class User {
  final String id;
  final String username;
  final String name;
  final String role;
  final String color;

  User({
    required this.id,
    required this.username,
    required this.name,
    required this.role,
    this.color = '#3B82F6',
  });

  factory User.fromJson(Map<String, dynamic> json) => User(
        id: json['id']?.toString() ?? '',
        username: json['username']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        role: json['role']?.toString() ?? '',
        color: json['color']?.toString() ?? '#3B82F6',
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'username': username,
        'name': name,
        'role': role,
        'color': color,
      };
}

class Site {
  final String id;
  final String name;

  /// Polygon area site: [{ "lat": number, "lng": number }, ...]
  final List<LatLng> polygon;
  final bool isActive;

  Site({
    required this.id,
    required this.name,
    required this.polygon,
    required this.isActive,
  });

  factory Site.fromJson(Map<String, dynamic> json) {
    final rawPolygon = (json['polygon'] as List<dynamic>?) ?? const [];
    return Site(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      polygon: rawPolygon
          .map((p) => LatLng(
                (p['lat'] as num).toDouble(),
                (p['lng'] as num).toDouble(),
              ))
          .toList(),
      isActive: json['is_active'] == true,
    );
  }
}

class LastScan {
  final DateTime? scannedAt;
  final String scannedByName;

  LastScan({this.scannedAt, required this.scannedByName});

  factory LastScan.fromJson(Map<String, dynamic> json) => LastScan(
        scannedAt: json['scanned_at'] != null
            ? DateTime.tryParse(json['scanned_at'].toString())
            : null,
        scannedByName: json['scanned_by_name']?.toString() ?? '',
      );
}

class Post {
  final String id;
  final String siteId;
  final String name;
  final double lat;
  final double lng;
  final int radiusM;
  final int intervalMinutes;
  final bool isActive;

  /// "green" / "yellow" / "red"
  String status;
  LastScan? lastScan;

  Post({
    required this.id,
    required this.siteId,
    required this.name,
    required this.lat,
    required this.lng,
    required this.radiusM,
    required this.intervalMinutes,
    required this.isActive,
    required this.status,
    this.lastScan,
  });

  LatLng get point => LatLng(lat, lng);

  bool get isScanned => currentStatus == 'green';

  /// Status yang dihitung ulang setiap kali diakses (berdasarkan waktu sekarang)
  String get currentStatus {
    final scan = lastScan;
    if (scan == null || scan.scannedAt == null) return 'red';
    final elapsed = DateTime.now().difference(scan.scannedAt!);
    final interval = Duration(minutes: intervalMinutes);
    if (elapsed < interval) return 'green';
    if (elapsed < interval * 2) return 'yellow';
    return 'red';
  }

  factory Post.fromJson(Map<String, dynamic> json) => Post(
        id: json['id']?.toString() ?? '',
        siteId: json['site_id']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        lat: (json['latitude'] as num?)?.toDouble() ?? 0,
        lng: (json['longitude'] as num?)?.toDouble() ?? 0,
        radiusM: (json['radius_m'] as num?)?.toInt() ?? 0,
        intervalMinutes: (json['interval_minutes'] as num?)?.toInt() ?? 120,
        isActive: json['is_active'] == true,
        status: json['status']?.toString() ?? 'red',
        lastScan: json['last_scan'] != null
            ? LastScan.fromJson(json['last_scan'] as Map<String, dynamic>)
            : null,
      );
}

/// Hasil sukses dari POST /api/scan.
class ScanResult {
  /// ID baris scan_logs — dipakai untuk mengirim laporan patroli.
  final String scanLogId;
  final String postId;
  final String postName;
  final String? siteId;
  final String? siteName;
  final double? latitude;
  final double? longitude;
  final DateTime? scannedAt;
  final double distanceM;
  final bool alreadyScanned;
  final String message;

  ScanResult({
    required this.scanLogId,
    required this.postId,
    required this.postName,
    this.siteId,
    this.siteName,
    this.latitude,
    this.longitude,
    this.scannedAt,
    required this.distanceM,
    required this.alreadyScanned,
    required this.message,
  });

  factory ScanResult.fromJson(Map<String, dynamic> json) => ScanResult(
        scanLogId: json['scan_log_id']?.toString() ?? '',
        postId: json['post_id']?.toString() ?? '',
        postName: json['post_name']?.toString() ?? '',
        siteId: json['site_id']?.toString(),
        siteName: json['site_name']?.toString(),
        latitude: (json['latitude'] as num?)?.toDouble(),
        longitude: (json['longitude'] as num?)?.toDouble(),
        scannedAt: json['scanned_at'] != null
            ? DateTime.tryParse(json['scanned_at'].toString())
            : null,
        distanceM: (json['distance_m'] as num?)?.toDouble() ?? 0,
        alreadyScanned: json['already_scanned'] == true,
        message: json['message']?.toString() ?? '',
      );
}
