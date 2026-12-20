import 'package:hive_ce_flutter/hive_flutter.dart';

import '../../core/text/title_normalizer.dart';
import '../api/claude_lyrics_search_client.dart';

/// Finds (and caches) a webpage that already shows a song's original lyrics, Korean reading,
/// and Korean translation together — see ClaudeLyricsSearchClient for how that search works.
/// Cached per song (same cache key as the lyrics box) so the same song never costs a second
/// Claude call on this device, including when nothing was found the first time: an empty
/// string in [_cacheBox] means "already searched, no page found" as distinct from "never
/// searched" (a missing key), so a confirmed miss doesn't get retried on every replay either.
class LyricsPageRepository {
  LyricsPageRepository({required this._cacheBox, this._searchClient});

  final Box<String> _cacheBox;
  final ClaudeLyricsSearchClient? _searchClient;

  Future<String?> findLyricsPageUrl({
    required String title,
    required String artist,
  }) async {
    final key = TitleNormalizer.cacheKey(title, artist);
    final cached = _cacheBox.get(key);
    if (cached != null) return cached.isEmpty ? null : cached;
    final client = _searchClient;
    if (client == null) return null;
    final url = await client.findLyricsPageUrl(title: title, artist: artist);
    await _cacheBox.put(key, url ?? '');
    return url;
  }
}
