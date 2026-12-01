// Export / import draft untuk diterjemahkan AI di luar APK.
//
// Alur: draft (hasil pilahan AI / pilihan manual) di-export ke JSON atau
// TXT -> user kirim file itu ke AI chat (mis. Muse) -> AI mengisi
// terjemahan -> user import hasilnya balik ke APK -> Exporter menaruhnya
// ke lokasi asal.
//
// Aturan impor yang penting: parse DULU semuanya, baru terapkan. Kalau
// ada yang rusak (JSON tidak valid, ID duplikat, baris TXT tidak
// dikenali), TIDAK ADA yang diterapkan sama sekali.
import 'dart:convert';

import 'detector.dart';
import 'translator.dart';

/// Hasil impor: apa yang diterapkan, apa yang di-skip, apa yang bermasalah.
class AiImportResult {
  AiImportResult({
    required this.applied,
    required this.skippedEmpty,
    required this.missingIds,
    required this.unknownIds,
    required this.codeWarnings,
  });

  /// Jumlah terjemahan yang benar-benar diterapkan.
  final int applied;

  /// ID yang terjemahannya kosong (tidak ditimpa).
  final List<int> skippedEmpty;

  /// ID di draft yang tidak ada di file impor.
  final List<int> missingIds;

  /// ID di file impor yang tidak ada di draft.
  final List<int> unknownIds;

  /// ID yang terjemahannya kehilangan kode/placeholder dari aslinya.
  /// Terjemahan tetap diterapkan, tapi user diperingatkan.
  final List<int> codeWarnings;
}

class AiExchange {
  // ------------------------------------------------------------- export

  /// Export draft ke JSON. Kolom "translation" kosong untuk diisi AI.
  /// Saat impor, alias "translated" juga diterima.
  static String exportJson(String source, List<DetectedItem> items) {
    final data = {
      'app': 'DialogExtractor',
      'version': 1,
      'source': source,
      'count': items.length,
      'items': items
          .map(
            (item) => {
              'id': item.id,
              'file': item.file,
              'location': item.location,
              'source': item.text,
              'translation': '',
            },
          )
          .toList(),
    };
    return const JsonEncoder.withIndent('  ').convert(data);
  }

  /// Export draft ke TXT: satu baris per item, "[001] teks".
  /// Baris baru asli di-escape jadi literal \n, backslash jadi \\,
  /// supaya satu item tetap satu baris.
  static String exportTxt(String source, List<DetectedItem> items) {
    final buf = StringBuffer();
    buf.writeln('# Dialog Extractor — draft terjemahan');
    buf.writeln('# Sumber: $source');
    buf.writeln('# Isi terjemahan setelah nomor, dengan format yang sama.');
    buf.writeln(
      '# Jangan ubah nomor [001], jangan ubah kode \\C[..] \\V[..] \\N[..] \\n, jangan ubah token @@0@@.',
    );
    buf.writeln('# Baris yang diawali # adalah komentar, diabaikan saat impor.');
    for (final item in items) {
      buf.writeln('[${item.id.toString().padLeft(3, '0')}] ${_escape(item.text)}');
    }
    return buf.toString();
  }

  static String _escape(String text) =>
      text.replaceAll('\\', '\\\\').replaceAll('\n', r'\n');

  /// Unescape satu pass: \\ -> \, \n -> baris baru. Single-pass supaya
  /// kode RPG Maker \n tidak tertukar dengan baris baru asli.
  static String _unescape(String text) {
    final out = StringBuffer();
    for (var i = 0; i < text.length; i++) {
      final ch = text[i];
      if (ch == '\\' && i + 1 < text.length) {
        final next = text[i + 1];
        if (next == 'n') {
          out.write('\n');
          i++;
          continue;
        }
        if (next == '\\') {
          out.write('\\');
          i++;
          continue;
        }
      }
      out.write(ch);
    }
    return out.toString();
  }

  // -------------------------------------------------------------- parse

  /// Parse file impor JSON -> map id -> terjemahan (boleh kosong).
  /// Lempar [FormatException] kalau JSON rusak, struktur salah,
  /// atau ada ID duplikat.
  static Map<int, String> parseJson(String content) {
    dynamic decoded;
    try {
      decoded = jsonDecode(content);
    } on FormatException {
      throw const FormatException('File JSON tidak valid.');
    }
    if (decoded is! Map || decoded['items'] is! List) {
      throw const FormatException(
        'File JSON harus berisi objek dengan daftar "items".',
      );
    }
    final result = <int, String>{};
    for (final entry in decoded['items'] as List) {
      if (entry is! Map || entry['id'] is! int) {
        throw const FormatException('Setiap item harus punya "id" angka.');
      }
      final id = entry['id'] as int;
      if (result.containsKey(id)) {
        throw FormatException('ID duplikat di file impor: $id.');
      }
      final translation =
          entry['translation'] ?? entry['translated'] ?? '';
      if (translation is! String) {
        throw const FormatException('Kolom "translation" harus teks.');
      }
      result[id] = translation;
    }
    return result;
  }

  /// Parse file impor TXT -> map id -> terjemahan.
  /// Baris komentar (#) dan baris kosong diabaikan. Baris lain HARUS
  /// cocok pola "[001] teks", kalau tidak lempar [FormatException].
  static Map<int, String> parseTxt(String content) {
    final result = <int, String>{};
    final linePattern = RegExp(r'^\[(\d+)\]\s?(.*)$');
    for (final rawLine in content.split('\n')) {
      final line = rawLine.trimRight();
      if (line.trim().isEmpty) continue;
      if (line.trimLeft().startsWith('#')) continue;
      final match = linePattern.firstMatch(line.trimLeft());
      if (match == null) {
        throw FormatException('Baris TXT tidak dikenali: "$line".');
      }
      final id = int.parse(match.group(1)!);
      if (result.containsKey(id)) {
        throw FormatException('ID duplikat di file impor: $id.');
      }
      result[id] = _unescape(match.group(2) ?? '');
    }
    return result;
  }

  /// Parse otomatis berdasarkan isi: diawali '{' -> JSON, selain itu TXT.
  static Map<int, String> parseAny(String content) {
    final trimmed = content.trimLeft();
    return trimmed.startsWith('{') ? parseJson(content) : parseTxt(content);
  }

  // -------------------------------------------------------------- apply

  /// Terapkan terjemahan ke [draftItems].
  ///
  /// [translations] harus sudah lolos parse (tidak ada duplikat / rusak).
  /// Mengembalikan ringkasan + map id -> teks terjemahan yang diterapkan.
  static ({AiImportResult result, Map<int, String> appliedTranslations})
  applyTranslations(
    List<DetectedItem> draftItems,
    Map<int, String> translations,
  ) {
    final known = {for (final item in draftItems) item.id: item};
    final unknownIds = translations.keys
        .where((id) => !known.containsKey(id))
        .toList()
      ..sort();
    final applied = <int, String>{};
    final skippedEmpty = <int>[];
    final codeWarnings = <int>[];
    for (final item in draftItems) {
      final translation = translations[item.id];
      if (translation == null) continue;
      if (translation.trim().isEmpty) {
        skippedEmpty.add(item.id);
        continue;
      }
      applied[item.id] = translation;
      if (Translator.missingCodes(item.text, translation).isNotEmpty) {
        codeWarnings.add(item.id);
      }
    }
    final missingIds = draftItems
        .map((item) => item.id)
        .where((id) => !translations.containsKey(id))
        .toList();
    return (
      result: AiImportResult(
        applied: applied.length,
        skippedEmpty: skippedEmpty,
        missingIds: missingIds,
        unknownIds: unknownIds,
        codeWarnings: codeWarnings,
      ),
      appliedTranslations: applied,
    );
  }
}
