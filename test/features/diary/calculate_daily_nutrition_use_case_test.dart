import 'package:flutter_test/flutter_test.dart';
import 'package:train_libre/features/diary/domain/calculate_daily_nutrition_use_case.dart';
import 'package:train_libre/features/diary/domain/models/food_entry.dart';
import 'package:train_libre/features/diary/domain/models/food_item.dart';

void main() {
  group('CalculateDailyNutritionUseCase mealType normalization (D4)', () {
    late CalculateDailyNutritionUseCase useCase;

    setUp(() {
      useCase = CalculateDailyNutritionUseCase();
    });

    test('correctly buckets standard, capitalized, and unknown meal types without dropping them', () {
      final apple = FoodItem(
        barcode: '111',
        name: 'Apple',
        calories: 52,
        protein: 0.3,
        carbs: 14.0,
        fat: 0.2,
      );

      final entries = [
        FoodEntry(
          id: 1,
          barcode: '111',
          quantityInGrams: 100,
          timestamp: DateTime(2026, 5, 4, 8),
          mealType: 'Breakfast',
        ),
        FoodEntry(
          id: 2,
          barcode: '111',
          quantityInGrams: 100,
          timestamp: DateTime(2026, 5, 4, 12),
          mealType: 'mealtypeLunch',
        ),
        FoodEntry(
          id: 3,
          barcode: '111',
          quantityInGrams: 100,
          timestamp: DateTime(2026, 5, 4, 15),
          mealType: 'Snack',
        ),
        FoodEntry(
          id: 4,
          barcode: '111',
          quantityInGrams: 100,
          timestamp: DateTime(2026, 5, 4, 20),
          mealType: 'CustomUnknownType',
        ),
      ];

      final result = useCase.execute(
        goals: null,
        targetSugar: 50,
        targetFiber: 30,
        targetSalt: 6,
        targetCaffeine: 400,
        foodEntries: entries,
        fluidEntries: [],
        foodProductsByBarcode: {'111': apple},
        foodProductsByArchiveLocalId: {},
        workoutLogs: [],
        supplementsForDate: [],
        allSupplements: [],
        todaysSupplementLogs: [],
      );

      final breakfastItems = result.entriesByMeal['mealtypeBreakfast'] ?? [];
      final lunchItems = result.entriesByMeal['mealtypeLunch'] ?? [];
      final snackItems = result.entriesByMeal['mealtypeSnack'] ?? [];
      final dinnerItems = result.entriesByMeal['mealtypeDinner'] ?? [];

      expect(breakfastItems.length, 1);
      expect(breakfastItems.first.entry.barcode, '111');

      expect(lunchItems.length, 1);
      expect(lunchItems.first.entry.barcode, '111');

      expect(snackItems.length, 2);
      expect(dinnerItems.length, 0);

      final totalBucketed = breakfastItems.length +
          lunchItems.length +
          snackItems.length +
          dinnerItems.length;
      expect(totalBucketed, 4);
      expect(result.summary.calories, 208);
    });
  });
}
