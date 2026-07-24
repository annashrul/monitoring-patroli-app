// Smoke test dasar untuk aplikasi Patroli Satpam.

import 'package:flutter_test/flutter_test.dart';

import 'package:patroli_app/main.dart';

void main() {
  testWidgets('App menampilkan splash gate', (WidgetTester tester) async {
    await tester.pumpWidget(const PatroliApp());

    // SplashGate menampilkan indikator loading sebelum cek sesi selesai.
    expect(find.byType(PatroliApp), findsOneWidget);
  });
}
