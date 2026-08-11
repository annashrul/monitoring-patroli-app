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
  final bool isActive;

  /// "pending" (MERAH) atau "scanned" (HIJAU)
  String status;
  LastScan? lastScan;

  Post({
    required this.id,
    required this.siteId,
    required this.name,
    required this.lat,
    required this.lng,
    required this.radiusM,
    required this.isActive,
    required this.status,
    this.lastScan,
  });

  LatLng get point => LatLng(lat, lng);

  bool get isScanned => status == 'scanned';

  factory Post.fromJson(Map<String, dynamic> json) => Post(
        id: json['id']?.toString() ?? '',
        siteId: json['site_id']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        lat: (json['latitude'] as num?)?.toDouble() ?? 0,
        lng: (json['longitude'] as num?)?.toDouble() ?? 0,
        radiusM: (json['radius_m'] as num?)?.toInt() ?? 0,
        isActive: json['is_active'] == true,
        status: json['status']?.toString() ?? 'pending',
        lastScan: json['last_scan'] != null
            ? LastScan.fromJson(json['last_scan'] as Map<String, dynamic>)
            : null,
      );
}

class Shift {
  final String id;
  final String name;
  final String startTime; // "HH:MM"
  final String endTime; // "HH:MM"
  final bool isActive;

  Shift({
    required this.id,
    required this.name,
    required this.startTime,
    required this.endTime,
    required this.isActive,
  });

  factory Shift.fromJson(Map<String, dynamic> json) => Shift(
        id: json['id']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        startTime: json['start_time']?.toString() ?? '',
        endTime: json['end_time']?.toString() ?? '',
        isActive: json['is_active'] == true,
      );
}

/// Hasil sukses dari POST /api/scan.
class ScanResult {
  /// ID baris scan_logs — dipakai untuk mengirim laporan patroli.
  final String scanLogId;
  final String postId;
  final String postName;
  final DateTime? scannedAt;
  final double distanceM;
  final bool alreadyScanned;
  final String message;

  ScanResult({
    required this.scanLogId,
    required this.postId,
    required this.postName,
    this.scannedAt,
    required this.distanceM,
    required this.alreadyScanned,
    required this.message,
  });

  factory ScanResult.fromJson(Map<String, dynamic> json) => ScanResult(
        scanLogId: json['scan_log_id']?.toString() ?? '',
        postId: json['post_id']?.toString() ?? '',
        postName: json['post_name']?.toString() ?? '',
        scannedAt: json['scanned_at'] != null
            ? DateTime.tryParse(json['scanned_at'].toString())
            : null,
        distanceM: (json['distance_m'] as num?)?.toDouble() ?? 0,
        alreadyScanned: json['already_scanned'] == true,
        message: json['message']?.toString() ?? '',
      );
}

/// Response dari GET /api/shifts/current.
class CurrentShift {
  final Shift? shift;
  final DateTime? periodStart;
  final DateTime? periodEnd;

  CurrentShift({this.shift, this.periodStart, this.periodEnd});

  factory CurrentShift.fromJson(Map<String, dynamic> json) {
    final period = json['period'] as Map<String, dynamic>?;
    return CurrentShift(
      shift: json['shift'] != null
          ? Shift.fromJson(json['shift'] as Map<String, dynamic>)
          : null,
      periodStart:
          period?['start'] != null ? DateTime.tryParse(period!['start'].toString()) : null,
      periodEnd:
          period?['end'] != null ? DateTime.tryParse(period!['end'].toString()) : null,
    );
  }
}
