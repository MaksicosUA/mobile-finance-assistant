import 'package:flutter/foundation.dart';

/// Where a number goes when it has more digits than there is room for.
enum Rounding {
  /// The rest is dropped: 2.59 becomes 2.5, and −2.59 becomes −2.5.
  down,

  /// To the nearest, and a half to the even neighbour: 2.5 becomes 2.
  halfEven,
}

/// A decimal number held exactly, for money (ADR 0040).
///
/// It keeps the digits it was given: 12.50 + 1.5 is 14.00, as in the Python
/// rules this app takes over. Two numbers are equal when their amounts are,
/// however many zeros they end in. A zero has no sign.
///
/// Nothing here turns into a double or comes from one, and nothing is rounded
/// unless the caller says to how many digits and which way.
@immutable
final class ExactDecimal implements Comparable<ExactDecimal> {
  const ExactDecimal._(this._digits, this._scale);

  /// Reads digits with an optional minus and a point: `-12.50`.
  ///
  /// Throws a [FormatException] that does not repeat [text]: it may be money.
  factory ExactDecimal.parse(String text) =>
      tryParse(text) ??
      (throw const FormatException('Not a plain decimal number.'));

  static ExactDecimal? tryParse(String text) {
    if (!_plain.hasMatch(text)) return null;
    final point = text.indexOf('.');
    if (point < 0) return ExactDecimal._(BigInt.parse(text), 0);
    return ExactDecimal._(
      BigInt.parse(text.replaceFirst('.', '')),
      text.length - point - 1,
    );
  }

  static final ExactDecimal zero = ExactDecimal._(BigInt.zero, 0);

  static final RegExp _plain = RegExp(r'^-?(0|[1-9][0-9]*)(\.[0-9]+)?$');

  /// The number without its point; [_scale] says where the point stands.
  final BigInt _digits;
  final int _scale;

  bool get isZero => _digits == BigInt.zero;

  bool get isNegative => _digits.isNegative;

  ExactDecimal abs() => ExactDecimal._(_digits.abs(), _scale);

  ExactDecimal operator -() => ExactDecimal._(-_digits, _scale);

  ExactDecimal operator +(ExactDecimal other) {
    final scale = _wider(other);
    return ExactDecimal._(_at(scale) + other._at(scale), scale);
  }

  ExactDecimal operator -(ExactDecimal other) => this + -other;

  ExactDecimal operator *(ExactDecimal other) =>
      ExactDecimal._(_digits * other._digits, _scale + other._scale);

  /// This number with exactly [scale] digits after the point.
  ExactDecimal rounded({required int scale, required Rounding rounding}) {
    RangeError.checkNotNegative(scale, 'scale');
    if (scale >= _scale) return ExactDecimal._(_at(scale), scale);
    return ExactDecimal._(
      _divide(_digits, _powerOfTen(_scale - scale), rounding),
      scale,
    );
  }

  /// This number divided by [divisor], with exactly [scale] digits after the
  /// point. Throws an [UnsupportedError] when [divisor] is zero.
  ExactDecimal dividedBy(
    ExactDecimal divisor, {
    required int scale,
    required Rounding rounding,
  }) {
    RangeError.checkNotNegative(scale, 'scale');
    if (divisor.isZero) throw UnsupportedError('Division by zero.');
    final shift = scale + divisor._scale - _scale;
    return ExactDecimal._(
      _divide(
        shift > 0 ? _digits * _powerOfTen(shift) : _digits,
        shift < 0 ? divisor._digits * _powerOfTen(-shift) : divisor._digits,
        rounding,
      ),
      scale,
    );
  }

  @override
  int compareTo(ExactDecimal other) {
    final scale = _wider(other);
    // A BigInt answers with any number; the sign is all there is to say.
    return _at(scale).compareTo(other._at(scale)).sign;
  }

  bool operator <(ExactDecimal other) => compareTo(other) < 0;

  bool operator <=(ExactDecimal other) => compareTo(other) <= 0;

  bool operator >(ExactDecimal other) => compareTo(other) > 0;

  bool operator >=(ExactDecimal other) => compareTo(other) >= 0;

  @override
  bool operator ==(Object other) =>
      other is ExactDecimal && compareTo(other) == 0;

  @override
  int get hashCode {
    var digits = _digits;
    var scale = _scale;
    while (scale > 0 && digits % _ten == BigInt.zero) {
      digits ~/= _ten;
      scale--;
    }
    return Object.hash(digits, scale);
  }

  /// The number as the server writes it: every digit kept, never an exponent.
  @override
  String toString() {
    final sign = _digits.isNegative ? '-' : '';
    final digits = _digits.abs().toString().padLeft(_scale + 1, '0');
    if (_scale == 0) return '$sign$digits';
    final point = digits.length - _scale;
    return '$sign${digits.substring(0, point)}.${digits.substring(point)}';
  }

  int _wider(ExactDecimal other) =>
      _scale > other._scale ? _scale : other._scale;

  /// The digits as they stand with [scale] places, which is never fewer.
  BigInt _at(int scale) =>
      scale == _scale ? _digits : _digits * _powerOfTen(scale - _scale);

  static final BigInt _ten = BigInt.from(10);

  static BigInt _powerOfTen(int exponent) => _ten.pow(exponent);

  static BigInt _divide(BigInt number, BigInt by, Rounding rounding) {
    final whole = number ~/ by;
    if (rounding == Rounding.down) return whole;
    final rest = (number.remainder(by) * BigInt.two).abs().compareTo(by.abs());
    if (rest < 0 || (rest == 0 && whole.isEven)) return whole;
    return number.isNegative == by.isNegative
        ? whole + BigInt.one
        : whole - BigInt.one;
  }
}
