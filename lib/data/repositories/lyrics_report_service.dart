import 'package:cloud_firestore/cloud_firestore.dart';

/// Lets a user flag a lyrics-page result for the developer to look into — either "가사를 찾을 수
/// 없음" (no [url]) or a found page that's missing lyrics or just bad ([url] set). [cacheKey] is
/// the exact key that result lives under in the shared `lyricsPages` collection (see
/// LyricsPageRepository.findLyricsPageUrl), so the admin dashboard can jump straight to — and
/// fix — the right doc from a report, not just the raw title/artist.
class LyricsReportService {
  LyricsReportService({FirebaseFirestore? firestore}) : _firestoreOverride = firestore;

  // Lazy for the same reason as SharedLyricsCache — constructing this must never require
  // Firebase.initializeApp() to already have run (e.g. in a widget test).
  final FirebaseFirestore? _firestoreOverride;
  FirebaseFirestore get _firestore => _firestoreOverride ?? FirebaseFirestore.instance;

  /// Best-effort — a failure here (offline, ...) isn't worth surfacing as an error to the user
  /// beyond "couldn't send it", since the report itself has no effect on anything they're doing.
  Future<bool> report({
    required String title,
    required String artist,
    required String cacheKey,
    String? url,
  }) async {
    try {
      await _firestore.collection('missingLyricsReports').add({
        'title': title,
        'artist': artist,
        'cacheKey': cacheKey,
        'url': url,
        'reportedAt': FieldValue.serverTimestamp(),
      });
      return true;
    } catch (_) {
      return false;
    }
  }
}
