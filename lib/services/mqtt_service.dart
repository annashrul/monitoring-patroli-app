import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:mqtt_client/mqtt_client.dart';
import 'package:mqtt_client/mqtt_server_client.dart';

import '../config.dart';

/// Service MQTT (singleton) untuk live tracking lokasi satpam.
///
/// Mobile mem-publish lokasi ke topik `patroli/satpam/{userId}/location`
/// dan status online/offline ke `patroli/satpam/{userId}/status` (retained).
/// Backend berlangganan topik ini untuk menyimpan & meneruskan ke Socket.IO.
class MqttService {
  MqttService._internal();

  static final MqttService instance = MqttService._internal();

  MqttServerClient? _client;
  bool _connected = false;
  String? _userId;

  final ValueNotifier<bool> connected = ValueNotifier(false);

  bool get isConnected => _connected;

  /// Hubungkan ke broker MQTT. [userId] dipakai sebagai bagian topik.
  Future<bool> connect(String userId) async {
    _userId = userId;
    if (_client != null && _connected) return true;

    final clientId = 'mobile_${DateTime.now().millisecondsSinceEpoch}_'
        '${DateTime.now().microsecondsSinceEpoch % 100000}';

    _client = MqttServerClient.withPort(mqttHost, clientId, mqttPort)
      ..secure = true
      ..keepAlivePeriod = 30
      ..autoReconnect = true
      ..logging(on: false)
      ..onConnected = () {
        _connected = true;
        connected.value = true;
        _publishOnline();
      }
      ..onDisconnected = () {
        _connected = false;
        connected.value = false;
      }
      ..onAutoReconnected = _publishOnline;

    // Last Will: jika app mati tanpa logout, broker kirim "offline" (retained).
    final connMessage = MqttConnectMessage()
      ..withClientIdentifier(clientId)
      ..withWillTopic('$mqttTopicPrefix/$userId/status')
      ..withWillMessage(
        jsonEncode({'online': false, 'timestamp': DateTime.now().toIso8601String()}),
      )
      ..withWillQos(MqttQos.atLeastOnce)
      ..withWillRetain()
      ..authenticateAs(mqttUsername, mqttPassword);

    _client!.connectionMessage = connMessage;

    try {
      await _client!.connect();
      _connected = _client!.connectionStatus?.state == MqttConnectionState.connected;
      connected.value = _connected;
    } catch (e) {
      debugPrint('MQTT connect error: $e');
      _connected = false;
      connected.value = false;
    }
    return _connected;
  }

  /// Publish lokasi satpam saat ini.
  ///
  /// [accuracy] (meter) ikut dikirim agar sisi penerima (web admin) bisa
  /// menahan marker saat akurasi GPS buruk (lihat CONTRACT.md bagian 8).
  void publishLocation(
    double latitude,
    double longitude,
    String name,
    String color, {
    double? accuracy,
  }) {
    final userId = _userId;
    if (userId == null || _client == null || !_connected) return;

    final payload = jsonEncode({
      'id': userId,
      'name': name,
      'latitude': latitude,
      'longitude': longitude,
      'color': color,
      'accuracy': accuracy,
      'timestamp': DateTime.now().toIso8601String(),
    });
    final builder = MqttClientPayloadBuilder()..addString(payload);
    _client!.publishMessage(
      '$mqttTopicPrefix/$userId/location',
      MqttQos.atLeastOnce,
      builder.payload!,
    );
  }

  void _publishOnline() {
    if (_userId == null || _client == null || !_connected) return;
    final builder = MqttClientPayloadBuilder()
      ..addString(
        jsonEncode({'online': true, 'timestamp': DateTime.now().toIso8601String()}),
      );
    _client!.publishMessage(
      '$mqttTopicPrefix/$_userId/status',
      MqttQos.atLeastOnce,
      builder.payload!,
      retain: true,
    );
  }

  void _publishOffline() {
    final userId = _userId;
    if (userId == null || _client == null) return;
    try {
      final builder = MqttClientPayloadBuilder()
        ..addString(
          jsonEncode({'online': false, 'timestamp': DateTime.now().toIso8601String()}),
        );
      _client!.publishMessage(
        '$mqttTopicPrefix/$userId/status',
        MqttQos.atLeastOnce,
        builder.payload!,
        retain: true,
      );
    } catch (_) {}
  }

  void disconnect() {
    if (_client != null) {
      _publishOffline();
      try {
        _client!.disconnect();
      } catch (_) {}
      _client = null;
    }
    _connected = false;
    connected.value = false;
  }
}
