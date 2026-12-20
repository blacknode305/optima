import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:optima/main.dart';
import 'package:optima/model.dart';
import 'package:optima/platform.dart';
import 'package:optima/supply_page.dart';

OptimaStore _store() => OptimaStore((_) async {})
  ..load(
    jsonEncode({
      'schema': 3,
      'seq': 5,
      'branches': [
        {
          'id': 1,
          'name': 'Филиал Лободы',
          'address': 'Лободы, 1',
          'city': 'Караганда',
          'contact': 'Анна',
          'phone': '+7 700 000 0000',
          'role': 'supply',
        },
      ],
      'supplyCatalog': {
        'suppliers': [
          {
            'id': 2,
            'name': 'Поставщик Альфа',
            'contactName': 'Ирина',
            'phone': '+7 700 000 0001',
            'whatsapp': 'https://wa.me/77000000003',
            'schedules': {
              '1': {
                'orderDays': [1],
                'deliveryDays': [2],
                'note': 'Утром',
              },
            },
          },
        ],
        'products': [
          {
            'id': 3,
            'name': 'Мука пшеничная',
            'unit': 'кг',
            'supplierIds': [2],
            'branchIds': [1],
          },
          {
            'id': 4,
            'name': 'Мука ржаная',
            'unit': 'кг',
            'supplierIds': [2],
            'branchIds': [1],
          },
        ],
        'storageGroups': [
          {
            'id': 5,
            'name': 'Склад сырья',
            'branchId': 1,
            'productIds': [3, 4],
            'stock': <String, dynamic>{},
          },
        ],
      },
    }),
  );

Future<OptimaStore> _openSupply(WidgetTester tester) async {
  final store = _store();
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SupplyPage(
          store: store,
          device: const OptimaPlatform(),
          branches: store.supplyBranches(Role.development),
          edit: null,
          openChat: null,
          reorderBranches: null,
        ),
      ),
    ),
  );
  return store;
}

Future<void> _tap(WidgetTester tester, String title) async {
  final label = find.text(title).first;
  await tester.ensureVisible(label);
  await tester.tap(label);
  await tester.pumpAndSettle();
}

void main() {
  test('normalizes supplier phones for WhatsApp', () {
    const expected = 'https://wa.me/77000000001';
    for (final phone in [
      '+7 (700) 000-00-01',
      '8 700 000 00 01',
      '7000000001',
      '77000000001',
      '0077000000001',
    ]) {
      expect(whatsappPhoneUri(phone)?.toString(), expected);
    }
    expect(whatsappPhoneUri('+44 20 7946 0958')?.path, '/442079460958');
    expect(whatsappPhoneUri('700-01'), isNull);
    expect(whatsappPhoneUri(''), isNull);
  });

  testWidgets('saves a supplier without a contact name or phone', (
    tester,
  ) async {
    final store = await _openSupply(tester);
    await _tap(tester, 'Поставщики');
    await _tap(tester, 'Новый поставщик');
    expect(
      find.widgetWithText(TextFormField, 'Ссылка на WhatsApp'),
      findsNothing,
    );
    final dialog = find.byType(AlertDialog);
    final name = find
        .descendant(of: dialog, matching: find.byType(TextFormField))
        .first;
    await tester.enterText(name, 'Новый рынок');
    await tester.pumpAndSettle();
    await _tap(tester, 'Сохранить');
    final supplier = store
        .supplyCatalog(Role.development)
        .suppliers
        .singleWhere((item) => item.name == 'Новый рынок');
    expect(supplier.contactName, isEmpty);
    expect(supplier.phone, isEmpty);
  });

  testWidgets('supplier branch fills the row above both day filters', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 740);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await _openSupply(tester);
    await _tap(tester, 'Поставщики');
    Rect bounds(String label) => tester.getRect(
      find.widgetWithText(DropdownButtonFormField<int>, label),
    );
    final branch = bounds('Филиал');
    final order = bounds('Дни заявки');
    final delivery = bounds('Дни поставки');
    expect(branch.bottom, lessThan(order.top));
    expect(order.top, delivery.top);
    expect(branch.left, order.left);
    expect(branch.right, delivery.right);
    expect(order.right, lessThan(delivery.left));
  });

  testWidgets('supplier inputs have matching heights at every scale', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 740);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final store = _store();
    await store.remember(Role.development);
    final heights = <List<double>>[];
    for (final scale in OptimaStore.interfaceScales) {
      await store.preference('interfaceScale', scale);
      await tester.pumpWidget(
        OptimaApp(
          key: ValueKey(scale),
          store: store,
          device: const OptimaPlatform(),
        ),
      );
      await tester.pumpAndSettle();
      await _tap(tester, 'Поставщики');
      final search = find.widgetWithText(TextField, 'Поиск поставщика');
      final fields = [
        for (final label in ['Филиал', 'Дни заявки', 'Дни поставки'])
          find.widgetWithText(DropdownButtonFormField<int>, label),
        search,
      ];
      final measured = fields
          .map((field) => tester.getSize(field).height)
          .toList();
      for (final height in measured.skip(1)) {
        expect(height, closeTo(measured.first, 4));
      }
      heights.add(measured);
      await tester.enterText(search, 'Альфа');
      await tester.pumpAndSettle();
      expect(tester.getSize(search).height, closeTo(measured.last, 2));
      expect(tester.takeException(), isNull);
    }
    for (var index = 0; index < heights.first.length; index++) {
      for (var scale = 1; scale < heights.length; scale++) {
        expect(heights[scale - 1][index], lessThan(heights[scale][index]));
      }
    }
  });

  testWidgets('shows a newly counted warehouse stock in an open order', (
    tester,
  ) async {
    final store = await _openSupply(tester);
    await _tap(tester, 'Заявки');
    await _tap(tester, 'Поставщик Альфа');
    expect(find.text('Остаток:'), findsNWidgets(2));
    await tester.tap(find.byTooltip('Закрыть'));
    await tester.pumpAndSettle();
    await _tap(tester, 'Остатки');
    await _tap(tester, 'Мука пшеничная');
    final dialog = find.byType(AlertDialog);
    final quantity = find
        .descendant(of: dialog, matching: find.byType(TextFormField))
        .first;
    await tester.enterText(quantity, '0');
    await tester.pumpAndSettle();
    await _tap(tester, 'Сохранить');
    expect(
      store
          .supplyCatalog(Role.development)
          .storageGroups
          .single
          .stock[3]
          ?.updatedAt,
      isNotNull,
    );
    await _tap(tester, 'Заявки');
    await _tap(tester, 'Поставщик Альфа');
    expect(find.text('Остаток: 0 кг'), findsOneWidget);
    expect(find.text('Остаток:'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'expanding a supplier preserves its selectable phone and schedule',
    (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      String? whatsapp;
      messenger.setMockMethodCallHandler(OptimaPlatform.channel, (call) async {
        if (call.method == 'openWhatsApp') whatsapp = call.arguments as String;
        return true;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(OptimaPlatform.channel, null),
      );
      final store = await _openSupply(tester);
      await _tap(tester, 'Поставщики');
      await _tap(tester, 'Поставщик Альфа');
      expect(tester.takeException(), isNull);
      expect(find.byType(SelectableText), findsOneWidget);
      final openWhatsApp = find.byTooltip('Открыть WhatsApp');
      await tester.ensureVisible(openWhatsApp);
      await tester.tap(openWhatsApp);
      await tester.pumpAndSettle();
      expect(whatsapp, 'https://wa.me/77000000001');
      await _tap(tester, 'Филиал Лободы');
      expect(find.textContaining('Утром'), findsOneWidget);
      await _tap(tester, 'Поставщик Альфа');
      await _tap(tester, 'Поставщик Альфа');
      expect(tester.takeException(), isNull);
      expect(find.byType(SelectableText), findsOneWidget);
      final edit = find.byTooltip('Редактировать');
      await tester.ensureVisible(edit);
      await tester.tap(edit);
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(TextFormField, 'Ссылка на WhatsApp'),
        findsNothing,
      );
      final phone = find.widgetWithText(TextFormField, 'Телефон');
      await tester.ensureVisible(phone);
      await tester.enterText(phone, '8 (700) 000-00-04');
      await tester.pumpAndSettle();
      await _tap(tester, 'Сохранить');
      await tester.ensureVisible(openWhatsApp);
      await tester.tap(openWhatsApp);
      await tester.pumpAndSettle();
      expect(whatsapp, 'https://wa.me/77000000004');
      expect(
        store.supplyCatalog(Role.development).suppliers.single.whatsapp,
        'https://wa.me/77000000003',
      );
    },
  );

  testWidgets('expanding a warehouse shows its search field and products', (
    tester,
  ) async {
    await _openSupply(tester);
    await _tap(tester, 'Склады');
    await _tap(tester, 'Филиал Лободы');
    await _tap(tester, 'Склад сырья');
    expect(tester.takeException(), isNull);
    expect(find.text('Добавить товар по названию'), findsOneWidget);
    expect(find.text('Мука пшеничная'), findsOneWidget);
    await _tap(tester, 'Склад сырья');
    await _tap(tester, 'Склад сырья');
    expect(tester.takeException(), isNull);
    expect(find.text('Мука ржаная'), findsOneWidget);
  });
}
