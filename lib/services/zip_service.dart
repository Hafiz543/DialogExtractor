// Bantu unzip / re-zip paket asset game.
//
// ZIP input -> map nama file -> bytes. File teks (XML/JSON/TXT/CSV)
// bisa di-decode ke String untuk dideteksi/diterjemahkan, lalu di-encode
// lagi; file biner (gambar, suara) dilewatkan apa adanya.
import 'dart:convert';

import 'package:archive/archive.dart';

class ZipService {
  static const _textExtensions = ['.xml', '.json', '.txt', '.csv'];

  /// Ekstrak semua file dari ZIP (folder di-skip, isinya dipertahankan).
  static Map<String, List<int>> extract(List<int> zipBytes) {
    final archive = ZipDecoder().decodeBytes(zipBytes);
    final files = <String, List<int>>{};
    for (final file in archive.files) {
      if (!file.isFile) continue;
      files[file.name] = file.content as List<int>;
    }
    return files;
  }

  /// Buat ZIP baru dari map nama file -> bytes.
  static List<int> create(Map<String, List<int>> files) {
    final archive = Archive();
    for (final entry in files.entries) {
      archive.addFile(ArchiveFile(entry.key, entry.value.length, entry.value));
    }
    return ZipEncoder().encode(archive);
  }

  static bool isTextFile(String name) {
    final lower = name.toLowerCase();
    return _textExtensions.any(lower.endsWith);
  }

  /// Ambil hanya file teks dari hasil ekstrak, decode UTF-8.
  /// File yang bukan UTF-8 valid di-skip.
  static Map<String, String> textFiles(Map<String, List<int>> files) {
    final result = <String, String>{};
    for (final entry in files.entries) {
      if (!isTextFile(entry.key)) continue;
      try {
        result[entry.key] = utf8.decode(entry.value);
      } on FormatException {
        continue;
      }
    }
    return result;
  }
}
