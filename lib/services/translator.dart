// Terjemah via Gemini (opsional) + perlindungan placeholder.
//
// Kode yang tidak boleh dirusak hasil terjemahan dilindungi dulu sebagai
// token (@@0@@, @@1@@, ...) sebelum dikirim ke AI, lalu dipulihkan lagi:
// kode escape RPG Maker (\C[14] \V[181] \N[1] \n \G \I[5] ...),
// placeholder {0} {nama}, %s %d, tag <b> </b>, dan [..].
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'detector.dart';

class TranslatorError implements Exception {
  TranslatorError(this.message);

  final String message;

  @override
  String toString() => 'TranslatorError: $message';
}

/// Hasil perlindungan placeholder: teks bertoken + daftar token aslinya.
class ProtectedText {
  ProtectedText(this.text, this.tokens);

  final String text;
  final List<String> tokens;
}

class Translator {
  // Model pengganti gemini-2.5-flash-lite yang dipensiunkan Google
  // (sejak 24 Nov 2026 panggilannya 404). Pengganti resmi tier lite.
  static const String defaultModel = 'gemini-3.5-flash-lite';

  /// Semua pola yang harus dilindungi dari terjemahan.
  static final RegExp _codePattern = RegExp(
    r'\\[A-Za-z](\[[^\]]*\])?' // \C[14] \V[181] \N[1] \n \G ...
    r'|\{[^}]*\}' // {0} {nama}
    r'|%[sd]' // %s %d
    r'|<[^>]+>' // <b> </b> <color>
    r'|\[[^\]\n]{1,20}\]', // [..] pendek — hati-hati, lihat di bawah
  );

  /// Lindungi kode/placeholder sebagai token @@0@@ dst.
  ///
  /// Catatan: pola [..] hanya dilindungi kalau isinya bukan kalimat
  /// (tidak ada spasi), supaya "[001] teks" di format TXT tidak ikut
  /// jadi token.
  static ProtectedText protectPlaceholders(String text) {
    final tokens = <String>[];
    final protected = text.replaceAllMapped(_codePattern, (match) {
      final value = match.group(0)!;
      if (value.startsWith('[') && value.contains(' ')) {
        return value; // [teks dengan spasi] bukan kode, biarkan.
      }
      tokens.add(value);
      return '@@${tokens.length - 1}@@';
    });
    return ProtectedText(protected, tokens);
  }

  /// Pulihkan token @@n@@ ke kode aslinya.
  static String restorePlaceholders(String text, List<String> tokens) {
    return text.replaceAllMapped(RegExp(r'@@(\d+)@@'), (match) {
      final index = int.parse(match.group(1)!);
      if (index < tokens.length) return tokens[index];
      return match.group(0)!;
    });
  }

  /// Kode/placeholder apa saja yang ada di teks (untuk codeWarnings).
  static List<String> extractCodes(String text) {
    final protected = protectPlaceholders(text);
    return protected.tokens;
  }

  /// Bandingkan multiset kode: kode apa dari [source] yang hilang
  /// di [translation]. Kosong = aman.
  static List<String> missingCodes(String source, String translation) {
    final sourceCodes = extractCodes(source);
    final translatedCodes = extractCodes(translation);
    final remaining = List<String>.from(translatedCodes);
    final missing = <String>[];
    for (final code in sourceCodes) {
      if (remaining.remove(code)) continue;
      missing.add(code);
    }
    return missing;
  }

  /// Terjemahkan satu batch item dengan Gemini. Mengembalikan
  /// map id -> teks terjemahan (placeholder sudah dipulihkan).
  static Future<Map<int, String>> translateBatch({
    required String apiKey,
    required List<DetectedItem> items,
    String fromLang = 'Inggris',
    String toLang = 'Indonesia',
    String model = defaultModel,
    http.Client? client,
  }) async {
    if (apiKey.trim().isEmpty) {
      throw TranslatorError('API key Gemini belum diisi.');
    }
    if (items.isEmpty) return {};
    final protectedById = <int, ProtectedText>{};
    final lines = items.map((item) {
      final protected = protectPlaceholders(item.text);
      protectedById[item.id] = protected;
      return '${item.id}. ${protected.text}';
    }).join('\n');
    final prompt =
        '''
Terjemahkan setiap baris bernomor di bawah dari $fromLang ke $toLang. Bahasa harus natural, tidak harus literal kalau terasa aneh.
JANGAN ubah token @@0@@, @@1@@, dan seterusnya — biarkan persis seperti itu di terjemahan.
Balas HANYA dengan JSON seperti ini, tanpa penjelasan lain:
{"translations": [{"id": 1, "text": "..."}, {"id": 2, "text": "..."}]}

$lines
''';
    final httpClient = client ?? http.Client();
    final closeClient = client == null;
    try {
      final uri = Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent?key=${apiKey.trim()}',
      );
      final response = await httpClient.post(
        uri,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'contents': [
            {
              'parts': [
                {'text': prompt},
              ],
            },
          ],
          'generationConfig': {
            'temperature': 0.3,
            'responseMimeType': 'application/json',
          },
        }),
      );
      if (response.statusCode == 429) {
        throw TranslatorError(
          'Kuota gratis Gemini habis (HTTP 429). Coba lagi besok.',
        );
      }
      if (response.statusCode == 404) {
        throw TranslatorError(
          'Model Gemini $model tidak ditemukan (HTTP 404). '
          'Google sudah memensiunkan model ini — update aplikasi '
          'ke versi terbaru yang memakai model penggantinya.',
        );
      }
      if (response.statusCode != 200) {
        throw TranslatorError(
          'Gemini mengembalikan HTTP ${response.statusCode}.',
        );
      }
      final answer = _extractAnswerText(response.body);
      return parseTranslations(answer, protectedById);
    } finally {
      if (closeClient) httpClient.close();
    }
  }

  /// Parse jawaban JSON terjemahan AI -> map id -> teks (token dipulihkan).
  static Map<int, String> parseTranslations(
    String raw,
    Map<int, ProtectedText> protectedById,
  ) {
    var text = raw.trim();
    final fence = RegExp(r'```(?:json)?\s*([\s\S]*?)```', caseSensitive: false);
    final fenceMatch = fence.firstMatch(text);
    if (fenceMatch != null) text = fenceMatch.group(1)!.trim();
    final start = text.indexOf('{');
    final end = text.lastIndexOf('}');
    if (start >= 0 && end > start) text = text.substring(start, end + 1);
    dynamic decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException {
      throw TranslatorError('Jawaban terjemahan AI tidak bisa dibaca.');
    }
    final list = decoded is Map ? decoded['translations'] : null;
    if (list is! List) {
      throw TranslatorError('Jawaban AI tidak berisi "translations".');
    }
    final result = <int, String>{};
    for (final entry in list) {
      if (entry is Map && entry['id'] is int && entry['text'] is String) {
        final id = entry['id'] as int;
        final protected = protectedById[id];
        final translated = entry['text'] as String;
        result[id] = protected == null
            ? translated
            : restorePlaceholders(translated, protected.tokens);
      }
    }
    return result;
  }

  static String _extractAnswerText(String body) {
    dynamic decoded;
    try {
      decoded = jsonDecode(body);
    } on FormatException {
      throw TranslatorError('Jawaban Gemini tidak bisa dibaca.');
    }
    try {
      final candidates = decoded['candidates'] as List;
      final content = candidates.first['content'] as Map;
      final parts = content['parts'] as List;
      final text = parts.first['text'];
      if (text is String && text.isNotEmpty) return text;
    } on Exception {
      // Jatuh ke error di bawah.
    }
    throw TranslatorError('Jawaban Gemini kosong.');
  }
}
