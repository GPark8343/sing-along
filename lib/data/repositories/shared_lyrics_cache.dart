import 'package:cloud_firestore/cloud_firestore.dart';

/// A Firestore-backed lyrics-page lookup shared across every install of this app — once one
/// device pays for an LLM search for a song, every other device benefits from the same result
/// for free. Kept as two separate collections rather than one — a found page's URL and a
/// confirmed "nothing exists for this song" are different enough claims that mixing them under
/// one empty-string sentinel made the data awkward to browse/audit directly in the Firestore
/// console. Firestore security rules enforce "create only, never update/delete" on both, so a
/// device can contribute a new song's result but can't tamper with one another device already
/// reported.
class SharedLyricsCache {
  SharedLyricsCache({FirebaseFirestore? firestore}) : _firestoreOverride = firestore;

  // Only resolved to FirebaseFirestore.instance lazily, on first actual use (not at
  // construction) — widget tests construct the full app (and this class along with it)
  // without ever calling Firebase.initializeApp(), which FirebaseFirestore.instance requires;
  // since those tests never trigger a real lyrics lookup, this way they never touch it either.
  final FirebaseFirestore? _firestoreOverride;
  FirebaseFirestore get _firestore => _firestoreOverride ?? FirebaseFirestore.instance;

  CollectionReference<Map<String, dynamic>> get _foundCollection =>
      _firestore.collection('lyricsPages');
  CollectionReference<Map<String, dynamic>> get _notFoundCollection =>
      _firestore.collection('lyricsPagesNotFound');

  /// The shared result for [cacheKey] — null if no device has reported one yet (including on a
  /// read failure: offline, rules rejected it, ...), or the reported value otherwise: an empty
  /// string means "a device searched and confirmed no page exists" (present in
  /// [_notFoundCollection]), same empty-string-sentinel convention the local Hive cache uses, so
  /// a caller can tell "nothing shared yet" (null, falls through to its own search) apart from
  /// "shared cache confirms this has no page" (empty string, same as a local confirmed miss).
  Future<String?> find(String cacheKey) async {
    try {
      final foundDoc = await _foundCollection.doc(cacheKey).get();
      if (foundDoc.exists) return (foundDoc.data()?['url'] as String?) ?? '';
      final missDoc = await _notFoundCollection.doc(cacheKey).get();
      return missDoc.exists ? '' : null;
    } catch (_) {
      return null;
    }
  }

  /// Reports this device's own result (found or confirmed-miss) for future devices — a
  /// best-effort write: this collection is a bonus for other installs, not something this
  /// device's own result depends on, so a failure here (offline, a duplicate another device
  /// already created, ...) is swallowed rather than surfaced.
  Future<void> report(String cacheKey, String? url) async {
    try {
      if (url == null || url.isEmpty) {
        await _notFoundCollection.doc(cacheKey).set({});
      } else {
        await _foundCollection.doc(cacheKey).set({'url': url});
      }
    } catch (_) {
      // See above — silently fine either way.
    }
  }
}
