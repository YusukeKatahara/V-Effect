import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:v_effect/l10n/app_localizations.dart';

import '../../../config/app_colors.dart';
import '../../../models/yearly_review.dart';
import '../../../services/sound_service.dart';

/// Hero Tasks スライド冒頭の参加型「相棒タスク予想クイズ」ウィジェット
///
/// 「今年いちばん多く積み上げた相棒タスクはどれ？」と問いかけ、
/// 予想をタップするワクワク感（Curiosity Gap）の後に結果を開封します。
class VRewindTaskQuizCard extends StatefulWidget {
  final List<YearlyTaskRank> topTasks;
  final int seed;
  final void Function(bool isHit, bool wasSkipped) onResolved;

  const VRewindTaskQuizCard({
    super.key,
    required this.topTasks,
    required this.seed,
    required this.onResolved,
  });

  @override
  State<VRewindTaskQuizCard> createState() => _VRewindTaskQuizCardState();
}

class _VRewindTaskQuizCardState extends State<VRewindTaskQuizCard> {
  static const Color _cinemaSurface = Color(0xFF141414);
  static const Color _cinemaWhite = Color(0xFFFFFFFF);
  static const Color _cinemaSubtle = Color(0xFFA6A6A6);

  late final List<YearlyTaskRank> _options;
  String? _selectedTaskName;
  bool _resolved = false;

  @override
  void initState() {
    super.initState();
    // 決定論的に並び替え、正解（1位）が常に先頭にならないようにする
    final list = widget.topTasks.take(3).toList();
    if (list.length >= 2) {
      final rotate = (widget.seed.abs() % (list.length - 1)) + 1;
      _options = [
        ...list.sublist(rotate),
        ...list.sublist(0, rotate),
      ];
    } else {
      _options = list;
    }
  }

  void _handleSelect(YearlyTaskRank choice) {
    if (_resolved) return;
    final winnerName = widget.topTasks.first.name;
    final isHit = choice.name == winnerName;

    setState(() {
      _selectedTaskName = choice.name;
      _resolved = true;
    });

    if (isHit) {
      HapticFeedback.heavyImpact();
      SoundService.instance.playTaskCompleteSound();
    } else {
      HapticFeedback.mediumImpact();
    }

    // 選択フィードバックを一瞬見せてから結果ランキングへ滑らかに展開
    Future.delayed(const Duration(milliseconds: 780), () {
      if (mounted) {
        widget.onResolved(isHit, false);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final winnerName = widget.topTasks.first.name;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          decoration: BoxDecoration(
            color: AppColors.accentGold.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: AppColors.accentGold.withValues(alpha: 0.5),
            ),
          ),
          child: Text(
            'QUICK GUESS',
            style: GoogleFonts.orbitron(
              fontSize: 10,
              fontWeight: FontWeight.w800,
              color: AppColors.accentGold,
              letterSpacing: 2.0,
            ),
          ),
        ),
        const SizedBox(height: 14),
        Text(
          l10n.vRewindQuizPrompt,
          textAlign: TextAlign.center,
          style: GoogleFonts.notoSansJp(
            fontSize: 21,
            fontWeight: FontWeight.w900,
            color: _cinemaWhite,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          l10n.vRewindQuizHint,
          style: GoogleFonts.notoSansJp(
            fontSize: 12.5,
            color: _cinemaSubtle,
          ),
        ),
        const SizedBox(height: 22),

        // 選択肢カード群
        for (int i = 0; i < _options.length; i++) ...[
          _buildOptionButton(
            option: _options[i],
            labelLetter: String.fromCharCode(65 + i), // A, B, C
            isWinner: _options[i].name == winnerName,
          ),
          const SizedBox(height: 12),
        ],

        const SizedBox(height: 6),
        if (!_resolved)
          TextButton(
            onPressed: () {
              HapticFeedback.selectionClick();
              setState(() => _resolved = true);
              widget.onResolved(false, true);
            },
            child: Text(
              l10n.vRewindQuizSkip,
              style: GoogleFonts.notoSansJp(
                fontSize: 12.5,
                color: _cinemaSubtle,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildOptionButton({
    required YearlyTaskRank option,
    required String labelLetter,
    required bool isWinner,
  }) {
    final isSelected = _selectedTaskName == option.name;
    final showCorrect = _resolved && isWinner;
    final showWrongSelection = _resolved && isSelected && !isWinner;

    final borderColor = showCorrect
        ? AppColors.accentGold
        : showWrongSelection
            ? Colors.white.withValues(alpha: 0.4)
            : Colors.white.withValues(alpha: 0.15);

    final bgColor = showCorrect
        ? AppColors.accentGold.withValues(alpha: 0.22)
        : showWrongSelection
            ? Colors.white.withValues(alpha: 0.08)
            : _cinemaSurface;

    return GestureDetector(
      onTap: () => _handleSelect(option),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: borderColor,
            width: showCorrect ? 2.0 : 1.2,
          ),
          boxShadow: showCorrect
              ? [
                  BoxShadow(
                    color: AppColors.accentGold.withValues(alpha: 0.35),
                    blurRadius: 20,
                  ),
                ]
              : null,
        ),
        child: Row(
          children: [
            Container(
              width: 28,
              height: 28,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: showCorrect
                    ? AppColors.accentGold
                    : Colors.white.withValues(alpha: 0.1),
              ),
              child: showCorrect
                  ? const Icon(Icons.check_rounded, size: 17, color: Colors.black)
                  : Text(
                      labelLetter,
                      style: GoogleFonts.orbitron(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: AppColors.accentGold,
                      ),
                    ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                option.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.notoSansJp(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: _cinemaWhite,
                ),
              ),
            ),
            if (showCorrect)
              Icon(
                Icons.local_fire_department_rounded,
                color: AppColors.accentGold,
                size: 22,
              ),
          ],
        ),
      ),
    );
  }
}
