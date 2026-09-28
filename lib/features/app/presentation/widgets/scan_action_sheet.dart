// lib/features/app/presentation/widgets/scan_action_sheet.dart

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../../../../generated/app_localizations.dart';
import '../../../../services/haptic_feedback_service.dart';
import '../../../../util/design_constants.dart';
import '../../../diary/presentation/ai_meal_capture_screen.dart';
import '../../../scan/presentation/scan_hub_screen.dart';
import 'glass_bottom_menu.dart';

/// Displays the focused Quick Scan Action Sheet with "Add Look Photo" and "AI Meal".
///
/// Triggered by the dedicated Scan button in the bottom navigation bar.
class ScanActionSheet {
  static bool _isOpen = false;

  static Future<void> show({
    required BuildContext context,
    required DateTime activeDate,
    required VoidCallback onRefresh,
  }) async {
    if (_isOpen) return;
    _isOpen = true;

    final l10n = AppLocalizations.of(context)!;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    HapticFeedbackService.instance.lightImpact();

    try {
      await showGlassBottomMenu(
        context: context,
        title: 'Scan & Capture',
        contentBuilder: (ctx, close) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // 1. Add Look Photo Option
              _buildActionCard(
                context: ctx,
                title: 'Add Look Photo',
                subtitle:
                    'Scan facial features, PSL score, aesthetics & symmetry',
                icon: LucideIcons.camera,
                iconColor: const Color(0xFF3897F0),
                iconBgColor: const Color(0xFF3897F0).withValues(alpha: 0.15),
                isDark: isDark,
                onTap: () async {
                  Navigator.of(ctx, rootNavigator: true).pop();
                  final result = await Navigator.of(context).push<bool>(
                    MaterialPageRoute(
                      builder: (_) => const ScanHubScreen(initialTab: ScanTabMode.face),
                    ),
                  );
                  if (result == true) {
                    onRefresh();
                  }
                },
              ),

              const SizedBox(height: 12),

              // 2. AI Meal Option
              _buildActionCard(
                context: ctx,
                title: l10n.aiMealCapture,
                subtitle:
                    'Instant food recognition, calorie & macronutrient estimation',
                icon: LucideIcons.sparkles,
                iconColor: const Color(0xFF0EA5E9),
                iconBgColor: const Color(0xFF0EA5E9).withValues(alpha: 0.15),
                isDark: isDark,
                hasGradient: true,
                onTap: () async {
                  Navigator.of(ctx, rootNavigator: true).pop();
                  final result = await Navigator.of(context).push<bool>(
                    MaterialPageRoute(
                      builder: (_) =>
                          AiMealCaptureScreen(initialDate: activeDate),
                    ),
                  );
                  if (result == true) {
                    onRefresh();
                  }
                },
              ),

              const SizedBox(height: 8),
            ],
          );
        },
      );
    } finally {
      _isOpen = false;
    }
  }

  static Widget _buildActionCard({
    required BuildContext context,
    required String title,
    required String subtitle,
    required IconData icon,
    required Color iconColor,
    required Color iconBgColor,
    required bool isDark,
    required VoidCallback onTap,
    bool hasGradient = false,
  }) {
    final theme = Theme.of(context);

    return Material(
      color: isDark ? const Color(0xFF16181F) : Colors.white,
      borderRadius: BorderRadius.circular(16),
      elevation: isDark ? 0 : 2,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () {
          HapticFeedbackService.instance.lightImpact();
          onTap();
        },
        child: Container(
          constraints: const BoxConstraints(minHeight: 68),
          padding: const EdgeInsets.symmetric(
            horizontal: DesignConstants.spacingM,
            vertical: 14,
          ),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.08)
                  : Colors.black.withValues(alpha: 0.06),
              width: 1,
            ),
          ),
          child: Row(
            children: [
              // Icon with glowing rounded background
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: iconBgColor,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: iconColor.withValues(alpha: 0.25),
                    width: 1,
                  ),
                ),
                child: Center(
                  child: Icon(
                    icon,
                    size: 24,
                    color: iconColor,
                  ),
                ),
              ),

              const SizedBox(width: 14),

              // Title and Subtitle
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        fontSize: 16,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: isDark
                            ? const Color(0xFF9CA3AF)
                            : const Color(0xFF6B7280),
                        fontSize: 12.5,
                        height: 1.25,
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(width: 8),

              Icon(
                LucideIcons.chevron_right,
                size: 20,
                color: isDark
                    ? const Color(0xFF6B7280)
                    : const Color(0xFF9CA3AF),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
