// Penyedia AI: Gemini (Google AI Studio) atau AI lain yang menyediakan
// endpoint OpenAI-compatible (/v1/chat/completions): Groq, OpenRouter,
// DeepSeek, OpenAI, dan lain-lain.
//
// Satu titik panggil untuk pilah (AiSort) dan terjemah (Translator):
// [generateText] menerima prompt dan mengembalikan teks jawaban AI,
// apa pun penyedianya. Pesan error dibuat spesifik per kasus (key
// ditolak / model tidak ditemukan / kuota habis) supaya user tahu
// apa yang harus diganti di aplikasi.
import 'dart:convert';

import 'package:http/http.dart' as http;

class AiProviderError implements Exception {
  AiProviderError(this.message);

  final String message;

  @override
  String toString() => 'AiProviderError: $message';
}

enum AiProviderKind { gemini, openAiCompatible }

/// Satu layanan AI lain dengan endpoint OpenAI-compatible.
class OpenAiPreset {
  const OpenAiPreset({
    required this.label,
    required this.baseUrl,
    required this.exampleModel,
    required this.keyHint,
  });

  final String label;
  final String baseUrl;
  final String exampleModel;

  /// Dari mana key-nya didapat (ditampilkan di UI).
  final String keyHint;
}

class AiProvider {
  const AiProvider._({
    required this.kind,
    required this.apiKey,
    required this.model,
    this.baseUrl = '',
  });

  /// Gemini via Google AI Studio.
  const AiProvider.gemini({required String apiKey, required String model})
    : this._(kind: AiProviderKind.gemini, apiKey: apiKey, model: model);

  /// AI lain via endpoint OpenAI-compatible. [baseUrl] tanpa garis
  /// miring di akhir, mis. https://api.groq.com/openai/v1
  const AiProvider.openAi({
    required String apiKey,
    required String model,
    required String baseUrl,
  }) : this._(
         kind: AiProviderKind.openAiCompatible,
         apiKey: apiKey,
         model: model,
         baseUrl: baseUrl,
       );

  final AiProviderKind kind;
  final String apiKey;
  final String model;
  final String baseUrl;

  /// Nama yang ditampilkan di UI / status.
  String get label =>
      kind == AiProviderKind.gemini ? 'Gemini' : 'AI lain ($model)';

  /// Layanan AI lain yang dikenal, dengan contoh model gratis/murah.
  static const List<OpenAiPreset> openAiPresets = [
    OpenAiPreset(
      label: 'Groq (gratis)',
      baseUrl: 'https://api.groq.com/openai/v1',
      exampleModel: 'llama-3.3-70b-versatile',
      keyHint: 'Gratis di console.groq.com',
    ),
    OpenAiPreset(
      label: 'OpenRouter (ada model gratis)',
      baseUrl: 'https://openrouter.ai/api/v1',
      exampleModel: 'meta-llama/llama-3.3-70b-instruct:free',
      keyHint: 'Gratis di openrouter.ai (model :free)',
    ),
    OpenAiPreset(
      label: 'DeepSeek',
      baseUrl: 'https://api.deepseek.com/v1',
      exampleModel: 'deepseek-chat',
      keyHint: 'Murah di platform.deepseek.com',
    ),
    OpenAiPreset(
      label: 'OpenAI (ChatGPT)',
      baseUrl: 'https://api.openai.com/v1',
      exampleModel: 'gpt-4o-mini',
      keyHint: 'Berbayar di platform.openai.com',
    ),
  ];

  static String _cleanBaseUrl(String url) {
    var cleaned = url.trim();
    while (cleaned.endsWith('/')) {
      cleaned = cleaned.substring(0, cleaned.length - 1);
    }
    return cleaned;
  }

  /// Kirim [prompt] ke AI dan kembalikan teks jawabannya.
  ///
  /// [client] hanya untuk tes (mock); di aplikasi biarkan null.
  Future<String> generateText(
    String prompt, {
    double temperature = 0.0,
    http.Client? client,
  }) async {
    if (apiKey.trim().isEmpty) {
      throw AiProviderError(
        'API key belum diisi. Isi dulu di Langkah 2, '
        'atau lanjut manual tanpa AI.',
      );
    }
    if (model.trim().isEmpty) {
      throw AiProviderError('Nama model belum diisi.');
    }
    final httpClient = client ?? http.Client();
    final closeClient = client == null;
    try {
      if (kind == AiProviderKind.gemini) {
        return await _generateGemini(prompt, temperature, httpClient);
      }
      return await _generateOpenAi(prompt, temperature, httpClient);
    } finally {
      if (closeClient) httpClient.close();
    }
  }

  Future<String> _generateGemini(
    String prompt,
    double temperature,
    http.Client httpClient,
  ) async {
    final uri = Uri.parse(
      'https://generativelanguage.googleapis.com/v1beta/models/'
      '${model.trim()}:generateContent?key=${apiKey.trim()}',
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
            'temperature': temperature,
            'responseMimeType': 'application/json',
          },
        }),
      );
    } on Exception catch (e) {
      throw AiProviderError('Tidak bisa menghubungi Gemini ($e).');
    }
    if (response.statusCode == 400 || response.statusCode == 403) {
      throw AiProviderError(
        'API key Gemini ditolak (HTTP ${response.statusCode}). '
        'Periksa key-nya di Google AI Studio, lalu simpan ulang.',
      );
    }
    if (response.statusCode == 404) {
      throw AiProviderError(
        'Model Gemini $model tidak ditemukan (HTTP 404). '
        'Google sudah memensiunkan model ini — ganti model di Langkah 2.',
      );
    }
    if (response.statusCode == 429) {
      throw AiProviderError(
        'Kuota gratis Gemini habis untuk hari ini (HTTP 429). '
        'Coba lagi besok, atau ganti penyedia AI di Langkah 2.',
      );
    }
    if (response.statusCode != 200) {
      throw AiProviderError(
        'Gemini mengembalikan HTTP ${response.statusCode}. '
        'Coba lagi sebentar lagi.',
      );
    }
    dynamic decoded;
    try {
      decoded = jsonDecode(response.body);
    } on FormatException {
      throw AiProviderError('Jawaban Gemini tidak bisa dibaca.');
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
    throw AiProviderError('Jawaban Gemini kosong / formatnya tidak dikenal.');
  }

  Future<String> _generateOpenAi(
    String prompt,
    double temperature,
    http.Client httpClient,
  ) async {
    final base = _cleanBaseUrl(baseUrl);
    if (base.isEmpty) {
      throw AiProviderError('Alamat server AI lain belum diisi.');
    }
    final uri = Uri.parse('$base/chat/completions');
    http.Response response;
    try {
      response = await httpClient.post(
        uri,
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer ${apiKey.trim()}',
        },
        body: jsonEncode({
          'model': model.trim(),
          'messages': [
            {'role': 'user', 'content': prompt},
          ],
          'temperature': temperature,
        }),
      );
    } on Exception catch (e) {
      throw AiProviderError(
        'Tidak bisa menghubungi $base ($e). Periksa alamat server dan internet.',
      );
    }
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw AiProviderError(
        'API key ditolak (HTTP ${response.statusCode}). '
        'Periksa key-nya, lalu simpan ulang.',
      );
    }
    if (response.statusCode == 404) {
      throw AiProviderError(
        'Model $model tidak ditemukan di $base (HTTP 404). '
        'Periksa nama model atau alamat servernya.',
      );
    }
    if (response.statusCode == 429) {
      throw AiProviderError(
        'Kuota / batas request habis (HTTP 429). '
        'Coba lagi nanti, atau ganti penyedia AI di Langkah 2.',
      );
    }
    if (response.statusCode != 200) {
      throw AiProviderError(
        'Server AI mengembalikan HTTP ${response.statusCode}. '
        'Coba lagi sebentar lagi.',
      );
    }
    dynamic decoded;
    try {
      decoded = jsonDecode(response.body);
    } on FormatException {
      throw AiProviderError('Jawaban AI tidak bisa dibaca.');
    }
    try {
      final choices = decoded['choices'] as List;
      final message = choices.first['message'] as Map;
      final text = message['content'];
      if (text is String && text.isNotEmpty) return text;
    } on Exception {
      // Jatuh ke error di bawah.
    }
    throw AiProviderError('Jawaban AI kosong / formatnya tidak dikenal.');
  }
}
