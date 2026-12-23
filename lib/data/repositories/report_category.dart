/// What kind of problem a report is flagging — shown to the user as a picker when reporting a
/// *found* page (see FullScreenLyricsPage._reportBadPage), stored per-reporter in
/// `reportDetails` (see LyricsReportService) so the admin dashboard can tell what a report is
/// actually about, not just that one exists. The "가사를 찾을 수 없음" auto-report path (a search
/// that never found any page at all) always files as [noLyrics] — there's nothing else to pick
/// from there, so no picker is shown for it.
enum ReportCategory {
  notFoundOnPage('화면 내에서 가사를 찾을 수 없음'),
  noLyrics('가사가 없음'),
  wrongLyrics('가사 내용이 다름'),
  tooManyAds('화면 내에 광고가 너무 많음'),
  dislikeWebsite('웹사이트가 맘에 안듬');

  const ReportCategory(this.label);

  final String label;

  static ReportCategory fromName(String? name) {
    return ReportCategory.values.firstWhere(
      (category) => category.name == name,
      orElse: () => ReportCategory.dislikeWebsite,
    );
  }
}
