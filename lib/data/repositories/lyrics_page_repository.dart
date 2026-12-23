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
/// Three tiers, in order: this device's own Hive cache, the cross-device [SharedLyricsCache]
/// (so one device paying for an LLM search benefits every other install too), then the LLM
/// search itself. Cached per song (same cache key everywhere) so the same song never costs a
/// second LLM call on this device, including when nothing was found the first time: an empty
/// string in [_cacheBox] means "already searched, no page found" as distinct from "never
/// searched" (a missing key).
///
/// Neither a local miss nor a local found result is trusted forever: every explicit lookup
/// re-checks the shared cache first (a plain Firestore read — no LLM cost), and the shared
/// cache wins whenever it disagrees with what's cached locally. That's what lets a 신고하기
/// report followed by an admin fix in Firestore — whether that's adding a URL for a song that
/// had none, or correcting a wrong/bad URL on one that already had an (incorrect) answer — reach
/// a device that already cached the old answer, not just devices that hadn't looked yet. Only
/// when the shared cache has nothing to say (offline, or no device has reported this song yet)
/// does this fall back to the local answer, and only when there's no local answer either does a
/// replay pay for a fresh LLM search.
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
    final cached = _cacheBox.get(key);
    final shared = _shared;
    if (shared != null) {
      final sharedResult = await shared.find(key);
      // The shared cache is where an admin's correction lands — whether that's turning a prior
      // miss into a found page, or fixing a wrong/bad URL on an already-found one (see
      // lyrics-admin.html) — so this always wins over whatever this device has cached locally
      // when it disagrees, even on an explicit-open that already has a local answer. Just a
      // Firestore read, never another LLM call, so re-checking it on every explicit "가사 보기"
      // open (not the passive home-screen peek — see [peekCachedUrl]) is cheap.
      if (sharedResult != null) {
        if (sharedResult != cached) await _cacheBox.put(key, sharedResult);
        return (url: sharedResult.isEmpty ? null : sharedResult, cacheKey: key);
      }
    }
    // Nothing in the shared cache to compare against (offline, or no device has reported this
    // song yet) — fall back to this device's own prior answer, if any.
    if (cached != null) {
      return (url: cached.isEmpty ? null : cached, cacheKey: key);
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
    if (resolvedKey != key) {
      final existing = _cacheBox.get(resolvedKey) ?? await shared?.find(resolvedKey);
      if (existing != null) {
        await _cacheBox.put(key, existing);
        await _cacheBox.put(resolvedKey, existing);
        return (url: existing.isEmpty ? null : existing, cacheKey: resolvedKey);
      }
    }
    await _cacheBox.put(key, result.url ?? '');
    await _cacheBox.put(resolvedKey, result.url ?? '');
    await shared?.report(resolvedKey, result.url);
    return (url: result.url, cacheKey: resolvedKey);
  }

  /// Checks only *this device's own* Hive cache — synchronous, no network call of any kind, let
  /// alone the LLM — for a passive "do we already know the answer for this song" read used by
  /// the home screen's status badge on every track change. Deliberately doesn't also re-check
  /// the shared cache the way [findLyricsPageUrl] does: that would mean every song that starts
  /// playing fires a Firestore read automatically, which is exactly the kind of "search runs on
  /// its own, without the user asking" behavior this app avoids — an admin's manual fix shows up
  /// here once the user actually opens "가사 보기" for that song (which does recheck), not before.
  /// Same convention as [findLyricsPageUrl]: null means never searched, empty string a confirmed
  /// miss, anything else the found URL.
  String? peekCachedUrl({
    required String title,
    required String artist,
  }) {
    final preResolved = TitleNormalizer.resolveCoverOriginal(title);
    final lookupTitle = preResolved?.title ?? title;
    final lookupArtist = preResolved?.artist ?? artist;
    final key = TitleNormalizer.cacheKey(lookupTitle, lookupArtist);
    return _cacheBox.get(key);
  }
}
