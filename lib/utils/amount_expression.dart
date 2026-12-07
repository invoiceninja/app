import 'dart:math' as math;

import 'package:decimal/decimal.dart';

/// What people put in an amount that means nothing to the sum: spaces and
/// apostrophes between thousands, currency signs.
final _noise = RegExp("[\\s  '’\\\$€£¥₹]");

/// Nothing but numbers and arithmetic, with an operator between two values (or
/// after one, half typed). Anything else is an amount as people paste them
/// (`$1,234.56`, `-5`, `25%`), which has no sum in it.
final _expression = RegExp(
  r'^[-+(]*[\d.,][\d.,%]*[-+*/×÷][\d.,%()+\-*/×÷]*$'
  r'|^[-+]*\([\d.,%()+\-*/×÷]*$',
);

final _token = RegExp(r'[\d.,]+|[-+*/×÷()%]');

/// Places kept of a division that never ends, and more for a small result (an
/// exchange rate), so that it keeps six figures.
const _kPlaces = 4;
const _kFigures = 6;

/// Longer than any amount typed by hand: only such a division gets here.
const _kEndlessScale = 15;

/// Whether [text] is arithmetic rather than one number: `120*1.2`, `50+25`.
bool isAmountExpression(String text) =>
    _expression.hasMatch(text.replaceAll(_noise, ''));

/// What [text] comes to, or null when it is not arithmetic
/// ([isAmountExpression]). [number] reads one number in the company's format.
///
/// A percentage is of what comes before it, as on a calculator (`200-10%` is
/// 180), or of [percentOf] where the field has an amount of its own to take it
/// of (a fee of `2.9%+0.30`).
///
/// Read as it is typed, so a sum cut short or mistyped is what it comes to up
/// to there (`120*` is 120, `50+25)` is 75), and so is one divided by zero.
Decimal? evaluateAmountExpression(
  String text, {
  required Decimal Function(String number) number,
  Decimal? percentOf,
}) {
  if (!isAmountExpression(text)) return null;
  final clean = text.replaceAll(_noise, '');
  final tokens = [for (final m in _token.allMatches(clean)) m.group(0)!];
  final result = _Reader(tokens, number, percentOf).sum();
  return result == null ? null : _rounded(result);
}

Decimal _rounded(Decimal value) {
  if (value.scale < _kEndlessScale) return value;
  var zeros = 0;
  for (
    var v = value.abs();
    v > Decimal.zero && v < Decimal.parse('0.1') && zeros < _kEndlessScale;
    v = v.shift(1)
  ) {
    zeros++;
  }
  final places = value.abs() < Decimal.one ? zeros + _kFigures : _kPlaces;
  return value.round(scale: math.max(_kPlaces, places));
}

typedef _Value = ({Decimal amount, bool percent});

class _Reader {
  _Reader(this.tokens, this.number, this.percentOf);

  final List<String> tokens;
  final Decimal Function(String number) number;
  final Decimal? percentOf;
  int _at = 0;

  String? get _next => _at < tokens.length ? tokens[_at] : null;

  Decimal _share(Decimal percent, Decimal of) => (percent * of).shift(-2);

  Decimal? sum() {
    final first = _product();
    if (first == null) return null;
    var total = first.percent
        ? _share(first.amount, percentOf ?? Decimal.one)
        : first.amount;
    while (_next == '+' || _next == '-') {
      final minus = tokens[_at++] == '-';
      final value = _product();
      if (value == null) break;
      final amount = value.percent
          ? _share(value.amount, percentOf ?? total)
          : value.amount;
      total = minus ? total - amount : total + amount;
    }
    return total;
  }

  _Value? _product() {
    var total = _value();
    if (total == null) return null;
    while (const ['*', '×', '/', '÷'].contains(_next)) {
      final operator = tokens[_at++];
      final value = _value();
      if (value == null) break;
      Decimal plain(_Value v) => v.percent ? v.amount.shift(-2) : v.amount;
      final left = plain(total!);
      final right = plain(value);
      final multiply = operator == '*' || operator == '×';
      total = (
        amount: multiply
            ? left * right
            : right == Decimal.zero
            ? left
            : (left / right).toDecimal(scaleOnInfinitePrecision: 20),
        percent: false,
      );
    }
    return total;
  }

  _Value? _value() {
    final token = _next;
    if (token == null) return null;
    switch (token) {
      case '-':
        _at++;
        final value = _value();
        return value == null
            ? null
            : (amount: -value.amount, percent: value.percent);
      case '+':
        _at++;
        return _value();
      case '(':
        _at++;
        final inside = sum();
        if (_next == ')') _at++;
        return inside == null ? null : (amount: inside, percent: false);
    }
    final digits = token.replaceFirst(RegExp(r'[.,]+$'), '');
    if (!digits.contains(RegExp(r'\d'))) return null;
    _at++;
    final percent = _next == '%';
    if (percent) _at++;
    return (amount: number(digits), percent: percent);
  }
}
