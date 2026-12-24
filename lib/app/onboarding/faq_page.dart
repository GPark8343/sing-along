import 'package:flutter/material.dart';

import '../theme/metal_theme.dart';

/// Secondary/"nice to know" features that don't belong in the main first-run walkthrough
/// (GuideBookPage) — reporting a bad page and deleting a saved song chief among them — kept here
/// instead so the walkthrough itself stays focused on the app's actual core concept (a lyrics
/// search tool) rather than growing into a full feature tour. Reachable from the end of the
/// guide and from SettingsPage.
class FaqPage extends StatelessWidget {
  const FaqPage({super.key});

  static const _items = [
    _FaqItem(
      question: '가사가 없거나 내용이 이상해요. 어떻게 알려줄 수 있나요?',
      answer:
          '가사 화면 오른쪽 위의 깃발 아이콘을 누르면 신고할 수 있어요. '
          '무엇이 문제인지 종류를 고르면 운영자가 확인 후 페이지를 수정해요.\n\n'
          '가사를 아예 찾지 못했을 때도 같은 방식으로 신고할 수 있어요 — '
          '못 찾은 화면에 있는 \'운영자에게 신고하기\' 버튼을 누르면 돼요.',
    ),
    _FaqItem(
      question: '내가 신고한 내용은 어디서 확인하나요?',
      answer:
          '홈 화면 맨 아래 \'내가 신고한 목록\'에서 확인할 수 있어요. '
          '아직 처리 전인 신고와, 운영자가 이미 확인/수정한 신고가 나뉘어 보여요.',
    ),
    _FaqItem(
      question: '저장된 곡을 지우고 싶어요.',
      answer:
          '\'나의 가사 리스트\' → \'저장된 곡\' 전체 목록에서, 지우고 싶은 곡을 '
          '왼쪽으로 밀면(스와이프) 삭제할 수 있어요.',
    ),
    _FaqItem(
      question: '곡이 재생 중인데 홈 화면에 안 떠요.',
      answer:
          '설정 화면에서 알림 접근 권한이 허용돼 있는지 먼저 확인해보세요. '
          '그리고 유튜브 뮤직, Spotify, 멜론 중 하나에서 재생 중인지도 확인해주세요 — '
          '이 3개 앱 외에는 인식되지 않아요.',
    ),
    _FaqItem(
      question: '로그아웃은 어디서 하나요?',
      answer: '홈 화면 오른쪽 위 톱니바퀴(설정) 아이콘을 누르면 로그아웃 버튼이 있어요.',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: MetalTheme.base,
      extendBody: true,
      appBar: AppBar(
        backgroundColor: MetalTheme.base,
        foregroundColor: MetalTheme.textPrimary,
        elevation: 0,
        title: Text('자주 묻는 질문', style: MetalTheme.appBarTitleStyle(context)),
      ),
      body: SizedBox.expand(
        child: Container(
          decoration: const BoxDecoration(
            gradient: MetalTheme.backgroundGradient,
          ),
          child: SafeArea(
            child: ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: _items.length,
              separatorBuilder: (context, index) => const SizedBox(height: 10),
              itemBuilder: (context, index) => _items[index],
            ),
          ),
        ),
      ),
    );
  }
}

class _FaqItem extends StatefulWidget {
  const _FaqItem({required this.question, required this.answer});

  final String question;
  final String answer;

  @override
  State<_FaqItem> createState() => _FaqItemState();
}

class _FaqItemState extends State<_FaqItem> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    return MetalCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.question,
                      style: const TextStyle(
                        color: MetalTheme.textPrimary,
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                      ),
                    ),
                  ),
                  AnimatedRotation(
                    turns: _expanded ? 0.5 : 0,
                    duration: const Duration(milliseconds: 180),
                    child: const Icon(
                      Icons.expand_more,
                      color: MetalTheme.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ),
          AnimatedCrossFade(
            firstChild: const SizedBox(width: double.infinity),
            secondChild: Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
              child: Text(
                widget.answer,
                style: const TextStyle(
                  color: MetalTheme.textSecondary,
                  fontSize: 13,
                  height: 1.5,
                ),
              ),
            ),
            crossFadeState: _expanded
                ? CrossFadeState.showSecond
                : CrossFadeState.showFirst,
            duration: const Duration(milliseconds: 180),
            sizeCurve: Curves.easeOutCubic,
          ),
        ],
      ),
    );
  }
}
