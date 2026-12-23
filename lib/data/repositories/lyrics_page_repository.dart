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

/// What [LyricsPageRepository.findLyricsPageUrl] resolves to: the page [url] (null if none), plus
/// the exact [cacheKey] that result lives under in both the local Hive cache and the shared
/// Firestore `lyricsPages` collection — a caller that wants to report a problem with this result
/// (see LyricsReportService) needs this same key so the admin dashboard can find and fix the
/// right doc, even when a cover/live-version resolution means it differs from the raw
/// title/artist the caller originally asked for.
typedef LyricsLookupResult = ({String? url, String cacheKey});

/// Finds (and caches) a webpage that already shows a song's original lyrics, Korean reading,
/// and Korean translation together.
///
/// One Firestore collection (`lyricsPages`), one entry per cache key — a cover/live upload's
/// own raw title+artist key gets its own doc, holding its own copy of the answer, exactly the
/// same as the original song's key does. (An earlier version of this pointed a cover's key at a
/// separate "original" doc instead of duplicating the answer, to avoid ever double-storing a
/// url — but that extra indirection made a cover's doc easy to end up pointing at an original
/// that was never actually written anywhere, invisible to the admin dashboard. Plain duplication
/// is simpler and doesn't have that failure mode; the only cost is a few extra cheap Firestore
/// reads/writes for the minority of songs that are covers, which is fine.)
///
/// Three tiers, in order: this device's own Hive cache, the cross-device [SharedLyricsCache] (so
/// one device paying for an LLM search benefits every other install too), then the LLM search
/// itself. Cached per song (same cache key everywhere) so the same song never costs a second LLM
/// call on this device, including when nothing was found the first time: an empty string in
/// [_cacheBox] means "already searched, no page found" as distinct from "never searched" (a
/// missing key).
///
/// Neither a local miss nor a local found result is trusted forever: every explicit lookup
/// re-checks the shared cache first (a plain Firestore read — no LLM cost), and the shared cache
/// wins whenever it disagrees with what's cached locally. That's what lets a 신고하기 report
/// followed by an admin fix in Firestore — adding a url where there was none, or correcting a
/// wrong one — reach a device that already cached the old answer, not just devices that hadn't
/// looked yet. And when this device has an answer but Firestore has no doc for that key at all
/// (a legacy local-only entry, or an earlier report() that silently failed), the answer gets
/// backfilled to Firestore the first time anything touches that key, so it's never just stuck
/// invisible to the admin dashboard.
///
/// This repository only tracks the url itself — a song's report status (open/resolved, report
/// count) lives purely in Firestore and is read live from there by SongTile, not cached here;
/// that's a deliberately different, always-fresh path rather than this cache's usual
/// only-as-fresh-as-the-last-lookup convention.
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

  Future<LyricsLookupResult> findLyricsPageUrl({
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
    final existing = await _lookupUrlForKey(key);
    if (existing != null) {
      return (url: existing.isEmpty ? null : existing, cacheKey: key);
    }
    final search = _search;
    if (search == null) return (url: null, cacheKey: key);
    final LyricsSearchResult result;
    try {
      result = await search(title: lookupTitle, artist: lookupArtist);
    } catch (_) {
      // A network/API failure isn't the same claim as "this song has no page" — only a
      // genuine search result (found or the model saying so) gets cached, so a transient
      // failure here is simply retried next time instead of sticking forever as a false miss.
      return (url: null, cacheKey: key);
    }
    // The model can resolve a *different* (truer) original identity than the local heuristic
    // did — a live recording or a cover title format the regex above doesn't recognize. When it
    // does, a different cover/live upload of the very same song may already have resolved and
    // cached an answer under that canonical identity; prefer that over this device's own result
    // (and this call's own search spend) rather than risk a second, possibly-inconsistent
    // answer for what is really the same song.
    final resolvedKey = TitleNormalizer.cacheKey(result.title, result.artist);
    final existingResolved = resolvedKey == key ? null : await _lookupUrlForKey(resolvedKey);
    final String finalUrl;
    if (existingResolved != null) {
      finalUrl = existingResolved;
      await _cacheBox.put(key, finalUrl);
    } else {
      finalUrl = result.url ?? '';
      await _cacheBox.put(resolvedKey, finalUrl);
      if (key != resolvedKey) await _cacheBox.put(key, finalUrl);
      await _shared?.report(
        resolvedKey,
        result.url,
        title: result.title,
        artist: result.artist,
        rawTitle: title,
        rawArtist: artist,
      );
    }
    return (url: finalUrl.isEmpty ? null : finalUrl, cacheKey: resolvedKey);
  }

  /// [key]'s own answer — null if neither this device nor the shared cache has one yet (a
  /// genuine "don't know"), empty string for a confirmed miss, otherwise the found url. Always
  /// re-checks the shared cache (see the class doc) rather than trusting a local answer forever.
  Future<String?> _lookupUrlForKey(String key) async {
    final cached = _cacheBox.get(key);
    final shared = _shared;
    if (shared != null) {
      final sharedResult = await shared.find(key);
      if (sharedResult != null) {
        if (sharedResult != cached) await _cacheBox.put(key, sharedResult);
        return sharedResult;
      }
      // This device has its own answer but Firestore has no doc for this key at all — back-fill
      // it now (see the class doc) rather than leaving it stuck invisible to the admin
      // dashboard.
      if (cached != null) await shared.report(key, cached.isEmpty ? null : cached);
    }
    return cached;
  }
}
