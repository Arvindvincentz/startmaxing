import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../../../services/haptic_feedback_service.dart';
import '../../data/challenge_service.dart';
import '../challenges_sheet.dart';

/// Challenges card displayed directly beneath the PSL Progress card on the Diary screen.
/// Matches the reference design (flame icon badge, title/subtitle, and dynamic X/Y counter).
class ChallengesCard extends StatelessWidget {
  const ChallengesCard({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return ListenableBuilder(
      listenable: ChallengeService.instance,
      builder: (context, _) {
        final service = ChallengeService.instance;

        return Semantics(
          label: 'Challenges, ${service.progressText} completed',
          button: true,
          child: GestureDetector(
            onTap: () {
              HapticFeedbackService.instance.lightImpact();
              ChallengesSheet.show(context);
            },
            child: Container(
              margin: const EdgeInsets.only(bottom: 14.0),
              padding: const EdgeInsets.symmetric(horizontal: 14.0, vertical: 10.0),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF14171D) : Colors.white,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.08)
                      : Colors.black.withValues(alpha: 0.06),
                  width: 1,
                ),
                boxShadow: isDark
                    ? null
                    : [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.04),
                          blurRadius: 8,
                          offset: const Offset(0, 2),
                        ),
                      ],
              ),
              child: Row(
                children: [
                  // Flame Badge
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isDark ? const Color(0xFF151D2E) : const Color(0xFFEFF6FF),
                      border: Border.all(
                        color: const Color(0xFF3B82F6).withValues(alpha: isDark ? 0.4 : 0.3),
                        width: 1.2,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFF3B82F6).withValues(alpha: isDark ? 0.22 : 0.1),
                          blurRadius: 8,
                          spreadRadius: 0.5,
                        ),
                      ],
                    ),
                    child: Center(
                      child: Image.asset(
                        'assets/images/challenge_goal_icon.png',
                        width: 21,
                        height: 21,
                        color: isDark ? const Color(0xFF60A5FA) : const Color(0xFF2563EB),
                        fit: BoxFit.contain,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  // Title & Subtitle
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Challenges',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: isDark ? Colors.white : Colors.black87,
                            letterSpacing: -0.1,
                          ),
                        ),
                        const SizedBox(height: 1.5),
                        Text(
                          'Stay consistent. Level up.',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                            color: isDark
                                ? const Color(0xFF9CA3AF)
                                : const Color(0xFF6B7280),
                          ),
                        ),
                      ],
                    ),
                  ),
                  // Progress counter & Chevron
                  Text(
                    service.progressText,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.bold,
                      color: isDark ? Colors.white : Colors.black87,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(
                    LucideIcons.chevron_right,
                    size: 16,
                    color: isDark ? const Color(0xFF9CA3AF) : const Color(0xFF6B7280),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
