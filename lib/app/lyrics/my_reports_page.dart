import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../../data/repositories/lyrics_report_service.dart';
import '../theme/metal_theme.dart';

/// Shows every report the signed-in user has filed — open ones (admin hasn't acted on them
/// yet, see LyricsReportService.myReports) and resolved ones (the admin-side mirror written
/// once a report is fixed or dismissed, see LyricsReportService.myResolvedReports), so a
/// report never just silently vanishes from the user's own point of view — it moves from one
/// section to the other with a clear "해결됨"/"확인함" status instead.
class MyReportsPage extends StatefulWidget {
  const MyReportsPage({super.key});

  @override
  State<MyReportsPage> createState() => _MyReportsPageState();
}

class _MyReportsPageState extends State<MyReportsPage> {
  final LyricsReportService _reportService = LyricsReportService();

  String _formatDate(Timestamp? timestamp) {
    final date = timestamp?.toDate();
    if (date == null) return '';
    final local = date.toLocal();
    final month = local.month.toString().padLeft(2, '0');
    final day = local.day.toString().padLeft(2, '0');
    return '${local.year}.$month.$day';
  }

  List<QueryDocumentSnapshot<Map<String, dynamic>>> _sortedByField(
    QuerySnapshot<Map<String, dynamic>>? snapshot,
    String field,
  ) {
    final docs = [...?snapshot?.docs];
    docs.sort((a, b) {
      final aTime = a.data()[field] as Timestamp?;
      final bTime = b.data()[field] as Timestamp?;
      if (aTime == null || bTime == null) return 0;
      return bTime.compareTo(aTime);
    });
    return docs;
  }

  Widget _sectionHeader(String label) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        label,
        style: const TextStyle(
          color: MetalTheme.textSecondary,
          fontWeight: FontWeight.w700,
          fontSize: 13,
        ),
      ),
    );
  }

  Widget _reportCard({
    required String title,
    required String artist,
    required String statusLine,
    required Color statusColor,
    String? dateLine,
    Widget? badge,
  }) {
    return MetalCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    color: MetalTheme.textPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              ?badge,
            ],
          ),
          if (artist.isNotEmpty)
            Text(
              artist,
              style: const TextStyle(color: MetalTheme.textSecondary),
            ),
          const SizedBox(height: 6),
          Text(
            statusLine,
            style: TextStyle(color: statusColor, fontSize: 12.5),
          ),
          if (dateLine != null && dateLine.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              dateLine,
              style: const TextStyle(
                color: MetalTheme.textMuted,
                fontSize: 11.5,
              ),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;
    // Matches SavedSongsListPage's own title styling exactly, so the two list screens' app bars
    // read as the same visual family instead of one using the theme's default AppBar title style.
    final titleStyle = TextStyle(
      color: MetalTheme.textPrimary,
      fontSize: screenWidth * 0.05,
    );
    final openStream = _reportService.myReports();
    final resolvedStream = _reportService.myResolvedReports();
    if (openStream == null || resolvedStream == null) {
      return Scaffold(
        backgroundColor: MetalTheme.base,
        // See the main build()'s Scaffold below for why this is needed.
        extendBody: true,
        appBar: AppBar(
          backgroundColor: MetalTheme.base,
          foregroundColor: MetalTheme.textPrimary,
          elevation: 0,
          title: Text('내가 신고한 목록', style: titleStyle),
        ),
        body: const Center(
          child: Text(
            '로그인이 필요해요',
            style: TextStyle(color: MetalTheme.textSecondary),
          ),
        ),
      );
    }
    return Scaffold(
      backgroundColor: MetalTheme.base,
      // Android 15+'s enforced edge-to-edge means the system nav bar is transparent and
      // whatever's actually laid out behind it shows through — without extendBody, Scaffold
      // reserves that strip for system UI and never paints its own body there at all, leaving
      // a plain white box (the window's base background) instead of this gradient.
      extendBody: true,
      appBar: AppBar(
        backgroundColor: MetalTheme.base,
        foregroundColor: MetalTheme.textPrimary,
        elevation: 0,
        title: Text('내가 신고한 목록', style: titleStyle),
      ),
      // SizedBox.expand forces the gradient to cover the full body area regardless of how much
      // content the ScrollView holds — without it, a short list (few/no reports) leaves the
      // area below the content showing the Scaffold's own flat backgroundColor instead of the
      // gradient.
      body: SizedBox.expand(
        child: Container(
          decoration: const BoxDecoration(
            gradient: MetalTheme.backgroundGradient,
          ),
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _sectionHeader('처리 대기 중'),
                  StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                    stream: openStream,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState == ConnectionState.waiting) {
                        return const Padding(
                          padding: EdgeInsets.symmetric(vertical: 16),
                          child: Center(
                            child: CircularProgressIndicator(
                              color: MetalTheme.textSecondary,
                            ),
                          ),
                        );
                      }
                      final docs = _sortedByField(snapshot.data, 'reportedAt');
                      if (docs.isEmpty) {
                        return const Padding(
                          padding: EdgeInsets.symmetric(vertical: 8),
                          child: Text(
                            '처리 대기 중인 신고가 없어요',
                            style: TextStyle(color: MetalTheme.textSecondary),
                          ),
                        );
                      }
                      return Column(
                        children: [
                          for (final doc in docs) ...[
                            Builder(
                              builder: (context) {
                                final data = doc.data();
                                final url = data['url'] as String?;
                                return _reportCard(
                                  title: data['title'] as String? ?? '(제목 없음)',
                                  artist: data['artist'] as String? ?? '',
                                  statusLine: url != null && url.isNotEmpty
                                      ? '가사가 없거나 별로라고 신고함'
                                      : '가사를 찾을 수 없음으로 신고함',
                                  statusColor: MetalTheme.noLyricsAccent,
                                  dateLine: _formatDate(
                                    data['reportedAt'] as Timestamp?,
                                  ),
                                );
                              },
                            ),
                            const SizedBox(height: 8),
                          ],
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 24),
                  _sectionHeader('처리된 신고'),
                  StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                    stream: resolvedStream,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState == ConnectionState.waiting) {
                        return const Padding(
                          padding: EdgeInsets.symmetric(vertical: 16),
                          child: Center(
                            child: CircularProgressIndicator(
                              color: MetalTheme.textSecondary,
                            ),
                          ),
                        );
                      }
                      final docs = _sortedByField(snapshot.data, 'resolvedAt');
                      if (docs.isEmpty) {
                        return const Padding(
                          padding: EdgeInsets.symmetric(vertical: 8),
                          child: Text(
                            '아직 처리된 신고가 없어요',
                            style: TextStyle(color: MetalTheme.textSecondary),
                          ),
                        );
                      }
                      return Column(
                        children: [
                          for (final doc in docs) ...[
                            Builder(
                              builder: (context) {
                                final data = doc.data();
                                final resolution =
                                    data['resolution'] as String?;
                                final isFixed = resolution == 'fixed';
                                return _reportCard(
                                  title: data['title'] as String? ?? '(제목 없음)',
                                  artist: data['artist'] as String? ?? '',
                                  statusLine: isFixed
                                      ? '가사 페이지가 수정됐어요'
                                      : '운영자가 확인했어요 (별도 조치 없음)',
                                  statusColor: isFixed
                                      ? const Color(0xFF7FBF7F)
                                      : MetalTheme.textMuted,
                                  dateLine: _formatDate(
                                    data['resolvedAt'] as Timestamp?,
                                  ),
                                  badge: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color:
                                          (isFixed
                                                  ? const Color(0xFF7FBF7F)
                                                  : MetalTheme.textMuted)
                                              .withValues(alpha: 0.16),
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: Text(
                                      isFixed ? '해결됨' : '확인함',
                                      style: TextStyle(
                                        color: isFixed
                                            ? const Color(0xFF7FBF7F)
                                            : MetalTheme.textMuted,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                            const SizedBox(height: 8),
                          ],
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
