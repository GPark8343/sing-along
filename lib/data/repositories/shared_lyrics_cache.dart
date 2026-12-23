import 'package:cloud_firestore/cloud_firestore.dart';

/// A Firestore-backed lyrics-page lookup shared across every install of this app — once one
/// device pays for an LLM search for a song, every other device benefits from the same result
/// for free. A single collection: each doc's `url` field is either the found page, or an empty
/// string for a confirmed miss — the same admin-facing shape the 관리자 dashboard reads and
/// edits directly (see admin/lyrics-admin.html), so a doc with an empty `url` is exactly "needs
/// attention" from that page's point of view. Firestore security rules allow any client to
/// create a new doc but only the authenticated admin to update one — so a device can contribute
/// a new song's result, and only the admin tool can correct an existing entry. The one
/// exception is a signed-in user reporting a problem (see LyricsReportService), which may also
/// bump `reportCount`/`lastReportedAt` on an existing doc — that data isn't read through this
/// class, though; SongTile reads it live from Firestore directly instead.
class SharedLyricsCache {
  SharedLyricsCache({FirebaseFirestore? firestore}) : _firestoreOverride = firestore;

  // Only resolved to FirebaseFirestore.instance lazily, on first actual use (not at
  // construction) — widget tests construct the full app (and this class along with it)
  // without ever calling Firebase.initializeApp(), which FirebaseFirestore.instance requires;
  // since those tests never trigger a real lyrics lookup, this way they never touch it either.
  final FirebaseFirestore? _firestoreOverride;
  FirebaseFirestore get _firestore => _firestoreOverride ?? FirebaseFirestore.instance;

  CollectionReference<Map<String, dynamic>> get _collection =>
      _firestore.collection('lyricsPages');

  /// The shared result for [cacheKey] — null if no device has reported one yet (including on a
  /// read failure: offline, rules rejected it, ...), or the reported value otherwise: an empty
  /// string means a confirmed miss (same empty-string-sentinel convention the local Hive cache
  /// uses), anything else is the found URL.
  Future<String?> find(String cacheKey) async {
    try {
      final doc = await _collection.doc(cacheKey).get();
      if (!doc.exists) return null;
      return (doc.data()?['url'] as String?) ?? '';
    } catch (_) {
      return null;
    }
  }

  /// Reports this device's own result (found or confirmed-miss) for future devices — a
  /// best-effort write: this collection is a bonus for other installs, not something this
  /// device's own result depends on, so a failure here (offline, a duplicate another device
  /// already created, ...) is swallowed rather than surfaced.
  ///
  /// [title]/[artist] are the resolved original identity this result is actually filed under;
  /// [rawTitle]/[rawArtist] are the as-played metadata that led here, when they differ from the
  /// resolved identity (e.g. a cover/live upload's own title) — kept so the admin dashboard has
  /// the real title/artist text to show instead of having to reverse a normalized cache key,
  /// especially useful on a miss, where there's no page to open and check for the real name.
  /// [updatedAt] is always set to the server time, so the admin dashboard can tell a stale entry
  /// from a fresh one.
  Future<void> report(
    String cacheKey,
    String? url, {
    String? title,
    String? artist,
    String? rawTitle,
    String? rawArtist,
  }) async {
    try {
      final data = <String, dynamic>{
        'url': url ?? '',
        'updatedAt': FieldValue.serverTimestamp(),
      };
      if (title != null) data['title'] = title;
      if (artist != null) data['artist'] = artist;
      if (rawTitle != null && rawTitle != title) data['rawTitle'] = rawTitle;
      if (rawArtist != null && rawArtist != artist) data['rawArtist'] = rawArtist;
      await _collection.doc(cacheKey).set(data, SetOptions(merge: true));
    } catch (_) {
      // See above — silently fine either way.
    }
  }
}
