// lib/features/diary/presentation/widgets/food_progress_placeholder_screen.dart

import 'package:flutter/material.dart';
import '../../../../generated/app_localizations.dart';

/// Placeholder destination for "Food Progress / Meal Photos".
///
/// The app already stores individual meal photos via [MealPhotoStore], but
/// has no aggregated gallery screen yet. Lands here until that screen
/// exists, rather than inventing a duplicate.
class FoodProgressPlaceholderScreen extends StatelessWidget {
  const FoodProgressPlaceholderScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.food_progress)),
      body: Center(
        child: Text(l10n.no_progress_pics_yet),
      ),
    );
  }
}
