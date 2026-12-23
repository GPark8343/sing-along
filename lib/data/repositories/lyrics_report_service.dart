import 'package:cloud_firestore/cloud_firestore.dart';

/// Lets a user flag a "가사를 찾을 수 없음" result for the developer to look into — e.g. a song
/// that genuinely does have a 3-tier page somewhere but the LLM search couldn't turn up (see
/// PerplexityLyricsSearchClient). Purely a mailbox: nothing in the app ever reads this back, so
/// there's no local caching or read path here the way [SharedLyricsCache] has.
class LyricsReportService {
  LyricsReportService({FirebaseFirestore? firestore}) : _firestoreOverride = firestore;

  // Lazy for the same reason as SharedLyricsCache — constructing this must never require
  // Firebase.initializeApp() to already have run (e.g. in a widget test).
  final FirebaseFirestore? _firestoreOverride;
  FirebaseFirestore get _firestore => _firestoreOverride ?? FirebaseFirestore.instance;

  /// Best-effort — a failure here (offline, ...) isn't worth surfacing as an error to the user
  /// beyond "couldn't send it", since the report itself has no effect on anything they're doing.
  Future<bool> reportMissingLyrics({
    required String title,
    required String artist,
  }) async {
    try {
      await _firestore.collection('missingLyricsReports').add({
        'title': title,
        'artist': artist,
        'reportedAt': FieldValue.serverTimestamp(),
      });
      return true;
    } catch (_) {
      return false;
    }
  }
}
