// Pemilah dialog dengan AI Gemini (gratis, Google AI Studio).
//
// Tahap 2 dari alur Dialog Extractor: kandidat dari Detector dikirim ke
// Gemini, dan Gemini yang menjawab mana yang dialog beneran.
//
// Hemat kuota: kandidat dikirim BATCH (default 50 item per request),
// bukan 1 request per dialog. Free tier Gemini tetap berlimit
// (mis. Flash-Lite ~1.000 request/hari), jadi batching itu penting.
//
// Kalau tidak ada API key / tidak ada internet / AI gagal menjawab,
// lempar [AiSortError] dengan pesan yang jelas — pemanggil harus
// menangkapnya dan menawarkan jalur manual (export draft, kirim ke
// AI chat di luar APK, import balik). Jangan pernah crash.
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'detector.dart';

class AiSortError implements Exception {
  AiSortError(this.message);

  final String message;

  @override
  String toString() => 'AiSortError: $message';
}

class AiSortResult {
  AiSortResult({
    required this.dialogIds,
    required this.nonDialogIds,
    this.rawResponse,
  });

  /// ID item yang menurut AI adalah dialog.
  final List<int> dialogIds;

  /// ID item yang menurut AI bukan dialog.
  final List<int> nonDialogIds;

  final String? rawResponse;
}

class AiSortService {
  // Model pengganti gemini-2.5-flash-lite yang dipensiunkan Google
  // (sejak 24 Nov 2026 panggilannya 404). Pengganti resmi tier lite.
  static const String defaultModel = 'gemini-3.5-flash-lite';
  static const int defaultBatchSize = 50;

  static const String _baseUrl =
      'https://generativelanguage.googleapis.com/v1beta/models';

  /// Prompt untuk satu batch. Instruksi dibuat eksplisit supaya AI
  /// mengembalikan JSON saja, dan tidak mengubah / menerjemahkan teks.
  static String buildPrompt(List<DetectedItem> batch, {String? gameHint}) {
    final lines = batch
        .map((item) => '${item.id}. ${item.text}')
        .join('\n');
    final hint = gameHint == null || gameHint.isEmpty
        ? ''
        : '\nKonteks game: $gameHint.\n';
    return '''
Kamu memilah teks dari file game. Untuk setiap baris bernomor di bawah, tentukan apakah itu DIALOG / teks yang tampil di game (percakapan, narasi, pilihan, deskripsi item/spell) atau BUKAN dialog (nama file suara/gambar, nama event, perintah/script, rumus, kode, label internal, angka saja).
$hint
Balas HANYA dengan JSON seperti ini, tanpa penjelasan lain:
{"dialog": [1, 3, 5]}
"dialog" berisi nomor (id) dari baris yang dialog, dalam urutan yang sama. Baris yang tidak ada di daftar dianggap bukan dialog. Jangan mengubah teksnya, jangan menerjemahkan.

$lines
''';
  }

  /// Ambil daftar ID dialog dari jawaban AI.
  ///
  /// Toleran: JSON murni, JSON di dalam code fence ```json ... ```,
  /// atau JSON yang diselipkan di tengah teks. Menerima bentuk:
  ///   {"dialog": [1, 2]}  |  {"dialog_ids": [1, 2]}  |
  ///   {"items": [{"id": 1, "is_dialog": true}, ...]}
  /// Kalau tidak ada JSON yang valid, lempar [AiSortError].
  static List<int> parseDialogIds(String raw) {
    final cleaned = _extractJson(raw);
    dynamic decoded;
    try {
      decoded = jsonDecode(cleaned);
    } on FormatException {
      throw AiSortError(
        'Jawaban AI tidak bisa dibaca sebagai JSON. Coba lagi, atau lanjut manual tanpa AI.',
      );
    }
    if (decoded is! Map) {
      throw AiSortError('Jawaban AI bukan objek JSON yang diharapkan.');
    }
    final ids = <int>[];
    final dialog = decoded['dialog'] ?? decoded['dialog_ids'];
    if (dialog is List) {
      for (final value in dialog) {
        if (value is int) {
          ids.add(value);
        } else if (value is String) {
          final parsed = int.tryParse(value);
          if (parsed != null) ids.add(parsed);
        }
      }
      return ids;
    }
    final items = decoded['items'];
    if (items is List) {
      for (final entry in items) {
        if (entry is Map) {
          final id = entry['id'];
          final isDialog = entry['is_dialog'] ?? entry['isDialog'];
          if (isDialog == true && id is int) ids.add(id);
        }
      }
      return ids;
    }
    throw AiSortError(
      'Jawaban AI tidak berisi daftar dialog ("dialog" / "items").',
    );
  }

  /// Buang code fence dan ambil objek JSON pertama dari teks.
  static String _extractJson(String raw) {
    var text = raw.trim();
    // Code fence ```json ... ``` atau ``` ... ```
    final fence = RegExp(
      r'```(?:json)?\s*([\s\S]*?)```',
      caseSensitive: false,
    );
    final fenceMatch = fence.firstMatch(text);
    if (fenceMatch != null) text = fenceMatch.group(1)!.trim();
    final start = text.indexOf('{');
    final end = text.lastIndexOf('}');
    if (start >= 0 && end > start) return text.substring(start, end + 1);
    return text;
  }

  /// Pilah semua [items] dengan Gemini, per batch.
  ///
  /// [onProgress] dipanggil tiap batch selesai (selesai, total).
  /// [client] hanya untuk tes (mock); di aplikasi biarkan null.
  static Future<AiSortResult> sortItems({
    required String apiKey,
    required List<DetectedItem> items,
    String model = defaultModel,
    int batchSize = defaultBatchSize,
    String? gameHint,
    void Function(int done, int total)? onProgress,
    http.Client? client,
  }) async {
    if (apiKey.trim().isEmpty) {
      throw AiSortError(
        'API key Gemini belum diisi. Isi dulu di Langkah 2 '
        '(gratis, dari Google AI Studio), atau lanjut manual: '
        'export draft lalu kirim ke AI chat di luar APK.',
      );
    }
    if (items.isEmpty) {
      return AiSortResult(dialogIds: [], nonDialogIds: []);
    }
    final httpClient = client ?? http.Client();
    final closeClient = client == null;
    final dialogIds = <int>[];
    final rawResponses = <String>[];
    try {
      for (var start = 0; start < items.length; start += batchSize) {
        final end = (start + batchSize).clamp(0, items.length);
        final batch = items.sublist(start, end);
        final prompt = buildPrompt(batch, gameHint: gameHint);
        final uri = Uri.parse(
          '$_baseUrl/$model:generateContent?key=${apiKey.trim()}',
        );
        http.Response response;
        try {
          response = await httpClient.post(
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
                'temperature': 0.0,
                'responseMimeType': 'application/json',
              },
            }),
          );
        } on Exception catch (e) {
          throw AiSortError(
            'Tidak bisa menghubungi Gemini ($e). Periksa internet, lalu coba lagi atau lanjut manual.',
          );
        }
        if (response.statusCode == 400 || response.statusCode == 403) {
          throw AiSortError(
            'API key Gemini ditolak (HTTP ${response.statusCode}). '
            'Periksa key-nya di Google AI Studio, lalu simpan ulang.',
          );
        }
        if (response.statusCode == 429) {
          throw AiSortError(
            'Kuota gratis Gemini habis untuk hari ini (HTTP 429). '
            'Coba lagi besok, atau lanjut manual tanpa AI.',
          );
        }
        if (response.statusCode == 404) {
          throw AiSortError(
            'Model Gemini $model tidak ditemukan (HTTP 404). '
            'Google sudah memensiunkan model ini — update aplikasi '
            'ke versi terbaru yang memakai model penggantinya.',
          );
        }
        if (response.statusCode != 200) {
          throw AiSortError(
            'Gemini mengembalikan HTTP ${response.statusCode}. '
            'Coba lagi sebentar lagi.',
          );
        }
        final answer = _extractAnswerText(response.body);
        rawResponses.add(answer);
        dialogIds.addAll(parseDialogIds(answer));
        onProgress?.call(end, items.length);
      }
    } finally {
      if (closeClient) httpClient.close();
    }
    final dialogSet = dialogIds.toSet();
    final nonDialogIds = items
        .map((item) => item.id)
        .where((id) => !dialogSet.contains(id))
        .toList();
    return AiSortResult(
      dialogIds: dialogIds,
      nonDialogIds: nonDialogIds,
      rawResponse: rawResponses.join('\n'),
    );
  }

  /// Ambil teks jawaban dari body generateContent.
  static String _extractAnswerText(String body) {
    dynamic decoded;
    try {
      decoded = jsonDecode(body);
    } on FormatException {
      throw AiSortError('Jawaban Gemini tidak bisa dibaca.');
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
    throw AiSortError('Jawaban Gemini kosong / formatnya tidak dikenal.');
  }
}
