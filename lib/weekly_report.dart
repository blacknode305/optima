import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'model.dart';

part 'weekly_excel.dart';
part 'weekly_pdf.dart';

const _days = ['', 'Понедельник','Вторник','Среда','Четверг','Пятница',
  'Суббота','Воскресенье','Без дня заявки','Без поставщика','Не использовать!'];
const _short = ['', 'Пн','Вт','Ср','Чт','Пт','Сб','Вс'];
String _daysText(Set<int> days) => days.isEmpty ? '—' :
    (days.toList()..sort()).map((n) => _short[n]).join(', ');

String _frequency(SupplySchedule schedule) {
  final note = schedule.note.toLowerCase();
  final monthly = RegExp(r'\d+(?:\s*[-–]\s*\d+)?\s+раз[а]?\s+в месяц').firstMatch(note);
  if (monthly != null) return monthly.group(0)!;
  if (note.contains('через неделю')) return 'через неделю';
  final n = schedule.deliveryDays.length;
  if (n == 0) return '—';
  return '$n ${n >= 2 && n <= 4 ? "раза" : "раз"} в неделю';
}

class _Item {
  const _Item(this.firm, this.schedule, this.name, this.unit, this.order,
      this.price, this.pieces, this.variant);
  final SupplySupplier? firm;
  final SupplySchedule schedule;
  final String name, unit, order, variant;
  final SupplyUnitPrice? price;
  final int? pieces;
}

class _Line {
  const _Line(this.day, this.item, this.other);
  final int day;
  final _Item item;
  final _Item? other;
  String get firm => item.firm?.name ?? 'Не указан';
  String get alternative => [other?.firm?.name ?? '', other?.variant ?? '']
      .where((s) => s.isNotEmpty).join(' / ');
}

List<_Line> _lines(SupplyBranch branch, List<SupplySupplier> suppliers,
    List<SupplyProduct> products, List<SupplyStorageGroup> groups) {
  final excluded = {for (final g in groups)
    if (g.branchId == branch.id && g.name.trim().toLowerCase() == 'не использовать!')
      ...g.productIds};
  final firms = {for (final s in suppliers) s.id:s};
  final assigned = <int>{};
  final result = <_Line>[];
  for (final p in products) {
    final options = <_Item>[];
    for (final id in p.supplierIds) {
      if (!supplyProductCanOrder(p, id, branch.id)) continue;
      final firm = firms[id];
      if (firm == null) continue;
      assigned.add(id);
      void add(SupplyProduct product, SupplyUnitPrice? price, String variant) {
        options.add(_Item(firm, firm.schedules[branch.id] ?? const SupplySchedule(),
          [p.name, if (variant.isNotEmpty) variant].join(' / '),
          supplyPriceUnit(product), supplyOrderUnit(product), price, product.piecesPerPriceUnit, variant));
      }
      final base = p.forSupplier(id);
      final prices = p.pricesForSupplier(id);
      final offers = p.offersForSupplier(id);
      if (prices.isEmpty && offers.isEmpty) add(base, null, base.manufacturer);
      for (final price in prices) {
        add(base, price, base.manufacturer);
      }
      for (final offer in offers) {
        add(p.forSupplier(id, offer.id), offer.price, offer.label);
      }
    }
    if (p.supplierIds.isEmpty && p.branchIds.contains(branch.id)) {
      options.add(_Item(null, const SupplySchedule(), p.name, p.unit,
          p.orderUnit, null, p.piecesPerPriceUnit, ''));
    }
    for (final item in options) {
      final blocked = excluded.contains(p.id);
      _Item? other;
      if (!blocked && item.price != null && item.unit.trim().isNotEmpty) {
        var best = item.price!.tenThousandths;
        for (final candidate in options) {
          if (candidate.firm?.id == item.firm?.id ||
              candidate.unit.trim().toLowerCase() != item.unit.trim().toLowerCase() ||
              candidate.pieces != item.pieces || candidate.price == null) continue;
          if (candidate.price!.tenThousandths < best) {
            best = candidate.price!.tenThousandths;
            other = candidate;
          }
        }
      }
      final orders = item.schedule.orderDays;
      final days = blocked ? {10} : item.firm == null ? {9} : orders.isEmpty ? {8} : orders;
      for (final day in days) {
        result.add(_Line(day, item, other));
      }
    }
  }
  for (final s in suppliers.where((s) => !assigned.contains(s.id))) {
    final schedule = s.schedules[branch.id];
    if (schedule == null) continue;
    for (final day in schedule.orderDays) {
      result.add(_Line(day, _Item(s, schedule, 'Товары не указаны', '—',
          '—', null, null, ''), null));
    }
  }
  result.sort((a,b) {
    if (a.day != b.day) return a.day.compareTo(b.day);
    final order = a.firm.toLowerCase().compareTo(b.firm.toLowerCase());
    if (order != 0) return order;
    final id = (a.item.firm?.id ?? 0).compareTo(b.item.firm?.id ?? 0);
    return id != 0 ? id : a.item.name.toLowerCase().compareTo(b.item.name.toLowerCase());
  });
  return result;
}

Future<Uint8List> weeklyReport(OptimaStore store, Role actor) async {
  if (actor != Role.development) throw const OptimaError('noAccess');
  final normal = await rootBundle.load('assets/reports/Sans.ttf');
  final bold = await rootBundle.load('assets/reports/Sans-Bold.ttf');
  final branches = store.supplyBranches(actor);
  if (branches.isEmpty) throw const OptimaError('reportEmpty');
  final catalog = store.supplyCatalog(actor);
  final suppliers = catalog.suppliers;
  final products = catalog.products.toList();
  final groups = catalog.storageGroups.toList();
  return Isolate.run(() => buildWeeklyArchive(branches, suppliers, products, groups, normal, bold));
}

void _put(Archive zip, String name, List<int> bytes) {
  zip.addFile(ArchiveFile.bytes(name, Uint8List.fromList(bytes)));
}

Future<Uint8List> buildWeeklyArchive(List<SupplyBranch> branches,
    List<SupplySupplier> suppliers, List<SupplyProduct> products,
    List<SupplyStorageGroup> groups, ByteData normal, ByteData bold) async {
  final archive = Archive();
  final sheets = <String,List<_Line>>{};
  final used = <String>{};
  for (final branch in branches) {
    var base = branch.name.replaceFirst(RegExp(r'^пр-во\s+',caseSensitive:false),'')
        .replaceAll(RegExp(r'''[\\/:*?"<>|\[\]'\x00-\x1f]'''),' ').trim();
    if (base.isEmpty) base = 'Филиал ${branch.id}';
    if (base.length > 26) base = base.substring(0,26);
    var name = base;
    var index = 1;
    while (!used.add(name.toLowerCase())) {
      name = '$base ${++index}';
    }
    final rows = _lines(branch, suppliers, products, groups);
    sheets[name] = rows;
    _put(archive, '$name.pdf', await _pdf(name, rows, normal, bold));
  }
  _put(archive,'Оптима_Заявки.xlsx',_excel(sheets));
  return Uint8List.fromList(ZipEncoder().encode(archive));
}
