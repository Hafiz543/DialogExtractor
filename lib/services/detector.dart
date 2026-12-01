// Detektor kandidat teks/dialog dari file game.
//
// Tahap 1 dari alur Dialog Extractor: baca file (XML / JSON / TXT / CSV),
// kumpulkan semua string yang *mungkin* dialog. Hasilnya adalah kandidat —
// pemilahan mana yang dialog beneran dilakukan AI di AiSortService, dan
// user bisa centang/uncentang di draft. Jadi detektor di sini sengaja
// agak longgar: lebih baik kandidat berlebih daripada dialog kelewat.
//
// Setiap item punya `location` yang cukup untuk Exporter menaruh
// terjemahan kembali ke tempat asalnya:
//   XML  : "Spells/Spell[5]/Meta"            (indeks 0-based antar saudara)
//   JSON : "events[0].list[2].parameters[0]" (path JSON, [i] = indeks list)
//   TXT  : "line:12"                         (nomor baris 0-based)
//   CSV  : "row:3,col:1"                     (baris, kolom 0-based)
import 'dart:convert';

import 'package:xml/xml.dart';

/// Satu kandidat teks yang terdeteksi.
class DetectedItem {
  DetectedItem({
    required this.id,
    required this.file,
    required this.location,
    required this.text,
    required this.kind,
  });

  /// ID global 1-based, sesuai urutan deteksi (dipakai juga di draft).
  final int id;

  /// Nama file asal (mis. "CommonEvents.json").
  final String file;

  /// Lokasi di dalam file, lihat format di atas.
  final String location;

  final String text;

  /// 'xml' | 'json' | 'txt' | 'csv' | 'rpgmaker'.
  final String kind;

  DetectedItem copyWith({int? id, String? text}) => DetectedItem(
    id: id ?? this.id,
    file: file,
    location: location,
    text: text ?? this.text,
    kind: kind,
  );

  @override
  String toString() => 'DetectedItem#$id [$file $location] $text';
}

class ScanResult {
  ScanResult({required this.items, required this.files});

  final List<DetectedItem> items;

  /// Nama file yang berhasil di-scan.
  final List<String> files;
}

class Detector {
  // Kode escape RPG Maker: \C[14] \V[181] \N[1] \I[5] \P[1] \G \n dsb.
  static final RegExp _rpgCode = RegExp(r'\\[A-Za-z](\[[^\]]*\])?');

  /// Hapus kode escape RPG Maker dari teks (untuk penilaian saja,
  /// teks aslinya tidak diubah).
  static String stripRpgCodes(String text) =>
      text.replaceAll(_rpgCode, '');

  /// Apakah string ini mirip kalimat/dialog?
  ///
  /// `allowShort` dipakai untuk pilihan RPG Maker (kode 102) yang memang
  /// pendek, mis. "Stop".
  static bool looksLikeText(String raw, {bool allowShort = false}) {
    final text = stripRpgCodes(raw).trim();
    if (text.length < 2) return false;
    // Harus ada huruf; angka / simbol saja bukan dialog.
    if (!RegExp(r'[A-Za-z]').hasMatch(text)) return false;
    if (RegExp(r'^\d+$').hasMatch(text)) return false;
    // Nama file / path, bukan dialog.
    final lower = text.toLowerCase();
    const extensions = [
      '.png',
      '.jpg',
      '.jpeg',
      '.ogg',
      '.mp3',
      '.wav',
      '.m4a',
      '.json',
      '.xml',
      '.txt',
      '.csv',
      '.js',
      '.lua',
    ];
    if (extensions.any(lower.endsWith)) return false;
    if (text.contains('://')) return false;
    if (text.contains('/') && !text.contains(' ')) return false;
    if (allowShort) return true;
    if (text.contains(' ')) return true;
    if (text.length >= 8) return true;
    if (RegExp(r'[.!?…]$').hasMatch(text)) return true;
    return false;
  }

  /// Scan beberapa file teks sekaligus; ID global 1-based berurutan
  /// mengikuti urutan nama file (terurut) lalu urutan di dalam file.
  static ScanResult scanFiles(Map<String, String> textFiles) {
    final items = <DetectedItem>[];
    final files = <String>[];
    var nextId = 1;
    final names = textFiles.keys.toList()..sort();
    for (final name in names) {
      final found = scanTextFile(name, textFiles[name]!);
      files.add(name);
      for (final item in found) {
        items.add(item.copyWith(id: nextId++));
      }
    }
    return ScanResult(items: items, files: files);
  }

  /// Scan satu file teks; ID di sini sementara (0-based per file),
  /// [scanFiles] yang memberi ID global.
  static List<DetectedItem> scanTextFile(String fileName, String content) {
    final lower = fileName.toLowerCase();
    if (lower.endsWith('.xml')) return _scanXml(fileName, content);
    if (lower.endsWith('.json')) return _scanJson(fileName, content);
    if (lower.endsWith('.csv')) return _scanCsv(fileName, content);
    return _scanTxt(fileName, content);
  }

  // ---------------------------------------------------------------- XML

  static List<DetectedItem> _scanXml(String fileName, String content) {
    final out = <DetectedItem>[];
    late XmlDocument doc;
    try {
      doc = XmlDocument.parse(content);
    } on XmlParserException {
      // XML rusak: tidak ada yang bisa dideteksi, bukan error fatal.
      return out;
    }
    void walk(XmlElement element, String path) {
      // Indeks antar saudara dengan nama yang sama.
      final siblings = <String, int>{};
      for (final child in element.childElements) {
        final index = siblings[child.name.local] ?? 0;
        siblings[child.name.local] = index + 1;
        final childPath = '$path/${child.name.local}[$index]';
        final text = child.innerText.trim();
        final hasElementChildren = child.childElements.isNotEmpty;
        if (!hasElementChildren &&
            text.isNotEmpty &&
            looksLikeText(text)) {
          out.add(
            DetectedItem(
              id: out.length,
              file: fileName,
              location: childPath,
              text: text,
              kind: 'xml',
            ),
          );
        }
        // Nilai atribut yang mirip kalimat ikut jadi kandidat.
        for (final attr in child.attributes) {
          final value = attr.value.trim();
          if (value.isNotEmpty && looksLikeText(value)) {
            out.add(
              DetectedItem(
                id: out.length,
                file: fileName,
                location: '$childPath/@${attr.name.local}',
                text: value,
                kind: 'xml',
              ),
            );
          }
        }
        walk(child, childPath);
      }
    }

    final root = doc.rootElement;
    final rootText = root.innerText.trim();
    if (root.childElements.isEmpty &&
        rootText.isNotEmpty &&
        looksLikeText(rootText)) {
      out.add(
        DetectedItem(
          id: 0,
          file: fileName,
          location: root.name.local,
          text: rootText,
          kind: 'xml',
        ),
      );
    }
    walk(root, root.name.local);
    return out;
  }

  // --------------------------------------------------------------- JSON

  static List<DetectedItem> _scanJson(String fileName, String content) {
    final out = <DetectedItem>[];
    dynamic decoded;
    try {
      decoded = jsonDecode(content);
    } on FormatException {
      return out;
    }
    _walkJson(decoded, '', fileName, out);
    return out;
  }

  static String _joinPath(String base, String segment) =>
      base.isEmpty ? segment : '$base.$segment';

  static void _walkJson(
    dynamic node,
    String path,
    String fileName,
    List<DetectedItem> out,
  ) {
    if (node is String) {
      if (looksLikeText(node)) {
        out.add(
          DetectedItem(
            id: out.length,
            file: fileName,
            location: path,
            text: node,
            kind: 'json',
          ),
        );
      }
      return;
    }
    if (node is List) {
      for (var i = 0; i < node.length; i++) {
        _walkJson(node[i], '$path[$i]', fileName, out);
      }
      return;
    }
    if (node is Map) {
      // Perintah RPG Maker: {code, parameters}.
      if (node['code'] is int && node['parameters'] is List) {
        _walkRpgCommand(
          node['code'] as int,
          node['parameters'] as List,
          path,
          fileName,
          out,
        );
        return;
      }
      // Event / map RPG Maker punya 'name' (nama event) dan 'pages':
      // nama event bukan dialog, jadi di-skip.
      final isRpgContainer = node.containsKey('pages') || node.containsKey('list');
      node.forEach((key, value) {
        if (isRpgContainer && key == 'name') return;
        _walkJson(value, _joinPath(path, key.toString()), fileName, out);
      });
    }
  }

  /// Perintah RPG Maker (event / common event / troops).
  /// Diambil: 401 dialog, 405 teks berjalan, 102 pilihan.
  /// Di-skip: 356 plugin command, 355/655 script, 250 nama suara,
  /// 122 rumus, 108 komentar, 402 duplikat pilihan, dan semua kode lain.
  static void _walkRpgCommand(
    int code,
    List<dynamic> parameters,
    String path,
    String fileName,
    List<DetectedItem> out,
  ) {
    final paramPath = _joinPath(path, 'parameters');
    switch (code) {
      case 401:
      case 405:
        if (parameters.isNotEmpty && parameters[0] is String) {
          final text = parameters[0] as String;
          if (looksLikeText(text, allowShort: true)) {
            out.add(
              DetectedItem(
                id: out.length,
                file: fileName,
                location: '$paramPath[0]',
                text: text,
                kind: 'rpgmaker',
              ),
            );
          }
        }
      case 102:
        // parameters[0] = daftar pilihan.
        if (parameters.isNotEmpty && parameters[0] is List) {
          final choices = parameters[0] as List;
          for (var i = 0; i < choices.length; i++) {
            final choice = choices[i];
            if (choice is String &&
                looksLikeText(choice, allowShort: true)) {
              out.add(
                DetectedItem(
                  id: out.length,
                  file: fileName,
                  location: '$paramPath[0][$i]',
                  text: choice,
                  kind: 'rpgmaker',
                ),
              );
            }
          }
        }
      default:
        // Semua kode lain di-skip: perintah, script, suara, rumus, dll.
        break;
    }
  }

  // ---------------------------------------------------------------- TXT

  static List<DetectedItem> _scanTxt(String fileName, String content) {
    final out = <DetectedItem>[];
    final lines = content.split('\n');
    for (var i = 0; i < lines.length; i++) {
      final text = lines[i].trim();
      if (text.isNotEmpty && looksLikeText(text)) {
        out.add(
          DetectedItem(
            id: out.length,
            file: fileName,
            location: 'line:$i',
            text: text,
            kind: 'txt',
          ),
        );
      }
    }
    return out;
  }

  // ---------------------------------------------------------------- CSV

  static List<DetectedItem> _scanCsv(String fileName, String content) {
    final out = <DetectedItem>[];
    final lines = content.split('\n');
    for (var row = 0; row < lines.length; row++) {
      if (lines[row].trim().isEmpty) continue;
      final cells = _splitCsvLine(lines[row]);
      for (var col = 0; col < cells.length; col++) {
        final text = cells[col].trim();
        if (text.isNotEmpty && looksLikeText(text)) {
          out.add(
            DetectedItem(
              id: out.length,
              file: fileName,
              location: 'row:$row,col:$col',
              text: text,
              kind: 'csv',
            ),
          );
        }
      }
    }
    return out;
  }

  /// Pecah satu baris CSV, hormati tanda kutip ("...") dan "" di dalamnya.
  static List<String> _splitCsvLine(String line) {
    final cells = <String>[];
    final buf = StringBuffer();
    var inQuotes = false;
    for (var i = 0; i < line.length; i++) {
      final ch = line[i];
      if (ch == '"') {
        if (inQuotes && i + 1 < line.length && line[i + 1] == '"') {
          buf.write('"');
          i++;
        } else {
          inQuotes = !inQuotes;
        }
      } else if (ch == ',' && !inQuotes) {
        cells.add(buf.toString());
        buf.clear();
      } else {
        buf.write(ch);
      }
    }
    cells.add(buf.toString());
    return cells;
  }
}
