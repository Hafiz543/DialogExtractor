// Exporter: menaruh terjemahan kembali ke file asal.
//
// Setiap DetectedItem punya `location` dari Detector; Exporter memakai
// location itu untuk menemukan tempatnya dan mengganti teks lama dengan
// terjemahan. Struktur file dipertahankan (XML/JSON/TXT/CSV); untuk
// input ZIP, struktur folder di dalam ZIP dipertahankan.
import 'dart:convert';

import 'package:xml/xml.dart';

import 'detector.dart';

class Exporter {
  /// Terapkan [translations] (id -> teks) ke satu file teks.
  /// Mengembalikan isi file baru. Item tanpa terjemahan dibiarkan.
  static String applyToText(
    String fileName,
    String content,
    List<DetectedItem> items,
    Map<int, String> translations,
  ) {
    final lower = fileName.toLowerCase();
    if (lower.endsWith('.xml')) {
      return _applyXml(content, items, translations);
    }
    if (lower.endsWith('.json')) {
      return _applyJson(content, items, translations);
    }
    if (lower.endsWith('.csv')) {
      return _applyCsv(content, items, translations);
    }
    return _applyTxt(content, items, translations);
  }

  /// Terapkan ke banyak file (isi ZIP): map nama file -> isi teks.
  /// File yang tidak ada di [items] dikembalikan apa adanya.
  static Map<String, String> applyToFiles(
    Map<String, String> files,
    List<DetectedItem> items,
    Map<int, String> translations,
  ) {
    final byFile = <String, List<DetectedItem>>{};
    for (final item in items) {
      (byFile[item.file] ??= []).add(item);
    }
    final result = <String, String>{};
    for (final entry in files.entries) {
      final fileItems = byFile[entry.key];
      result[entry.key] = fileItems == null
          ? entry.value
          : applyToText(entry.key, entry.value, fileItems, translations);
    }
    return result;
  }

  // ---------------------------------------------------------------- XML

  static String _applyXml(
    String content,
    List<DetectedItem> items,
    Map<int, String> translations,
  ) {
    final doc = XmlDocument.parse(content);
    for (final item in items) {
      final translation = translations[item.id];
      if (translation == null) continue;
      if (item.location.contains('/@')) {
        // Atribut: ".../Elem[0]/@nama".
        final atIndex = item.location.lastIndexOf('/@');
        final elementPath = item.location.substring(0, atIndex);
        final attrName = item.location.substring(atIndex + 2);
        final element = _findXmlElement(doc, elementPath);
        element?.setAttribute(attrName, translation);
      } else {
        final element = _findXmlElement(doc, item.location);
        if (element != null) element.innerText = translation;
      }
    }
    return doc.toXmlString(pretty: true);
  }

  /// Cari elemen XML lewat path "Root/Child[1]/Leaf[0]".
  static XmlElement? _findXmlElement(XmlDocument doc, String location) {
    final segments = location.split('/');
    if (segments.isEmpty) return null;
    XmlElement? current;
    for (var i = 0; i < segments.length; i++) {
      // Segmen pertama bisa tanpa indeks ("Spells") karena itu root.
      if (i == 0 && !segments[i].contains('[')) {
        if (doc.rootElement.name.local != segments[i]) return null;
        current = doc.rootElement;
        continue;
      }
      final match = RegExp(r'^([^\[]+)\[(\d+)\]$').firstMatch(segments[i]);
      if (match == null) return null;
      final name = match.group(1)!;
      final index = int.parse(match.group(2)!);
      final candidates = i == 0
          ? (doc.rootElement.name.local == name ? [doc.rootElement] : <XmlElement>[])
          : current!.childElements.where((e) => e.name.local == name).toList();
      if (index >= candidates.length) return null;
      current = candidates[index];
    }
    return current;
  }

  // --------------------------------------------------------------- JSON

  static String _applyJson(
    String content,
    List<DetectedItem> items,
    Map<int, String> translations,
  ) {
    final decoded = jsonDecode(content);
    for (final item in items) {
      final translation = translations[item.id];
      if (translation == null) continue;
      _setJsonPath(decoded, item.location, translation);
    }
    return const JsonEncoder.withIndent('  ').convert(decoded);
  }

  /// Set nilai di path "events[0].list[2].parameters[0]".
  static void _setJsonPath(dynamic root, String path, String value) {
    final segments = <dynamic>[];
    var buffer = StringBuffer();
    for (var i = 0; i < path.length; i++) {
      final ch = path[i];
      if (ch == '.') {
        if (buffer.isNotEmpty) {
          segments.add(buffer.toString());
          buffer.clear();
        }
      } else if (ch == '[') {
        if (buffer.isNotEmpty) {
          segments.add(buffer.toString());
          buffer.clear();
        }
        final end = path.indexOf(']', i);
        segments.add(int.parse(path.substring(i + 1, end)));
        i = end;
      } else {
        buffer.write(ch);
      }
    }
    if (buffer.isNotEmpty) segments.add(buffer.toString());
    dynamic current = root;
    for (var i = 0; i < segments.length - 1; i++) {
      final segment = segments[i];
      current = segment is int
          ? (current as List)[segment]
          : (current as Map)[segment];
    }
    final last = segments.last;
    if (last is int) {
      (current as List)[last] = value;
    } else {
      (current as Map)[last] = value;
    }
  }

  // ---------------------------------------------------------------- TXT

  static String _applyTxt(
    String content,
    List<DetectedItem> items,
    Map<int, String> translations,
  ) {
    final lines = content.split('\n');
    for (final item in items) {
      final translation = translations[item.id];
      if (translation == null) continue;
      final match = RegExp(r'^line:(\d+)$').firstMatch(item.location);
      if (match == null) continue;
      final index = int.parse(match.group(1)!);
      if (index < lines.length) lines[index] = translation;
    }
    return lines.join('\n');
  }

  // ---------------------------------------------------------------- CSV

  static String _applyCsv(
    String content,
    List<DetectedItem> items,
    Map<int, String> translations,
  ) {
    final lines = content.split('\n');
    for (final item in items) {
      final translation = translations[item.id];
      if (translation == null) continue;
      final match = RegExp(r'^row:(\d+),col:(\d+)$').firstMatch(item.location);
      if (match == null) continue;
      final row = int.parse(match.group(1)!);
      final col = int.parse(match.group(2)!);
      if (row >= lines.length) continue;
      final cells = lines[row].split(',');
      if (col >= cells.length) continue;
      cells[col] = translation.contains(',')
          ? '"${translation.replaceAll('"', '""')}"'
          : translation;
      lines[row] = cells.join(',');
    }
    return lines.join('\n');
  }
}
