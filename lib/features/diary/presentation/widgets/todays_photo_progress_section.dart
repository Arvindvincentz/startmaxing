// lib/features/diary/presentation/widgets/todays_photo_progress_section.dart

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../../../generated/app_localizations.dart';
import '../../../../util/design_constants.dart';
import '../../../../widgets/common/app_section_header.dart';
import '../../../../widgets/common/summary_card.dart';
import '../../../looksmaxing/data/look_photo_service.dart';
import 'face_progress_placeholder_screen.dart';
import 'food_progress_placeholder_screen.dart';
import 'photo_progress_placeholder_stack.dart';

/// "Today's Photo Progress" section shown on the diary/dashboard screen,
/// between the Steps card and the "Today's Protocol" section.
///
/// Features two cards: Face Progress (Look Maxing) and Food Progress (Meal Photos).
/// Displays real photo thumbnails and AI score badges once captured.
class TodaysPhotoProgressSection extends StatefulWidget {
  final DateTime? date;
  const TodaysPhotoProgressSection({super.key, this.date});

  @override
  State<TodaysPhotoProgressSection> createState() => _TodaysPhotoProgressSectionState();
}

class _TodaysPhotoProgressSectionState extends State<TodaysPhotoProgressSection> {
  @override
  void initState() {
    super.initState();
    LookPhotoService.instance.init();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final activeDate = widget.date ?? DateTime.now();

    return ListenableBuilder(
      listenable: LookPhotoService.instance,
      builder: (context, _) {
        final lookEntries = LookPhotoService.instance.getEntriesForDate(activeDate);
        final latestLook = lookEntries.isNotEmpty ? lookEntries.first : null;
        final lookCount = lookEntries.length;

        final lookCountLabel = lookCount == 0
            ? l10n.zero_photos_today
            : (lookCount == 1
                ? '1 photo • Today'
                : '$lookCount photos • Today');

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppSectionHeader(
              title: l10n.today_s_photo_progress_capslock,
              action: GestureDetector(
                onTap: () => _openViewAll(context),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      l10n.view_all,
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                            color: Theme.of(context).colorScheme.primary,
                            fontWeight: FontWeight.w600,
                          ),
                    ),
                    const SizedBox(width: 2),
                    Icon(
                      LucideIcons.chevron_right,
                      size: 16,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ],
                ),
              ),
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _PhotoProgressCard(
                    icon: LucideIcons.face_slightly_smiling,
                    title: l10n.face_progress,
                    subtitle: l10n.look_maxing,
                    photoFile: latestLook != null ? File(latestLook.imagePath) : null,
                    score: latestLook?.overallScore,
                    emptyStateLabel: l10n.no_progress_pics_yet,
                    countLabel: lookCountLabel,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const FaceProgressPlaceholderScreen(),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: DesignConstants.spacingM),
                Expanded(
                  child: _PhotoProgressCard(
                    icon: LucideIcons.utensils,
                    title: l10n.food_progress,
                    subtitle: l10n.meal_photos,
                    emptyStateLabel: l10n.no_progress_pics_yet,
                    countLabel: l10n.zero_photos_today,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const FoodProgressPlaceholderScreen(),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  void _openViewAll(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const FaceProgressPlaceholderScreen(),
      ),
    );
  }
}

class _PhotoProgressCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final String emptyStateLabel;
  final String countLabel;
  final File? photoFile;
  final double? score;
  final VoidCallback onTap;

  const _PhotoProgressCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.emptyStateLabel,
    required this.countLabel,
    this.photoFile,
    this.score,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return SummaryCard(
      onTap: onTap,
      padding: const EdgeInsets.all(DesignConstants.spacingM),
      child: SizedBox(
        height: 190,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, size: 18, color: theme.colorScheme.onSurfaceVariant),
                const SizedBox(width: DesignConstants.spacingS),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        subtitle,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                Icon(
                  LucideIcons.chevron_right,
                  size: 16,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ],
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6.0),
                child: Center(
                  child: photoFile != null && photoFile!.existsSync()
                      ? Stack(
                          children: [
                            Container(
                              width: double.infinity,
                              height: double.infinity,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(
                                  DesignConstants.borderRadiusM,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.25),
                                    blurRadius: 6,
                                    offset: const Offset(0, 2),
                                  ),
                                ],
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: Image.file(
                                photoFile!,
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) =>
                                    const PhotoProgressPlaceholderStack(),
                              ),
                            ),
                            if (score != null)
                              Positioned(
                                top: 6,
                                right: 6,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 2.5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.8),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color: const Color(0xFFFFD700)
                                          .withValues(alpha: 0.8),
                                      width: 1.0,
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(
                                        LucideIcons.sparkles,
                                        size: 10,
                                        color: Color(0xFFFFD700),
                                      ),
                                      const SizedBox(width: 3),
                                      Text(
                                        score!.toStringAsFixed(1),
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w700,
                                          letterSpacing: 0.2,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        )
                      : Stack(
                          alignment: Alignment.center,
                          children: [
                            const PhotoProgressPlaceholderStack(),
                            Text(
                              emptyStateLabel,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                ),
              ),
            ),
            Text(
              countLabel,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
