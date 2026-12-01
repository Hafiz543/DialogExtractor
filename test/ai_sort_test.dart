import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:game_translator_v2/services/ai_provider.dart';
import 'package:game_translator_v2/services/ai_sort.dart';
import 'package:game_translator_v2/services/detector.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

DetectedItem _item(int id, String text) => DetectedItem(
  id: id,
  file: 'game.json',
  location: 'events[0].list[$id]',
  text: text,
  kind: 'json',
);

void main() {
  test('parseDialogIds: JSON murni', () {
    expect(AiSortService.parseDialogIds('{"dialog": [1, 3, 5]}'), [1, 3, 5]);
  });

  test('parseDialogIds: JSON di dalam code fence', () {
    expect(
      AiSortService.parseDialogIds(
        'Berikut hasilnya:\n```json\n{"dialog": [2, 4]}\n```',
      ),
      [2, 4],
    );
  });

  test('parseDialogIds: bentuk items dengan is_dialog', () {
    expect(
      AiSortService.parseDialogIds(
        '{"items": [{"id": 1, "is_dialog": true}, {"id": 2, "is_dialog": false}]}',
      ),
      [1],
    );
  });

  test('parseDialogIds: jawaban rusak -> AiSortError', () {
    expect(
      () => AiSortService.parseDialogIds('maaf, saya tidak bisa menjawab'),
      throwsA(isA<AiSortError>()),
    );
    expect(
      () => AiSortService.parseDialogIds('{"tidak_ada": []}'),
      throwsA(isA<AiSortError>()),
    );
  });

  test('buildPrompt memuat semua id dan teks batch', () {
    final prompt = AiSortService.buildPrompt([
      _item(1, 'Hello, traveler.'),
      _item(2, 'BGM_Title'),
    ]);
    expect(prompt, contains('1. Hello, traveler.'));
    expect(prompt, contains('2. BGM_Title'));
    expect(prompt, contains('"dialog"'));
  });

  test('sortItems dengan mock Gemini: dialog vs bukan', () async {
    final client = MockClient((request) async {
      expect(request.url.path, contains('generateContent'));
      expect(request.url.queryParameters['key'], 'TEST_KEY');
      final body = jsonEncode({
        'candidates': [
          {
            'content': {
              'parts': [
                {'text': '{"dialog": [1, 3]}'},
              ],
            },
          },
        ],
      });
      return http.Response(body, 200);
    });
    final result = await AiSortService.sortItems(
      provider: const AiProvider.gemini(
        apiKey: 'TEST_KEY',
        model: 'gemini-3.5-flash-lite',
      ),
      items: [
        _item(1, 'Hello, traveler.'),
        _item(2, 'BGM_Title'),
        _item(3, 'Goodbye for now.'),
      ],
      client: client,
    );
    expect(result.dialogIds, [1, 3]);
    expect(result.nonDialogIds, [2]);
  });

  test('sortItems dengan mock AI lain: jawaban choices[0]', () async {
    final client = MockClient((request) async {
      expect(request.url.path, contains('chat/completions'));
      return http.Response(
        jsonEncode({
          'choices': [
            {
              'message': {'content': '{"dialog": [1]}'},
            },
          ],
        }),
        200,
      );
    });
    final result = await AiSortService.sortItems(
      provider: const AiProvider.openAi(
        apiKey: 'KEY',
        model: 'llama-3.3-70b-versatile',
        baseUrl: 'https://api.groq.com/openai/v1',
      ),
      items: [_item(1, 'Hello, traveler.'), _item(2, 'BGM_Title')],
      client: client,
    );
    expect(result.dialogIds, [1]);
    expect(result.nonDialogIds, [2]);
  });

  test('sortItems tanpa API key -> AiSortError yang jelas', () async {
    expect(
      () => AiSortService.sortItems(
        provider: const AiProvider.gemini(
          apiKey: '',
          model: 'gemini-3.5-flash-lite',
        ),
        items: [_item(1, 'Hi there.')],
      ),
      throwsA(isA<AiSortError>()),
    );
  });

  test('sortItems HTTP 429 -> AiSortError kuota habis', () async {
    final client = MockClient((_) async => http.Response('{}', 429));
    expect(
      () => AiSortService.sortItems(
        provider: const AiProvider.gemini(
          apiKey: 'TEST_KEY',
          model: 'gemini-3.5-flash-lite',
        ),
        items: [_item(1, 'Hi there.')],
        client: client,
      ),
      throwsA(isA<AiSortError>()),
    );
  });
}
