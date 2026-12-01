import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:game_translator_v2/services/ai_provider.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('preset AI lain berisi Groq, OpenRouter, DeepSeek, OpenAI', () {
    final labels = AiProvider.openAiPresets.map((p) => p.label).toList();
    expect(labels, contains('Groq (gratis)'));
    expect(labels, contains('OpenRouter (ada model gratis)'));
    expect(labels, contains('DeepSeek'));
    expect(labels, contains('OpenAI (ChatGPT)'));
    for (final p in AiProvider.openAiPresets) {
      expect(p.baseUrl, startsWith('https://'));
      expect(p.exampleModel, isNotEmpty);
      expect(p.keyHint, isNotEmpty);
    }
  });

  test('generateText Gemini: 200 -> teks jawaban', () async {
    final client = MockClient((request) async {
      expect(request.url.host, 'generativelanguage.googleapis.com');
      expect(request.url.path, contains('gemini-3.5-flash-lite'));
      expect(request.url.path, contains('generateContent'));
      expect(request.url.queryParameters['key'], 'TEST_KEY');
      return http.Response(
        jsonEncode({
          'candidates': [
            {
              'content': {
                'parts': [
                  {'text': '{"dialog": [1]}'},
                ],
              },
            },
          ],
        }),
        200,
      );
    });
    const provider = AiProvider.gemini(
      apiKey: 'TEST_KEY',
      model: 'gemini-3.5-flash-lite',
    );
    final text = await provider.generateText('pilah ini', client: client);
    expect(text, '{"dialog": [1]}');
  });

  test('generateText Gemini: 404 -> error model tidak ditemukan', () async {
    final client = MockClient(
      (_) async => http.Response('{"error": {"message": "not found"}}', 404),
    );
    const provider = AiProvider.gemini(
      apiKey: 'TEST_KEY',
      model: 'gemini-2.5-flash-lite',
    );
    expect(
      () => provider.generateText('hi', client: client),
      throwsA(
        isA<AiProviderError>().having(
          (e) => e.message,
          'message',
          contains('tidak ditemukan'),
        ),
      ),
    );
  });

  test('generateText Gemini: key kosong / 403 -> error key', () async {
    const noKey = AiProvider.gemini(apiKey: '  ', model: 'gemini-3.5-flash-lite');
    expect(() => noKey.generateText('hi'), throwsA(isA<AiProviderError>()));
    final client = MockClient((_) async => http.Response('{}', 403));
    const badKey = AiProvider.gemini(apiKey: 'BAD', model: 'gemini-3.5-flash-lite');
    expect(
      () => badKey.generateText('hi', client: client),
      throwsA(isA<AiProviderError>()),
    );
  });

  test('generateText AI lain (Groq): 200 -> isi choices[0]', () async {
    final client = MockClient((request) async {
      expect(request.url.host, 'api.groq.com');
      expect(request.url.path, '/openai/v1/chat/completions');
      expect(request.headers['Authorization'], 'Bearer GROQ_KEY');
      final body = jsonDecode(request.body) as Map;
      expect(body['model'], 'llama-3.3-70b-versatile');
      expect((body['messages'] as List).first['content'], 'pilah ini');
      return http.Response(
        jsonEncode({
          'choices': [
            {
              'message': {'content': '{"dialog": [1, 2]}'},
            },
          ],
        }),
        200,
      );
    });
    const provider = AiProvider.openAi(
      apiKey: 'GROQ_KEY',
      model: 'llama-3.3-70b-versatile',
      baseUrl: 'https://api.groq.com/openai/v1',
    );
    final text = await provider.generateText('pilah ini', client: client);
    expect(text, '{"dialog": [1, 2]}');
  });

  test('generateText AI lain: 401 -> error key; 404 -> error model', () async {
    const provider = AiProvider.openAi(
      apiKey: 'KEY',
      model: 'model-tidak-ada',
      baseUrl: 'https://api.groq.com/openai/v1/',
    );
    final unauthorized = MockClient((_) async => http.Response('{}', 401));
    expect(
      () => provider.generateText('hi', client: unauthorized),
      throwsA(
        isA<AiProviderError>().having(
          (e) => e.message,
          'message',
          contains('ditolak'),
        ),
      ),
    );
    final notFound = MockClient((request) async {
      // Garis miring akhir di baseUrl dibersihkan.
      expect(request.url.path, '/openai/v1/chat/completions');
      return http.Response('{}', 404);
    });
    expect(
      () => provider.generateText('hi', client: notFound),
      throwsA(
        isA<AiProviderError>().having(
          (e) => e.message,
          'message',
          contains('tidak ditemukan'),
        ),
      ),
    );
  });
}
