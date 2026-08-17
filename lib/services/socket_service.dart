import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;

import '../config.dart';

/// Service Socket.IO (singleton) sesuai CONTRACT.md bagian 7.
///
/// Server menolak koneksi tanpa token valid, jadi [connect] wajib
/// dipanggil dengan JWT dari login.
class SocketService {
  SocketService._internal();

  static final SocketService instance = SocketService._internal();

  io.Socket? _socket;
  String? _token;
  final ValueNotifier<bool> connected = ValueNotifier(false);

  final _postScannedController =
      StreamController<Map<String, dynamic>>.broadcast();
  final _postReportedController =
      StreamController<Map<String, dynamic>>.broadcast();
  final _postsChangedController =
      StreamController<Map<String, dynamic>>.broadcast();
  final _sessionReleasedController =
      StreamController<Map<String, dynamic>>.broadcast();
  final _sitesChangedController =
      StreamController<Map<String, dynamic>>.broadcast();
  final _userUpdatedController =
      StreamController<Map<String, dynamic>>.broadcast();
  final _otherSatpamLocationController =
      StreamController<Map<String, dynamic>>.broadcast();
  final _otherSatpamOfflineController =
      StreamController<Map<String, dynamic>>.broadcast();

  /// { post_id, site_id, scanned_at, scanned_by: {id, name}, already_scanned }
  Stream<Map<String, dynamic>> get onPostScanned => _postScannedController.stream;

  /// { post_id, site_id, scanned_at, scanned_by: {id, name} }
  Stream<Map<String, dynamic>> get onPostReported =>
      _postReportedController.stream;

  /// { site_id }
  Stream<Map<String, dynamic>> get onPostsChanged => _postsChangedController.stream;

  /// session direlease admin, client harus logout
  Stream<Map<String, dynamic>> get onSessionReleased => _sessionReleasedController.stream;

  /// site berubah (create/update/delete/toggle active)
  Stream<Map<String, dynamic>> get onSitesChanged => _sitesChangedController.stream;

  /// user diupdate admin (color, site_id, etc)
  Stream<Map<String, dynamic>> get onUserUpdated => _userUpdatedController.stream;

  /// lokasi satpam lain di site yang sama
  Stream<Map<String, dynamic>> get onOtherSatpamLocation => _otherSatpamLocationController.stream;

  /// satpam lain offline
  Stream<Map<String, dynamic>> get onOtherSatpamOffline => _otherSatpamOfflineController.stream;

  bool get isConnected => _socket?.connected ?? false;

  void emit(String event, Map<String, dynamic> data) {
    _socket?.emit(event, data);
  }

  void connect(String token) {
    // Koneksi ulang jika token berbeda; abaikan jika sudah tersambung.
    if (_socket != null && _token == token) return;
    disconnect();
    _token = token;

    _socket = io.io(
      apiBaseUrl,
      io.OptionBuilder()
          .setTransports(['websocket', 'polling'])
          .setAuth({'token': token})
          .enableReconnection()
          .setReconnectionDelay(2000)
          .build(),
    );

    _socket!.on('post:scanned', (data) {
      if (data is Map) {
        _postScannedController.add(Map<String, dynamic>.from(data));
      }
    });
    _socket!.on('post:reported', (data) {
      if (data is Map) {
        _postReportedController.add(Map<String, dynamic>.from(data));
      }
    });
    _socket!.on('posts:changed', (data) {
      if (data is Map) {
        _postsChangedController.add(Map<String, dynamic>.from(data));
      }
    });
    _socket!.on('session:released', (data) {
      if (data is Map) {
        _sessionReleasedController.add(Map<String, dynamic>.from(data));
      }
    });
    _socket!.on('sites:changed', (data) {
      if (data is Map) {
        _sitesChangedController.add(Map<String, dynamic>.from(data));
      }
    });
    _socket!.on('user:updated', (data) {
      if (data is Map) {
        _userUpdatedController.add(Map<String, dynamic>.from(data));
      }
    });
    _socket!.on('satpam:otherLocation', (data) {
      if (data is Map) {
        _otherSatpamLocationController.add(Map<String, dynamic>.from(data));
      }
    });
    _socket!.on('satpam:otherOffline', (data) {
      if (data is Map) {
        _otherSatpamOfflineController.add(Map<String, dynamic>.from(data));
      }
    });
    _socket!.on('connect', (_) => connected.value = true);
    _socket!.on('disconnect', (_) => connected.value = false);
  }

  void disconnect() {
    connected.value = false;
    _socket?.dispose();
    _socket = null;
    _token = null;
  }
}
