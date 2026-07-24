import 'dart:async';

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

  final _postScannedController =
      StreamController<Map<String, dynamic>>.broadcast();
  final _postsChangedController =
      StreamController<Map<String, dynamic>>.broadcast();
  final _shiftChangedController =
      StreamController<Map<String, dynamic>>.broadcast();

  /// { post_id, site_id, scanned_at, scanned_by: {id, name}, already_scanned }
  Stream<Map<String, dynamic>> get onPostScanned => _postScannedController.stream;

  /// { site_id }
  Stream<Map<String, dynamic>> get onPostsChanged => _postsChangedController.stream;

  /// { shift, period }
  Stream<Map<String, dynamic>> get onShiftChanged => _shiftChangedController.stream;

  bool get isConnected => _socket?.connected ?? false;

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
    _socket!.on('posts:changed', (data) {
      if (data is Map) {
        _postsChangedController.add(Map<String, dynamic>.from(data));
      }
    });
    _socket!.on('shift:changed', (data) {
      if (data is Map) {
        _shiftChangedController.add(Map<String, dynamic>.from(data));
      }
    });
  }

  void disconnect() {
    _socket?.dispose();
    _socket = null;
    _token = null;
  }
}
