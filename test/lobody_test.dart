import 'package:flutter_test/flutter_test.dart';
import 'package:optima/model.dart';
import 'package:optima/lobody_report.dart';
import 'package:optima/lobody_rows.dart';

void main() {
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
