import 'package:hive_ce_flutter/hive_flutter.dart';

import '../../core/text/title_normalizer.dart';
import 'shared_lyrics_cache.dart';

/// What a [LyricsSearchFn] call resolves to: the song's *true* original title/artist (which may
/// differ from what was asked for — e.g. a cover or live-performance upload — see
/// PerplexityLyricsSearchClient) plus the lyrics page it found for that original, or a null
/// [url] if none was found. [title]/[artist] are always populated (never a miss on their own)
/// so a lookup that couldn't find a page still tells the caller what song it was actually about.
typedef LyricsSearchResult = ({String title, String artist, String? url});

/// Looks up a lyrics-page URL from whichever LLM search client is wired in — see
/// PerplexityLyricsSearchClient for the actual search (and cover/live-version resolution).
typedef LyricsSearchFn = Future<LyricsSearchResult> Function({
  required String title,
  required String artist,
});

/// Finds (and caches) a webpage that already shows a song's original lyrics, Korean reading,
/// and Korean translation together.
/// Three tiers, in order: this device's own Hive cache, the cross-device [SharedLyricsCache]
/// (so one device paying for an LLM search benefits every other install too), then the LLM
/// search itself. Cached per song (same cache key everywhere) so the same song never costs a
/// second LLM call on this device, including when nothing was found the first time: an empty
/// string in [_cacheBox] means "already searched, no page found" as distinct from "never
/// searched" (a missing key).
///
/// A *local* miss is deliberately not trusted forever the way a local *found* result is: it
/// still re-checks the shared cache every time (a plain Firestore read — no LLM cost) before
/// giving up, specifically so a 신고하기 report followed by someone manually adding the correct
/// URL to Firestore reaches a device that already cached its own miss, not just devices that
/// hadn't looked yet. Only once both this device's own cache *and* the shared cache agree
/// there's no page does a replay skip straight to "not found" without hitting the network.
class LyricsPageRepository {
  LyricsPageRepository({
    required this._cacheBox,
    LyricsSearchFn? searchClient,
    SharedLyricsCache? sharedCache,
  }) : _search = searchClient,
       _shared = sharedCache;

  final Box<String> _cacheBox;
  final LyricsSearchFn? _search;
  final SharedLyricsCache? _shared;

  Future<String?> findLyricsPageUrl({
    required String title,
    required String artist,
  }) async {
    // A cover/live-upload's own title often names the original song/artist (or at least hints
    // this isn't the original) — this free, local pass catches the common bracketed-title
    // pattern before ever calling the LLM, so caching and searching happen under the song that
    // actually has lyrics rather than whichever cover upload happened to be playing.
    final preResolved = TitleNormalizer.resolveCoverOriginal(title);
    final lookupTitle = preResolved?.title ?? title;
    final lookupArtist = preResolved?.artist ?? artist;
    final key = TitleNormalizer.cacheKey(lookupTitle, lookupArtist);
    final cached = _cacheBox.get(key);
    // A locally *found* result is trusted immediately — only a miss (or never having searched
    // at all) falls through to re-check the shared cache below.
    if (cached != null && cached.isNotEmpty) return cached;
    final shared = _shared;
    if (shared != null) {
      final sharedResult = await shared.find(key);
      if (sharedResult != null) {
        if (sharedResult.isNotEmpty || cached == null) {
          await _cacheBox.put(key, sharedResult);
        }
        return sharedResult.isEmpty ? null : sharedResult;
      }
    }
    // Both caches agree (or the shared one simply has nothing to add) that this device's own
    // prior miss stands — not worth paying for another search over.
    if (cached != null) return null;
    final search = _search;
    if (search == null) return null;
    final LyricsSearchResult result;
    try {
      result = await search(title: lookupTitle, artist: lookupArtist);
    } catch (_) {
      // A network/API failure isn't the same claim as "this song has no page" — only a
      // genuine search result (found or the model saying so) gets cached, so a transient
      // failure here is simply retried next time instead of sticking forever as a false miss.
      return null;
    }
    // The model can resolve a *different* (truer) original identity than the local heuristic
    // did — a live recording or a cover title format the regex above doesn't recognize. When it
    // does, a different cover/live upload of the very same song may already have resolved and
    // cached an answer under that canonical identity; prefer that over this device's own result
    // (and this call's own search spend) rather than risk a second, possibly-inconsistent
    // answer for what is really the same song.
    final resolvedKey = TitleNormalizer.cacheKey(result.title, result.artist);
    if (resolvedKey != key) {
      final existing = _cacheBox.get(resolvedKey) ?? await shared?.find(resolvedKey);
      if (existing != null) {
        await _cacheBox.put(key, existing);
        await _cacheBox.put(resolvedKey, existing);
        return existing.isEmpty ? null : existing;
      }
    }
    await _cacheBox.put(key, result.url ?? '');
    await _cacheBox.put(resolvedKey, result.url ?? '');
    await shared?.report(resolvedKey, result.url);
    return result.url;
  }

  /// Checks only the local and shared caches — never calls the LLM — for a passive "do we
  /// already know the answer for this song" read, e.g. a home-screen status badge that
  /// shouldn't itself trigger (and pay for) a search just because a song started playing.
  /// Same convention as [findLyricsPageUrl]: null means neither cache has an answer yet, an
  /// empty string means a confirmed miss, anything else is the found URL. A local miss still
  /// re-checks the shared cache (same reasoning as [findLyricsPageUrl]) so a status badge can
  /// flip from "못 찾음" to found after a report gets manually corrected in Firestore, without
  /// needing the user to open the song again first.
  Future<String?> peekCachedUrl({
    required String title,
    required String artist,
  }) async {
    final preResolved = TitleNormalizer.resolveCoverOriginal(title);
    final lookupTitle = preResolved?.title ?? title;
    final lookupArtist = preResolved?.artist ?? artist;
    final key = TitleNormalizer.cacheKey(lookupTitle, lookupArtist);
    final cached = _cacheBox.get(key);
    if (cached != null && cached.isNotEmpty) return cached;
    final sharedResult = await _shared?.find(key);
    if (sharedResult != null && sharedResult.isNotEmpty) {
      await _cacheBox.put(key, sharedResult);
      return sharedResult;
    }
    return cached ?? sharedResult;
  }
}
