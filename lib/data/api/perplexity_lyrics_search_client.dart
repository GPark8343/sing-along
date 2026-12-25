import 'dart:convert';

import 'package:dio/dio.dart';

import '../repositories/lyrics_page_repository.dart';

class PerplexityLyricsSearchClient {
  PerplexityLyricsSearchClient({required this.apiKey, this.dio});

  final String apiKey;
  final Dio? dio;

  static const _model = 'perplexity/sonar';

  /// Resolves [title]/[artist] (raw metadata from a music app — which may already be the
  /// original song, or a cover/live/alternate-performer version) to the song's true original
  /// title and artist, then finds a lyrics page for that original. The resolved identity is
  /// always returned (even on a miss) so a cover upload's lookup gets cached under the same key
  /// as the original song and any other cover of it — see LyricsPageRepository.
  Future<LyricsSearchResult> findLyricsPageUrl({
    required String title,
    required String artist,
  }) async {
    if (apiKey.isEmpty) return (title: title, artist: artist, url: null);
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
    // A DioException (timeout, 5xx, rate limit, ...) is deliberately left to propagate rather
    // than being swallowed into a "not found" return here — LyricsPageRepository only caches a
    // miss when the model itself said so, so a transient network failure gets retried next time
    // instead of being mistaken for "this song genuinely has no page" forever.
    final response = await client.post<Map<String, dynamic>>(
      '/v1/agent',
      data: {
        'model': _model,
        'input':
            'You\'re given the raw title "$title" and artist "$artist" of a track from a '
            'music app. This might already be the original song, or it could be a cover, a '
            'live performance, or a different performer\'s version — common on YouTube Music, '
            'where these often get retitled (e.g. "Song [Live]") or uploaded under a cover '
            'channel\'s own artist credit. First work out the song\'s true original studio '
            'title and original artist — the one who wrote/first released it — keeping the '
            'given title/artist as-is if they already look original. Then find one real, '
            'currently-live webpage that shows THAT original song\'s lyrics with all three of '
            'these together, line by line: (1) the original-language lyrics, (2) a Korean '
            'pronunciation/reading guide (독음) for them, and (3) a Korean translation. Favor '
            'Korean lyrics/translation blogs (e.g. tistory.com, blog.naver.com, '
            'vocaro.wikidot.com (for Vocaloid/Niconico-originated songs), or dedicated '
            'J-pop/K-pop lyrics-translation sites) that typically show all three together; do '
            'not waste searches on plain lyrics sites like Genius or AZLyrics that only have '
            'the original lyrics. Never pick a page from tintpop.app or conansjh20.com (its '
            'J-POP 가사나라 section has a persistent YouTube embed that covers roughly half the '
            'lyrics in a mobile WebView, making the page unusable even though the text is '
            'technically all there), or from yure.me (its pages hang on a perpetual loading '
            'state in a mobile WebView and never actually render). Respond with ONLY a '
            'single JSON object and nothing else — no markdown code fences, no commentary — '
            'in exactly this shape: {"title": "<resolved original title>", "artist": '
            '"<resolved original artist>", "url": "<page url>"}. If you cannot find a genuine '
            'page meeting all three conditions, use the same shape with "url": null.',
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
    if (answer == null || answer.isEmpty) return (title: title, artist: artist, url: null);
    final parsed = _parseJson(answer);
    final resolvedTitle = (parsed?['title'] as String?)?.trim();
    final resolvedArtist = (parsed?['artist'] as String?)?.trim();
    final rawUrl = (parsed?['url'] as String?)?.trim();
    // Falls back to the raw title/artist this device already had if the model's JSON is
    // malformed or missing a field — a parse failure isn't reason to lose the cache key too.
    final finalTitle = (resolvedTitle == null || resolvedTitle.isEmpty) ? title : resolvedTitle;
    final finalArtist =
        (resolvedArtist == null || resolvedArtist.isEmpty) ? artist : resolvedArtist;
    if (rawUrl == null || rawUrl.isEmpty) {
      return (title: finalTitle, artist: finalArtist, url: null);
    }
    final uri = Uri.tryParse(rawUrl);
    final isHttpUrl = uri != null && (uri.isScheme('HTTP') || uri.isScheme('HTTPS'));
    if (!isHttpUrl) return (title: finalTitle, artist: finalArtist, url: null);
    // Despite being told to only report a page it actually found via search, the model can
    // still fabricate a plausible-looking URL that was never a real search result (seen in
    // practice: a dead tistory.com/entry/... link with a title shaped like a real post). A
    // quick existence check catches that before a broken page ever reaches the webview.
    if (!await _urlExists(rawUrl)) return (title: finalTitle, artist: finalArtist, url: null);
    return (title: finalTitle, artist: finalArtist, url: rawUrl);
  }

  // The model is told to reply with raw JSON, but models occasionally wrap it in a markdown
  // code fence anyway despite that instruction — stripped here rather than tightening the
  // prompt further, since a wrapped-but-otherwise-valid reply shouldn't be treated as a parse
  // failure.
  static Map<String, dynamic>? _parseJson(String text) {
    var candidate = text.trim();
    if (candidate.startsWith('```')) {
      candidate = candidate.replaceFirst(RegExp(r'^```[a-zA-Z]*\n?'), '');
      candidate = candidate.replaceFirst(RegExp(r'```\s*$'), '');
    }
    try {
      final decoded = jsonDecode(candidate);
      return decoded is Map<String, dynamic> ? decoded : null;
    } on FormatException {
      return null;
    }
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
