// lib/features/looksmaxing/presentation/widgets/looksmax_tier_sheet.dart

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../../../util/design_constants.dart';
import '../../domain/models/looksmax_tier.dart';
import 'gaussian_percentile_widget.dart';

class LooksmaxTierSheet extends StatelessWidget {
  final double currentScore;

  const LooksmaxTierSheet({
    super.key,
    required this.currentScore,
  });

  static void show(BuildContext context, double score) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => LooksmaxTierSheet(currentScore: score),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final currentTier = LooksmaxTierExtension.fromScore(currentScore);

    // Bands ordered from closest to reference proportions down.
    final allTiers = LooksmaxTier.values.reversed.toList();

    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F1218) : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.only(
        top: 16,
        left: DesignConstants.screenPaddingHorizontal,
        right: DesignConstants.screenPaddingHorizontal,
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.88,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Drag handle
          Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.3),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 16),

          // Header Row
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(LucideIcons.crown, color: currentTier.accentColor, size: 20),
                  const SizedBox(width: 8),
                  Text(
                    "PROPORTION AGREEMENT BANDS",
                    style: TextStyle(
                      color: isDark ? Colors.white : Colors.black87,
                      fontSize: 14,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.8,
                    ),
                  ),
                ],
              ),
              IconButton(
                icon: const Icon(LucideIcons.x, size: 20),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Gaussian Bell Curve Summary
          GaussianPercentileWidget(
            score: currentScore,
            accentColor: currentTier.accentColor,
          ),
          const SizedBox(height: 16),

          Text(
            "THE 7 PROPORTION BANDS",
            style: TextStyle(
              color: currentTier.accentColor,
              fontSize: 11,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.0,
            ),
          ),
          const SizedBox(height: 8),

          // Tiers List
          Expanded(
            child: ListView.separated(
              itemCount: allTiers.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                final tier = allTiers[index];
                final isCurrent = tier == currentTier;
                final isPassed = currentScore > tier.maxScore;

                return Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: isCurrent
                        ? tier.accentColor.withValues(alpha: 0.12)
                        : (isDark ? const Color(0xFF161922) : Colors.grey.shade100),
                    borderRadius: BorderRadius.circular(DesignConstants.borderRadiusM),
                    border: Border.all(
                      color: isCurrent
                          ? tier.accentColor
                          : theme.colorScheme.outline.withValues(alpha: 0.1),
                      width: isCurrent ? 1.8 : 1.0,
                    ),
                    boxShadow: isCurrent
                        ? [
                            BoxShadow(
                              color: tier.accentColor.withValues(alpha: 0.25),
                              blurRadius: 10,
                              offset: const Offset(0, 2),
                            ),
                          ]
                        : null,
                  ),
                  child: Row(
                    children: [
                      // Tier badge pill
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: tier.accentColor.withValues(alpha: 0.2),
                          shape: BoxShape.circle,
                          border: Border.all(color: tier.accentColor.withValues(alpha: 0.6)),
                        ),
                        child: Center(
                          child: Icon(
                            isCurrent
                                ? LucideIcons.crown
                                : (isPassed ? LucideIcons.check : LucideIcons.shield),
                            color: tier.accentColor,
                            size: 18,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),

                      // Tier Details
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  tier.displayName.toUpperCase(),
                                  style: TextStyle(
                                    color: isCurrent ? tier.accentColor : (isDark ? Colors.white : Colors.black87),
                                    fontSize: 13,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.5,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                if (isCurrent)
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: tier.accentColor,
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: const Text(
                                      "ACTIVE",
                                      style: TextStyle(
                                        color: Colors.black,
                                        fontSize: 9,
                                        fontWeight: FontWeight.w900,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Text(
                              tier.description,
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontSize: 11,
                                height: 1.25,
                                color: isDark ? Colors.white70 : Colors.black54,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),

                      // Score range
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            "${tier.minScore.toStringAsFixed(1)} - ${tier.maxScore.toStringAsFixed(1)}",
                            style: TextStyle(
                              color: tier.accentColor,
                              fontWeight: FontWeight.w800,
                              fontSize: 12,
                            ),
                          ),
                          Text(
                            "Score",
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontSize: 10,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
