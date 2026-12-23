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
    // A DioException (timeout, 5xx, rate limit, ...) is deliberately left to propagate rather
    // than being swallowed into a null "not found" return here — LyricsPageRepository only
    // caches a miss when the model itself said so, so a transient network failure gets retried
    // next time instead of being mistaken for "this song genuinely has no page" forever.
    final response = await client.post<Map<String, dynamic>>(
      '/v1/agent',
      data: {
        'model': _model,
        'input':
            'Find one real, currently-live webpage that shows the song "$songDescription" '
            'with all three of these together, line by line: (1) the original-language '
            'lyrics, (2) a Korean pronunciation/reading guide (독음) for them, and (3) a '
            'Korean translation. Check the song\'s own namu.wiki page first — its "가사" '
            'section often has all three together, maintained by editors. Only count this if '
            'the page is specifically about the song itself and its "가사" section actually '
            'contains the lyrics — not an album/OST/soundtrack page that merely lists the '
            'song\'s title as one track among others with no lyrics shown. If namu.wiki '
            'doesn\'t have the song or lacks one of the three, fall back to Korean lyrics/'
            'translation blogs (e.g. tistory.com, blog.naver.com, or dedicated J-pop/K-pop '
            'lyrics-translation sites) that typically show all three together; do not '
            'waste searches on plain lyrics sites like Genius or AZLyrics that only have '
            'the original lyrics. Never pick a page from tintpop.app. Reply with '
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
    // Despite being told to only report a page it actually found via search, the model can
    // still fabricate a plausible-looking URL that was never a real search result (seen in
    // practice: a dead tistory.com/entry/... link with a title shaped like a real post). A
    // quick existence check catches that before a broken page ever reaches the webview.
    if (!await _urlExists(cleaned)) return null;
    return cleaned;
  }

  // A separate, unauthenticated client — this must never carry the Perplexity bearer token,
  // since it's used to probe arbitrary third-party URLs the model returned.
  static Future<bool> _urlExists(String url) async {
    try {
      final probe = Dio(BaseOptions(
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 10),
        followRedirects: true,
        validateStatus: (_) => true,
        headers: {
          'User-Agent':
              'Mozilla/5.0 (Linux; Android 10; Mobile) AppleWebKit/537.36 '
              '(KHTML, like Gecko) Chrome/120.0 Mobile Safari/537.36',
        },
      ));
      final response = await probe.get<void>(url);
      final status = response.statusCode ?? 200;
      return status < 400;
    } catch (_) {
      // The check itself failing (timeout, blocked probe, DNS, ...) isn't proof the page is
      // fake — only a definite 4xx/5xx response is treated as that, so a flaky verification
      // request doesn't risk hiding (and permanently caching as "not found") a page that's
      // actually fine.
      return true;
    }
  }
}
