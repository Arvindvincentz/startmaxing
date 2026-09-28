import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:train_libre/util/design_constants.dart';

void main() {
  group('Scan Hub & DesignConstants Tokens', () {
    test('summaryCardWhiteMode matches canonical white card surface', () {
      expect(DesignConstants.summaryCardWhiteMode, equals(Colors.white));
    });

    test('summaryCardDarkMode matches dark card surface 0xFF1C1C1E', () {
      expect(DesignConstants.summaryCardDarkMode, equals(const Color(0xFF1C1C1E)));
    });

    test('summaryCardSecondary modes match secondary container tokens', () {
      expect(DesignConstants.summaryCardSecondaryDarkMode, equals(const Color(0xFF2C2C2E)));
      expect(DesignConstants.summaryCardSecondaryLightMode, equals(const Color(0xFFF2F2F7)));
    });
  });
}
