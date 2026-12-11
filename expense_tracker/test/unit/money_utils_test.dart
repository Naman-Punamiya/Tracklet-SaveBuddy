import 'package:expense_tracker/services/money_utils.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('MoneyUtils', () {
    test('toMinorUnits converts strings, ints, and floats without binary drift', () {
      expect(MoneyUtils.toMinorUnits('123.45'), 12345);
      expect(MoneyUtils.toMinorUnits('99.9'), 9990);
      expect(MoneyUtils.toMinorUnits('100'), 10000);
      expect(MoneyUtils.toMinorUnits('-12.345'), -1235);
      expect(MoneyUtils.toMinorUnits('12.344'), 1234);
      expect(MoneyUtils.toMinorUnits(0.1 + 0.2), 30);
      expect(MoneyUtils.toMinorUnits(50), 5000);
      expect(MoneyUtils.toMinorUnits(null), 0);
      expect(MoneyUtils.toMinorUnits(''), 0);
    });

    test('fromMinorUnits and roundToTwoDecimals preserve exact 2 decimals', () {
      expect(MoneyUtils.fromMinorUnits(30), 0.30);
      expect(MoneyUtils.fromMinorUnits(12345), 123.45);
      expect(MoneyUtils.roundToTwoDecimals(0.1 + 0.2), 0.30);
      expect(MoneyUtils.formatPlainDecimal(12305), '123.05');
      expect(MoneyUtils.formatPlainDecimal(-50), '-0.50');
    });
  });
}
