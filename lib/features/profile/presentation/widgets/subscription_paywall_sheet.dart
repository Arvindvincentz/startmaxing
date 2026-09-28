// lib/features/profile/presentation/widgets/subscription_paywall_sheet.dart

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../../../services/haptic_feedback_service.dart';
import '../../../../services/razorpay_service.dart';
import '../../../../services/subscription_service.dart';
import '../../../../util/design_constants.dart';
import '../../../../widgets/common/app_button.dart';
import '../../../app/presentation/widgets/glass_bottom_menu.dart';
import '../../../app/presentation/legal_screen.dart';

/// Shows the official Startmaxing Pro 3-Day Free Trial Paywall Sheet
Future<bool> showStartmaxingProPaywall(
  BuildContext context, {
  String? featureName,
}) async {
  HapticFeedbackService.mediumImpact();
  final sub = SubscriptionService.instance;
  if (sub.isProActive) return true;

  bool result = false;

  await showGlassBottomMenu(
    context: context,
    title: 'Startmaxing Pro',
    contentBuilder: (ctx, close) {
      final theme = Theme.of(ctx);
      final isDark = theme.brightness == Brightness.dark;
      const primary = Color(0xFF00D2FF);

      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4.0, vertical: 8.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Offer & Pricing Header Box
            Container(
              padding: const EdgeInsets.all(DesignConstants.spacingM),
              decoration: BoxDecoration(
                color: primary.withValues(alpha: 0.08),
                borderRadius:
                    BorderRadius.circular(DesignConstants.borderRadiusM),
                border: Border.all(color: primary.withValues(alpha: 0.2)),
              ),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: primary,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Text(
                          '3-Day Free Trial',
                          style: TextStyle(
                            color: Colors.black,
                            fontWeight: FontWeight.w800,
                            fontSize: 12,
                            letterSpacing: 0.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '₹499/month after trial',
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: isDark ? Colors.white : Colors.black,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    featureName != null
                        ? '$featureName is exclusive to Startmaxing Pro. Try it free for 3 days.'
                        : 'Unlock your full aesthetic, physical, and nutritional potential with Startmaxing Pro.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: isDark ? Colors.white70 : Colors.black87,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: DesignConstants.spacingM),

            // Pro Features List
            _buildProRow(
              icon: LucideIcons.scan_face,
              title: '3-Angle Biometric Face Scan',
              subtitle: 'Facial symmetry, PSL ratings & aesthetic archetype',
              theme: theme,
            ),
            const SizedBox(height: DesignConstants.spacingS),
            _buildProRow(
              icon: LucideIcons.sparkles,
              title: 'AI Meal Macro Estimation',
              subtitle: 'Instant photo meal detection and macro breakdown',
              theme: theme,
            ),
            const SizedBox(height: DesignConstants.spacingS),
            _buildProRow(
              icon: LucideIcons.bot,
              title: 'Coach Consultations',
              subtitle: 'Guidance built from your logged profile and scans',
              theme: theme,
            ),
            const SizedBox(height: DesignConstants.spacingL),

            // Action CTA Button
            AppButton.primary(
              label: 'Start Free Trial',
              semanticsLabel: 'Start 3-Day Free Trial for Startmaxing Pro',
              onPressed: () async {
                HapticFeedbackService.instance.lightImpact();
                try {
                  // No prefill: this sheet has no access to the profile, and
                  // injecting a placeholder like 'Startmaxing Member' would put
                  // a name in the customer field that belongs to nobody. Left
                  // empty, Razorpay simply asks the user for their own details.
                  await sub.startFreeTrial();
                } on SubscriptionUnavailableException catch (e) {
                  // The trial is granted by the server, so a refusal is a real
                  // answer the user has to see — not a reason to activate one
                  // locally.
                  result = false;
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        behavior: SnackBarBehavior.floating,
                        content: Text(e.message),
                      ),
                    );
                  }
                  return;
                }
                result = sub.isProActive;
                close();
                if (context.mounted && sub.isProActive) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      backgroundColor: Color(0xFF8B5CF6),
                      behavior: SnackBarBehavior.floating,
                      content: Row(
                        children: [
                          Icon(LucideIcons.circle_check, color: Colors.white, size: 20),
                          SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              '3-Day Free Trial activated! Welcome to Startmaxing Pro.',
                              style: TextStyle(fontWeight: FontWeight.bold, color: Colors.white),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }
              },
            ),
            const SizedBox(height: DesignConstants.spacingS),
            Center(
              child: Text(
                '₹499/month after the 3-day trial • Cancel anytime',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: isDark ? Colors.white70 : Colors.black54,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),

            const SizedBox(height: DesignConstants.spacingM),

            // Footer: Restore Purchase & Legal
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                TextButton(
                  onPressed: () async {
                    close();
                    final restored = await sub.restorePurchase();
                    result = restored;
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(restored
                              ? 'Subscription successfully restored!'
                              : 'No active subscription found to restore.'),
                          behavior: SnackBarBehavior.floating,
                        ),
                      );
                    }
                  },
                  child: Text(
                    'Restore Purchase',
                    style: TextStyle(
                      fontSize: 12,
                      color: isDark ? Colors.white60 : Colors.black54,
                    ),
                  ),
                ),
                Text(
                  '•',
                  style: TextStyle(
                    color: isDark ? Colors.white38 : Colors.black38,
                  ),
                ),
                TextButton(
                  onPressed: () {
                    close();
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const LegalScreen(),
                      ),
                    );
                  },
                  child: Text(
                    'Terms & Privacy',
                    style: TextStyle(
                      fontSize: 12,
                      color: isDark ? Colors.white60 : Colors.black54,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    },
  );

  return result || sub.isProActive;
}

Widget _buildProRow({
  required IconData icon,
  required String title,
  required String subtitle,
  required ThemeData theme,
}) {
  final isDark = theme.brightness == Brightness.dark;
  const primary = Color(0xFF00D2FF);

  return Row(
    children: [
      Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: primary.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: primary.withValues(alpha: 0.25)),
        ),
        child: Icon(icon, color: primary, size: 18),
      ),
      const SizedBox(width: DesignConstants.spacingM),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: isDark ? Colors.white : Colors.black87,
              ),
            ),
            Text(
              subtitle,
              style: theme.textTheme.bodySmall?.copyWith(
                color: isDark ? Colors.white60 : Colors.black54,
              ),
            ),
          ],
        ),
      ),
    ],
  );
}
