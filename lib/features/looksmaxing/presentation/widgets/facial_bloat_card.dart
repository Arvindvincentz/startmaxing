// lib/features/looksmaxing/presentation/widgets/facial_bloat_card.dart

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../../../util/design_constants.dart';
import '../../data/facial_bloat_service.dart';
import 'segmented_equalizer_bar.dart';

class FacialBloatCard extends StatefulWidget {
  /// Today's logged intake, or null when the caller has no real numbers.
  ///
  /// These used to default to 2100 mg sodium / 2600 ml water / 180 g carbs and
  /// the card then presented an invented "bloat index" as the user's own
  /// retention. With no data the card now says so instead of scoring it.
  final double? sodiumMg;
  final double? waterMl;
  final double? carbsG;

  const FacialBloatCard({
    super.key,
    this.sodiumMg,
    this.waterMl,
    this.carbsG,
  });

  @override
  State<FacialBloatCard> createState() => _FacialBloatCardState();
}

class _FacialBloatCardState extends State<FacialBloatCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final sodiumMg = widget.sodiumMg;
    final waterMl = widget.waterMl;
    final carbsG = widget.carbsG;
    if (sodiumMg == null || waterMl == null || carbsG == null) {
      return _buildNoIntakeCard(theme, isDark);
    }

    final result = FacialBloatService.instance.calculate(
      sodiumMg: sodiumMg,
      waterMl: waterMl,
      carbsG: carbsG,
    );

    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF14171F) : Colors.grey.shade100,
        borderRadius: BorderRadius.circular(DesignConstants.borderRadiusL),
        border: Border.all(
          color: result.accentColor.withValues(alpha: 0.25),
        ),
      ),
      padding: const EdgeInsets.all(DesignConstants.spacingM),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header Row
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: result.accentColor.withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: Icon(LucideIcons.droplets, size: 16, color: result.accentColor),
              ),
              const SizedBox(width: 10),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    "FACIAL BLOAT INDEX",
                    style: TextStyle(
                      color: isDark ? Colors.white : Colors.black87,
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.6,
                    ),
                  ),
                  Text(
                    "Extracellular Fluid Retention",
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: result.accentColor.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: result.accentColor.withValues(alpha: 0.5)),
                ),
                child: Text(
                  result.levelLabel,
                  style: TextStyle(
                    color: result.accentColor,
                    fontSize: 10,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.4,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: DesignConstants.spacingM),

          // Equalizer Bar
          SegmentedEqualizerBar(
            value: result.score / 100.0,
            segmentCount: 16,
            activeColor: result.accentColor,
            height: 12,
            borderRadius: 3,
          ),
          const SizedBox(height: 8),

          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                result.statusTitle,
                style: TextStyle(
                  color: result.accentColor,
                  fontWeight: FontWeight.w700,
                  fontSize: 12,
                ),
              ),
              Text(
                "${result.score.toStringAsFixed(0)} / 100",
                style: TextStyle(
                  color: isDark ? Colors.white70 : Colors.black54,
                  fontWeight: FontWeight.w700,
                  fontSize: 12,
                ),
              ),
            ],
          ),
          const SizedBox(height: DesignConstants.spacingS),

          // Mini contributing tags
          Row(
            children: [
              _buildMiniFactor(
                label: "Sodium",
                value: "${sodiumMg.toStringAsFixed(0)}mg",
                icon: LucideIcons.flask_conical,
                theme: theme,
              ),
              const SizedBox(width: 8),
              _buildMiniFactor(
                label: "Hydration",
                value: "${(waterMl / 1000.0).toStringAsFixed(1)}L",
                icon: LucideIcons.glass_water,
                theme: theme,
              ),
              const SizedBox(width: 8),
              _buildMiniFactor(
                label: "Carbs",
                value: "${carbsG.toStringAsFixed(0)}g",
                icon: LucideIcons.wheat,
                theme: theme,
              ),
            ],
          ),

          // Expandable debloat protocol
          const SizedBox(height: DesignConstants.spacingS),
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4.0),
              child: Row(
                children: [
                  Icon(
                    _expanded ? LucideIcons.chevron_up : LucideIcons.chevron_down,
                    size: 14,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    _expanded ? "Hide Debloat Protocol" : "View Debloat Protocol",
                    style: TextStyle(
                      color: theme.colorScheme.primary,
                      fontSize: 11.5,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
          ),

          if (_expanded) ...[
            const SizedBox(height: 6),
            Text(
              result.statusExplanation,
              style: theme.textTheme.bodySmall?.copyWith(height: 1.35),
            ),
            const SizedBox(height: 8),
            ...result.debloatProtocols.map(
              (tip) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 2.0),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(LucideIcons.sparkle, size: 12, color: result.accentColor),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        tip,
                        style: theme.textTheme.bodySmall?.copyWith(fontSize: 11.5),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Shown when no real intake is available, so the card cannot invent one.
  Widget _buildNoIntakeCard(ThemeData theme, bool isDark) {
    final outline = theme.colorScheme.outline.withValues(alpha: 0.25);
    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF14171F) : Colors.grey.shade100,
        borderRadius: BorderRadius.circular(DesignConstants.borderRadiusL),
        border: Border.all(color: outline),
      ),
      padding: const EdgeInsets.all(DesignConstants.spacingM),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: outline,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  LucideIcons.droplets,
                  size: 16,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: 10),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    "FACIAL BLOAT INDEX",
                    style: TextStyle(
                      color: isDark ? Colors.white : Colors.black87,
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.6,
                    ),
                  ),
                  Text(
                    "Extracellular Fluid Retention",
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: DesignConstants.spacingM),
          Text(
            'No intake logged yet. Log water and meals for today and this index '
            'is computed from your actual sodium, hydration and carbohydrate totals.',
            style: theme.textTheme.bodySmall?.copyWith(height: 1.35),
          ),
        ],
      ),
    );
  }

  Widget _buildMiniFactor({
    required String label,
    required String value,
    required IconData icon,
    required ThemeData theme,
  }) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 6),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 11, color: theme.colorScheme.onSurfaceVariant),
                const SizedBox(width: 4),
                Text(
                  label,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 10,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 2),
            Text(
              value,
              style: const TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 11,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
