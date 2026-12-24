import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:optima/model.dart';
import 'package:optima/weekly_report.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('only development can export', () async {
    final store = OptimaStore((_) async {});
    await expectLater(weeklyReport(store, Role.supply), throwsA(isA<OptimaError>()));
  });

  test('five PDFs and one filtered workbook with repeated days and lower prices', () async {
    final branches = [
      for (var i=1;i<=5;i++)
        SupplyBranch(id:i,name:'пр-во Филиал $i',address:'',city:'',contact:'',
            phone:'',role:Role.supply),
    ];
    final suppliers = [
      for (var id=1;id<=2;id++)
        SupplySupplier.fromJson({
          'id':id,'name':'Фирма $id',
          'schedules':<String,dynamic>{'1':<String,dynamic>{
            'orderDays':[1,4],'deliveryDays':[2,5],
          }},
        }),
    ];
    final product = SupplyProduct.fromJson({
      'id':7,'name':'Сыр & масло','unit':'кг','supplierIds':[1,2],
      'branchIds':[1,2,3,4,5],
      'supplierBranchIds':<String,dynamic>{'2':[1]},
    },supplierPrices:{1:SupplyUnitPrice.parse('900')!,2:SupplyUnitPrice.parse('850.25')!});
    final bytes = await buildWeeklyArchive(branches,suppliers,[product],[],
      await rootBundle.load('assets/reports/Sans.ttf'),
      await rootBundle.load('assets/reports/Sans-Bold.ttf'));
    final zip = ZipDecoder().decodeBytes(bytes,verify:true);
    expect(zip.files.length,6);
    Uint8List read(Archive a,String path) => a.findFile(path)!.content;
    for (var i=1;i<=5;i++) {
      expect(ascii.decode(read(zip,'Филиал $i.pdf').take(4).toList()),'%PDF');
    }
    final book = ZipDecoder().decodeBytes(read(zip,'Оптима_Заявки.xlsx'),verify:true);
    String sheet(int i) => utf8.decode(read(book,'xl/worksheets/sheet$i.xml'));
    final first = sheet(1);
    expect('Сыр &amp; масло'.allMatches(first).length,4);
    expect(first,contains('Пн, Чт'));
    expect(first,contains('Вт, Пт'));
    expect(first,contains('850.25'));
    expect(first,contains('autoFilter'));
    expect(first,contains('r="K3" s="4"'));
    expect(sheet(2),isNot(contains('850.25')));
    expect(sheet(5),contains('Без дня заявки'));
  });
}
