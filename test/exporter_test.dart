import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:game_translator_v2/services/detector.dart';
import 'package:game_translator_v2/services/exporter.dart';
import 'package:game_translator_v2/services/zip_service.dart';

Future<String> _fixture(String name) =>
    File('test_assets/$name').readAsString();

void main() {
  test('Exporter JSON: terjemahan mendarat di parameters perintah asal', () async {
    final content = await _fixture('sample_dialog.json');
    final items = Detector.scanTextFile('CommonEvents.json', content);
    final hello = items.firstWhere((i) => i.text == 'Hello, traveler.');
    final out = Exporter.applyToText(
      'CommonEvents.json',
      content,
      items,
      {hello.id: 'Halo, pengelana.'},
    );
    final decoded = jsonDecode(out) as Map;
    final events = decoded['events'] as List;
    final list = (events[0]['pages'] as List)[0]['list'] as List;
    expect(list[0]['parameters'][0], 'Halo, pengelana.');
    // Perintah lain tidak berubah.
    expect(list[1]['parameters'][0], 'Welcome back, hero.');
    expect(list[3]['parameters'][0], 'SomePluginCommand doThing');
  });

  test('Exporter XML: Meta diganti, Name tetap', () async {
    final content = await _fixture('sample_dialog.xml');
    final items = Detector.scanTextFile('Spells.xml', content);
    final meta = items.firstWhere(
      (i) => i.text == 'Thunder hits 4 tiles in front',
    );
    final out = Exporter.applyToText(
      'Spells.xml',
      content,
      items,
      {meta.id: 'Petir menyambar petak ke-4 di depan.'},
    );
    expect(out, contains('Petir menyambar petak ke-4 di depan.'));
    expect(out, isNot(contains('Thunder hits 4 tiles in front')));
    expect(out, contains('<Name>Thunder</Name>'));
  });

  test('Exporter TXT: baris yang tepat diganti', () async {
    final content = await _fixture('sample_dialog.txt');
    final items = Detector.scanTextFile('story.txt', content);
    final line = items.firstWhere((i) => i.text == 'Goodbye for now.');
    final out = Exporter.applyToText(
      'story.txt',
      content,
      items,
      {line.id: 'Sampai jumpa.'},
    );
    final lines = out.split('\n');
    expect(lines[0], 'Hello, traveler.');
    expect(lines[4], 'Sampai jumpa.');
  });

  test('ZipService: extract -> terapkan -> create, struktur sama', () async {
    final jsonContent = await _fixture('sample_dialog.json');
    final zipBytes = ZipService.create({
      'data/CommonEvents.json': utf8.encode(jsonContent),
      'img/icon.png': [0x89, 0x50, 0x4E, 0x47],
    });
    final extracted = ZipService.extract(zipBytes);
    expect(extracted.keys, contains('data/CommonEvents.json'));
    expect(extracted.keys, contains('img/icon.png'));
    final texts = ZipService.textFiles(extracted);
    expect(texts.keys, contains('data/CommonEvents.json'));
    expect(texts.keys, isNot(contains('img/icon.png')));

    final scan = Detector.scanFiles(texts);
    final hello = scan.items.firstWhere((i) => i.text == 'Hello, traveler.');
    final newTexts = Exporter.applyToFiles(
      texts,
      scan.items,
      {hello.id: 'Halo, pengelana.'},
    );
    final merged = Map<String, List<int>>.from(extracted);
    for (final entry in newTexts.entries) {
      merged[entry.key] = utf8.encode(entry.value);
    }
    final outZip = ZipService.create(merged);
    final reExtracted = ZipService.extract(outZip);
    // File biner dilewatkan utuh, struktur folder sama.
    expect(reExtracted['img/icon.png'], [0x89, 0x50, 0x4E, 0x47]);
    final outJson =
        jsonDecode(utf8.decode(reExtracted['data/CommonEvents.json']!)) as Map;
    final list =
        ((outJson['events'] as List)[0]['pages'] as List)[0]['list'] as List;
    expect(list[0]['parameters'][0], 'Halo, pengelana.');
  });
}
