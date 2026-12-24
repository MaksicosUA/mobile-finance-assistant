import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_finance_assistant/core/decimal/exact_decimal.dart';

import '../../support/port_answers.dart';

ExactDecimal d(String text) => ExactDecimal.parse(text);

void main() {
  test('a tenth and two tenths are three tenths', () {
    expect((d('0.1') + d('0.2')).toString(), '0.3');
  });

  test('the widest amount comes back after adding and taking away', () {
    final widest = d('999999999999999.999999999999999999');
    final other = d('0.000000000000000001');

    expect((widest + other).toString(), '1000000000000000.000000000000000000');
    expect((widest + other - other).toString(), widest.toString());
  });

  test('equal amounts are equal however they are written', () {
    expect(d('1.50'), d('1.5'));
    expect({d('1.50'), d('1.5'), d('1.500')}, hasLength(1));
    expect({d('100'), d('100.00')}, hasLength(1));
    expect({d('0'), d('0.00')}, hasLength(1));
    expect(d('1.5'), isNot(d('1.51')));
    expect(d('15'), isNot(d('1.5')));
  });

  test('a number keeps the digits it was given', () {
    expect((d('12.50') + d('1.5')).toString(), '14.00');
    for (final [text, expected] in portAnswers(
      'decimals',
      'written',
      length: 10,
    )) {
      expect(d(text! as String).toString(), expected, reason: '$text');
    }
  });

  test('what is not a plain number is refused', () {
    for (final [text] in portAnswers('decimals', 'refused', length: 26)) {
      expect(
        () => d(text! as String),
        throwsFormatException,
        reason: '"$text"',
      );
      expect(ExactDecimal.tryParse(text! as String), isNull, reason: '"$text"');
    }
  });

  test('a refusal does not repeat what was written', () {
    try {
      d('secret 12');
      fail('It was accepted.');
    } on FormatException catch (error) {
      expect('$error', isNot(contains('secret')));
    }
  });

  test('rounding goes where Python goes', () {
    for (final [text, scale, down, halfEven] in portAnswers(
      'decimals',
      'rounded',
      length: 76,
    )) {
      final value = d(text! as String);
      expect(
        value.rounded(scale: scale! as int, rounding: Rounding.down).toString(),
        down,
        reason: '$text to $scale, down',
      );
      expect(
        value
            .rounded(scale: scale as int, rounding: Rounding.halfEven)
            .toString(),
        halfEven,
        reason: '$text to $scale, half even',
      );
    }
  });

  test('two thousand pairs come out as in Python', () {
    var divided = 0;
    for (final pair in portAnswers('decimals', 'pairs', length: 2000)) {
      final [left, right, sum, difference, product, order, down, halfEven] =
          pair;
      final a = d(left! as String);
      final b = d(right! as String);
      final reason = '$left and $right';
      expect((a + b).toString(), sum, reason: reason);
      expect((a - b).toString(), difference, reason: reason);
      expect((a * b).toString(), product, reason: reason);
      expect(a.compareTo(b), order, reason: reason);
      expect(a < b, order! as int < 0, reason: reason);
      expect(a > b, order as int > 0, reason: reason);
      expect(a <= b, order <= 0, reason: reason);
      expect(a >= b, order >= 0, reason: reason);
      if (down == null) continue;
      divided++;
      expect(
        a.dividedBy(b, scale: 18, rounding: Rounding.down).toString(),
        down,
        reason: reason,
      );
      expect(
        a.dividedBy(b, scale: 18, rounding: Rounding.halfEven).toString(),
        halfEven,
        reason: reason,
      );
    }
    expect(divided, greaterThan(1900));
  });

  test('a third is cut where it is told to be', () {
    expect(
      d('1').dividedBy(d('3'), scale: 18, rounding: Rounding.down).toString(),
      '0.333333333333333333',
    );
    expect(
      d('2').dividedBy(d('3'), scale: 0, rounding: Rounding.halfEven),
      d('1'),
    );
  });

  test('dividing by zero is refused', () {
    for (final zero in ['0', '0.00']) {
      expect(
        () => d('1').dividedBy(d(zero), scale: 2, rounding: Rounding.down),
        throwsA(isA<UnsupportedError>()),
      );
    }
  });

  test('a scale below zero is refused', () {
    expect(
      () => d('10').rounded(scale: -1, rounding: Rounding.down),
      throwsRangeError,
    );
    expect(
      () => d('10').dividedBy(d('3'), scale: -1, rounding: Rounding.down),
      throwsRangeError,
    );
  });

  test('a zero has no sign', () {
    expect(
      d('-0.001').rounded(scale: 2, rounding: Rounding.down).toString(),
      '0.00',
    );
    expect(d('-0.00').isNegative, isFalse);
    expect((-d('0')).toString(), '0');
  });

  test('sign and size can be asked for', () {
    expect(d('-0.5').isNegative, isTrue);
    expect(d('0.5').isNegative, isFalse);
    expect(d('0.00').isZero, isTrue);
    expect(d('0.01').isZero, isFalse);
    expect(d('-12.50').abs().toString(), '12.50');
    expect((-d('12.50')).toString(), '-12.50');
    expect(ExactDecimal.zero.toString(), '0');
  });
}
