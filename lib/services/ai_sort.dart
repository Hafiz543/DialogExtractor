// Pemilah dialog dengan AI (Gemini atau AI lain lewat AiProvider).
//
// Tahap 2 dari alur Dialog Extractor: kandidat dari Detector dikirim ke
// AI, dan AI yang menjawab mana yang dialog beneran.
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

import 'ai_provider.dart';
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

  /// Pilah semua [items] dengan AI ([provider]), per batch.
  ///
  /// [onProgress] dipanggil tiap batch selesai (selesai, total).
  /// [client] hanya untuk tes (mock); di aplikasi biarkan null.
  static Future<AiSortResult> sortItems({
    required AiProvider provider,
    required List<DetectedItem> items,
    int batchSize = defaultBatchSize,
    String? gameHint,
    void Function(int done, int total)? onProgress,
    http.Client? client,
  }) async {
    if (items.isEmpty) {
      return AiSortResult(dialogIds: [], nonDialogIds: []);
    }
    final dialogIds = <int>[];
    final rawResponses = <String>[];
    for (var start = 0; start < items.length; start += batchSize) {
      final end = (start + batchSize).clamp(0, items.length);
      final batch = items.sublist(start, end);
      final prompt = buildPrompt(batch, gameHint: gameHint);
      late final String answer;
      try {
        answer = await provider.generateText(
          prompt,
          temperature: 0.0,
          client: client,
        );
      } on AiProviderError catch (e) {
        throw AiSortError(e.message);
      }
      rawResponses.add(answer);
      dialogIds.addAll(parseDialogIds(answer));
      onProgress?.call(end, items.length);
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
}
