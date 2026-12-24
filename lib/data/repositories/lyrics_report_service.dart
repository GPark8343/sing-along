import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import 'report_category.dart';

/// Lets a user flag a lyrics-page result for the developer to look into — either "가사를 찾을 수
/// 없음" (no [url]) or a found page that's missing lyrics or just bad ([url] set). [cacheKey] is
/// the exact key that result lives under in the shared `lyricsPages` collection (see
/// LyricsPageRepository.findLyricsPageUrl), so the admin dashboard can jump straight to — and
/// fix — the right doc from a report, not just the raw title/artist.
///
/// One report *document* per song, not per report event: every `report()` call for the same
/// [cacheKey] merges into the same `missingLyricsReports/[cacheKey]` doc, so five different
/// people reporting the same song is one entry with five reporters, not five separate rows —
/// that's what makes a "신고 N건" count actually mean something (N distinct people), rather than
/// just counting how many times `report()` happened to be called (which a single person
/// re-opening and re-reporting the same page would otherwise inflate on its own).
///
/// Reporter identity (uid/email) is split into a second, admin-only document
/// (`reportDetails/[cacheKey]`) rather than living on the report doc itself — the report doc
/// only carries a plain `reporterUids` list (see [hasReported]/[myReports]), which is what lets
/// a reporting user read back "is my report still open" without that same read exposing every
/// *other* reporter's email address to them too.
class LyricsReportService {
  LyricsReportService({FirebaseFirestore? firestore}) : _firestoreOverride = firestore;

  // Lazy for the same reason as SharedLyricsCache — constructing this must never require
  // Firebase.initializeApp() to already have run (e.g. in a widget test).
  final FirebaseFirestore? _firestoreOverride;
  FirebaseFirestore get _firestore => _firestoreOverride ?? FirebaseFirestore.instance;

  CollectionReference<Map<String, dynamic>> get _reports =>
      _firestore.collection('missingLyricsReports');

  CollectionReference<Map<String, dynamic>> get _reportDetails =>
      _firestore.collection('reportDetails');

  CollectionReference<Map<String, dynamic>> get _resolvedReports =>
      _firestore.collection('resolvedReports');

  /// Best-effort — a failure here (offline, ...) isn't worth surfacing as an error to the user
  /// beyond "couldn't send it", since the report itself has no effect on anything they're doing.
  ///
  /// [title]/[artist] are whatever the lyrics screen had on hand (the as-played metadata — this
  /// screen never tracks a separately-resolved identity). Before filing, this also reads the
  /// actual `lyricsPages/[cacheKey]` doc and copies its `rawTitle`/`rawArtist` into the report
  /// too, when it has them and they differ — so the admin dashboard can see the *original*
  /// as-played metadata that led to this result, not just whatever happened to be playing at
  /// the moment of reporting. [category]/[description] (this reporter's own, free-form) land in
  /// `reportDetails` alongside their identity — not on the shared `missingLyricsReports` doc,
  /// since different reporters of the same song can pick different categories/write different
  /// things.
  Future<bool> report({
    required String title,
    required String artist,
    required String cacheKey,
    required ReportCategory category,
    String? url,
    String? description,
  }) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return false;
    try {
      final docRef = _reports.doc(cacheKey);
      final existing = await docRef.get();
      final existingUids = List<String>.from(
        (existing.data()?['reporterUids'] as List?) ?? const [],
      );
      // Read before the write below so a repeat report from this same person (re-opening a page
      // they already flagged) doesn't inflate lyricsPages.reportCount a second time — that
      // field is meant to track distinct reporters, not raw report() calls.
      final isNewReporter = !existingUids.contains(user.uid);
      // The admin resolving a report deletes this doc entirely (see admin/lyrics-admin.html's
      // resolve()), so its absence here means this report starts a fresh cycle — not just "the
      // first report ever". Without this, lyricsPages.reportCount (a separate, never-deleted
      // field) would keep adding this cycle's reporters on top of every past, already-resolved
      // cycle's count, showing a stale inflated number for a song that's actually only been
      // reported once since it was last fixed.
      final isNewCycle = !existing.exists;

      final songDoc = await _firestore.collection('lyricsPages').doc(cacheKey).get();
      final songData = songDoc.data();
      final rawTitle = songData?['rawTitle'] as String?;
      final rawArtist = songData?['rawArtist'] as String?;

      final data = <String, dynamic>{
        'cacheKey': cacheKey,
        'title': title,
        'artist': artist,
        'url': url,
        'updatedAt': FieldValue.serverTimestamp(),
        // arrayUnion rather than overwriting the whole list — atomic and dedupes by value, so
        // two people reporting at nearly the same moment can't clobber each other's uid.
        'reporterUids': FieldValue.arrayUnion([user.uid]),
      };
      if (!existing.exists) data['reportedAt'] = FieldValue.serverTimestamp();
      if (rawTitle != null && rawTitle != title) data['rawTitle'] = rawTitle;
      if (rawArtist != null && rawArtist != artist) data['rawArtist'] = rawArtist;
      await docRef.set(data, SetOptions(merge: true));

      // Best-effort, separate from the write above — a failure in either of these shouldn't
      // affect whether the report itself (the part the user actually sees succeed) went through.
      try {
        await _reportDetails.doc(cacheKey).set({
          'reporters': FieldValue.arrayUnion([
            {
              'userId': user.uid,
              'userEmail': user.email,
              'url': url,
              'category': category.name,
              if (description != null && description.trim().isNotEmpty)
                'description': description.trim(),
              'reportedAt': Timestamp.now(),
            },
          ]),
        }, SetOptions(merge: true));
      } catch (_) {
        // Silently fine either way — see above.
      }
      // lastReportedAt updates on every report (even a repeat from someone who already
      // reported) — it's what lets a tile (see SongTile) tell "still open" from "an admin
      // resolved this since the last time anyone reported it". reportCount only bumps for a
      // genuinely new reporter, same reasoning as isNewReporter above.
      try {
        final songUpdate = <String, dynamic>{
          'lastReportedAt': FieldValue.serverTimestamp(),
        };
        if (isNewCycle) {
          songUpdate['reportCount'] = 1;
        } else if (isNewReporter) {
          songUpdate['reportCount'] = FieldValue.increment(1);
        }
        await _firestore
            .collection('lyricsPages')
            .doc(cacheKey)
            .set(songUpdate, SetOptions(merge: true));
      } catch (_) {
        // Silently fine either way — see above.
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  /// A live stream of this signed-in user's own open reports — null when nobody's signed in.
  /// "Open" just means the report doc still exists: the admin dashboard moves it to
  /// `resolvedReports` once it's acted on (see admin/lyrics-admin.html), so a report
  /// disappearing from here (and appearing in [myResolvedReports] instead) is how a user finds
  /// out theirs got resolved — even though, since reports are merged per-song, "theirs" might
  /// have been one of several people who flagged the same thing.
  Stream<QuerySnapshot<Map<String, dynamic>>>? myReports() {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return null;
    return _reports.where('reporterUids', arrayContains: uid).snapshots();
  }

  /// A live stream of this signed-in user's own *closed-out* reports — the admin-side mirror
  /// written when a report is fixed or dismissed (see admin/lyrics-admin.html). Null when
  /// nobody's signed in.
  Stream<QuerySnapshot<Map<String, dynamic>>>? myResolvedReports() {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return null;
    return _resolvedReports.where('reporterUids', arrayContains: uid).snapshots();
  }

  /// Whether the signed-in user is one of this song's reporters — so re-opening a page they
  /// already flagged shows "신고 접수됨" immediately instead of resetting to a fresh, un-reported
  /// state, the way purely-local UI state would. False (not an error) whenever nobody's signed
  /// in, the read fails (offline, ...), or genuinely nobody's reported it — this is a
  /// convenience display, not something anything else depends on.
  Future<bool> hasReported(String cacheKey) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return false;
    try {
      final doc = await _reports.doc(cacheKey).get();
      final uids = List<String>.from((doc.data()?['reporterUids'] as List?) ?? const []);
      return uids.contains(uid);
    } catch (_) {
      return false;
    }
  }
}
