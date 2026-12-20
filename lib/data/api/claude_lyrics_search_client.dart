import 'package:dio/dio.dart';

/// Asks Claude (via its server-side web_search tool) to find a real webpage that already
/// shows a song's lyrics in the original language, a Korean reading/pronunciation guide
/// (독음), and a Korean translation together, line by line — an alternative to this app's own
/// LRCLIB+on-device pipeline for songs where a human-curated page already exists and reads
/// better. Returns the page's URL (for FullScreenLyricsPage to show in a WebView), or null if
/// Claude couldn't find a genuine match — callers should fall back to the existing pipeline
/// in that case, not treat null as an error.
class ClaudeLyricsSearchClient {
  ClaudeLyricsSearchClient({required this.apiKey, this.dio});

  final String apiKey;
  final Dio? dio;

  static const _noneFound = 'NONE';

  Future<String?> findLyricsPageUrl({
    required String title,
    required String artist,
  }) async {
    if (apiKey.isEmpty) return null;
    final client = dio ??
        Dio(BaseOptions(
          baseUrl: 'https://api.anthropic.com/v1',
          connectTimeout: const Duration(seconds: 20),
          receiveTimeout: const Duration(seconds: 45),
          headers: {
            'x-api-key': apiKey,
            'anthropic-version': '2023-06-01',
            'content-type': 'application/json',
          },
        ));
    final songDescription = artist.isEmpty ? title : '$title by $artist';
    try {
      final response = await client.post<Map<String, dynamic>>(
        '/messages',
        data: {
          'model': 'claude-opus-5',
          'max_tokens': 1024,
          'tools': [
            {'type': 'web_search_20260209', 'name': 'web_search'},
          ],
          'messages': [
            {
              'role': 'user',
              'content':
                  'Find one real, currently-live webpage that shows the song "$songDescription" '
                  'with all three of these together, line by line: (1) the original-language '
                  'lyrics, (2) a Korean pronunciation/reading guide (독음) for them, and (3) a '
                  'Korean translation. Reply with ONLY that page\'s URL and nothing else. If you '
                  'cannot find a genuine page meeting all three conditions, reply with exactly '
                  '"$_noneFound" and nothing else.',
            },
          ],
        },
      );
      final content = response.data?['content'] as List<dynamic>?;
      if (content == null) return null;
      // The response can interleave thinking/tool-use/tool-result blocks before the final
      // answer — the last `text` block is Claude's actual reply, same as the cURL extraction
      // pattern (`.content[] | select(.type == "text")`).
      String? lastText;
      for (final block in content) {
        if (block is Map && block['type'] == 'text') {
          lastText = block['text'] as String?;
        }
      }
      final answer = lastText?.trim();
      if (answer == null || answer.isEmpty || answer == _noneFound) return null;
      final uri = Uri.tryParse(answer);
      final isHttpUrl =
          uri != null && (uri.isScheme('HTTP') || uri.isScheme('HTTPS'));
      if (!isHttpUrl) return null;
      return answer;
    } on DioException {
      return null;
    }
  }
}
