import 'package:hive_ce_flutter/hive_flutter.dart';

import '../../core/text/title_normalizer.dart';

/// Looks up a lyrics-page URL from whichever LLM search client is wired in — see
/// GeminiLyricsSearchClient/ClaudeLyricsSearchClient for the actual search.
typedef LyricsSearchFn = Future<String?> Function({
  required String title,
  required String artist,
});

/// Finds (and caches) a webpage that already shows a song's original lyrics, Korean reading,
/// and Korean translation together.
/// Cached per song (same cache key as the lyrics box) so the same song never costs a second
/// LLM call on this device, including when nothing was found the first time: an empty
/// string in [_cacheBox] means "already searched, no page found" as distinct from "never
/// searched" (a missing key), so a confirmed miss doesn't get retried on every replay either.
class LyricsPageRepository {
  LyricsPageRepository({required this._cacheBox, LyricsSearchFn? searchClient})
      : _search = searchClient;

  final Box<String> _cacheBox;
  final LyricsSearchFn? _search;

  Future<String?> findLyricsPageUrl({
    required String title,
    required String artist,
  }) async {
    final key = TitleNormalizer.cacheKey(title, artist);
    final cached = _cacheBox.get(key);
    if (cached != null) return cached.isEmpty ? null : cached;
    final search = _search;
    if (search == null) return null;
    final url = await search(title: title, artist: artist);
    await _cacheBox.put(key, url ?? '');
    return url;
  }
}
