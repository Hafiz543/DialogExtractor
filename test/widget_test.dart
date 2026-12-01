import 'package:flutter_test/flutter_test.dart';
import 'package:game_translator_v2/main.dart';

void main() {
  testWidgets('Dialog Extractor tampil dengan 4 langkah', (tester) async {
    await tester.pumpWidget(const DialogExtractorApp());
    expect(find.text('Dialog Extractor'), findsOneWidget);
    expect(find.text('Langkah 1 — Pilih file game'), findsOneWidget);
    expect(find.text('Pilih file game'), findsOneWidget);
  });
}
