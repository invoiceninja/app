import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/utils/formatting.dart';

Decimal _d(String s) => Decimal.parse(s);

void main() {
  group('arithmetic in an amount', () {
    test('is worked out, in the usual order', () {
      final cases = {
        '120*1.2': '144',
        '50+25': '75',
        '100-30': '70',
        '2+3*4': '14',
        '(2+3)*4': '20',
        '90/4': '22.5',
        '10 × 3 ÷ 4': '7.5',
        '5*-2': '-10',
        '-5+8': '3',
        '1,200*2': '2400',
        '0.1+0.2': '0.3',
        '100/3': '33.3333',
        '100/3*3': '100',
      };
      cases.forEach((typed, value) {
        expect(parseDecimal(typed), _d(value), reason: typed);
      });
    });

    test('a space, an apostrophe or a currency sign is no part of it', () {
      final cases = {
        '1 200*2': '2400',
        '1\u00a0200 + 50': '1250',
        '1\u202f200+50': '1250',
        "1'200*2": '2400',
        r'$5*2': '10',
        '€10 + €5': '15',
      };
      cases.forEach((typed, value) {
        expect(parseDecimal(typed), _d(value), reason: typed);
      });
    });

    test('a percentage is of what comes before it', () {
      final cases = {
        '200-10%': '180',
        '200+10%': '220',
        '200*10%': '20',
        '50%*200': '100',
        '100+100-50%': '100',
      };
      cases.forEach((typed, value) {
        expect(parseDecimal(typed), _d(value), reason: typed);
      });
      expect(parseDecimal('2.9%+0.30', percentOf: _d('100')), _d('3.2'));
      expect(parseDecimal('0.30+2.9%', percentOf: _d('100')), _d('3.2'));
    });

    test('a small result keeps its figures', () {
      expect(parseDecimal('1/157.23'), _d('0.00636011'));
      expect(parseDecimal('1/8'), _d('0.125'));
      expect(parseDecimal('-1/3'), _d('-0.333333'));
    });

    test('reads the numbers in the company\'s format', () {
      expect(
        parseDecimal('1.200,50*2', useCommaAsDecimalPlace: true),
        _d('2401'),
      );
    });

    test('half typed, is what it comes to so far', () {
      final cases = {
        '120*': '120',
        '120*1.': '120',
        '50+': '50',
        '(2+3': '5',
        '2*(': '2',
        '5-': '5',
        '8/0': '8',
        // Mistyped.
        '50+25)': '75',
        '120**1.2': '120',
        '100+/2': '100',
      };
      cases.forEach((typed, value) {
        expect(parseDecimal(typed), _d(value), reason: typed);
      });
    });

    test('a plain amount is read as it always was', () {
      final cases = {
        '': '0',
        '-': '0',
        '-5': '-5',
        '(100)': '100',
        r'$1,234.56': '1234.56',
        '1,234': '1234',
        '3,00': '3',
        '12.': '12',
        '25%': '25',
        '20 USD': '20',
      };
      cases.forEach((typed, value) {
        expect(parseDecimal(typed), _d(value), reason: typed);
      });
    });
  });
}
