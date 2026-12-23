import 'package:cloud_firestore/cloud_firestore.dart';

/// A Firestore-backed lyrics-page lookup shared across every install of this app — once one
/// device pays for an LLM search for a song, every other device benefits from the same result
/// for free. Firestore security rules enforce "create only, never update/delete" on this
/// collection, so a device can contribute a new song's result but can't tamper with one another
/// device already reported.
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

  /// The shared result for [cacheKey] — null if no device has reported one yet (including on
  /// a read failure: offline, rules rejected it, ...), or the reported value otherwise: an
  /// empty string means "a device searched and found nothing", same empty-string-sentinel
  /// convention the local Hive cache uses, so a caller can tell "nothing shared yet" (null,
  /// falls through to its own search) apart from "shared cache confirms this has no page"
  /// (empty string, same as a local confirmed miss).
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
  Future<void> report(String cacheKey, String? url) async {
    try {
      await _collection.doc(cacheKey).set({'url': url ?? ''});
    } catch (_) {
      // See above — silently fine either way.
    }
  }
}
