/// Konfigurasi koneksi ke backend.
///
/// `10.0.2.2` adalah alamat khusus emulator Android untuk mengakses
/// `localhost` komputer host. Untuk device fisik, pakai IP LAN komputer
/// tempat backend berjalan. Pastikan device dan komputer berada di
/// jaringan WiFi yang sama.
///
/// Emulator: 'http://10.0.2.2:4000'
/// HP fisik: 'http://192.168.203.95:4000'
const String apiBaseUrl = 'http://192.168.203.95:4000';
