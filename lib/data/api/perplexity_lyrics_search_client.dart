import 'package:dio/dio.dart';

class PerplexityLyricsSearchClient {
  PerplexityLyricsSearchClient({required this.apiKey, this.dio});

  final String apiKey;
  final Dio? dio;

  static const _model = 'perplexity/sonar';
  static const _noneFound = 'NONE';

  Future<String?> findLyricsPageUrl({
    required String title,
    required String artist,
  }) async {
    if (apiKey.isEmpty) return null;
    final client = dio ??
        Dio(BaseOptions(
          baseUrl: 'https://api.perplexity.ai',
          connectTimeout: const Duration(seconds: 20),
          receiveTimeout: const Duration(seconds: 45),
          headers: {
            'Authorization': 'Bearer $apiKey',
            'Content-Type': 'application/json',
          },
        ));
    final songDescription = artist.isEmpty ? title : '$title by $artist';
    try {
      final response = await client.post<Map<String, dynamic>>(
        '/v1/agent',
        data: {
          'model': _model,
          'input':
              'Find one real, currently-live webpage that shows the song "$songDescription" '
              'with all three of these together, line by line: (1) the original-language '
              'lyrics, (2) a Korean pronunciation/reading guide (독음) for them, and (3) a '
              'Korean translation. Check the song\'s own namu.wiki page first — its "가사" '
              'section often has all three together, maintained by editors. If you pick a '
              'namu.wiki page, find that page\'s "가사" heading\'s own section number (e.g. '
              '"3. 가사") and append "#s-N" (the matching number) to the URL so it opens '
              'scrolled straight to the lyrics instead of the top of the article. If namu.wiki '
              'doesn\'t have the song or lacks one of the three, fall back to Korean lyrics/'
              'translation blogs (e.g. tistory.com, blog.naver.com, or dedicated J-pop/K-pop '
              'lyrics-translation sites) that typically show all three together; do not '
              'waste searches on plain lyrics sites like Genius or AZLyrics that only have '
              'the original lyrics. Reply with '
              'ONLY that page\'s URL and nothing else, no citation markers. If you cannot '
              'find a genuine page meeting all three conditions, reply with exactly '
              '"$_noneFound" and nothing else.',
          'tools': [
            {'type': 'web_search'},
          ],
        },
      );
      // The top-level "output_text" shortcut some docs describe isn't actually present on
      // this endpoint — the answer lives in the last "message" item of the "output" array,
      // confirmed by inspecting a real response directly.
      final output = response.data?['output'] as List<dynamic>?;
      final message = output?.lastWhere(
        (item) => item is Map && item['type'] == 'message',
        orElse: () => null,
      );
      final content = (message is Map ? message['content'] : null) as List<dynamic>?;
      final textBlock = content?.firstWhere(
        (block) => block is Map && block['type'] == 'output_text',
        orElse: () => null,
      );
      final answer = (textBlock is Map ? textBlock['text'] as String? : null)?.trim();
      if (answer == null || answer.isEmpty || answer == _noneFound) return null;
      // Strip trailing citation markers like "[1]" the model sometimes appends despite
      // being asked not to, so the URL parses cleanly.
      final cleaned = answer.replaceAll(RegExp(r'\[\d+\]'), '').trim();
      final uri = Uri.tryParse(cleaned);
      final isHttpUrl = uri != null && (uri.isScheme('HTTP') || uri.isScheme('HTTPS'));
      if (!isHttpUrl) return null;
      return cleaned;
    } on DioException {
      return null;
    }
  }
}
