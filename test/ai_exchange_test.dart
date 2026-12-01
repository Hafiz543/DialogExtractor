import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:game_translator_v2/services/ai_exchange.dart';
import 'package:game_translator_v2/services/detector.dart';
import 'package:game_translator_v2/services/translator.dart';

DetectedItem _item(int id, String text) => DetectedItem(
  id: id,
  file: 'CommonEvents.json',
  location: 'events[0].list[$id].parameters[0]',
  text: text,
  kind: 'rpgmaker',
);

void main() {
  test('Translator: kode escape RPG Maker dilindungi lalu dipulihkan', () {
    const original = r'\C[14]Hello, \N[1]! You have \V[181] gold.';
    final protected = Translator.protectPlaceholders(original);
    expect(protected.text, isNot(contains(r'\C[14]')));
    expect(protected.text, contains('@@0@@'));
    expect(protected.text, contains('Hello,'));
    final restored = Translator.restorePlaceholders(
      protected.text,
      protected.tokens,
    );
    expect(restored, original);
  });

  test('Translator: placeholder {0} %s dan tag <b> dilindungi', () {
    const original = 'You got {0} items, %s points <b>now</b>.';
    final protected = Translator.protectPlaceholders(original);
    expect(protected.tokens, contains('{0}'));
    expect(protected.tokens, contains('%s'));
    expect(protected.tokens, contains('<b>'));
    expect(
      Translator.restorePlaceholders(protected.text, protected.tokens),
      original,
    );
  });

  test('Translator: missingCodes mendeteksi kode yang hilang', () {
    expect(
      Translator.missingCodes(r'\C[14]Hello', 'Halo'),
      contains(r'\C[14]'),
    );
    expect(
      Translator.missingCodes(r'\C[14]Hello', r'\C[14]Halo'),
      isEmpty,
    );
  });

  test('AiExchange JSON: round-trip, terjemahan kembali utuh', () {
    final draft = [
      _item(1, 'Hello, traveler.'),
      _item(2, r'\C[14]Welcome back, hero.'),
    ];
    final exported = AiExchange.exportJson('CommonEvents.json', draft);
    final decoded = jsonDecode(exported) as Map;
    expect(decoded['app'], 'DialogExtractor');
    expect(decoded['count'], 2);
    expect((decoded['items'] as List)[1]['translation'], '');

    // AI mengisi kolom translation.
    final filled = exported.replaceFirst(
      '"translation": ""',
      '"translation": "Halo, pengelana."',
    );
    final parsed = AiExchange.parseJson(filled);
    expect(parsed[1], 'Halo, pengelana.');
    final applied = AiExchange.applyTranslations(draft, parsed);
    expect(applied.result.applied, 1);
    // Item 2 ada di file impor tapi terjemahannya kosong -> skippedEmpty,
    // bukan missing (missing hanya kalau ID-nya tidak ada sama sekali).
    expect(applied.result.missingIds, isEmpty);
    expect(applied.result.skippedEmpty, [2]);
    expect(applied.appliedTranslations[1], 'Halo, pengelana.');
  });

  test('AiExchange TXT: round-trip, baris baru asli + \\C[14] utuh', () {
    final draft = [
      _item(1, 'Baris satu\nBaris dua'),
      _item(2, r'\C[14]Welcome back, hero.'),
    ];
    final exported = AiExchange.exportTxt('game.json', draft);
    // Satu item tetap satu baris di file export.
    expect(exported.split('\n').where((l) => l.startsWith('[001]')).length, 1);
    final parsed = AiExchange.parseTxt(exported);
    // Import kosong (belum diterjemahkan) -> skippedEmpty, bukan applied.
    final applied = AiExchange.applyTranslations(draft, {
      1: parsed[1]!,
      2: parsed[2]!,
    });
    expect(applied.appliedTranslations[1], 'Baris satu\nBaris dua');
    expect(applied.appliedTranslations[2], r'\C[14]Welcome back, hero.');
  });

  test('AiExchange: JSON rusak / duplikat / TXT tidak dikenali -> error', () {
    expect(
      () => AiExchange.parseJson('{bukan json'),
      throwsA(isA<FormatException>()),
    );
    expect(
      () => AiExchange.parseJson(
        '{"items": [{"id": 1, "translation": "a"}, {"id": 1, "translation": "b"}]}',
      ),
      throwsA(isA<FormatException>()),
    );
    expect(
      () => AiExchange.parseTxt('[001] Halo\nbaris aneh tanpa nomor\n'),
      throwsA(isA<FormatException>()),
    );
    expect(
      () => AiExchange.parseTxt('[001] Halo\n[001] Duplikat\n'),
      throwsA(isA<FormatException>()),
    );
  });

  test('AiExchange: unknown, kosong, hilang dilaporkan; codeWarnings jalan', () {
    final draft = [
      _item(1, r'\C[14]Hello, traveler.'),
      _item(2, 'Goodbye for now.'),
      _item(3, 'See you later.'),
    ];
    final applied = AiExchange.applyTranslations(draft, {
      1: 'Halo, pengelana.', // \C[14] hilang -> warning, tetap diterapkan
      2: '', // kosong -> tidak ditimpa
      99: 'Tidak dikenal', // unknown
    });
    final result = applied.result;
    expect(result.applied, 1);
    expect(result.skippedEmpty, [2]);
    expect(result.missingIds, [3]);
    expect(result.unknownIds, [99]);
    expect(result.codeWarnings, [1]);
    expect(applied.appliedTranslations.containsKey(2), isFalse);
  });

  test('AiExchange: alias "translated" diterima saat import JSON', () {
    final parsed = AiExchange.parseJson(
      '{"items": [{"id": 1, "translated": "Halo."}]}',
    );
    expect(parsed[1], 'Halo.');
  });
}
