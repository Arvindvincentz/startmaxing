import '../../../services/unit_service.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import '../../../data/database_helper.dart';
import '../domain/models/daily_nutrition.dart';
import 'dialogs/fluid_dialog_content.dart';
import 'dialogs/quantity_dialog_content.dart';
import '../../../generated/app_localizations.dart';
import '../domain/repositories/diary_repository.dart';
import '../../supplements/domain/repositories/supplement_repository.dart';
import '../../workout/domain/repositories/workout_repository.dart';
import '../domain/models/fluid_entry.dart';
import '../domain/models/food_entry.dart';
import '../domain/models/food_item.dart';
import '../domain/models/tracked_food_item.dart';
import '../../supplements/domain/models/tracked_supplement.dart';
import '../../supplements/domain/models/supplement.dart';
import '../../supplements/domain/models/supplement_log.dart';
import '../../supplements/presentation/dialogs/log_supplement_menu.dart';
import 'add_food_screen.dart';
import 'add_food_navigation_result.dart';
import '../../supplements/presentation/supplement_hub_screen.dart';
import '../../../util/date_util.dart';
import '../../../util/design_constants.dart';
import '../../../widgets/common/common.dart';
import '../../../widgets/common/bottom_content_spacer.dart';
import '../../../widgets/common/card_morph_route.dart';
import '../../../widgets/common/summary_card.dart';
import '../../app/presentation/widgets/glass_bottom_menu.dart';
import 'widgets/nutrition_summary_widget.dart';
import '../../supplements/presentation/widgets/supplement_summary_widget.dart';
import '../../../widgets/common/macro_badge_row.dart';
import 'diary_view_model.dart';
import '../../../services/system/date_change_service.dart';
import '../../../services/theme_service.dart';
import '../../../services/base_food_language_service.dart';
import '../../workout/presentation/workout_history_screen.dart';
import '../../workout/presentation/widgets/todays_workout_summary_card.dart';
import 'widgets/weight_card.dart';
import 'widgets/steps_summary_card.dart';
import 'widgets/sleep_summary_card.dart';
import 'widgets/pulse_summary_card.dart';
import '../../looksmaxing/presentation/facial_exercises_screen.dart';
import '../../looksmaxing/data/facial_exercise_service.dart';
import '../data/sources/diary_custom_protocol_service.dart';
import '../../../util/supplement_l10n.dart';
import '../../../services/haptic_feedback_service.dart';
import '../../looksmaxing/presentation/widgets/psl_progress_hero_card.dart';
import 'widgets/food_entry_tile.dart';
import 'widgets/fluid_entry_tile.dart';
import 'widgets/meal_entry_card.dart';
import 'dialogs/delete_meal_entry_bottom_sheet.dart';
import 'meal_entry_screen.dart';
import '../data/meal_photo_store.dart';
import '../domain/models/meal_entry.dart';
import 'widgets/recommendation_banner.dart';
import 'meal_screen.dart';
import '../../../core/infrastructure/share_service.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../../widgets/common/app_button.dart';
import 'package:skeletonizer/skeletonizer.dart';

/// The central hub for tracking and viewing daily nutritional and activity data.
///
/// Displays a comprehensive overview of calories, macros, supplements, and workouts
/// for a selected date. Allows users to manage food entries, fluid intake, and
/// view historical measurements like weight.
class DiaryScreen extends StatelessWidget {
  final DateTime? initialDate;
  final GlobalKey<DiaryScreenState>? contentKey;

  const DiaryScreen({super.key, this.initialDate, this.contentKey});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (context) => DiaryViewModel(
        nutritionRepo: context.read<IDiaryRepository>(),
        supplementRepo: context.read<SupplementRepository>(),
        workoutRepo: context.read<IWorkoutRepository>(),
        initialDate: initialDate,
      ),
      child: _DiaryScreenContent(key: contentKey ?? key),
    );
  }
}

class _DiaryScreenContent extends StatefulWidget {
  const _DiaryScreenContent({super.key});

  @override
  State<_DiaryScreenContent> createState() => DiaryScreenState();
}

class DiaryScreenState extends State<_DiaryScreenContent> {
  final GlobalKey _macroSummaryKey = GlobalKey();
  final ShareService _shareService = const ShareService();
  final ScrollController _scrollController = ScrollController();

  DiaryViewModel get viewModel => context.read<DiaryViewModel>();
  ValueNotifier<DateTime> get selectedDateNotifier =>
      viewModel.selectedDateNotifier;

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  /// Checks if 12:00 AM has passed and automatically rolls over to Today.
  void checkAndResetToTodayIfPastMidnight() {
    if (mounted) {
      viewModel.checkMidnightAutoRollover();
    }
  }

  Future<void> shareAsText() async {
    final l10n = AppLocalizations.of(context)!;
    try {
      await _shareService.shareDailyLogAsText(
        viewModel.selectedDate,
        l10n: l10n,
        unitService: context.read<UnitService>(),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(l10n.shareFailed)));
      }
    }
  }

  void setSelectedDate(DateTime date) {
    context.read<DiaryViewModel>().setSelectedDate(date);
  }

  Future<void> syncHealthData({bool forceStepsRefresh = false}) async {
    await context.read<DiaryViewModel>().syncHealthData(
          forceStepsRefresh: forceStepsRefresh,
        );
  }

  @Deprecated('Use setSelectedDate or syncHealthData instead')
  Future<void> loadDataForDate(
    DateTime date, {
    bool queueIfInFlight = false,
    bool forceStepsRefresh = false,
  }) async {
    setSelectedDate(date);
    if (forceStepsRefresh) {
      await syncHealthData(forceStepsRefresh: true);
    }
  }

  Future<void> _deleteFoodEntry(int id) async {
    final viewModel = context.read<DiaryViewModel>();
    await viewModel.deleteFoodEntry(id);
  }

  Future<void> _deleteFluidEntry(int id) async {
    final viewModel = context.read<DiaryViewModel>();
    await viewModel.deleteFluidEntry(id);
  }

  void _showSupplementDetailSheet(
    BuildContext context,
    TrackedSupplement trackedSupplement,
  ) {
    final supplement = trackedSupplement.supplement;
    final vm = context.read<DiaryViewModel>();
    showGlassBottomMenu(
      context: context,
      title: null,
      contentBuilder: (sheetContext, closeSheet) {
        return ChangeNotifierProvider.value(
          value: vm,
          child: Consumer<DiaryViewModel>(
            builder: (context, vm, child) {
              final currentTracked = vm.trackedSupplements.firstWhere(
                (ts) => ts.supplement.id == supplement.id,
                orElse: () => TrackedSupplement(
                  supplement: supplement,
                  totalDosedToday: 0.0,
                ),
              );

              final logs = vm.supplementLogsForSupplement(supplement.id!);
              final isGerman =
                  Localizations.localeOf(context).languageCode == 'de';
              final timeSuffix = isGerman ? ' Uhr' : '';

              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Stack(
                    alignment: Alignment.center,
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 64.0),
                        child: Text(
                          supplement.getLocalizedName(context),
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context)
                              .textTheme
                              .titleLarge
                              ?.copyWith(fontWeight: FontWeight.bold),
                        ),
                      ),
                      Positioned(
                        right: 0,
                        child: Text(
                          '${currentTracked.totalDosedToday.toStringAsFixed(1).replaceAll('.0', '')} ${supplement.unit}',
                          style: Theme.of(context)
                              .textTheme
                              .titleMedium
                              ?.copyWith(
                                fontWeight: FontWeight.bold,
                                color: Theme.of(context).colorScheme.primary,
                              ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: DesignConstants.spacingM),
                  const Divider(),
                  const SizedBox(height: DesignConstants.spacingS),
                  if (logs.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: DesignConstants.spacingXL,
                      ),
                      child: Center(
                        child: Text(
                          AppLocalizations.of(context)!.emptySupplementLogs,
                          style: Theme.of(context)
                              .textTheme
                              .bodyMedium
                              ?.copyWith(
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurface.withValues(alpha: 0.5),
                              ),
                        ),
                      ),
                    )
                  else
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 280),
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: logs.length,
                        itemBuilder: (context, index) {
                          final log = logs[index];
                          final timeStr =
                              DateFormat.Hm().format(log.timestamp) +
                                  timeSuffix;
                          final doseStr =
                              '${log.dose.toStringAsFixed(1).replaceAll('.0', '')} ${log.unit}';

                          return Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: DesignConstants.spacingXS,
                            ),
                            child: GlassActionableCard(
                              dismissibleKey: Key('supplement_log_${log.id}'),
                              onEdit: () {
                                _editSupplementLog(
                                  context,
                                  vm,
                                  supplement,
                                  log,
                                );
                              },
                              onDelete: () => vm.deleteSupplement(log.id!),
                              confirmDelete: () async {
                                return await showDeleteConfirmation(
                                  context,
                                  title: AppLocalizations.of(
                                    context,
                                  )!
                                      .deleteConfirmTitle,
                                  content: AppLocalizations.of(
                                    context,
                                  )!
                                      .deleteSupplementLogConfirm,
                                );
                              },
                              margin: EdgeInsets.zero,
                              child: SummaryCard(
                                margin: EdgeInsets.zero,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: DesignConstants.spacingM,
                                  vertical: 16.0,
                                ),
                                child: Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Row(
                                      children: [
                                        const Icon(
                                          LucideIcons.clock,
                                          size: 16,
                                          color: Colors.grey,
                                        ),
                                        const SizedBox(
                                          width: DesignConstants.spacingS,
                                        ),
                                        Text(
                                          timeStr,
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodyMedium
                                              ?.copyWith(
                                                fontWeight: FontWeight.w600,
                                              ),
                                        ),
                                      ],
                                    ),
                                    Text(
                                      doseStr,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodyLarge
                                          ?.copyWith(
                                            fontWeight: FontWeight.bold,
                                            color: Theme.of(
                                              context,
                                            ).colorScheme.primary,
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  const SizedBox(height: DesignConstants.spacingM),
                  Row(
                    children: [
                      Expanded(
                        child: AppButton.secondary(
                          onPressed: () {
                            closeSheet();
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (context) =>
                                    const SupplementHubScreen(),
                              ),
                            );
                          },
                          label: AppLocalizations.of(
                            context,
                          )!
                              .manageSupplementsTitle,
                          tooltip: AppLocalizations.of(
                            context,
                          )!
                              .manageSupplementsTitle,
                        ),
                      ),
                      const SizedBox(width: DesignConstants.spacingM),
                      Expanded(
                        child: AppButton.primary(
                          onPressed: closeSheet,
                          label: AppLocalizations.of(context)!.cancel,
                          tooltip: AppLocalizations.of(context)!.cancel,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: DesignConstants.spacingS),
                ],
              );
            },
          ),
        );
      },
    );
  }

  void _editSupplementLog(
    BuildContext context,
    DiaryViewModel vm,
    Supplement supplement,
    SupplementLog log,
  ) async {
    final l10n = AppLocalizations.of(context)!;
    final result = await showGlassBottomMenu<(double, DateTime)?>(
      context: context,
      title: l10n.editSupplementLogTitle,
      contentBuilder: (ctx, close) {
        return LogSupplementDoseBody(
          supplement: supplement,
          initialDose: log.dose,
          initialTimestamp: log.timestamp,
          primaryLabel: l10n.save,
          onCancel: close,
          onSubmit: (dose, ts) {
            close();
            Navigator.of(ctx).pop((dose, ts));
          },
        );
      },
    );

    if (result != null) {
      await vm.updateSupplementAmount(
        log.id!,
        result.$1,
        newTimestamp: result.$2,
      );
    }
  }

  Future<void> _editFluidEntry(FluidEntry entry) async {
    if (entry.linkedFoodEntryId != null) {
      TrackedFoodItem? trackedItem;
      // Search in all meals for the linked food entry
      for (var mealList in viewModel.entriesByMeal.values) {
        for (var item in mealList) {
          if (item.entry.id == entry.linkedFoodEntryId) {
            trackedItem = item;
            break;
          }
        }
        if (trackedItem != null) break;
      }

      if (trackedItem != null) {
        // Reuse the existing food edit logic
        await _editFoodEntry(trackedItem);
        return;
      }
    }

    // Standalone fluid entry edit (e.g. water added via FAB)
    final l10n = AppLocalizations.of(context)!;
    final key = GlobalKey<FluidDialogContentState>();

    await showGlassBottomMenu(
      context: context,
      title: l10n.add_liquid_title, // Reuse the same title or similar
      contentBuilder: (ctx, close) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            FluidDialogContent(
              key: key,
              initialQuantity: entry.quantityInMl,
              initialTimestamp: entry.timestamp,
              initialName: entry.name,
              initialSugar: entry.sugarPer100ml,
              initialCaffeine: entry.caffeinePer100ml,
            ),
            const SizedBox(height: DesignConstants.spacingM),
            Row(
              children: [
                Expanded(
                  child: AppButton.secondary(
                    onPressed: close,
                    label: l10n.cancel,
                    tooltip: l10n.cancel,
                  ),
                ),
                const SizedBox(width: DesignConstants.spacingM),
                Expanded(
                  child: AppButton.primary(
                    onPressed: () async {
                      final vm = viewModel;
                      final state = key.currentState;
                      if (state == null) return;
                      final quantity = int.tryParse(state.quantityText);
                      if (quantity == null || quantity <= 0) return;

                      final name = state.nameText;
                      final sugar = double.tryParse(
                        state.sugarText.replaceAll(',', '.'),
                      );
                      final caffeine = double.tryParse(
                        state.caffeineText.replaceAll(',', '.'),
                      );
                      final kcal = (sugar != null)
                          ? ((sugar / 100) * quantity * 4).round()
                          : null;

                      final updated = FluidEntry(
                        id: entry.id,
                        timestamp: state.selectedDateTime,
                        quantityInMl: quantity,
                        name: name,
                        kcal: kcal,
                        sugarPer100ml: sugar,
                        carbsPer100ml: sugar,
                        caffeinePer100ml: caffeine,
                        linkedFoodEntryId: entry.linkedFoodEntryId,
                      );

                      try {
                        await vm.updateFluidEntry(updated);

                        // Update caffeine dose
                        await vm.logCaffeineDose(
                          (caffeine ?? 0) * (quantity / 100.0),
                          state.selectedDateTime,
                          fluidEntryId: entry.id,
                        );

                        close();
                      } catch (e) {
                        if (!mounted) return;
                        ScaffoldMessenger.of(
                          context,
                        ).showSnackBar(SnackBar(content: Text(l10n.error)));
                      }
                    },
                    label: l10n.save,
                    tooltip: l10n.save,
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  Future<void> _editFoodEntry(TrackedFoodItem trackedItem) async {
    final l10n = AppLocalizations.of(context)!;
    final GlobalKey<QuantityDialogContentState> dialogStateKey = GlobalKey();
    final vm = viewModel;

    final result = await showGlassBottomMenu<
        ({
          int quantity,
          DateTime timestamp,
          String mealType,
          bool isLiquid,
          double? sugarPer100ml,
          double? caffeinePer100ml,
        })?>(
      context: context,
      title: trackedItem.item.getLocalizedName(context),
      contentBuilder: (ctx, close) {
        final linkedFluid = vm.fluidEntries
            .where((f) => f.linkedFoodEntryId == trackedItem.entry.id)
            .firstOrNull;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Dialog content, now used as bottom-sheet content
            QuantityDialogContent(
              key: dialogStateKey,
              item: trackedItem.item,
              initialQuantity: trackedItem.entry.quantityInGrams,
              initialTimestamp: trackedItem.entry.timestamp,
              initialMealType: trackedItem.entry.mealType,
              initialIsLiquid: linkedFluid != null ? true : null,
              initialSugar: linkedFluid?.sugarPer100ml,
              initialCaffeine: linkedFluid?.caffeinePer100ml,
            ),
            const SizedBox(height: DesignConstants.spacingM),
            Row(
              children: [
                Expanded(
                  child: AppButton.secondary(
                    onPressed: close,
                    label: l10n.cancel,
                    tooltip: l10n.cancel,
                  ),
                ),
                const SizedBox(width: DesignConstants.spacingM),
                Expanded(
                  child: AppButton.primary(
                    onPressed: () {
                      final state = dialogStateKey.currentState;
                      if (state != null) {
                        final quantity = int.tryParse(state.quantityText);
                        final caffeine = double.tryParse(
                          state.caffeineText.replaceAll(',', '.'),
                        );
                        final sugar = double.tryParse(
                          state.sugarText.replaceAll(',', '.'),
                        );

                        if (quantity != null && quantity > 0) {
                          close();
                          // Return the correct anonymous tuple here.
                          Navigator.of(ctx).pop((
                            quantity: quantity,
                            timestamp: state.selectedDateTime,
                            mealType: state.selectedMealType,
                            isLiquid: state.isLiquid,
                            sugarPer100ml: sugar,
                            caffeinePer100ml: caffeine,
                          ));
                        }
                      }
                    },
                    label: l10n.save,
                    tooltip: l10n.save,
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );

    // Continue processing the result data.
    if (result != null) {
      if (!mounted) return;
      final updatedEntry = FoodEntry(
        id: trackedItem.entry.id,
        barcode: trackedItem.item.barcode,
        quantityInGrams: result.quantity,
        timestamp: result.timestamp,
        mealType: result.mealType,
      );
      await vm.updateFoodEntry(updatedEntry);

      // 1. Delete FluidEntry if linked.
      if (trackedItem.entry.id != null) {
        await vm.deleteFluidEntryByLinkedFoodId(trackedItem.entry.id!);
      }
      // 2. Recreate FluidEntry if it is now liquid.
      if (result.isLiquid) {
        final newFluidEntry = FluidEntry(
          timestamp: result.timestamp,
          quantityInMl: result.quantity,
          name: trackedItem.item.name,
          kcal: (trackedItem.item.calories / 100 * result.quantity).round(),
          sugarPer100ml: result.sugarPer100ml,
          carbsPer100ml: result.sugarPer100ml, // Spiegeln
          caffeinePer100ml: result.caffeinePer100ml,
          linkedFoodEntryId: trackedItem.entry.id, // Preserve the link
        );
        await vm.insertFluidEntry(newFluidEntry);
      }

      // 3. Update/delete caffeine log in every case.
      await vm.logCaffeineDose(
        (result.caffeinePer100ml ?? 0) * (result.quantity / 100.0),
        result.timestamp,
        foodEntryId: trackedItem.entry.id,
      );
      // No manual reload needed, state is reactive
    }
  }

  /// Creates a blank meal stub in the DB and routes to [MealScreen] with the
  /// filtered solid diary entries pre-populated so the user can author their
  /// own template title before committing.
  Future<void> _saveAsMealTemplate(
    List<TrackedFoodItem> solidItems,
    AppLocalizations l10n,
  ) async {
    // Create a temporary meal row (name will be set by the user in MealScreen).
    final newMealId = await DatabaseHelper.instance.insertMeal(
      name: '', // intentionally blank — user must fill it in
      notes: '',
    );

    // Convert TrackedFoodItem list to the raw map format MealScreen expects.
    final prefill = solidItems
        .map(
          (ti) => <String, dynamic>{
            'barcode': ti.item.barcode,
            'quantity_in_grams': ti.entry.quantityInGrams,
          },
        )
        .toList();

    if (!mounted) return;

    final meal = <String, dynamic>{'id': newMealId, 'name': '', 'notes': ''};

    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MealScreen(meal: meal, prefillItems: prefill),
      ),
    );

    // If the user saved with an empty name and no items the stub should be
    // cleaned up. DatabaseHelper.insertMeal creates a row regardless, so we
    // attempt a best-effort delete when the result is still empty.
    try {
      final savedItems = await DatabaseHelper.instance.getMealItems(newMealId);
      final meals = await DatabaseHelper.instance.getMeals();
      final created = meals.cast<Map<String, dynamic>?>().firstWhere(
            (m) => m?['id'] == newMealId,
            orElse: () => null,
          );
      if (created != null &&
          (created['name'] as String).isEmpty &&
          savedItems.isEmpty) {
        await DatabaseHelper.instance.deleteMeal(newMealId);
      }
    } catch (_) {
      // cleanup is best-effort
    }
  }

  Future<void> _addFoodToMeal(String mealType) async {
    final vm = viewModel;
    final routeResult = await Navigator.of(context).push<Object?>(
      MaterialPageRoute(
        builder: (context) => AddFoodScreen(
          initialDate: vm.selectedDate, // <--- Pass-through
          initialMealType: mealType, // <--- Pass-through
        ),
      ),
    );

    if (!mounted) return;

    final addFoodResult = AddFoodNavigationResult.fromRouteResult(routeResult);
    if (addFoodResult.shouldRefresh) {
      return;
    }

    final selectedFoodItem = addFoodResult.selectedFoodItem;
    if (selectedFoodItem == null) return;

    // FIX: Pass the date to the helper menu.
    final result = await _showQuantityMenu(
      selectedFoodItem,
      mealType,
      initialDate: vm.selectedDate, // <--- Add parameter (see point C)
    );

    if (result == null || !mounted) return;

    // ... (rest of the logic stays the same, uses result.timestamp) ...
    final int quantity = result.quantity;
    final DateTime timestamp = result.timestamp;
    final String resultMealType = result.mealType;
    final bool isLiquid = result.isLiquid;
    final double? caffeinePer100 = result.caffeinePer100ml;

    final newFoodEntry = FoodEntry(
      barcode: selectedFoodItem.barcode,
      timestamp: timestamp,
      quantityInGrams: quantity,
      mealType: resultMealType,
    );
    final newFoodEntryId = await vm.insertFoodEntry(
      newFoodEntry,
      telemetrySource: addFoodResult.source,
    );

    if (!mounted) return;

    if (isLiquid) {
      final newFluidEntry = FluidEntry(
        timestamp: timestamp,
        quantityInMl: quantity,
        name: selectedFoodItem.name,
        kcal: (selectedFoodItem.calories / 100 * quantity).round(),
        sugarPer100ml: result.sugarPer100ml,
        carbsPer100ml: result.sugarPer100ml,
        caffeinePer100ml: result.caffeinePer100ml,
        linkedFoodEntryId: newFoodEntryId,
      );
      await vm.insertFluidEntry(newFluidEntry);
    }

    if (isLiquid && caffeinePer100 != null && caffeinePer100 > 0) {
      final totalCaffeine = (caffeinePer100 / 100.0) * quantity;
      await vm.logCaffeineDose(
        totalCaffeine,
        timestamp,
        foodEntryId: newFoodEntryId,
      );
    }
  }

  // Add these two new methods to the class.
  // In lib/screens/diary_screen.dart

  Future<
      ({
        int quantity,
        DateTime timestamp,
        String mealType,
        bool isLiquid,
        double? sugarPer100ml,
        double? caffeinePer100ml,
      })?> _showQuantityMenu(
    FoodItem item,
    String mealType, {
    DateTime? initialDate, // <--- New parameter
  }) async {
    final l10n = AppLocalizations.of(context)!;
    final GlobalKey<QuantityDialogContentState> dialogStateKey = GlobalKey();

    return showGlassBottomMenu(
      context: context,
      title: () {
        final themeService = Provider.of<ThemeService>(context, listen: false);
        final baseFoodLang = BaseFoodLanguageService.resolveLanguageCode(
          choice: themeService.baseFoodLanguage,
          context: context,
        );
        return item.source == FoodItemSource.base
            ? item.getLocalizedName(context, languageCode: baseFoodLang)
            : item.getLocalizedName(context);
      }(),
      contentBuilder: (ctx, close) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            QuantityDialogContent(
              key: dialogStateKey,
              item: item,
              initialMealType: mealType,
              initialTimestamp:
                  (initialDate ?? viewModel.selectedDate).withCurrentTime,
            ),
            // ... (rest of the method: buttons, etc. stays the same) ...
            const SizedBox(height: DesignConstants.spacingM),
            Row(
              children: [
                Expanded(
                  child: AppButton.secondary(
                    onPressed: () {
                      close();
                      Navigator.of(ctx).pop(null);
                    },
                    label: l10n.cancel,
                    tooltip: l10n.cancel,
                  ),
                ),
                const SizedBox(width: DesignConstants.spacingM),
                Expanded(
                  child: AppButton.primary(
                    onPressed: () {
                      final state = dialogStateKey.currentState;
                      if (state != null) {
                        final quantity = int.tryParse(state.quantityText);
                        // ... parsing ...
                        final sugar = double.tryParse(
                          state.sugarText.replaceAll(',', '.'),
                        );
                        final caffeine = double.tryParse(
                          state.caffeineText.replaceAll(',', '.'),
                        );

                        if (quantity != null && quantity > 0) {
                          close();
                          Navigator.of(ctx).pop((
                            quantity: quantity,
                            timestamp: state.selectedDateTime,
                            mealType: state.selectedMealType,
                            isLiquid: state.isLiquid,
                            sugarPer100ml: sugar,
                            caffeinePer100ml: caffeine,
                          ));
                        }
                      }
                    },
                    label: l10n.add_button,
                    tooltip: l10n.add_button,
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  Future<void> pickDate() async {
    final viewModel = context.read<DiaryViewModel>();
    final picked = await showAdaptiveDatePicker(
      context: context,
      initialDate: viewModel.selectedDate,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (picked != null) {
      viewModel.pickDate(picked);
    }
  }

  void navigateDay(bool forward) {
    context.read<DiaryViewModel>().navigateDay(forward);
  }

  @override
  Widget build(BuildContext context) {
    final isLoading = context.select<DiaryViewModel, bool>(
      (vm) => vm.isLoading,
    );
    final stepsEnabled = context.select<DiaryViewModel, bool>(
      (vm) => vm.stepsTrackingEnabled,
    );
    final sleepEnabled = context.select<DiaryViewModel, bool>(
      (vm) => vm.sleepTrackingEnabled,
    );
    final pulseEnabled = context.select<DiaryViewModel, bool>(
      (vm) => vm.pulseTrackingEnabled,
    );
    final hasWorkoutSummary = context.select<DiaryViewModel, bool>(
      (vm) => vm.workoutSummary != null,
    );
    final l10n = AppLocalizations.of(context)!;
    final double appBarHeight = MediaQuery.paddingOf(
      context,
    ).top; // + kToolbarHeight;

    // 2. Get your base padding from your design constants
    const EdgeInsets basePadding = DesignConstants
        .cardPadding; // This is EdgeInsets.all(DesignConstants.spacingL)

    // 3. Create the final combined padding
    final EdgeInsets finalPadding = basePadding.copyWith(
      // Take the original top value (16.0) and add the app bar height
      top: basePadding.top + appBarHeight,
    );

    final hasEverLoggedData = context.select<DiaryViewModel, bool?>(
      (vm) => vm.hasEverLoggedData,
    );
    final hasDataForSelectedDate = context.select<DiaryViewModel, bool>(
      (vm) => vm.hasDataForSelectedDate,
    );

    final selectedDate = context.select<DiaryViewModel, DateTime>(
      (vm) => vm.selectedDate,
    );
    final isToday = selectedDate.isSameDate(DateTime.now());
    Widget weightCard() => WeightCard(date: selectedDate);

    if (hasEverLoggedData == false && isToday) {
      return CustomScrollView(
        controller: _scrollController,
        slivers: [
          SliverPadding(
            padding: finalPadding.copyWith(bottom: 0),
            sliver: SliverToBoxAdapter(
              child: Column(
                children: [
                  const PslProgressHeroCard(),
                  weightCard(),
                  Padding(
                    padding: EdgeInsets.only(top: basePadding.top),
                    child: ColdStartEmptyState(
                      icon: LucideIcons.notebook_pen,
                      title: l10n.emptyStateDiaryColdStartTitle,
                      subtitle: l10n.emptyStateDiaryColdStartSubtitle,
                      callToAction: l10n.emptyStateDiaryColdStartCallToAction,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    }

    // Today is a valid, initially empty diary. Showing the loading skeleton and
    // the "no data" overlay there hides the actions a user needs to begin.
    // Older empty days remain a gap in the historical record.
    final bool showSkeleton = (!hasDataForSelectedDate && !isToday) ||
        isLoading ||
        hasEverLoggedData == null;

    Widget content = Skeletonizer(
      enabled: showSkeleton,
      child: CustomScrollView(
        controller: _scrollController,
        slivers: [
          SliverPadding(
            padding: finalPadding.copyWith(bottom: 0),
            sliver: SliverToBoxAdapter(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const PslProgressHeroCard(),
                  Selector<
                      DiaryViewModel,
                      ({
                        DailyNutrition? dailyNutrition,
                        DateTime selectedDate,
                        String overviewExtraNutrient,
                      })>(
                    selector: (context, vm) => (
                      dailyNutrition: showSkeleton
                          ? DailyNutrition(
                              targetCalories: 2000,
                              targetProtein: 150,
                              targetCarbs: 200,
                              targetFat: 60,
                            )
                          : vm.dailyNutrition,
                      selectedDate: vm.selectedDate,
                      overviewExtraNutrient: vm.overviewExtraNutrient,
                    ),
                    builder: (context, data, child) {
                      final dailyNutrition = data.dailyNutrition;
                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (dailyNutrition != null &&
                              data.selectedDate.isSameDate(DateTime.now()))
                            RecommendationBanner(
                              currentCalories: dailyNutrition.targetCalories,
                            ),
                          AppSectionHeader(title: l10n.today_overview_text),
                          if (dailyNutrition != null)
                            RepaintBoundary(
                              key: _macroSummaryKey,
                              child: NutritionSummaryWidget(
                                nutritionData: dailyNutrition,
                                l10n: l10n,
                                isExpandedView: false,
                                extraNutrient: data.overviewExtraNutrient,
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: DesignConstants.spacingXS),
                  Selector<
                      DiaryViewModel,
                      ({
                        List<TrackedSupplement> trackedSupplements,
                        DateTime selectedDate,
                      })>(
                    selector: (context, vm) => (
                      trackedSupplements:
                          (showSkeleton && vm.trackedSupplements.isEmpty)
                              ? [
                                  TrackedSupplement(
                                    supplement: Supplement(
                                      name: 'Whey Protein',
                                      defaultDose: 30,
                                      dailyLimit: 100,
                                      unit: 'g',
                                    ),
                                    totalDosedToday: 30,
                                  ),
                                ]
                              : vm.trackedSupplements,
                      selectedDate: vm.selectedDate,
                    ),
                    builder: (context, data, child) {
                      return SupplementSummaryWidget(
                        trackedSupplements: data.trackedSupplements,
                        onTapSupplement: (ts) =>
                            _showSupplementDetailSheet(context, ts),
                      );
                    },
                  ),
                  if (hasDataForSelectedDate || isToday || showSkeleton)
                    weightCard(),
                  if (stepsEnabled) const StepsSummaryCard(),
                  if (sleepEnabled) const SleepSummaryCard(),
                  if (pulseEnabled) const PulseSummaryCard(),
                  // New section: insert workout summary here.
                  if (hasWorkoutSummary || showSkeleton)
                    Selector<DiaryViewModel, Map<String, dynamic>?>(
                      selector: (context, vm) => showSkeleton
                          ? {
                              'duration': const Duration(minutes: 45),
                              'volume': 10000.0,
                              'sets': 15,
                              'count': 1,
                            }
                          : vm.workoutSummary,
                      builder: (context, workoutSummary, child) {
                        return AnimatedSize(
                          duration: const Duration(milliseconds: 250),
                          curve: Curves.fastOutSlowIn,
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 250),
                            child: workoutSummary == null
                                ? const SizedBox.shrink(
                                    key: ValueKey('no_summary'))
                                : Builder(
                                    key: const ValueKey('has_summary'),
                                    builder: (cardCtx) {
                                      Widget buildSummaryCard(
                                              {VoidCallback? onTap}) =>
                                          RepaintBoundary(
                                            child: TodaysWorkoutSummaryCard(
                                              duration:
                                                  workoutSummary['duration']
                                                      as Duration,
                                              volume: workoutSummary['volume']
                                                  as double,
                                              sets:
                                                  workoutSummary['sets'] as int,
                                              workoutCount:
                                                  workoutSummary['count']
                                                      as int,
                                              onTap: onTap ?? () {},
                                            ),
                                          );

                                      return MorphSourceScope(
                                        builder: (context, setHidden) =>
                                            buildSummaryCard(
                                          onTap: () {
                                            Navigator.of(context).push(
                                              CardMorphRoute(
                                                sourceContext: cardCtx,
                                                sourceBuilder: (_) =>
                                                    buildSummaryCard(),
                                                onSourceVisibilityChanged:
                                                    setHidden,
                                                builder: (context) =>
                                                    const WorkoutHistoryScreen(),
                                              ),
                                            );
                                          },
                                        ),
                                      );
                                    },
                                  ),
                          ),
                        );
                      },
                    ),
                ],
              ),
            ),
          ),

          SliverPadding(
            padding: EdgeInsets.symmetric(horizontal: finalPadding.left),
            sliver: SliverToBoxAdapter(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: DesignConstants.spacingXL),
                  AppSectionHeader(title: l10n.protocol_today_capslock),
                  _buildTodaysLog(l10n),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: EdgeInsets.only(
              left: finalPadding.left,
              right: finalPadding.right,
              bottom: finalPadding.bottom,
            ),
            sliver: SliverToBoxAdapter(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const BottomContentSpacer(),
                ],
              ),
            ),
          ),
        ],
      ),
    );

    if (showSkeleton && !hasDataForSelectedDate && !isToday) {
      content = ActiveGapOverlay(
        message: l10n.emptyStateActiveGapOverlay,
        background: content,
      );
    }

    return RefreshIndicator(
      onRefresh: () => syncHealthData(forceStepsRefresh: true),
      child: content,
    );
  }

  // Section headers now use the centralized AppSectionHeader widget.

  // lib/screens/diary_screen.dart
  // In lib/screens/diary_screen.dart

  Future<void> _showAddFluidMenu() async {
    final l10n = AppLocalizations.of(context)!;
    final key = GlobalKey<FluidDialogContentState>();

    await showGlassBottomMenu(
      context: context,
      title: l10n.add_liquid_title,
      contentBuilder: (ctx, close) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            FluidDialogContent(
              key: key,
              initialTimestamp: viewModel.selectedDate.withCurrentTime,
            ),
            const SizedBox(height: DesignConstants.spacingM),
            // ... (rest of the method stays the same: buttons row, etc.)
            Row(
              children: [
                Expanded(
                  child: AppButton.secondary(
                    onPressed: close,
                    label: l10n.cancel,
                    tooltip: l10n.cancel,
                  ),
                ),
                const SizedBox(width: DesignConstants.spacingM),
                Expanded(
                  child: AppButton.primary(
                    onPressed: () async {
                      final vm = viewModel;
                      final state = key.currentState;
                      if (state == null) return;
                      final diaryDate = vm.selectedDate;
                      final quantity = int.tryParse(state.quantityText);
                      if (quantity == null || quantity <= 0) return;

                      final name = state.nameText;
                      final sugarPer100ml = double.tryParse(
                        state.sugarText.replaceAll(',', '.'),
                      );
                      final caffeinePer100ml = double.tryParse(
                        state.caffeineText.replaceAll(',', '.'),
                      );
                      final kcal = (sugarPer100ml != null)
                          ? ((sugarPer100ml / 100) * quantity * 4).round()
                          : null;

                      final newEntry = FluidEntry(
                        timestamp: state
                            .selectedDateTime, // This is now initialized correctly.
                        quantityInMl: quantity,
                        name: name,
                        kcal: kcal,
                        sugarPer100ml: sugarPer100ml,
                        carbsPer100ml: sugarPer100ml,
                        caffeinePer100ml: caffeinePer100ml,
                      );

                      try {
                        final newId = await DatabaseHelper.instance
                            .insertFluidEntry(newEntry);

                        if (!mounted) return;

                        if (caffeinePer100ml != null && caffeinePer100ml > 0) {
                          final totalCaffeine =
                              (caffeinePer100ml / 100.0) * quantity;
                          await vm.logCaffeineDose(
                            totalCaffeine,
                            state.selectedDateTime,
                            fluidEntryId: newId,
                          );
                        }
                      } catch (_) {
                        if (!mounted) return;
                        ScaffoldMessenger.of(
                          context,
                        ).showSnackBar(SnackBar(content: Text(l10n.error)));
                        return;
                      }

                      close();
                      if (!mounted) return;
                      vm.loadDataForDate(diaryDate, queueIfInFlight: true);
                    },
                    label: l10n.add_button,
                    tooltip: l10n.add_button,
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  Future<void> _showAddSupplementMenu() async {
    final l10n = AppLocalizations.of(context)!;
    final Supplement? selectedSupplement =
        await showGlassBottomMenu<Supplement>(
      context: context,
      title: l10n.logIntakeTitle,
      contentBuilder: (ctx, close) => LogSupplementMenu(close: close),
    );

    if (selectedSupplement == null || !mounted) return;

    final targetDate = viewModel.selectedDate;
    final initialTimestamp = targetDate.withCurrentTime;

    final result = await showGlassBottomMenu<(double, DateTime)?>(
      context: context,
      title: localizeSupplementName(selectedSupplement, l10n),
      contentBuilder: (ctx, close) {
        return LogSupplementDoseBody(
          supplement: selectedSupplement,
          initialTimestamp: initialTimestamp,
          primaryLabel: l10n.add_button,
          onCancel: close,
          onSubmit: (dose, ts) {
            close();
            Navigator.of(ctx).pop((dose, ts));
          },
        );
      },
    );

    if (result != null && mounted) {
      final newLog = SupplementLog(
        supplementId: selectedSupplement.id!,
        dose: result.$1,
        unit: selectedSupplement.unit,
        timestamp: result.$2,
      );
      try {
        await DatabaseHelper.instance.insertSupplementLog(newLog);
        HapticFeedbackService.instance.confirmationFeedback();
        if (mounted) {
          viewModel.loadDataForDate(targetDate);
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(l10n.error)),
          );
        }
      }
    }
  }

  Widget _buildTodaysLog(AppLocalizations l10n) {
    const mealOrder = [
      "mealtypeBreakfast",
      "mealtypeLunch",
      "mealtypeDinner",
      "mealtypeSnack",
    ];

    return Column(
      children: [
        // 1. Skincare (relocated from Facial Routines)
        const _SkincareCard(),

        // 2. Water & Drinks
        _FluidsCard(
          onAddFluid: _showAddFluidMenu,
          onEditFluid: _editFluidEntry,
          onDeleteFluid: _deleteFluidEntry,
        ),

        // 3. Log Intake (relocated from floating menu)
        _LogIntakeCard(
          onAddSupplement: _showAddSupplementMenu,
        ),

        // 4. Breakfast, 5. Lunch, 6. Dinner, 7. Snack
        for (final mealKey in mealOrder)
          _MealCard(
            key: ValueKey(mealKey),
            title: _getLocalizedMealName(l10n, mealKey),
            mealKey: mealKey,
            onAddFood: () => _addFoodToMeal(mealKey),
            onEditFood: _editFoodEntry,
            onDeleteFood: _deleteFoodEntry,
            onSaveAsTemplate: _saveAsMealTemplate,
          ),
      ],
    );
  }

  String _getLocalizedMealName(AppLocalizations l10n, String key) {
    switch (key) {
      case "mealtypeBreakfast":
        return l10n.mealtypeBreakfast;
      case "mealtypeLunch":
        return l10n.mealtypeLunch;
      case "mealtypeDinner":
        return l10n.mealtypeDinner;
      case "mealtypeSnack":
        return l10n.mealtypeSnack;
      default:
        return key;
    }
  }
}

/// Whether the diary cards may substitute fabricated sample rows.
///
/// The placeholder rows exist only to give the surrounding [Skeletonizer]
/// something to shape. On the current day the skeleton is intentionally
/// disabled so the user can start logging, and `hasDataForSelectedDate` is
/// still false — so gating on data alone rendered invented macros and water as
/// real values. Both conditions are required.
@visibleForTesting
bool shouldShowDiaryPlaceholders({
  required bool hasData,
  required bool skeletonEnabled,
}) =>
    !hasData && skeletonEnabled;

class _MealMacros {
  double calories = 0;
  double protein = 0;
  double carbs = 0;
  double fat = 0;
}

class DiaryAppBar extends StatefulWidget {
  final GlobalKey<DiaryScreenState> diaryKey;
  const DiaryAppBar({super.key, required this.diaryKey});

  @override
  State<DiaryAppBar> createState() => _DiaryAppBarState();
}

class _DiaryAppBarState extends State<DiaryAppBar> {
  ValueNotifier<DateTime>? _notifier;

  @override
  void initState() {
    super.initState();
    DateChangeService.instance.addListener(_onSystemDateChanged);
    _checkNotifier();
  }

  void _onSystemDateChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    DateChangeService.instance.removeListener(_onSystemDateChanged);
    super.dispose();
  }

  void _checkNotifier() {
    final notifier = widget.diaryKey.currentState?.selectedDateNotifier;
    if (notifier != null) {
      setState(() => _notifier = notifier);
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _checkNotifier();
      });
    }
  }

  String _getAppBarTitle(
    BuildContext context,
    AppLocalizations l10n,
    DateTime selectedDate,
  ) {
    final today = DateTime.now();
    final yesterday = today.subtract(const Duration(days: 1));
    final dayBeforeYesterday = today.subtract(const Duration(days: 2));

    if (selectedDate.isSameDate(today)) {
      return l10n.today;
    } else if (selectedDate.isSameDate(yesterday)) {
      return l10n.yesterday;
    } else if (selectedDate.isSameDate(dayBeforeYesterday)) {
      return l10n.dayBeforeYesterday;
    } else {
      return DateFormat.yMMMMd(
        Localizations.localeOf(context).toString(),
      ).format(selectedDate);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final titleStyle = Theme.of(
      context,
    ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900);

    if (_notifier == null) {
      return Padding(
        padding: const EdgeInsets.only(left: DesignConstants.spacingXS),
        child: _DiaryDateNavigator(
          l10n.today,
          titleStyle: titleStyle,
          onPreviousDay: () => widget.diaryKey.currentState?.navigateDay(false),
          onPickDate: () => widget.diaryKey.currentState?.pickDate(),
          onNextDay: () => widget.diaryKey.currentState?.navigateDay(true),
        ),
      );
    }

    return ValueListenableBuilder<DateTime>(
      valueListenable: _notifier!,
      builder: (context, selectedDate, child) {
        final title = _getAppBarTitle(context, l10n, selectedDate);
        return Padding(
          padding: const EdgeInsets.only(left: DesignConstants.spacingXS),
          child: _DiaryDateNavigator(
            title,
            titleStyle: titleStyle,
            onPreviousDay: () =>
                widget.diaryKey.currentState?.navigateDay(false),
            onPickDate: () => widget.diaryKey.currentState?.pickDate(),
            onNextDay: () => widget.diaryKey.currentState?.navigateDay(true),
          ),
        );
      },
    );
  }
}

class _DiaryDateNavigator extends StatelessWidget {
  final String title;
  final TextStyle? titleStyle;
  final VoidCallback onPreviousDay;
  final VoidCallback onPickDate;
  final VoidCallback onNextDay;

  const _DiaryDateNavigator(
    this.title, {
    required this.titleStyle,
    required this.onPreviousDay,
    required this.onPickDate,
    required this.onNextDay,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _compactIconButton(
          tooltip: MaterialLocalizations.of(context).previousPageTooltip,
          icon: LucideIcons.chevron_left,
          onPressed: onPreviousDay,
        ),
        Flexible(
          child: InkWell(
            borderRadius: BorderRadius.circular(DesignConstants.borderRadiusS),
            onTap: onPickDate,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: DesignConstants.spacingXS,
                vertical: DesignConstants.spacingS,
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  title,
                  maxLines: 1,
                  style: titleStyle,
                ),
              ),
            ),
          ),
        ),
        _compactIconButton(
          tooltip: MaterialLocalizations.of(context).nextPageTooltip,
          icon: LucideIcons.chevron_right,
          onPressed: onNextDay,
        ),
      ],
    );
  }

  Widget _compactIconButton({
    required IconData icon,
    required VoidCallback onPressed,
    String? tooltip,
  }) {
    return IconButton(
      tooltip: tooltip,
      icon: Icon(icon, size: 20),
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 28, height: 36),
      onPressed: onPressed,
    );
  }
}

class _MealCard extends StatefulWidget {
  final String title;
  final String mealKey;
  final VoidCallback onAddFood;
  final Future<void> Function(TrackedFoodItem) onEditFood;
  final Future<void> Function(int) onDeleteFood;
  final Future<void> Function(List<TrackedFoodItem>, AppLocalizations)
      onSaveAsTemplate;

  const _MealCard({
    super.key,
    required this.title,
    required this.mealKey,
    required this.onAddFood,
    required this.onEditFood,
    required this.onDeleteFood,
    required this.onSaveAsTemplate,
  });

  @override
  State<_MealCard> createState() => _MealCardState();
}

class _MealCardState extends State<_MealCard> {
  bool _isOpen = false;

  /// The meal entry a morph route is currently flying a copy of, if any. The
  /// card itself is hidden by its [MorphSourceScope]; this only tells it to
  /// fold its sub-item list away while it is off screen.
  String? _morphingMealEntryId;

  bool _listEquals(List<TrackedFoodItem> a, List<TrackedFoodItem> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i].entry.id != b[i].entry.id ||
          a[i].entry.quantityInGrams != b[i].entry.quantityInGrams ||
          a[i].entry.timestamp != b[i].entry.timestamp ||
          a[i].item.barcode != b[i].item.barcode ||
          a[i].item.calories != b[i].item.calories) {
        return false;
      }
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context)!;

    return Selector<DiaryViewModel, List<TrackedFoodItem>>(
      selector: (context, vm) {
        // Only manufacture placeholder rows while the surrounding Skeletonizer
        // is actually masking them. On today the skeleton is disabled (so the
        // user can start logging), yet `hasDataForSelectedDate` is still false —
        // the old check rendered these invented macros as real values.
        if (shouldShowDiaryPlaceholders(
          hasData: vm.hasDataForSelectedDate,
          skeletonEnabled: Skeletonizer.maybeOf(context)?.enabled ?? false,
        )) {
          return [
            TrackedFoodItem(
              item: FoodItem(
                name: 'Placeholder Food',
                calories: 250,
                protein: 10,
                carbs: 30,
                fat: 5,
                barcode: 'dummy',
                source: FoodItemSource.user,
              ),
              entry: FoodEntry(
                barcode: 'dummy',
                quantityInGrams: 100,
                timestamp: DateTime.now(),
                mealType: widget.mealKey,
              ),
            ),
          ];
        }
        return vm.entriesByMeal[widget.mealKey] ?? const [];
      },
      shouldRebuild: (prev, next) => !_listEquals(prev, next),
      builder: (context, items, child) {
        final mealMacros = _MealMacros();
        final solidItems = <TrackedFoodItem>[];

        for (var item in items) {
          final factor = item.entry.quantityInGrams / 100.0;
          mealMacros.calories += (item.item.calories * factor).toDouble();
          mealMacros.protein += (item.item.protein * factor).toDouble();
          mealMacros.carbs += (item.item.carbs * factor).toDouble();
          mealMacros.fat += (item.item.fat * factor).toDouble();

          final fi = item.item;
          if (fi.isLiquid != true && !fi.isFluid) {
            solidItems.add(item);
          }
        }

        return RepaintBoundary(
          child: AppCardContainer(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                InkWell(
                  onTap: () => setState(() {
                    _isOpen = !_isOpen;
                  }),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          widget.title,
                          style: theme.textTheme.titleMedium,
                        ),
                      ),
                      Icon(
                        _isOpen
                            ? LucideIcons.chevron_up
                            : LucideIcons.chevron_down,
                      ),
                      const SizedBox(width: DesignConstants.spacingXS),
                      IconButton(
                        icon: const Icon(LucideIcons.circle_plus),
                        color: theme.colorScheme.primary,
                        onPressed: widget.onAddFood,
                        tooltip: l10n.addFoodOption,
                      ),
                    ],
                  ),
                ),
                if (items.isNotEmpty) ...[
                  const SizedBox(height: DesignConstants.spacingXS),
                  MacroBadgeRow(
                    kcal: mealMacros.calories.round(),
                    protein: mealMacros.protein,
                    carbs: mealMacros.carbs,
                    fat: mealMacros.fat,
                    useBadges:
                        context.read<ThemeService>().useColorfulMacroBadges,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
                AnimatedCrossFade(
                  crossFadeState: _isOpen
                      ? CrossFadeState.showFirst
                      : CrossFadeState.showSecond,
                  duration: DesignConstants.expandCollapseDuration,
                  firstChild: Builder(
                    builder: (context) {
                      final mealEntriesById = context
                          .select<DiaryViewModel, Map<String, MealEntry>>(
                        (vm) => vm.mealEntriesById,
                      );

                      // Group items with a valid mealEntryId
                      final groupedByMealEntry =
                          <String, List<TrackedFoodItem>>{};
                      final standaloneItems = <TrackedFoodItem>[];

                      for (final item in items) {
                        final mId = item.entry.mealEntryId;
                        if (mId != null && mealEntriesById.containsKey(mId)) {
                          groupedByMealEntry
                              .putIfAbsent(mId, () => [])
                              .add(item);
                        } else {
                          standaloneItems.add(item);
                        }
                      }

                      // Everything inside a meal type is ordered by energy,
                      // largest first — meals and standalone entries alike, and
                      // the ingredients within a meal too. What contributed
                      // most is what the user is looking for.
                      int kcalOf(TrackedFoodItem item) =>
                          item.calculatedCalories;
                      int kcalOfGroup(List<TrackedFoodItem> group) =>
                          group.fold(0, (sum, item) => sum + kcalOf(item));

                      for (final group in groupedByMealEntry.values) {
                        group.sort((a, b) => kcalOf(b).compareTo(kcalOf(a)));
                      }
                      standaloneItems
                          .sort((a, b) => kcalOf(b).compareTo(kcalOf(a)));

                      final orderedMealIds = groupedByMealEntry.keys.toList()
                        ..sort((a, b) => kcalOfGroup(groupedByMealEntry[b]!)
                            .compareTo(kcalOfGroup(groupedByMealEntry[a]!)));

                      bool entryHasPhoto(MealEntry? entry) {
                        if (entry == null) return false;
                        for (final path in [
                          entry.photoThumbPath,
                          entry.photoPath
                        ]) {
                          final file =
                              MealPhotoStore.instance.resolveSync(path);
                          if (file != null && file.existsSync()) return true;
                        }
                        return false;
                      }

                      final sectionItems = <({bool hasPhoto, Widget widget})>[
                        for (final entryId in orderedMealIds)
                          (
                            hasPhoto: entryHasPhoto(mealEntriesById[entryId]),
                            widget: Builder(
                              builder: (cardCtx) {
                                Widget buildMealCard({
                                  VoidCallback? onTapDetail,
                                  bool collapsed = false,
                                }) =>
                                    MealEntryCard(
                                      key: ValueKey(entryId),
                                      collapsed: collapsed,
                                      mealEntry: mealEntriesById[entryId]!,
                                      items: groupedByMealEntry[entryId]!,
                                      onTapDetail: onTapDetail,
                                      onConfirmDeleteMeal: () async {
                                        final meal = mealEntriesById[entryId]!;
                                        final childItems =
                                            groupedByMealEntry[entryId]!;
                                        int mealKcal = 0;
                                        for (final it in childItems) {
                                          final factor =
                                              it.entry.quantityInGrams / 100.0;
                                          mealKcal +=
                                              (it.item.calories * factor)
                                                  .round();
                                        }
                                        return await DeleteMealEntryBottomSheet
                                            .show(
                                          context,
                                          mealTitle: meal.title ?? 'Mahlzeit',
                                          itemCount: childItems.length,
                                          totalKcal: mealKcal,
                                        );
                                      },
                                      onDeleteMeal: (choice) {
                                        final meal = mealEntriesById[entryId];
                                        if (meal == null) return;
                                        final viewModel =
                                            context.read<DiaryViewModel>();
                                        viewModel.deleteMealEntry(
                                          meal.id,
                                          deleteFoodLogs: choice ==
                                              DeleteMealChoice.deleteAll,
                                        );
                                      },
                                      onEditItem: widget.onEditFood,
                                      onDeleteItem: widget.onDeleteFood,
                                    );

                                return MorphSourceScope(
                                  builder: (context, setHidden) =>
                                      buildMealCard(
                                    // The flying copy is a fresh card and
                                    // therefore collapsed. Folding the
                                    // original away for the flight keeps the
                                    // two identical, so nothing flashes in the
                                    // frames where they overlap.
                                    collapsed: _morphingMealEntryId == entryId,
                                    onTapDetail: () async {
                                      await Navigator.of(context).push<bool>(
                                        CardMorphRoute(
                                          sourceContext: cardCtx,
                                          sourceBuilder: (_) => buildMealCard(),
                                          onSourceVisibilityChanged: (hidden) {
                                            setHidden(hidden);
                                            if (mounted) {
                                              setState(() =>
                                                  _morphingMealEntryId =
                                                      hidden ? entryId : null);
                                            }
                                          },
                                          builder: (_) => MealEntryScreen(
                                            mealEntry:
                                                mealEntriesById[entryId]!,
                                            initialItems:
                                                groupedByMealEntry[entryId]!,
                                          ),
                                        ),
                                      );
                                      if (context.mounted) {
                                        context
                                            .read<DiaryViewModel>()
                                            .loadDataForDate(
                                              context
                                                  .read<DiaryViewModel>()
                                                  .selectedDate,
                                            );
                                      }
                                    },
                                  ),
                                );
                              },
                            ),
                          ),
                        for (final item in standaloneItems)
                          (
                            hasPhoto: false,
                            widget: FoodEntryTile(
                              trackedItem: item,
                              onEdit: widget.onEditFood,
                              onDelete: widget.onDeleteFood,
                            ),
                          ),
                      ];

                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (items.isNotEmpty)
                            const SizedBox(height: DesignConstants.spacingS),
                          for (int i = 0; i < sectionItems.length; i++) ...[
                            if (i > 0 &&
                                !sectionItems[i - 1].hasPhoto &&
                                !sectionItems[i].hasPhoto)
                              const Divider(height: 1),
                            sectionItems[i].widget,
                          ],
                          if (solidItems.isNotEmpty) ...[
                            const SizedBox(height: DesignConstants.spacingXS),
                            TextButton(
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 0,
                                  vertical: DesignConstants.spacingXS,
                                ),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                foregroundColor: theme.colorScheme.primary,
                                textStyle: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              onPressed: () =>
                                  widget.onSaveAsTemplate(solidItems, l10n),
                              child: Text(l10n.saveMealTemplateShortcut),
                            ),
                          ],
                        ],
                      );
                    },
                  ),
                  secondChild: const SizedBox.shrink(),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _FluidsCard extends StatefulWidget {
  final VoidCallback onAddFluid;
  final Future<void> Function(FluidEntry) onEditFluid;
  final Future<void> Function(int) onDeleteFluid;

  const _FluidsCard({
    required this.onAddFluid,
    required this.onEditFluid,
    required this.onDeleteFluid,
  });

  @override
  State<_FluidsCard> createState() => _FluidsCardState();
}

class _FluidsCardState extends State<_FluidsCard> {
  bool _isOpen = false;

  bool _fluidListEquals(List<FluidEntry> a, List<FluidEntry> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id ||
          a[i].quantityInMl != b[i].quantityInMl ||
          a[i].timestamp != b[i].timestamp ||
          a[i].name != b[i].name ||
          a[i].kcal != b[i].kcal ||
          a[i].sugarPer100ml != b[i].sugarPer100ml ||
          a[i].caffeinePer100ml != b[i].caffeinePer100ml) {
        return false;
      }
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context)!;

    return Selector<DiaryViewModel, List<FluidEntry>>(
      selector: (context, vm) {
        // Same rule as the meal cards: the fabricated entry exists only to give
        // the Skeletonizer something to shape. With the skeleton disabled it
        // must never reach the user as a logged 250 ml of water.
        if (shouldShowDiaryPlaceholders(
          hasData: vm.hasDataForSelectedDate,
          skeletonEnabled: Skeletonizer.maybeOf(context)?.enabled ?? false,
        )) {
          return [
            FluidEntry(
              timestamp: DateTime.now(),
              quantityInMl: 250,
              name: 'Water',
              kcal: 0,
            ),
          ];
        }
        return vm.fluidEntries;
      },
      shouldRebuild: (prev, next) => !_fluidListEquals(prev, next),
      builder: (context, fluids, child) {
        return RepaintBoundary(
          child: AppCardContainer(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                InkWell(
                  onTap: () => setState(() {
                    _isOpen = !_isOpen;
                  }),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          l10n.waterHeader,
                          style: theme.textTheme.titleMedium,
                        ),
                      ),
                      Icon(
                        _isOpen
                            ? LucideIcons.chevron_up
                            : LucideIcons.chevron_down,
                      ),
                      const SizedBox(width: DesignConstants.spacingXS),
                      IconButton(
                        icon: const Icon(LucideIcons.circle_plus),
                        color: theme.colorScheme.primary,
                        onPressed: widget.onAddFluid,
                        tooltip: l10n.addLiquidOption,
                      ),
                    ],
                  ),
                ),
                if (fluids.isNotEmpty) ...[
                  const SizedBox(height: DesignConstants.spacingXS),
                  Builder(
                    builder: (ctx) {
                      int totalMl = 0;
                      int totalKcal = 0;
                      double totalSugar = 0;
                      double totalCaffeine = 0;
                      for (var entry in fluids) {
                        totalMl += entry.quantityInMl;
                        if (entry.kcal != null) totalKcal += entry.kcal!;
                        if (entry.sugarPer100ml != null) {
                          totalSugar +=
                              (entry.sugarPer100ml! / 100) * entry.quantityInMl;
                        }
                        if (entry.caffeinePer100ml != null) {
                          totalCaffeine += (entry.caffeinePer100ml! / 100) *
                              entry.quantityInMl;
                        }
                      }
                      return MacroBadgeRow(
                        kcal: totalKcal.round(),
                        sugar: totalSugar,
                        caffeine: totalCaffeine,
                        waterMl: totalMl,
                        useBadges:
                            ctx.read<ThemeService>().useColorfulMacroBadges,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                          fontWeight: FontWeight.w500,
                        ),
                      );
                    },
                  ),
                ],
                AnimatedCrossFade(
                  crossFadeState: _isOpen
                      ? CrossFadeState.showFirst
                      : CrossFadeState.showSecond,
                  duration: DesignConstants.expandCollapseDuration,
                  firstChild: Builder(
                    builder: (context) {
                      final sortedFluids = List<FluidEntry>.from(fluids)
                        ..sort((a, b) {
                          final kcalA = a.kcal ?? 0;
                          final kcalB = b.kcal ?? 0;
                          if (kcalA != kcalB) return kcalB.compareTo(kcalA);
                          return b.quantityInMl.compareTo(a.quantityInMl);
                        });

                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (sortedFluids.isNotEmpty)
                            const SizedBox(height: DesignConstants.spacingS),
                          ...sortedFluids.asMap().entries.expand((entry) {
                            final index = entry.key;
                            final fluid = entry.value;
                            return [
                              if (index > 0) const Divider(height: 1),
                              FluidEntryTile(
                                entry: fluid,
                                onEdit: widget.onEditFluid,
                                onDelete: widget.onDeleteFluid,
                              ),
                            ];
                          }),
                        ],
                      );
                    },
                  ),
                  secondChild: const SizedBox.shrink(),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

Widget _buildProtocolBadge({
  required String text,
  required Color color,
  required ThemeData theme,
}) {
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.10),
      borderRadius: BorderRadius.circular(6),
    ),
    child: Text(
      text,
      style: theme.textTheme.labelSmall?.copyWith(
        color: color,
        fontWeight: FontWeight.w600,
        fontSize: 11,
      ),
    ),
  );
}

class _SkincareCard extends StatefulWidget {
  const _SkincareCard();

  @override
  State<_SkincareCard> createState() => _SkincareCardState();
}

class _SkincareCardState extends State<_SkincareCard> {
  bool _isOpen = false;

  @override
  void initState() {
    super.initState();
    FacialExerciseService.instance.init();
    DiaryCustomProtocolService.instance.init();
  }

  void _showAddCustomProtocolSheet(BuildContext context) {
    HapticFeedbackService.instance.lightImpact();
    final titleController = TextEditingController();
    final tagController = TextEditingController(text: 'Skincare');
    final freqController = TextEditingController(text: 'Daily');

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        final isDark = Theme.of(ctx).brightness == Brightness.dark;
        return Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(ctx).viewInsets.bottom,
          ),
          child: Container(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF14171F) : Colors.white,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
              border: Border.all(
                color: isDark ? Colors.white.withValues(alpha: 0.08) : Colors.black.withValues(alpha: 0.06),
              ),
            ),
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: isDark ? Colors.white24 : Colors.black12,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Icon(LucideIcons.sparkles, size: 20, color: Theme.of(ctx).colorScheme.primary),
                      const SizedBox(width: 10),
                      Text(
                        'New Custom Protocol',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: isDark ? Colors.white : Colors.black87,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: titleController,
                    autofocus: true,
                    style: TextStyle(color: isDark ? Colors.white : Colors.black),
                    decoration: InputDecoration(
                      labelText: 'Protocol Name',
                      hintText: 'e.g. Red Light Therapy, Cold Plunge, Gua Sha',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: tagController,
                          style: TextStyle(color: isDark ? Colors.white : Colors.black),
                          decoration: InputDecoration(
                            labelText: 'Tag / Focus',
                            hintText: 'Skincare, Jawline, Recovery',
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: freqController,
                          style: TextStyle(color: isDark ? Colors.white : Colors.black),
                          decoration: InputDecoration(
                            labelText: 'Frequency',
                            hintText: 'Daily, 3x/week, Morning',
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Theme.of(ctx).colorScheme.primary,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        elevation: 0,
                      ),
                      onPressed: () async {
                        final title = titleController.text.trim();
                        if (title.isNotEmpty) {
                          HapticFeedbackService.instance.confirmationFeedback();
                          await DiaryCustomProtocolService.instance.addProtocol(
                            title: title,
                            tag: tagController.text.trim(),
                            frequency: freqController.text.trim(),
                          );
                          if (ctx.mounted) Navigator.of(ctx).pop();
                        }
                      },
                      child: const Text(
                        'Save Protocol',
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return ListenableBuilder(
      listenable: Listenable.merge([
        FacialExerciseService.instance,
        DiaryCustomProtocolService.instance,
      ]),
      builder: (context, _) {
        final service = FacialExerciseService.instance;
        final completedIds = service.completedToday;
        final completedExercises = service.exercises
            .where((e) => completedIds.contains(e.id))
            .toList();

        final customService = DiaryCustomProtocolService.instance;
        final customProtocols = customService.protocols;
        final customCompletedCount = customService.completedTodayCount;

        return RepaintBoundary(
          child: AppCardContainer(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                InkWell(
                  onTap: () => setState(() => _isOpen = !_isOpen),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Skincare & Protocols',
                          style: theme.textTheme.titleMedium,
                        ),
                      ),
                      Icon(
                        _isOpen
                            ? LucideIcons.chevron_up
                            : LucideIcons.chevron_down,
                      ),
                      const SizedBox(width: DesignConstants.spacingXS),
                      IconButton(
                        icon: const Icon(LucideIcons.circle_plus),
                        color: theme.colorScheme.primary,
                        onPressed: () {
                          HapticFeedbackService.instance.lightImpact();
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => const FacialExercisesScreen(),
                            ),
                          );
                        },
                        tooltip: 'Facial Routines & Skincare',
                      ),
                    ],
                  ),
                ),
                if (completedExercises.isNotEmpty || customProtocols.isNotEmpty) ...[
                  const SizedBox(height: DesignConstants.spacingXS),
                  Builder(
                    builder: (ctx) {
                      final useBadges =
                          ctx.watch<ThemeService>().useColorfulMacroBadges;
                      final routineText = completedExercises.isNotEmpty
                          ? '${completedExercises.length} ${completedExercises.length == 1 ? 'routine' : 'routines'} completed'
                          : null;
                      final customText = customProtocols.isNotEmpty
                          ? '$customCompletedCount/${customProtocols.length} protocols'
                          : null;

                      if (!useBadges) {
                        return AppMetadataRow(
                          items: [
                            if (routineText != null) routineText,
                            if (customText != null) customText,
                          ],
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                            fontWeight: FontWeight.w500,
                          ),
                        );
                      }
                      return Wrap(
                        spacing: 4,
                        runSpacing: 4,
                        children: [
                          if (routineText != null)
                            _buildProtocolBadge(
                              text: routineText,
                              color: theme.colorScheme.primary,
                              theme: theme,
                            ),
                          if (customText != null)
                            _buildProtocolBadge(
                              text: customText,
                              color: customCompletedCount == customProtocols.length && customProtocols.isNotEmpty
                                  ? const Color(0xFF22C55E)
                                  : (isDark ? const Color(0xFF9CA3AF) : const Color(0xFF6B7280)),
                              theme: theme,
                            ),
                        ],
                      );
                    },
                  ),
                ],
                AnimatedCrossFade(
                  crossFadeState: _isOpen
                      ? CrossFadeState.showFirst
                      : CrossFadeState.showSecond,
                  duration: DesignConstants.expandCollapseDuration,
                  firstChild: Padding(
                    padding: const EdgeInsets.only(top: 12.0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Built-in completed routines
                        for (int i = 0; i < completedExercises.length; i++) ...[
                          if (i > 0) const SizedBox(height: 8),
                          _buildSkincareProtocolItem(
                            icon: LucideIcons.circle_check,
                            title: completedExercises[i].title,
                            subtitle:
                                '${completedExercises[i].muscleTag} • ${completedExercises[i].sets} sets',
                            isDark: isDark,
                            primaryColor: theme.colorScheme.primary,
                          ),
                        ],
                        if (completedExercises.isNotEmpty && customProtocols.isNotEmpty)
                          const SizedBox(height: 10),

                        // Custom persistent protocols
                        for (final proto in customProtocols) ...[
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8.0),
                            child: _buildCustomProtocolRow(
                              proto: proto,
                              isDark: isDark,
                              primaryColor: theme.colorScheme.primary,
                            ),
                          ),
                        ],

                        const SizedBox(height: 6),
                        // "+ Add Custom Protocol" Glass Button
                        _buildAddCustomProtocolGlassButton(context, isDark, theme),
                      ],
                    ),
                  ),
                  secondChild: const SizedBox.shrink(),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildCustomProtocolRow({
    required DiaryCustomProtocol proto,
    required bool isDark,
    required Color primaryColor,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF14171F) : const Color(0xFFF9FAFB),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.05)
              : Colors.black.withValues(alpha: 0.04),
        ),
      ),
      child: Row(
        children: [
          // Interactive Checkmark button (min 48x48dp target)
          Semantics(
            button: true,
            label: proto.isCompleted
                ? 'Mark ${proto.title} incomplete'
                : 'Mark ${proto.title} complete',
            child: InkWell(
              borderRadius: BorderRadius.circular(24),
              onTap: () {
                HapticFeedbackService.instance.lightImpact();
                DiaryCustomProtocolService.instance.toggleCompletion(proto.id);
              },
              child: SizedBox(
                width: 48,
                height: 48,
                child: Center(
                  child: Icon(
                    proto.isCompleted
                        ? LucideIcons.circle_check
                        : LucideIcons.circle,
                    size: 20,
                    color: proto.isCompleted
                        ? const Color(0xFF22C55E)
                        : (isDark ? Colors.white38 : Colors.black38),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  proto.title,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    decoration:
                        proto.isCompleted ? TextDecoration.lineThrough : null,
                    color: proto.isCompleted
                        ? (isDark ? Colors.white54 : Colors.black45)
                        : (isDark ? Colors.white : Colors.black87),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${proto.tag} • ${proto.frequency}',
                  style: TextStyle(
                    fontSize: 11,
                    color: isDark
                        ? const Color(0xFF9CA3AF)
                        : const Color(0xFF6B7280),
                  ),
                ),
              ],
            ),
          ),
          // Delete action
          IconButton(
            icon: Icon(
              Icons.delete_outline_rounded,
              size: 16,
              color: isDark ? Colors.white30 : Colors.black26,
            ),
            tooltip: 'Delete protocol',
            onPressed: () {
              HapticFeedbackService.instance.lightImpact();
              DiaryCustomProtocolService.instance.deleteProtocol(proto.id);
            },
          ),
        ],
      ),
    );
  }

  Widget _buildAddCustomProtocolGlassButton(
    BuildContext context,
    bool isDark,
    ThemeData theme,
  ) {
    return Semantics(
      button: true,
      label: 'Add Custom Protocol',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => _showAddCustomProtocolSheet(context),
          child: Ink(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.06)
                  : Colors.black.withValues(alpha: 0.04),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.12)
                    : Colors.black.withValues(alpha: 0.08),
                width: 1.0,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.20 : 0.04),
                  blurRadius: 10,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  LucideIcons.sparkles,
                  size: 16,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Text(
                  '+ Add Custom Protocol',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: theme.colorScheme.primary,
                    letterSpacing: 0.2,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSkincareProtocolItem({
    required IconData icon,
    required String title,
    required String subtitle,
    required bool isDark,
    required Color primaryColor,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF14171F) : const Color(0xFFF9FAFB),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.05)
              : Colors.black.withValues(alpha: 0.04),
        ),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: primaryColor.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, size: 16, color: primaryColor),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 11,
                    color: isDark
                        ? const Color(0xFF9CA3AF)
                        : const Color(0xFF6B7280),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _LogIntakeCard extends StatefulWidget {
  final VoidCallback onAddSupplement;

  const _LogIntakeCard({required this.onAddSupplement});

  @override
  State<_LogIntakeCard> createState() => _LogIntakeCardState();
}

class _LogIntakeCardState extends State<_LogIntakeCard> {
  bool _isOpen = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context)!;
    final isDark = theme.brightness == Brightness.dark;

    return Selector<DiaryViewModel, (List<SupplementLog>, List<TrackedSupplement>)>(
      selector: (context, vm) =>
          (vm.activeSupplementLogs, vm.trackedSupplements),
      shouldRebuild: (prev, next) =>
          prev.$1 != next.$1 || prev.$2 != next.$2,
      builder: (context, data, child) {
        final logs = data.$1;
        final tracked = data.$2;

        return RepaintBoundary(
          child: AppCardContainer(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                InkWell(
                  onTap: () => setState(() => _isOpen = !_isOpen),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          l10n.logIntakeTitle,
                          style: theme.textTheme.titleMedium,
                        ),
                      ),
                      Icon(
                        _isOpen
                            ? LucideIcons.chevron_up
                            : LucideIcons.chevron_down,
                      ),
                      const SizedBox(width: DesignConstants.spacingXS),
                      IconButton(
                        icon: const Icon(LucideIcons.circle_plus),
                        color: theme.colorScheme.primary,
                        onPressed: widget.onAddSupplement,
                        tooltip: l10n.logIntakeTitle,
                      ),
                    ],
                  ),
                ),
                if (logs.isNotEmpty) ...[
                  const SizedBox(height: DesignConstants.spacingXS),
                  Builder(
                    builder: (ctx) {
                      final useBadges =
                          ctx.watch<ThemeService>().useColorfulMacroBadges;
                      final logText =
                          '${logs.length} ${logs.length == 1 ? 'dose logged' : 'doses logged'}';
                      if (!useBadges) {
                        return AppMetadataRow(
                          items: [
                            logText,
                            if (tracked.isNotEmpty) '${tracked.length} tracked',
                          ],
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                            fontWeight: FontWeight.w500,
                          ),
                        );
                      }
                      return Wrap(
                        spacing: 4,
                        runSpacing: 4,
                        children: [
                          _buildProtocolBadge(
                            text: logText,
                            color: theme.colorScheme.primary,
                            theme: theme,
                          ),
                          if (tracked.isNotEmpty)
                            _buildProtocolBadge(
                              text: '${tracked.length} tracked',
                              color: isDark
                                  ? const Color(0xFF9CA3AF)
                                  : const Color(0xFF6B7280),
                              theme: theme,
                            ),
                        ],
                      );
                    },
                  ),
                ],
                AnimatedCrossFade(
                  crossFadeState: _isOpen
                      ? CrossFadeState.showFirst
                      : CrossFadeState.showSecond,
                  duration: DesignConstants.expandCollapseDuration,
                  firstChild: logs.isEmpty
                      ? const SizedBox.shrink()
                      : Padding(
                          padding: const EdgeInsets.only(top: 12.0),
                          child: Column(
                            children: [
                              for (final log in logs)
                                _buildSupplementLogRow(
                                  context: context,
                                  log: log,
                                  isDark: isDark,
                                  theme: theme,
                                ),
                            ],
                          ),
                        ),
                  secondChild: const SizedBox.shrink(),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildSupplementLogRow({
    required BuildContext context,
    required SupplementLog log,
    required bool isDark,
    required ThemeData theme,
  }) {
    final vm = context.read<DiaryViewModel>();
    final matchedTracked = vm.trackedSupplements
        .where((ts) => ts.supplement.id == log.supplementId)
        .firstOrNull;
    final name = matchedTracked?.supplement.name ??
        'Supplement #${log.supplementId}';
    final timeStr = DateFormat.Hm().format(log.timestamp);
    final doseStr =
        '${log.dose.toStringAsFixed(1).replaceAll('.0', '')} ${log.unit}';

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF14171F) : const Color(0xFFF9FAFB),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.05)
              : Colors.black.withValues(alpha: 0.04),
        ),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(7),
            decoration: BoxDecoration(
              color: const Color(0xFF10B981).withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Icon(LucideIcons.pill,
                size: 15, color: Color(0xFF10B981)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  timeStr,
                  style: TextStyle(
                    fontSize: 11,
                    color: isDark
                        ? const Color(0xFF9CA3AF)
                        : const Color(0xFF6B7280),
                  ),
                ),
              ],
            ),
          ),
          Text(
            doseStr,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: theme.colorScheme.primary,
            ),
          ),
        ],
      ),
    );
  }
}

