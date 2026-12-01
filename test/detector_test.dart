import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:game_translator_v2/services/detector.dart';

Future<String> _fixture(String name) =>
    File('test_assets/$name').readAsString();

void main() {
  test('XML: Meta terdeteksi, Name satu kata di-skip', () async {
    final content = await _fixture('sample_dialog.xml');
    final items = Detector.scanTextFile('Spells.xml', content);
    final texts = items.map((item) => item.text).toList();
    expect(texts, contains('Thunder hits 4 tiles in front'));
    expect(texts, contains('Charge for 0.15s then fire a frostbolt'));
    expect(texts, isNot(contains('Thunder')));
    expect(texts, isNot(contains('Frost')));
    expect(items.every((item) => item.kind == 'xml'), isTrue);
  });

  test('JSON RPG Maker: 401/405/102 diambil, perintah & nama di-skip', () async {
    final content = await _fixture('sample_dialog.json');
    final items = Detector.scanTextFile('CommonEvents.json', content);
    final texts = items.map((item) => item.text).toList();
    expect(texts, contains('Hello, traveler.'));
    expect(texts, contains('Welcome back, hero.'));
    expect(texts, contains('Scrolling text here, hero.'));
    expect(texts, contains('Yes'));
    expect(texts, contains('No'));
    // Pilihan "0" (angka saja) di-skip.
    expect(texts, isNot(contains('0')));
    // Perintah plugin, script, nama suara, komentar, nama event di-skip.
    expect(texts, isNot(contains('SomePluginCommand doThing')));
    expect(texts, isNot(contains('var x = 1;')));
    expect(texts, isNot(contains('BGM_Title')));
    expect(
      texts,
      isNot(contains('This is a comment that looks like a sentence.')),
    );
    expect(texts, isNot(contains('EventJepang')));
    expect(texts, isNot(contains('AnotherEvent')));
    // Daftar polos di JSON biasa ikut terdeteksi.
    expect(texts, contains('A plain sentence in a list.'));
    expect(texts, isNot(contains('short')));
    expect(items.length, 6);
  });

  test('TXT: satu baris satu item, angka & nama file di-skip', () async {
    final content = await _fixture('sample_dialog.txt');
    final items = Detector.scanTextFile('story.txt', content);
    final texts = items.map((item) => item.text).toList();
    expect(texts, contains('Hello, traveler.'));
    expect(texts, contains('This is a test of the dialog system.'));
    expect(texts, contains('Goodbye for now.'));
    expect(texts, isNot(contains('12345')));
    expect(texts, isNot(contains('image.png')));
    expect(items[0].location, 'line:0');
  });

  test('CSV: sel berisi kalimat terdeteksi', () async {
    final content = await _fixture('sample_dialog.csv');
    final items = Detector.scanTextFile('dialog.csv', content);
    final texts = items.map((item) => item.text).toList();
    expect(texts, contains('Hello there traveler'));
    expect(texts, contains('Goodbye for now'));
  });

  test('looksLikeText mengabaikan kode escape RPG Maker saat menilai', () {
    // "\C[14]Stop" — setelah kode dihapus tinggal "Stop", tetap dialog.
    expect(Detector.looksLikeText(r'\C[14]Stop', allowShort: true), isTrue);
    expect(
      Detector.looksLikeText(r'\V[181] gold coins', allowShort: true),
      isTrue,
    );
    // Kode saja, tanpa teks, bukan dialog.
    expect(Detector.looksLikeText(r'\C[14]', allowShort: true), isFalse);
    expect(Detector.looksLikeText('12345'), isFalse);
    expect(Detector.looksLikeText('sound.ogg'), isFalse);
  });

  test('scanFiles memberi ID global 1-based berurutan', () async {
    final xml = await _fixture('sample_dialog.xml');
    final txt = await _fixture('sample_dialog.txt');
    final result = Detector.scanFiles({'b.txt': txt, 'a.xml': xml});
    expect(result.items.first.id, 1);
    for (var i = 0; i < result.items.length; i++) {
      expect(result.items[i].id, i + 1);
    }
    // File diurutkan berdasarkan nama: a.xml dulu, baru b.txt.
    expect(result.items.first.file, 'a.xml');
  });
}
