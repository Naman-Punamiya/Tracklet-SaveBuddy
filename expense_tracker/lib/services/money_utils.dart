/// Exact integer minor-unit helpers for 2-decimal currency arithmetic.
///
/// Avoids binary floating-point accumulation drift (e.g., `0.1 + 0.2`) across
/// SQLite aggregations, reports, and PDF exports while keeping JSON/UI `double`
/// compatibility.
class MoneyUtils {
  MoneyUtils._();

  /// Converts a monetary value (`num`, `String`, or `null`) into integer minor
  /// units (e.g., `123.45` -> `12345`) using round-half-up to 2 decimal places.
  static int toMinorUnits(dynamic value) {
    if (value == null) return 0;

    if (value is int) {
      return value * 100;
    }

    if (value is double) {
      if (value.isNaN || value.isInfinite) return 0;
      return _parseDecimalString(value.toStringAsFixed(6));
    }

    if (value is num) {
      return _parseDecimalString(value.toDouble().toStringAsFixed(6));
    }

    final raw = value.toString().trim();
    if (raw.isEmpty) return 0;
    return _parseDecimalString(raw);
  }

  static int _parseDecimalString(String raw) {
    final cleaned = raw.replaceAll(',', '').trim();
    if (cleaned.isEmpty) return 0;

    final match = RegExp(r'^([+-])?(\d*)(?:\.(\d*))?$').firstMatch(cleaned);
    if (match == null) {
      final parsed = double.tryParse(cleaned);
      if (parsed == null || parsed.isNaN || parsed.isInfinite) return 0;
      return (parsed * 100).round();
    }

    final signStr = match.group(1);
    final intStr = match.group(2) ?? '';
    final fracStr = match.group(3) ?? '';

    if (intStr.isEmpty && fracStr.isEmpty) return 0;

    final int sign = signStr == '-' ? -1 : 1;
    final int whole = intStr.isEmpty ? 0 : int.parse(intStr);

    final String paddedFrac = fracStr.padRight(3, '0');
    final int twoDigits = int.parse(paddedFrac.substring(0, 2));
    final int thirdDigit = int.parse(paddedFrac.substring(2, 3));

    int minor = (whole * 100) + twoDigits;
    if (thirdDigit >= 5) {
      minor += 1;
    }

    return sign * minor;
  }

  /// Extracts integer minor units from a SQLite row (`amount_minor` when present,
  /// otherwise converting `amount`) without double-scaling `amount_minor`.
  static int rowMinorUnits(Map<dynamic, dynamic> row) {
    final minor = row['amount_minor'];
    if (minor is int) return minor;
    if (minor is num) return minor.toInt();
    return toMinorUnits(row['amount']);
  }

  /// Converts integer minor units back to a 2-decimal `double`.
  static double fromMinorUnits(int minorUnits) {
    return minorUnits / 100.0;
  }

  /// Rounds any numeric/string input to exact 2-decimal `double`.
  static double roundToTwoDecimals(dynamic value) {
    return fromMinorUnits(toMinorUnits(value));
  }

  /// Formats integer minor units as a plain decimal string (e.g., `123.45`).
  static String formatPlainDecimal(int minorUnits) {
    final bool isNeg = minorUnits < 0;
    final int absMinor = minorUnits.abs();
    final int whole = absMinor ~/ 100;
    final int frac = absMinor % 100;
    return '${isNeg ? '-' : ''}$whole.${frac.toString().padLeft(2, '0')}';
  }
}
