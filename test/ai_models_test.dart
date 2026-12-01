import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:game_translator_v2/services/ai_models.dart';
import 'package:game_translator_v2/services/ai_sort.dart';
import 'package:game_translator_v2/services/translator.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('presetModels berisi default dan default service sama', () {
    expect(AiModels.presetModels, contains(AiModels.defaultModel));
    expect(AiModels.defaultModel, 'gemini-3.5-flash-lite');
    // Penjaga supaya default di service pilah/terjemah tidak lepas
    // dari default di AiModels (satu sumber kebenaran model).
    expect(AiSortService.defaultModel, AiModels.defaultModel);
    expect(Translator.defaultModel, AiModels.defaultModel);
  });

  test('parseModels: hanya yang mendukung generateContent, tanpa awalan', () {
    final body = jsonEncode({
      'models': [
        {
          'name': 'models/gemini-3.5-flash-lite',
          'supportedGenerationMethods': ['generateContent'],
        },
        {
          'name': 'models/gemini-3.8-flash',
          'supportedGenerationMethods': ['generateContent', 'countTokens'],
        },
        {
          'name': 'models/text-embedding-004',
          'supportedGenerationMethods': ['embedContent'],
        },
        {
          'name': 'models/gemini-2.5-flash-lite',
          'supportedGenerationMethods': ['generateContent'],
        },
      ],
    });
    expect(AiModels.parseModels(body), [
      'gemini-2.5-flash-lite',
      'gemini-3.5-flash-lite',
      'gemini-3.8-flash',
    ]);
  });

  test('parseModels: body rusak -> AiModelsError; tanpa models -> []', () {
    expect(() => AiModels.parseModels('bukan json'), throwsA(isA<AiModelsError>()));
    expect(AiModels.parseModels('{}'), isEmpty);
    expect(AiModels.parseModels('{"models": []}'), isEmpty);
  });

  test('fetchAvailable dengan mock: kirim key, parse daftar model', () async {
    final client = MockClient((request) async {
      expect(request.url.host, 'generativelanguage.googleapis.com');
      expect(request.url.path, contains('/v1beta/models'));
      expect(request.url.queryParameters['key'], 'TEST_KEY');
      return http.Response(
        jsonEncode({
          'models': [
            {
              'name': 'models/gemini-3.5-flash-lite',
              'supportedGenerationMethods': ['generateContent'],
            },
            {
              'name': 'models/gemini-3.8-flash',
              'supportedGenerationMethods': ['generateContent'],
            },
          ],
        }),
        200,
      );
    });
    final models = await AiModels.fetchAvailable(apiKey: 'TEST_KEY', client: client);
    expect(models, ['gemini-3.5-flash-lite', 'gemini-3.8-flash']);
  });

  test('fetchAvailable tanpa key / key ditolak -> AiModelsError', () async {
    expect(
      () => AiModels.fetchAvailable(apiKey: '  '),
      throwsA(isA<AiModelsError>()),
    );
    final client = MockClient((_) async => http.Response('{}', 403));
    expect(
      () => AiModels.fetchAvailable(apiKey: 'BAD_KEY', client: client),
      throwsA(isA<AiModelsError>()),
    );
  });

  test('parseOpenAiModels: ambil id dari data, diurutkan', () {
    final body = jsonEncode({
      'data': [
        {'id': 'llama-3.3-70b-versatile'},
        {'id': 'deepseek-chat'},
        {'id': 'llama-3.3-70b-versatile'},
      ],
    });
    expect(AiModels.parseOpenAiModels(body), [
      'deepseek-chat',
      'llama-3.3-70b-versatile',
    ]);
    expect(AiModels.parseOpenAiModels('{}'), isEmpty);
  });

  test('fetchOpenAiModels dengan mock: Bearer + path /models', () async {
    final client = MockClient((request) async {
      expect(request.url.host, 'api.groq.com');
      expect(request.url.path, '/openai/v1/models');
      expect(request.headers['Authorization'], 'Bearer GROQ_KEY');
      return http.Response(
        jsonEncode({
          'data': [
            {'id': 'llama-3.3-70b-versatile'},
            {'id': 'mixtral-8x7b-32768'},
          ],
        }),
        200,
      );
    });
    final models = await AiModels.fetchOpenAiModels(
      baseUrl: 'https://api.groq.com/openai/v1/',
      apiKey: 'GROQ_KEY',
      client: client,
    );
    expect(models, ['llama-3.3-70b-versatile', 'mixtral-8x7b-32768']);
  });
}
