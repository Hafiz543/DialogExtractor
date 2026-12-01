// Daftar model Gemini yang bisa dipakai aplikasi.
//
// Google memensiunkan model tanpa pemberitahuan panjang
// (gemini-2.5-flash-lite mati 24 Nov 2026 dan semua panggilannya jadi 404),
// jadi nama model TIDAK boleh cuma di-hardcode: aplikasi memuat daftar
// model langsung dari API Google (models.list) dengan key user, dan user
// bisa mengetik nama model apa saja secara manual. Daftar preset di bawah
// hanya cadangan kalau daftar dari API belum pernah dimuat.
import 'dart:convert';

import 'package:http/http.dart' as http;

class AiModelsError implements Exception {
  AiModelsError(this.message);

  final String message;

  @override
  String toString() => 'AiModelsError: $message';
}

class AiModels {
  /// Model cadangan kalau daftar dari API belum dimuat. Semuanya model
  /// Gemini 3.x yang masih tersedia (per Des 2026); yang pertama adalah
  /// default (pengganti resmi gemini-2.5-flash-lite).
  static const List<String> presetModels = [
    'gemini-3.5-flash-lite',
    'gemini-3.8-flash',
    'gemini-3.5-flash',
    'gemini-3.6-flash',
    'gemini-3.1-flash-lite',
    'gemini-flash-lite-latest',
  ];

  static const String defaultModel = 'gemini-3.5-flash-lite';

  /// Muat semua model yang bisa dipakai key ini dari API Google.
  /// Hanya yang mendukung generateContent yang dikembalikan, tanpa
  /// awalan "models/", diurutkan alfabetis.
  static Future<List<String>> fetchAvailable({
    required String apiKey,
    http.Client? client,
  }) async {
    if (apiKey.trim().isEmpty) {
      throw AiModelsError('API key Gemini belum diisi.');
    }
    final httpClient = client ?? http.Client();
    final closeClient = client == null;
    try {
      final uri = Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/models'
        '?pageSize=1000&key=${apiKey.trim()}',
      );
      final response =
          await httpClient.get(uri).timeout(const Duration(seconds: 20));
      if (response.statusCode == 400 || response.statusCode == 403) {
        throw AiModelsError(
          'API key Gemini ditolak (HTTP ${response.statusCode}). '
          'Periksa key-nya di Google AI Studio.',
        );
      }
      if (response.statusCode != 200) {
        throw AiModelsError(
          'Tidak bisa memuat daftar model (HTTP ${response.statusCode}).',
        );
      }
      return parseModels(response.body);
    } on AiModelsError {
      rethrow;
    } on Exception catch (e) {
      throw AiModelsError('Tidak bisa menghubungi Gemini ($e).');
    } finally {
      if (closeClient) httpClient.close();
    }
  }

  /// Parse body ListModels -> nama model yang mendukung generateContent.
  static List<String> parseModels(String body) {
    dynamic decoded;
    try {
      decoded = jsonDecode(body);
    } on FormatException {
      throw AiModelsError('Daftar model dari Gemini tidak bisa dibaca.');
    }
    final models = decoded is Map ? decoded['models'] : null;
    if (models is! List) return [];
    final names = <String>{};
    for (final m in models) {
      if (m is! Map) continue;
      final methods = m['supportedGenerationMethods'];
      if (methods is List && !methods.contains('generateContent')) {
        continue;
      }
      final name = m['name'];
      if (name is String && name.startsWith('models/')) {
        names.add(name.substring('models/'.length));
      }
    }
    final sorted = names.toList()..sort();
    return sorted;
  }

  /// Muat daftar model dari server AI lain (endpoint OpenAI-compatible
  /// GET {baseUrl}/models). Mengembalikan id model, diurutkan alfabetis.
  static Future<List<String>> fetchOpenAiModels({
    required String baseUrl,
    required String apiKey,
    http.Client? client,
  }) async {
    if (apiKey.trim().isEmpty) {
      throw AiModelsError('API key belum diisi.');
    }
    var base = baseUrl.trim();
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    if (base.isEmpty) {
      throw AiModelsError('Alamat server AI lain belum diisi.');
    }
    final httpClient = client ?? http.Client();
    final closeClient = client == null;
    try {
      final uri = Uri.parse('$base/models');
      final response = await httpClient
          .get(
            uri,
            headers: {'Authorization': 'Bearer ${apiKey.trim()}'},
          )
          .timeout(const Duration(seconds: 20));
      if (response.statusCode == 401 || response.statusCode == 403) {
        throw AiModelsError(
          'API key ditolak (HTTP ${response.statusCode}). '
          'Periksa key-nya.',
        );
      }
      if (response.statusCode == 404) {
        throw AiModelsError(
          'Server $base tidak punya daftar model (HTTP 404). '
          'Periksa alamat servernya.',
        );
      }
      if (response.statusCode != 200) {
        throw AiModelsError(
          'Tidak bisa memuat daftar model (HTTP ${response.statusCode}).',
        );
      }
      return parseOpenAiModels(response.body);
    } on AiModelsError {
      rethrow;
    } on Exception catch (e) {
      throw AiModelsError('Tidak bisa menghubungi $base ($e).');
    } finally {
      if (closeClient) httpClient.close();
    }
  }

  /// Parse body GET /models OpenAI-compatible -> id model.
  static List<String> parseOpenAiModels(String body) {
    dynamic decoded;
    try {
      decoded = jsonDecode(body);
    } on FormatException {
      throw AiModelsError('Daftar model dari server AI tidak bisa dibaca.');
    }
    final data = decoded is Map ? decoded['data'] : null;
    if (data is! List) return [];
    final names = <String>{};
    for (final m in data) {
      if (m is Map && m['id'] is String) {
        names.add(m['id'] as String);
      }
    }
    final sorted = names.toList()..sort();
    return sorted;
  }
}
