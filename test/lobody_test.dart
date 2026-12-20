import 'package:flutter_test/flutter_test.dart';
import 'package:optima/model.dart';
import 'package:optima/lobody_report.dart';
import 'package:optima/lobody_rows.dart';

void main() {
  analogTests();
  test('Лободы: ноль не пустой, единицы не смешиваются', () {
    SupplyStorageGroup group(num? n, String unit) =>
        SupplyStorageGroup.fromJson({
          'id': 1,
          'name': 'Тара',
          'branchId': 3,
          'productIds': [482],
          'stock': {
            '482': {'quantity': n, 'unit': unit},
          },
        });
    expect(labels.length, 48);
    expect(initialIds.length, 48);
    expect(reportValue([group(null, 'шт')], {482}), '');
    expect(
      reportValue([group(0, 'кор'), group(4, 'шт')], {482}),
      '0 кор / 4 шт',
    );
    expect(reportValue([group(1, 'шт')], {481}), '');
  });
}

void analogTests() {
  test('Аналоги в порядке бланка, нулевые и незаполненные остатки', () {
    final slots = ReportSession().slots;
    for (var i = 0; i < labels.length; i++) {
      expect(slots[i].length, labels[i].split('|').length);
    }
    String value(int i, Map<int, int> data) {
      final group = SupplyStorageGroup.fromJson({
        'id': 1,
        'name': 'Тара',
        'branchId': 3,
        'productIds': data.keys.toList(),
        'stock': <String, dynamic>{
          for (final e in data.entries)
            e.key.toString(): {'quantity': e.value, 'unit': 'кор'},
        },
      });
      return formatReportRow([group], slots[i - 1], expectedProducts);
    }

    expect(value(2, {608: 3, 482: 5}), '5 кор | 3 кор');
    expect(value(2, {482: 0}), '0 кор | —');
    expect(value(2, {608: 2}), '— | 2 кор');
    expect(value(2, {}), '');
    expect(value(21, {403: 1}), '— | — | 1 кор');
    expect(value(22, {408: 2, 409: 4}), '4 кор | — | 2 кор');
  });
}
