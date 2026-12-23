import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../../data/hive/models/recent_song_entry.dart';
import '../theme/metal_theme.dart';

/// A song row for "나의 가사 리스트"/"저장된 곡" that live-subscribes to its `lyricsPages` doc —
/// unlike the rest of this app's local-Hive-only convention for passive reads (the home
/// screen's own status badge never touches the network), this one deliberately keeps a
/// Firestore listener open per visible tile, specifically so reporting a song (or an admin
/// resolving one) is reflected immediately on this screen, without needing to reopen "가사 보기"
/// first to re-sync.
class SongTile extends StatefulWidget {
  const SongTile({
    super.key,
    required this.entry,
    required this.onTap,
    this.titleFontSize,
    this.subtitleFontSize,
    this.trailingIconSize,
  });

  final RecentSongEntry entry;
  final VoidCallback onTap;
  // Same 360dp-reference ratio sizing the rest of the home screen uses — left as optional so a
  // caller without that context (e.g. the full saved-songs list, which has its own fixed sizes
  // already) can just omit them and get ListTile's normal defaults.
  final double? titleFontSize;
  final double? subtitleFontSize;
  final double? trailingIconSize;

  @override
  State<SongTile> createState() => _SongTileState();
}

class _SongTileState extends State<SongTile> {
  // Created once per cacheKey (not on every build) — the parent screen's own frequent rebuilds
  // (e.g. the "현재 재생 중" card updating on every position tick) would otherwise tear down and
  // recreate this listener dozens of times a second, which is both wasteful and risks missing
  // an update that lands in the gap between an old subscription closing and a new one attaching.
  late Stream<DocumentSnapshot<Map<String, dynamic>>> _stream = _streamFor(widget.entry.cacheKey);

  static Stream<DocumentSnapshot<Map<String, dynamic>>> _streamFor(String cacheKey) {
    return FirebaseFirestore.instance.collection('lyricsPages').doc(cacheKey).snapshots();
  }

  @override
  void didUpdateWidget(covariant SongTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A list item's own Element can get reused for a *different* song at the same position
    // (e.g. after a sort/filter change) even with a ValueKey in some edge cases — recreating the
    // stream whenever the cache key actually changes keeps this tile from ever showing one
    // song's title next to a stale subscription's report data from whichever song used to be
    // here.
    if (oldWidget.entry.cacheKey != widget.entry.cacheKey) {
      setState(() => _stream = _streamFor(widget.entry.cacheKey));
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: _stream,
      builder: (context, snapshot) {
        final data = snapshot.data?.data();
        final flagged = data?['url'] == '';
        final reportCount = (data?['reportCount'] as num?)?.toInt() ?? 0;
        final lastReportedAt = (data?['lastReportedAt'] as Timestamp?)?.millisecondsSinceEpoch;
        final reportResolvedAt =
            (data?['reportResolvedAt'] as Timestamp?)?.millisecondsSinceEpoch;
        final isReportOpen =
            lastReportedAt != null &&
            (reportResolvedAt == null || reportResolvedAt < lastReportedAt);
        final effectiveReportCount = isReportOpen ? reportCount : 0;
        return NoLyricsTile(
          flagged: flagged,
          reportCount: effectiveReportCount,
          child: ListTile(
            title: Text(
              widget.entry.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: widget.titleFontSize == null
                  ? null
                  : TextStyle(fontSize: widget.titleFontSize),
            ),
            subtitle: widget.entry.artist.isEmpty
                ? null
                : Text(
                    widget.entry.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: MetalTheme.textSecondary,
                      fontSize: widget.subtitleFontSize,
                    ),
                  ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (effectiveReportCount > 0) ...[
                  ReportCountBadge(count: effectiveReportCount),
                  const SizedBox(width: 6),
                ],
                Icon(
                  Icons.chevron_right,
                  size: widget.trailingIconSize,
                  color: MetalTheme.steel,
                ),
              ],
            ),
            onTap: widget.onTap,
          ),
        );
      },
    );
  }
}
