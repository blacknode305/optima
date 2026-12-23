import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:optima/main.dart';
import 'package:optima/model.dart';
import 'package:optima/platform.dart';
import 'package:optima/supply_orders_page.dart';
import 'package:optima/supply_page.dart';

OptimaStore _store({
  bool many = false,
  bool multiple = false,
  bool unplaced = false,
}) => OptimaStore((_) async {})
  ..load(
    jsonEncode({
      'schema': 3,
      'seq': 150,
      'branches': [
        {
          'id': 1,
          'name': 'Лободы',
          'address': 'Лободы, 1',
          'city': 'Караганда',
          'contact': 'Анна',
          'phone': '+7 700 000 0000',
          'role': 'supply',
        },
        if (multiple)
          {
            'id': 8,
            'name': 'Сарань',
            'address': 'Сарань, 1',
            'city': 'Сарань',
            'contact': 'Ирина',
            'phone': '+7 700 000 0008',
            'role': 'supplySaran',
          },
      ],
      'supplyCatalog': {
        'suppliers': [
          {
            'id': 2,
            'name': 'Рынок',
            'phone': '8 (700) 000-00-02',
            'schedules': {
              '1': {
                'orderDays': [1, 5],
                'deliveryDays': [1, 2],
                'note': '',
              },
            },
          },
          if (multiple)
            {
              'id': 9,
              'name': 'СеверТорг',
              'schedules': {
                '1': {
                  'orderDays': [3],
                  'deliveryDays': [4],
                },
                '8': {
                  'orderDays': [1],
                  'deliveryDays': [3],
                },
              },
            },
        ],
        'products': [
          {
            'id': 3,
            'name': 'Мука',
            'unit': 'кг',
            'orderUnit': 'мешок',
            'priceMinorUnits': 25050,
            'supplierIds': [2],
            'branchIds': [1],
          },
          {
            'id': 4,
            'name': 'Соль',
            'unit': 'кг',
            'orderUnit': 'кг',
            'priceMinorUnits': 10001,
            'supplierIds': [2],
            'branchIds': [1],
          },
          if (multiple)
            {
              'id': 10,
              'name': 'Сахар',
              'unit': 'кг',
              'supplierIds': [9],
              'branchIds': [1, 8],
            },
          if (unplaced)
            {
              'id': 12,
              'name': 'Наггетсы',
              'unit': 'кг',
              'supplierIds': [2, 9],
              'branchIds': [1, 8],
            },
          if (many)
            for (var id = 101; id <= 118; id++)
              {
                'id': id,
                'name': 'Товар $id',
                'unit': 'кг',
                'supplierIds': [2],
                'branchIds': [1],
              },
          if (many)
            {
              'id': 119,
              'name': 'Последний товар без склада',
              'unit': 'шт',
              'supplierIds': [2],
              'branchIds': [],
            },
        ],
        'storageGroups': [
          {
            'id': 5,
            'name': 'Основной склад',
            'branchId': 1,
            'productIds': [
              3,
              4,
              if (multiple) 10,
              if (many)
                for (var id = 101; id <= 118; id++) id,
            ],
            'stock': {
              '3': {'quantity': 12, 'unit': 'кг'},
              if (multiple) '10': {'quantity': 0, 'unit': 'кг'},
            },
          },
          {
            'id': 6,
            'name': 'Дополнительный склад',
            'branchId': 1,
            'productIds': [3],
            'stock': {
              '3': {'quantity': 2.5, 'unit': 'кг'},
            },
          },
          if (multiple)
            {
              'id': 11,
              'name': 'Склад Сарани',
              'branchId': 8,
              'productIds': [10],
              'stock': {
                '10': {'quantity': 72, 'unit': 'кг'},
              },
            },
          if (many)
            {
              'id': 7,
              'name': 'Товары без склада',
              'isUnassigned': true,
              'productIds': [119],
              'stock': <String, dynamic>{},
            },
        ],
      },
    }),
  );

const _actor = Role.development;

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _openOrder(WidgetTester tester, [int supplier = 2]) => _tap(
  tester,
  find.descendant(
    of: find.byKey(PageStorageKey('order-supplier-tile-$supplier')),
    matching: find.byIcon(Icons.chevron_right_rounded),
  ),
);

Future<void> _closeOrder(WidgetTester tester) =>
    _tap(tester, find.byTooltip('Закрыть'));

void main() {
  test('A shared product keeps measurements, prices and declarations by supplier and option', () async {
    final store = _store(multiple: true);
    const actor = Role.development;
    Json terms(String maker, String unit, String order, int factor, int doc) =>
        {
          'unit': unit,
          'orderUnit': order,
          'manufacturer': maker,
          'additionalOrderUnits': ['палета'],
          'minimumStock': 5,
          'maximumStock': 20,
          'unitsPerOrderMilli': factor,
          'documentIds': [doc],
        };
    await store.saveSupplyProduct(
      actor,
      id: 3,
      name: 'Мука',
      unit: 'кг',
      orderUnit: 'ящ',
      supplierIds: {2, 9},
      branchIds: {1},
      supplierPrices: {
        2: SupplyUnitPrice.parse('20')!,
        9: SupplyUnitPrice.parse('30')!,
      },
      supplierTerms: {
        '2': terms('A', 'кг', 'ящ', 12000, 51),
        '9': terms('B', 'шт', 'кор', 10000, 52),
      },
      supplierOffers: {
        2: [
          SupplySupplierOffer(
            id: 'alt',
            name: '5 кг',
            manufacturer: 'C',
            batch: '',
            documentIds: [53],
            price: SupplyUnitPrice.parse('25'),
            terms: terms('C', 'кг', 'меш', 5000, 53),
          ),
        ],
      },
    );
    SupplyProduct item() =>
        store.supplyCatalog(actor).products.firstWhere((p) => p.id == 3);
    void verify() {
      for (final (s, o, price, u, maker, doc) in [
        (2, null, 48000, 'ящ', 'A', 'a'),
        (9, null, 60000, 'кор', 'B', 'b'),
        (2, 'alt', 25000, 'меш', 'C', 'c'),
      ]) {
        final line = supplyOrderLineForInput(
          item(),
          SupplyOrderInput(productId: 3, quantityMilli: 2000, offerId: o),
          supplierId: s,
          documentNumbers: {51: 'a', 52: 'b', 53: 'c'},
        );
        if (line.amountMinorUnits != price ||
            line.orderUnit != u ||
            line.manufacturer != maker ||
            line.declarationNumbers.single != doc)
          throw StateError(
            'bad $s $o ${line.amountMinorUnits} ${line.orderUnit} ${line.manufacturer} ${line.declarationNumbers}',
          );
      }
    }

    verify();

    final source = await store.databaseEditorJson(actor);
    await store.applyDatabaseEditorJson(actor, source);
    verify();

    expect(
      store
          .supplyCatalog(actor)
          .storageGroups
          .firstWhere((g) => g.id == 5)
          .stock[3]
          ?.quantity,
      12,
    );
    await store.saveSupplyDeclaration(
      actor,
      productIds: {3},
      supplierId: 9,
      organization: 'B',
      documentNumber: 'Новая',
    );
    final docs = store.supplyCatalog(actor).declarations.toList();
    expect(item().matchesDeclarationFilter(docs, 9, 1), isTrue);
    expect(item().matchesDeclarationFilter(docs, 2, 1), isFalse);
    final doc = docs.firstWhere((d) => d.documentNumber == 'Новая');
    await store.deleteSupplyDocument(actor, doc.id);
    expect(item().termsFor(9)!['documentIds'], isNot(contains(doc.id)));
  });

  testWidgets('Warehouse inline count moves on Enter and saves zero on blur', (
    tester,
  ) async {
    final store = _store();
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SupplyPage(
            store: store,
            device: const OptimaPlatform(),
            branches: store.supplyBranches(_actor),
            edit: null,
            openChat: null,
            reorderBranches: null,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _tap(tester, find.widgetWithText(Tab, 'Склады'));
    if (find.text('Остатки').evaluate().isNotEmpty)
      throw StateError('duplicate');
    await _tap(tester, find.text('Основной склад'));
    Finder count(int id) => find.byKey(ValueKey('stock-count-5-$id'));
    Finder field(int id) =>
        find.descendant(of: count(id), matching: find.byType(TextField));
    num? amount(int id) => store
        .supplyCatalog(_actor)
        .storageGroups
        .singleWhere((g) => g.id == 5)
        .stock[id]
        ?.quantity;
    final old = tester.widget<ListTile>(count(3)).tileColor;
    await _tap(tester, count(3));
    await tester.enterText(field(3), '2,5');
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pumpAndSettle();
    if (amount(3) != 2.5 ||
        field(4).evaluate().length != 1 ||
        !tester.widget<TextField>(field(4)).focusNode!.hasFocus)
      throw StateError('next ${amount(3)}');
    if (tester.widget<ListTile>(count(3)).tileColor == old)
      throw StateError('color');
    await tester.enterText(field(4), '0');
    await tester.tapAt(const Offset(4, 500));
    await tester.pumpAndSettle();
    if (amount(4) != 0 || field(4).evaluate().isNotEmpty)
      throw StateError('blur');
    await _tap(tester, find.byTooltip('Настройки отображения остатков'));
    await _tap(tester, find.text('По поставщикам'));
    await _tap(tester, find.text('Рынок'));
    await _tap(tester, count(3));
    await tester.enterText(field(3), '6');
    await tester.tapAt(const Offset(4, 500));
    await tester.pumpAndSettle();
    if (amount(3) != 6) throw StateError('supplier');
    await _tap(tester, find.byTooltip('Настройки отображения остатков'));
    await _tap(tester, find.text('По филиалам'));
    if (find.byKey(const ValueKey('storage-branch-1')).evaluate().isEmpty)
      throw StateError('branch');
    if (tester.takeException() != null) throw StateError('render');
  });
  testWidgets(
    'stock button edits the selected warehouse without changing the order',
    (tester) async {
      final store = _store();
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SupplyOrdersPage(
              store: store,
              device: const OptimaPlatform(),
              branches: store.supplyBranches(_actor),
            ),
          ),
        ),
      );
      await _openOrder(tester);
      final order = find.byKey(const PageStorageKey('order-quantity-1-2-3'));
      final stock = find.text('Остаток 14,5 кг');
      final input = find.byKey(const ValueKey('storage-quantity-input'));
      await tester.enterText(order, '3');
      await tester.pumpAndSettle();
      await _tap(tester, stock);
      await _tap(tester, find.text('Основной склад'));
      if (tester.widget<TextFormField>(input).controller!.text != '12')
        throw StateError('initial');
      await tester.enterText(input, '8,5');
      await _tap(tester, find.text('Сохранить'));
      final groups = store.supplyReceiptGroups(_actor, 1, 3).toList();
      if (groups.firstWhere((g) => g.id == 5).stock[3]?.quantity != 8.5 ||
          groups.firstWhere((g) => g.id == 6).stock[3]?.quantity != 2.5 ||
          find.text('Остаток 11 кг').evaluate().isEmpty)
        throw StateError('balances');
      await _tap(tester, find.text('Остаток —'));
      await tester.enterText(input, '4');
      await _tap(tester, find.text('Сохранить'));
      await _tap(tester, find.text('Остаток 4 кг'));
      if (tester.widget<TextFormField>(input).controller!.text != '4')
        throw StateError('reopen');
      await tester.enterText(input, '7');
      await _tap(tester, find.text('Отмена'));
      if (find.text('Остаток 4 кг').evaluate().isEmpty ||
          find.text('3').evaluate().isEmpty)
        throw StateError('cancel or order');
      if (tester.takeException() != null) throw StateError('render');
    },
  );

  test('finds the next delivery strictly after the order date', () {
    final monday = DateTime(2026, 12, 7, 9);
    expect(nextSupplyDelivery(monday, {1, 2}), DateTime(2026, 12, 8));
    expect(nextSupplyDelivery(monday, {1}), DateTime(2026, 12, 14));
    expect(nextSupplyDelivery(monday, {}), DateTime(2026, 12, 8));
    expect(
      nextSupplyDelivery(DateTime(2026, 12, 31, 21), {}),
      DateTime(2027, 1, 1),
    );
  });

  test('keeps entry timestamps, confirmed prices and receipt state in the JSON backup', () async {
    final store = _store();
    final stock = store
        .supplyCatalog(_actor)
        .storageGroups
        .singleWhere((group) => group.id == 5)
        .stock[3]!;
    expect(stock.updatedAt, isNull);
    await store.saveSupplyStorageStock(
      _actor,
      groupId: 5,
      productId: 3,
      quantity: 0,
      unit: 'кг',
    );
    final counted = store
        .supplyCatalog(_actor)
        .storageGroups
        .singleWhere((group) => group.id == 5)
        .stock[3]!;
    expect(counted.quantity, 0);
    expect(counted.updatedAt, isNotNull);

    final quote = store.quoteSupplyOrder(
      _actor,
      branchId: 1,
      supplierId: 2,
      at: DateTime(2026, 12, 7, 9),
      inputs: [
        const SupplyOrderInput(
          productId: 3,
          quantityMilli: 2000,
          unitsPerOrderMilli: 5000,
        ),
        const SupplyOrderInput(productId: 4, quantityMilli: 1250),
      ],
    );
    expect(quote.lines.first.amountMinorUnits, 250500);
    expect(quote.lines.last.amountMinorUnits, 12501);
    expect(quote.totalMinorUnits, 263001);
    expect(quote.expectedDay, DateTime(2026, 12, 8));
    final saved = await store.confirmSupplyOrder(_actor, quote);
    await store.deleteSupplySupplier(_actor, 2);
    await store.receiveSupplyOrder(
      _actor,
      saved.id!,
      postings: {
        3: const SupplyReceiptPosting(groupId: 6, unit: 'кг', quantity: 10),
      },
    );
    final json = await store.databaseEditorJson(_actor);
    await store.applyDatabaseEditorJson(_actor, json);
    final history = store.supplyOrders(_actor).single;
    expect(history.supplierName, 'Рынок');
    expect(history.totalMinorUnits, 263001);
    expect(history.receivedAt, isNotNull);
    expect(history.lines.first.receipt?.quantity, 10);
    expect(
      store
          .supplyCatalog(_actor)
          .storageGroups
          .singleWhere((group) => group.id == 5)
          .stock[3]!
          .updatedAt,
      counted.updatedAt,
    );
  });

  test('does not guess package conversion or include an unknown price in a full total', () {
    final store = _store();
    final draft = store.quoteSupplyOrder(
      _actor,
      branchId: 1,
      supplierId: 2,
      inputs: [
        const SupplyOrderInput(productId: 3, quantityMilli: 1000),
        const SupplyOrderInput(productId: 4, quantityMilli: 1000),
      ],
    );
    expect(draft.lines.first.amountMinorUnits, isNull);
    expect(draft.pricedLines, 1);
    expect(draft.totalMinorUnits, 10001);
    expect(parseSupplyOrderQuantity(' 1,125 '), 1125);
    expect(parseSupplyOrderQuantity('-1'), isNull);
  });

  test('legacy product prices fill only missing supplier prices', () async {
    final store = _store(multiple: true);
    final json = jsonDecode(await store.databaseEditorJson(_actor)) as Json;
    final catalog = json['database']['supplyCatalog'] as Json;
    final product = (catalog['products'] as List).cast<Json>().singleWhere(
      (row) => row['id'] == 3,
    );
    product['supplierIds'] = [2, 9];
    product['priceMinorUnits'] = 32000;
    await store.applyDatabaseEditorJson(_actor, jsonEncode(json));
    final migrated = store
        .supplyCatalog(_actor)
        .products
        .singleWhere((item) => item.id == 3);
    expect(
      migrated.supplierPrices.map(
        (id, price) => MapEntry(id, price.minorUnits),
      ),
      {2: 25050, 9: 32000},
    );
  });

  test('unit prices accept up to four decimals and format them exactly', () {
    expect(SupplyUnitPrice.parse('20.463')?.format(), '20,463');
    expect(SupplyUnitPrice.parse('20,4637')?.format(separator: '.'), '20.4637');
    expect(SupplyUnitPrice.parse('20.40')?.format(), '20,40');
    expect(SupplyUnitPrice.parse('20.46371'), isNull);
  });

  testWidgets(
    'a saved package size prices orders and preserves their history',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(900, 1400);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final store = _store();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SupplyPage(
              store: store,
              device: const OptimaPlatform(),
              branches: store.supplyBranches(_actor),
              edit: null,
              openChat: null,
              reorderBranches: null,
            ),
          ),
        ),
      );
      await _tap(tester, find.text('Товары'));
      final card = find.byKey(const PageStorageKey('catalog-product-3'));
      final edit = find.descendant(
        of: card,
        matching: find.byTooltip('Редактировать'),
      );
      await _tap(
        tester,
        find.descendant(of: card, matching: find.text('Мука')),
      );
      await _tap(tester, edit);
      final factor = find.widgetWithText(
        TextFormField,
        'Количество в единице заказа',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Изготовитель'),
        'Комус Упаковка',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Минимум'),
        '15',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Максимум'),
        '25',
      );
      await tester.enterText(factor, '12,5');
      final extraUnits = find.widgetWithText(
        TextFormField,
        'Дополнительные единицы заказа',
      );
      await tester.enterText(extraUnits, 'ящик\nпакет');
      await _tap(tester, find.text('Сохранить'));
      expect(find.textContaining('1 мешок = 12,5 кг'), findsOneWidget);
      expect(
        find.textContaining('Изготовитель: Комус Упаковка'),
        findsOneWidget,
      );

      final json = await store.databaseEditorJson(_actor);
      await store.applyDatabaseEditorJson(_actor, json);
      final countedLimits = store.lowSupplyStock(Role.supply).single;
      expect(countedLimits.minimum, 15);
      expect(countedLimits.maximum, 25);
      expect(
        store
            .supplyOrderCatalog(Role.supply)
            .products
            .firstWhere((product) => product.id == 3)
            .additionalOrderUnits,
        ['ящик', 'пакет'],
      );
      const inputs = [SupplyOrderInput(productId: 3, quantityMilli: 2000)];
      final draft = store.quoteSupplyOrder(
        _actor,
        branchId: 1,
        supplierId: 2,
        inputs: inputs,
      );
      expect(draft.lines.single.manufacturer, 'Комус Упаковка');
      expect(draft.totalMinorUnits, 626250);
      final operatorDraft = store.quoteSupplyOrder(
        Role.supply,
        branchId: 1,
        supplierId: 2,
        inputs: inputs,
      );
      expect(operatorDraft.lines.single.amountMinorUnits, isNull);
      await store.confirmSupplyOrder(Role.supply, operatorDraft);

      await _tap(tester, edit);
      expect(tester.widget<TextFormField>(factor).initialValue, '12.5');
      expect(
        tester.widget<TextFormField>(extraUnits).initialValue,
        'ящик\nпакет',
      );
      await tester.enterText(factor, '10');
      await _tap(tester, find.text('Сохранить'));
      await expectLater(
        store.confirmSupplyOrder(_actor, draft),
        throwsA(
          isA<OptimaError>().having(
            (error) => error.code,
            'code',
            'orderChanged',
          ),
        ),
      );
      expect(store.supplyOrders(_actor).single.totalMinorUnits, 626250);
      await _tap(tester, find.text('Заявки'));
      await _openOrder(tester);
      await tester.enterText(
        find.byKey(const PageStorageKey('order-quantity-1-2-3')),
        '2',
      );
      await tester.pumpAndSettle();
      expect(find.text('Сумма позиции: 5010,00 ₸'), findsOneWidget);
      expect(find.text('Расчётное количество: 20 кг'), findsOneWidget);
      await _tap(tester, find.byKey(const ValueKey('order-unit-1-2-3')));
      await _tap(tester, find.text('кг').last);
      expect(find.text('Сумма позиции: 501,00 ₸'), findsOneWidget);
      expect(find.textContaining('Расчётное количество'), findsNothing);
    },
  );

  testWidgets(
    'a product can use different prices and branches for each supplier',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(900, 1700);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final store = _store(multiple: true);
      await store.saveSupplyProduct(
        _actor,
        id: 10,
        name: 'Сахар',
        unit: 'кг',
        orderUnit: 'кг',
        supplierIds: {9},
        branchIds: {1},
      );
      final today = DateTime.now().weekday;
      await store.saveSupplySupplier(
        _actor,
        id: 2,
        name: 'Рынок',
        contactName: '',
        phone: '',
        schedules: {
          1: SupplySchedule(orderDays: {today}),
          8: SupplySchedule(orderDays: {today}),
        },
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SupplyPage(
              store: store,
              device: const OptimaPlatform(),
              branches: store.supplyBranches(_actor),
              edit: null,
              openChat: null,
              reorderBranches: null,
            ),
          ),
        ),
      );

      await _tap(tester, find.text('Товары'));
      final card = find.byKey(const PageStorageKey('catalog-product-10'));
      await _tap(tester, card);
      final edit = find.descendant(
        of: card,
        matching: find.byTooltip('Редактировать'),
      );
      await _tap(tester, edit);
      final dialog = find.byType(AlertDialog);
      expect(find.text('Филиалы товара'), findsNothing);
      expect(find.text('Общая цена за единицу'), findsNothing);
      final search = find.descendant(
        of: dialog,
        matching: find.widgetWithText(TextField, 'Поиск поставщика'),
      );
      await tester.ensureVisible(search);
      await tester.enterText(search, 'ЫнО');
      await tester.pumpAndSettle();
      await _tap(tester, find.text('Рынок'));
      await _tap(tester, find.text('Сохранить'));
      expect(dialog, findsNothing);
      SupplyOrder quote(int branch, int supplier) => store.quoteSupplyOrder(
        _actor,
        branchId: branch,
        supplierId: supplier,
        inputs: const [SupplyOrderInput(productId: 10, quantityMilli: 2000)],
      );
      expect(quote(1, 2).lines.single.amountMinorUnits, isNull);
      await _tap(tester, edit);

      final market = find.byKey(const ValueKey('product-supplier-2'));
      final north = find.byKey(const ValueKey('product-supplier-9'));
      final toggleMarket = find.byKey(
        const ValueKey('toggle-supplier-branches-2'),
      );
      bool selected(Finder supplier, String branch) => tester
          .widget<FilterChip>(
            find.descendant(
              of: supplier,
              matching: find.widgetWithText(FilterChip, branch),
            ),
          )
          .selected;

      expect(
        find.descendant(
          of: toggleMarket,
          matching: find.text('Выбрать все филиалы'),
        ),
        findsOneWidget,
      );
      await _tap(tester, toggleMarket);
      expect(selected(market, 'Лободы'), isTrue);
      expect(selected(market, 'Сарань'), isTrue);
      expect(selected(north, 'Лободы'), isTrue);
      expect(selected(north, 'Сарань'), isFalse);
      expect(
        find.descendant(
          of: toggleMarket,
          matching: find.text('Снять выбор со всех'),
        ),
        findsOneWidget,
      );
      await _tap(tester, toggleMarket);
      expect(selected(market, 'Лободы'), isFalse);
      expect(selected(market, 'Сарань'), isFalse);
      await _tap(tester, find.text('Сохранить'));
      final updated = store
          .supplyCatalog(_actor)
          .products
          .singleWhere((product) => product.id == 10);
      expect(updated.supplierBranchIds[2], isEmpty);
      expect(updated.supplierBranchIds[9], {1});
      await _tap(tester, edit);
      expect(selected(market, 'Лободы'), isFalse);
      expect(selected(market, 'Сарань'), isFalse);
      await _tap(tester, toggleMarket);
      await tester.enterText(
        find.descendant(
          of: market,
          matching: find.widgetWithText(
            TextFormField,
            'Цена за единицу измерения',
          ),
        ),
        '20.463',
      );
      await _tap(
        tester,
        find.descendant(of: market, matching: find.byTooltip('Добавить цену')),
      );
      await tester.enterText(
        find
            .descendant(
              of: market,
              matching: find.widgetWithText(
                TextFormField,
                'Цена за единицу измерения',
              ),
            )
            .last,
        '22,5',
      );
      await tester.enterText(
        find.descendant(
          of: north,
          matching: find.widgetWithText(
            TextFormField,
            'Цена за единицу измерения',
          ),
        ),
        '110,5427',
      );
      await _tap(
        tester,
        find.descendant(
          of: market,
          matching: find.widgetWithText(FilterChip, 'Лободы'),
        ),
      );
      expect(selected(north, 'Сарань'), isFalse);
      expect(selected(market, 'Сарань'), isTrue);
      await _tap(tester, find.text('Сохранить'));
      expect(dialog, findsNothing);

      for (final (id, lines) in [
        (2, ['Рынок', 'Цены: 20,463 ₸ / кг · 22,50 ₸ / кг', 'Филиалы: Сарань']),
        (9, ['СеверТорг', 'Цены: 110,5427 ₸ / кг', 'Филиалы: Лободы']),
      ]) {
        final details = find.byKey(ValueKey('product-10-supplier-details-$id'));
        final positions = [
          for (final line in lines)
            tester
                .getTopLeft(
                  find.descendant(of: details, matching: find.text(line)),
                )
                .dy,
        ];
        expect(positions, orderedEquals([...positions]..sort()));
      }

      final json = await store.databaseEditorJson(_actor);
      await store.applyDatabaseEditorJson(_actor, json);
      final northOrder = quote(1, 9);
      final marketOrder = quote(8, 2);
      expect(northOrder.lines.single.unitPrice?.format(), '110,5427');
      expect(northOrder.totalMinorUnits, 22109);
      expect(marketOrder.lines.single.unitPrice?.format(), '20,463');
      expect(marketOrder.totalMinorUnits, 4093);
      await store.confirmSupplyOrder(_actor, marketOrder);
      await store.applyDatabaseEditorJson(
        _actor,
        await store.databaseEditorJson(_actor),
      );
      final saved = store.supplyOrders(_actor).single;
      expect(saved.lines.single.unitPrice?.format(), '20,463');
      expect(saved.totalMinorUnits, 4093);
      expect(() => quote(1, 2), throwsA(isA<OptimaError>()));
      expect(() => quote(8, 9), throwsA(isA<OptimaError>()));
      final saran = store
          .supplyOrderCatalog(Role.supplySaran)
          .products
          .singleWhere((item) => item.id == 10);
      expect(saran.supplierIds, {2});
      expect(saran.supplierPrices, isEmpty);

      await _tap(tester, find.widgetWithText(Tab, 'Склады'));
      await _tap(tester, find.byTooltip('Настройки отображения остатков'));
      await _tap(tester, find.text('По поставщикам'));
      await _tap(tester, find.byKey(const ValueKey('storage-orders-today')));
      final marketStock = find.byKey(const ValueKey('stock-supplier-2'));
      await _tap(tester, marketStock);
      expect(
        find.descendant(
          of: marketStock,
          matching: find.byKey(const ValueKey('stock-count-5-10')),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: marketStock,
          matching: find.byKey(const ValueKey('stock-count-11-10')),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'deleting a product from the catalog clears stock and preserves order history',
    (tester) async {
      final store = _store();
      final confirmed = await store.confirmSupplyOrder(
        _actor,
        store.quoteSupplyOrder(
          _actor,
          branchId: 1,
          supplierId: 2,
          inputs: const [SupplyOrderInput(productId: 3, quantityMilli: 1000)],
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SupplyPage(
              store: store,
              device: const OptimaPlatform(),
              branches: store.supplyBranches(_actor),
              edit: null,
              openChat: null,
              reorderBranches: null,
            ),
          ),
        ),
      );
      await _tap(tester, find.text('Товары'));
      final product = find.byKey(const PageStorageKey('catalog-product-3'));
      await _tap(tester, product);
      final delete = find.descendant(
        of: product,
        matching: find.byTooltip('Удалить товар из базы'),
      );
      await _tap(tester, delete);
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.textContaining('Основной склад'),
        ),
        findsOneWidget,
      );
      await _tap(tester, find.text('Отмена'));
      expect(product, findsOneWidget);
      expect(
        store
            .supplyCatalog(_actor)
            .storageGroups
            .any((group) => group.stock.containsKey(3)),
        isTrue,
      );

      await _tap(tester, delete);
      await _tap(tester, find.text('Удалить'));
      expect(product, findsNothing);
      final catalog = store.supplyCatalog(_actor);
      expect(catalog.products.any((item) => item.id == 3), isFalse);
      expect(catalog.prices.any((price) => price.productId == 3), isFalse);
      expect(
        catalog.storageGroups.any(
          (group) => group.productIds.contains(3) || group.stock.containsKey(3),
        ),
        isFalse,
      );
      expect(store.supplyOrders(_actor).single.id, confirmed.id);
      expect(store.supplyOrders(_actor).single.lines.single.name, 'Мука');
    },
  );

  testWidgets(
    'supplier day filters can find missing schedules separately and by branch',
    (tester) async {
      final store = _store(multiple: true);
      for (final (name, schedules) in [
        ('Без расписания', <int, SupplySchedule>{}),
        (
          'Только дни заявки',
          {
            1: const SupplySchedule(orderDays: {1}),
          },
        ),
        (
          'Только дни поставки',
          {
            1: const SupplySchedule(deliveryDays: {2}),
          },
        ),
      ]) {
        await store.saveSupplySupplier(
          _actor,
          name: name,
          contactName: '',
          phone: '',
          schedules: schedules,
        );
      }
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SupplyPage(
              store: store,
              device: const OptimaPlatform(),
              branches: store.supplyBranches(_actor),
              edit: null,
              openChat: null,
              reorderBranches: null,
            ),
          ),
        ),
      );
      await _tap(tester, find.text('Поставщики'));
      final order = find.widgetWithText(
        DropdownButtonFormField<int>,
        'Дни заявки',
      );
      final delivery = find.widgetWithText(
        DropdownButtonFormField<int>,
        'Дни поставки',
      );
      final branch = find.widgetWithText(
        DropdownButtonFormField<int>,
        'Филиал',
      );
      final missing = find.text('Нет графика');
      await _tap(tester, order);
      await _tap(tester, missing.last);
      expect(find.text('Без расписания'), findsOneWidget);
      expect(find.text('Только дни поставки'), findsOneWidget);
      expect(find.text('Только дни заявки'), findsNothing);
      expect(find.text('Рынок'), findsNothing);

      await _tap(tester, delivery);
      await _tap(tester, find.text('Вт').last);
      expect(find.text('Только дни поставки'), findsOneWidget);
      expect(find.text('Без расписания'), findsNothing);

      await _tap(tester, delivery);
      await _tap(tester, missing.last);
      expect(find.text('Без расписания'), findsOneWidget);
      expect(find.text('Только дни поставки'), findsNothing);
      expect(find.text('Рынок'), findsNothing);

      await _tap(tester, order);
      await _tap(tester, find.text('Все').last);
      expect(find.text('Только дни заявки'), findsOneWidget);
      expect(find.text('Только дни поставки'), findsNothing);

      await _tap(tester, branch);
      await _tap(tester, find.text('Сарань').last);
      expect(find.text('Рынок'), findsOneWidget);
      expect(find.text('СеверТорг'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'copies branch stock totals separately from the order and opens the WhatsApp recipient picker',
    (tester) async {
      final store = _store();
      final messenger = tester.binding.defaultBinaryMessenger;
      String? copied;
      Uri? whatsApp;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData')
          copied = (call.arguments as Map)['text'] as String;
        return null;
      });
      messenger.setMockMethodCallHandler(OptimaPlatform.channel, (call) async {
        if (call.method == 'openWhatsApp')
          whatsApp = Uri.parse(call.arguments as String);
        return true;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
        messenger.setMockMethodCallHandler(OptimaPlatform.channel, null);
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SupplyOrdersPage(
              store: store,
              device: const OptimaPlatform(),
              branches: store.supplyBranches(_actor),
            ),
          ),
        ),
      );
      await _openOrder(tester);
      expect(find.text('Остаток 14,5 кг'), findsOneWidget);
      expect(find.text('Остаток —'), findsOneWidget);
      await tester.drag(
        find.byKey(const ValueKey('supplier-order-form')),
        const Offset(0, -320),
      );
      await tester.pumpAndSettle();
      final copyStock = find.text('Скопировать остатки');
      final copyList = find.text('Скопировать список');
      expect(
        tester.getTopLeft(copyList).dy,
        lessThan(tester.getTopLeft(copyStock).dy),
      );
      await _tap(tester, copyStock);
      final messageEditor = find.byKey(
        const ValueKey('editable-order-message'),
      );
      expect(
        tester.widget<TextFormField>(messageEditor).initialValue,
        'Остатки · Лободы\nМука — 14,5 кг',
      );
      await tester.enterText(
        messageEditor,
        'Остатки · Лободы\nМука — 14,5 кг\nПересчёт утром',
      );
      await _tap(tester, find.text('Копировать'));
      expect(copied, 'Остатки · Лободы\nМука — 14,5 кг\nПересчёт утром');
      await _tap(tester, copyList);
      expect(copied, 'Мука — кг\nСоль — кг');
      expect(whatsApp, isNull);
      expect(store.supplyOrders(_actor), isEmpty);
      final quantity = find.byKey(const PageStorageKey('order-quantity-1-2-3'));
      await tester.ensureVisible(quantity);
      await tester.enterText(quantity, '2');
      await tester.pumpAndSettle();
      expect(
        find.byKey(const PageStorageKey('order-conversion-1-2-3')),
        findsNothing,
      );
      expect(
        find.text(
          'Стоимость не определена — неизвестно, сколько кг в упаковке.',
        ),
        findsOneWidget,
      );
      final salt = find.byKey(const PageStorageKey('order-quantity-1-2-4'));
      await tester.ensureVisible(salt);
      await tester.enterText(salt, '2');
      await tester.pumpAndSettle();
      expect(find.text('По рассчитанным позициям: 200,02 ₸'), findsOneWidget);
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.drag(
        find.byKey(const ValueKey('supplier-order-form')),
        const Offset(0, -140),
      );
      await tester.pumpAndSettle();
      await _tap(tester, find.text('Подтвердить и скопировать'));
      await _tap(tester, find.text('Изменить сообщение'));
      final field = tester.widget<TextFormField>(messageEditor);
      await tester.enterText(
        messageEditor,
        '${field.initialValue}\nПожалуйста, утром',
      );
      await _tap(tester, find.text('Сохранить'));
      await _tap(tester, find.text('Подтвердить и открыть WhatsApp'));
      expect(tester.takeException(), isNull);
      final saved = store.supplyOrders(_actor).single;
      expect(saved.totalMinorUnits, 20002);
      expect(saved.lines.first.priceMinorUnits, 25050);
      expect(saved.lines.first.amountMinorUnits, isNull);
      expect(whatsApp?.host, 'wa.me');
      expect(whatsApp?.path, '/');
      expect(whatsApp?.queryParameters['text'], copied);
      expect(copied, contains('Пожалуйста, утром'));
      expect(copied?.split('\n').where((line) => line.startsWith('· ')), [
        '· Мука - 2мешок',
        '· Соль - 2кг',
      ]);
      expect(copied, isNot(contains('₸')));
      await _openOrder(tester);
      final input = find.descendant(
        of: quantity,
        matching: find.byType(EditableText),
      );
      expect(tester.widget<EditableText>(input).controller.text, isEmpty);
      await _closeOrder(tester);
      await _tap(tester, find.text('Ожидаемые поставки'));
      expect(find.text('Рынок · Лободы'), findsOneWidget);
      await _tap(tester, find.text('Рынок · Лободы'));
      expect(
        tester.widget<SelectableText>(find.byType(SelectableText)).data,
        allOf(
          contains('200,02 ₸'),
          contains('250,50 ₸ / кг'),
          contains('Стоимость не определена'),
        ),
      );
      await _tap(tester, find.text('Копировать'));
      expect(copied, isNot(contains('₸')));
      await _tap(tester, find.byTooltip('Настройки сообщения'));
      await _tap(tester, find.text('Включать реквизиты и цены в сообщение'));
      await _tap(tester, find.text('Сохранить'));
      expect(store.includeSupplyOrderPricesInMessages, isTrue);
      await _tap(tester, find.text('Рынок · Лободы'));
      await _tap(tester, find.text('Копировать'));
      expect(
        copied,
        startsWith('Поставщик: Рынок\nФилиал: Лободы\nОтгрузка: '),
      );
      expect(copied, contains('200,02 ₸'));
      await _tap(tester, find.text('Рынок · Лободы'));
      await _tap(tester, find.text('WhatsApp'));
      await _tap(tester, find.text('Открыть WhatsApp'));
      expect(whatsApp?.path, '/');
      expect(
        whatsApp?.queryParameters['text'],
        'Добрый день!\nНа Лободы\n\n· Мука - 2мешок\n· Соль - 2кг',
      );

      await _tap(tester, find.text('Рынок · Лободы'));
      await _tap(tester, find.text('Отметить полученной'));
      await _tap(
        tester,
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(DropdownButtonFormField<int>),
        ),
      );
      await _tap(tester, find.text('Основной склад').last);
      final intake = find.byKey(const ValueKey((3, 5)));
      await tester.ensureVisible(intake);
      await tester.enterText(intake, '12');
      await _tap(
        tester,
        find.widgetWithText(FilledButton, 'Зачислить на склад'),
      );
      expect(find.text('Рынок · Лободы'), findsNothing);
      await _tap(tester, find.text('История'));
      expect(find.text('Рынок · Лободы'), findsOneWidget);
    },
  );

  testWidgets('supply operators order for their branch without seeing prices', (
    tester,
  ) async {
    final store = _store(multiple: true);
    const operatorRole = Role.supply;
    await store.saveSupplyProduct(
      _actor,
      id: 4,
      name: 'Соль',
      unit: 'кг',
      orderUnit: 'кг',
      manufacturer: 'Упакс',
      supplierIds: {2},
      branchIds: {1},
    );
    await store.remember(operatorRole);
    await store.setSupplyOrderMessagePrices(_actor, true);
    await store.confirmSupplyOrder(
      Role.supplySaran,
      store.quoteSupplyOrder(
        Role.supplySaran,
        branchId: 8,
        supplierId: 9,
        inputs: const [SupplyOrderInput(productId: 10, quantityMilli: 1000)],
      ),
    );
    expect(store.supplyBranches(operatorRole).map((item) => item.id), [1]);
    final catalog = store.supplyOrderCatalog(operatorRole);
    expect(
      catalog.products.every((item) => item.supplierPrices.isEmpty),
      isTrue,
    );
    expect(
      catalog.suppliers.every((item) => !item.schedules.containsKey(8)),
      isTrue,
    );
    expect(
      () => store.quoteSupplyOrder(
        operatorRole,
        branchId: 8,
        supplierId: 9,
        inputs: const [SupplyOrderInput(productId: 10, quantityMilli: 1000)],
      ),
      throwsA(isA<OptimaError>()),
    );
    final messenger = tester.binding.defaultBinaryMessenger;
    String? copied;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.pumpWidget(
      OptimaApp(store: store, device: const OptimaPlatform()),
    );
    await tester.pumpAndSettle();
    expect(find.text('Новая заявка'), findsOneWidget);
    expect(find.textContaining('₸'), findsNothing);
    expect(
      store.includeSupplyOrderManufacturerInMessages(operatorRole),
      isFalse,
    );
    expect(find.text('Скопировать остатки'), findsNothing);
    final market = find.byKey(const ValueKey('order-supplier-card-2'));
    expect(
      find.descendant(of: market, matching: find.text('Не подана сегодня')),
      findsOneWidget,
    );
    await _openOrder(tester);
    final quantity = find.byKey(const PageStorageKey('order-quantity-1-2-4'));
    await tester.ensureVisible(quantity);
    await tester.enterText(quantity, '2');
    await tester.pumpAndSettle();
    expect(find.textContaining('₸'), findsNothing);
    await _tap(tester, find.text('Подтвердить и скопировать'));
    final dialog = find.byType(AlertDialog);
    final preview = find.descendant(
      of: dialog,
      matching: find.byType(SelectableText),
    );
    expect(tester.widget<SelectableText>(preview).data, isNot(contains('₸')));
    await _tap(
      tester,
      find.descendant(
        of: dialog,
        matching: find.text('Подтвердить и скопировать'),
      ),
    );
    expect(copied, contains('Соль - 2кг'));
    expect(copied, isNot(contains('Упакс')));
    expect(copied, isNot(contains('₸')));
    expect(
      find.descendant(of: market, matching: find.text('Подана сегодня')),
      findsOneWidget,
    );
    final developerHistory = store.supplyOrders(_actor);
    expect(
      developerHistory.map((item) => item.branchId),
      unorderedEquals([1, 8]),
    );
    expect(
      developerHistory
          .singleWhere((item) => item.branchId == 1)
          .totalMinorUnits,
      20002,
    );
    expect(
      store.supplyOrders(operatorRole).single.lines.single.priceMinorUnits,
      isNull,
    );
    expect(store.supplyOrders(Role.supplySaran).single.branchId, 8);
    await _tap(tester, find.text('Ожидаемые поставки'));
    expect(find.textContaining('₸'), findsNothing);
    expect(find.text('СеверТорг · Сарань'), findsNothing);
    expect(find.byTooltip('Удалить заявку'), findsNothing);
    await _tap(tester, find.text('Рынок · Лободы'));
    expect(
      tester.widget<SelectableText>(find.byType(SelectableText)).data,
      isNot(contains('₸')),
    );
    await _tap(tester, find.text('Закрыть'));
    await _tap(tester, find.text('История'));
    expect(find.text('Рынок · Лободы'), findsOneWidget);
    expect(find.text('СеверТорг · Сарань'), findsNothing);
    Future<void> toggleManufacturer() async {
      await _tap(tester, find.byTooltip('Настройки сообщения'));
      expect(find.text('Включать реквизиты и цены в сообщение'), findsNothing);
      await _tap(tester, find.text('Показывать производителя в сообщении'));
      await _tap(tester, find.text('Сохранить'));
    }

    Future<void> copyHistoryOrder() async {
      await _tap(tester, find.text('Рынок · Лободы'));
      await _tap(tester, find.text('Копировать'));
    }

    await toggleManufacturer();
    expect(
      store.includeSupplyOrderManufacturerInMessages(Role.supplySaran),
      isFalse,
    );
    await copyHistoryOrder();
    expect(copied, contains('Соль (Упакс) - 2кг'));
    expect(copied, isNot(contains('₸')));
    await toggleManufacturer();
    await copyHistoryOrder();
    expect(copied, contains('Соль - 2кг'));
    expect(copied, isNot(contains('Упакс')));
    expect(tester.takeException(), isNull);
  });

  testWidgets('operator warehouses and stock stay within the assigned branch', (
    tester,
  ) async {
    final store = _store(multiple: true);
    await store.remember(Role.supply);
    await expectLater(
      store.saveSupplyStorageStock(
        Role.supply,
        groupId: 11,
        productId: 10,
        quantity: 0,
        unit: 'кг',
      ),
      throwsA(
        isA<OptimaError>().having((error) => error.code, 'code', 'noAccess'),
      ),
    );
    await tester.pumpWidget(
      OptimaApp(store: store, device: const OptimaPlatform()),
    );
    await tester.pumpAndSettle();

    expect(
      find.widgetWithText(DropdownButtonFormField<int>, 'Филиал'),
      findsNothing,
    );
    await _tap(tester, find.text('Склады'));
    expect(find.text('Основной склад'), findsOneWidget);
    expect(find.text('Склад Сарани'), findsNothing);
    await _tap(tester, find.text('Основной склад'));
    expect(find.text('Мука'), findsOneWidget);
    expect(find.byTooltip('Действия со складом'), findsNothing);

    expect(find.text('Склад Сарани'), findsNothing);
    expect(
      find.widgetWithText(DropdownButtonFormField<int>, 'Филиал'),
      findsNothing,
    );

    final salt = find.byKey(const ValueKey('stock-count-5-4'));
    final flour = find.byKey(const ValueKey('stock-count-5-3'));
    final warehouse = find.byKey(const ValueKey('storage-group-5'));
    expect(
      find.descendant(
        of: warehouse,
        matching: find.textContaining(
          'Сегодня 0 из 3 · Старые 2 · Не внесено 1',
        ),
      ),
      findsOneWidget,
    );
    final missingColor = tester.widget<ListTile>(salt).tileColor;
    final oldColor = tester.widget<ListTile>(flour).tileColor;
    expect(oldColor, isNot(missingColor));
    expect(
      oldColor?.toARGB32(),
      Theme.of(tester.element(flour)).colorScheme.surfaceContainer.toARGB32(),
    );
    await tester.drag(
      find.byKey(const PageStorageKey('storage-page-scroll')),
      const Offset(0, -135),
    );
    await tester.pumpAndSettle();
    await _tap(tester, salt);
    await tester.enterText(
      find.descendant(of: salt, matching: find.byType(TextField)),
      '0',
    );
    await tester.tapAt(const Offset(4, 500));
    await tester.pumpAndSettle();

    final todayColor = tester.widget<ListTile>(salt).tileColor;
    expect(todayColor, isNot(anyOf(missingColor, oldColor)));
    expect(
      find.descendant(
        of: warehouse,
        matching: find.textContaining('Сегодня 1 из 3 · Старые 2'),
      ),
      findsOneWidget,
    );
    expect(
      store
          .supplyCatalog(_actor)
          .storageGroups
          .singleWhere((item) => item.id == 5)
          .stock[4]
          ?.quantity,
      0,
    );
    expect(
      store
          .supplyCatalog(_actor)
          .storageGroups
          .singleWhere((item) => item.id == 11)
          .stock[10]
          ?.quantity,
      72,
    );

    await tester.drag(
      find.byKey(const PageStorageKey('storage-page-scroll')),
      const Offset(0, 300),
    );
    await tester.pumpAndSettle();
    await _tap(tester, find.byTooltip('Настройки отображения остатков'));
    await _tap(tester, find.text('По поставщикам'));
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('stock-supplier-2')),
        matching: find.text('Сегодня 1 из 3 · Старые 2'),
      ),
      findsOneWidget,
    );
    await _tap(tester, find.text('Заявки'));
    await _openOrder(tester);
    expect(find.text('Остаток 0 кг'), findsWidgets);
    expect(
      find.widgetWithText(DropdownButtonFormField<int>, 'Филиал'),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('stock searches warehouses and suppliers independently', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1100);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final store = _store(multiple: true, unplaced: true);
    await store.remember(Role.supply);
    await tester.pumpWidget(
      OptimaApp(store: store, device: const OptimaPlatform()),
    );
    await tester.pumpAndSettle();
    await _tap(tester, find.widgetWithText(Tab, 'Склады'));

    final productSearch = find.byKey(
      const PageStorageKey('storage-filter-filterByProduct'),
    );
    final warehouseSearch = find.byKey(
      const PageStorageKey('storage-filter-filterByStorage'),
    );
    final supplierSearch = find.byKey(
      const PageStorageKey('storage-filter-filterByNamePrefix'),
    );
    final market = find.byKey(const ValueKey('stock-supplier-2'));
    final north = find.byKey(const ValueKey('stock-supplier-9'));
    expect(
      tester.getTopLeft(warehouseSearch).dy,
      greaterThan(tester.getBottomLeft(productSearch).dy),
    );
    await tester.enterText(productSearch, 'мУкА');
    await tester.enterText(warehouseSearch, 'ПоЛнИт');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('storage-group-6')), findsOneWidget);
    expect(find.byKey(const ValueKey('storage-group-5')), findsNothing);
    await tester.enterText(productSearch, 'соль');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('storage-group-6')), findsNothing);

    await _tap(tester, find.byTooltip('Настройки отображения остатков'));
    await _tap(tester, find.text('По поставщикам'));
    expect(warehouseSearch, findsNothing);
    expect(supplierSearch, findsOneWidget);
    expect(market, findsOneWidget);
    await tester.enterText(supplierSearch, 'вЕрТо');
    await tester.pumpAndSettle();
    expect(north, findsNothing);
    expect(market, findsNothing);
    await tester.enterText(productSearch, 'наг');
    await tester.pumpAndSettle();
    expect(north, findsOneWidget);
    expect(market, findsNothing);

    await _tap(tester, find.byTooltip('Настройки отображения остатков'));
    await _tap(tester, find.text('По складам'));
    expect(supplierSearch, findsNothing);
    expect(
      tester.widget<TextField>(warehouseSearch).controller?.text,
      'ПоЛнИт',
    );
    await tester.enterText(productSearch, 'мука');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('storage-group-6')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'unplaced branch products can be counted by supplier and moved into a warehouse',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 1100);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final store = _store(multiple: true, unplaced: true);
      const role = Role.supply;
      await store.remember(role);
      final loboda = store
          .supplyStorageCatalog(role)
          .storageGroups
          .singleWhere((group) => group.isUnassigned);
      final saran = store
          .supplyStorageCatalog(Role.supplySaran)
          .storageGroups
          .singleWhere((group) => group.isUnassigned);
      expect(loboda.productIds, contains(12));
      expect(saran.productIds, contains(12));
      await store.saveSupplyStorageStock(
        Role.supplySaran,
        groupId: saran.id,
        productId: 12,
        quantity: 99,
        unit: 'кг',
      );

      await tester.pumpWidget(
        OptimaApp(store: store, device: const OptimaPlatform()),
      );
      await tester.pumpAndSettle();
      await _tap(tester, find.widgetWithText(Tab, 'Склады'));
      await _tap(tester, find.byTooltip('Настройки отображения остатков'));
      await _tap(tester, find.text('По поставщикам'));
      expect(store.stockGroupedBySupplier(role), isTrue);
      expect(store.stockGroupedBySupplier(Role.supplySaran), isFalse);
      final market = find.byKey(const ValueKey('stock-supplier-2'));
      await _tap(tester, market);
      final nuggets = find.descendant(
        of: market,
        matching: find.byKey(ValueKey('stock-count-${loboda.id}-12')),
      );
      expect(
        find.descendant(
          of: nuggets,
          matching: find.textContaining('Лободы · Без склада'),
        ),
        findsOneWidget,
      );
      await _tap(tester, nuggets);
      await tester.enterText(
        find.descendant(of: nuggets, matching: find.byType(TextField)),
        '20',
      );
      await tester.tapAt(const Offset(4, 500));
      await tester.pumpAndSettle();

      final counted = store
          .supplyStorageCatalog(role)
          .storageGroups
          .singleWhere((group) => group.id == loboda.id)
          .stock[12]!;
      expect(counted.quantity, 20);
      expect(counted.updatedAt, isNotNull);

      await _tap(tester, find.byTooltip('Настройки отображения остатков'));
      await _tap(tester, find.text('По складам'));
      await _tap(tester, find.text('Основной склад'));
      final search = find.byKey(
        const PageStorageKey('storage-product-entry-5'),
      );
      await tester.ensureVisible(search);
      await tester.enterText(search, 'наг');
      await tester.pumpAndSettle();
      await _tap(tester, find.text('Наггетсы · кг'));
      final ownGroups = store.supplyStorageCatalog(role).storageGroups;
      final moved = ownGroups.singleWhere((group) => group.id == 5).stock[12]!;
      expect(moved.quantity, 20);
      expect(moved.updatedAt, counted.updatedAt);
      expect(
        ownGroups.singleWhere((group) => group.id == loboda.id).productIds,
        isNot(contains(12)),
      );
      expect(
        store
            .supplyStorageCatalog(Role.supplySaran)
            .storageGroups
            .singleWhere((group) => group.id == saran.id)
            .stock[12]
            ?.quantity,
        99,
      );

      await _tap(tester, find.text('Заявки'));
      await _openOrder(tester);
      final orderRow = find.byKey(
        const ValueKey('supply-order-product-1-2-12'),
      );
      expect(
        find.descendant(of: orderRow, matching: find.text('Остаток 20 кг')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'development filters warehouses and moves the unassigned group into a branch',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(900, 1200);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final store = _store(multiple: true, many: true);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SupplyPage(
              store: store,
              device: const OptimaPlatform(),
              branches: store.supplyBranches(_actor),
              edit: null,
              openChat: null,
              reorderBranches: null,
            ),
          ),
        ),
      );
      await _tap(tester, find.text('Склады'));

      final group = find.byKey(const ValueKey('storage-group-7'));
      await _tap(
        tester,
        find.descendant(
          of: group,
          matching: find.byTooltip('Действия со складом'),
        ),
      );
      await _tap(
        tester,
        find.text('Назначить филиал для категории «Без склада»'),
      );
      await _tap(
        tester,
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Сарань'),
        ),
      );
      expect(
        store
            .supplyStorageCatalog(Role.supply)
            .storageGroups
            .any((item) => item.id == 7),
        isFalse,
      );
      expect(
        store
            .supplyStorageCatalog(Role.supplySaran)
            .storageGroups
            .singleWhere((item) => item.id == 7)
            .productIds,
        [119],
      );

      await _tap(tester, find.byKey(const ValueKey('warehouse-branch-filter')));
      await _tap(tester, find.text('Сарань').last);
      expect(find.byKey(const ValueKey('storage-branch-1')), findsNothing);

      expect(find.text('Склад Сарани'), findsOneWidget);
      expect(find.text('Товары без склада'), findsOneWidget);

      expect(find.byKey(const ValueKey('storage-group-11')), findsOneWidget);

      expect(find.text('Основной склад'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('development can group stock by branch in either stock mode', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 1400);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final store = _store(multiple: true);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SupplyPage(
            store: store,
            device: const OptimaPlatform(),
            branches: store.supplyBranches(_actor),
            edit: null,
            openChat: null,
            reorderBranches: null,
          ),
        ),
      ),
    );

    final settings = find.byTooltip('Настройки отображения остатков');
    final lobody = find.byKey(
      const PageStorageKey('storage-branch-expansion-1'),
    );
    final saran = find.byKey(
      const PageStorageKey('storage-branch-expansion-8'),
    );
    final branchFilter = find.byKey(const ValueKey('warehouse-branch-filter'));
    final lobodySupplier = find.byKey(const ValueKey('stock-supplier-1-9'));
    final saranSupplier = find.byKey(const ValueKey('stock-supplier-8-9'));
    final flatSupplier = find.byKey(const ValueKey('stock-supplier-9'));

    await _tap(tester, find.widgetWithText(Tab, 'Склады'));
    expect(lobody, findsNothing);
    expect(find.byKey(const ValueKey('storage-group-5')), findsOneWidget);
    await _tap(tester, settings);
    await _tap(tester, find.text('По филиалам'));
    await _tap(tester, lobody);
    await _tap(tester, saran);
    expect(find.byKey(const ValueKey('storage-group-5')), findsOneWidget);
    expect(find.byKey(const ValueKey('storage-group-11')), findsOneWidget);

    await _tap(tester, settings);
    await _tap(tester, find.text('По поставщикам'));
    expect(store.stockGroupedByBranch(_actor), isTrue);
    expect(lobodySupplier, findsOneWidget);
    expect(saranSupplier, findsOneWidget);
    await _tap(tester, saranSupplier);
    expect(find.byKey(const ValueKey('stock-count-11-10')), findsOneWidget);
    expect(find.byKey(const ValueKey('stock-count-5-10')), findsNothing);

    final supplierSearch = find.byKey(
      const PageStorageKey('storage-filter-filterByNamePrefix'),
    );
    await tester.enterText(supplierSearch, 'рыноК');
    await tester.pumpAndSettle();
    expect(lobody, findsOneWidget);
    expect(saran, findsNothing);
    await tester.enterText(supplierSearch, '');
    await tester.pumpAndSettle();

    await _tap(tester, branchFilter);
    await _tap(tester, find.text('Сарань').last);
    expect(lobody, findsNothing);
    expect(saran, findsNothing);
    expect(flatSupplier, findsOneWidget);
    await _tap(tester, branchFilter);
    await _tap(tester, find.text('Все').last);
    expect(lobody, findsOneWidget);
    expect(saran, findsOneWidget);

    await _tap(tester, settings);
    await _tap(tester, find.text('Общий список'));
    expect(store.stockGroupedBySupplier(_actor), isTrue);
    expect(lobody, findsNothing);
    expect(saran, findsNothing);
    expect(flatSupplier, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('stocks omit products unavailable to order at the branch', (
    tester,
  ) async {
    final store = _store(multiple: true, unplaced: true);
    await store.saveSupplyProduct(
      _actor,
      id: 12,
      name: 'Наггетсы',
      unit: 'кг',
      orderUnit: 'кг',
      supplierIds: {2, 9},
      branchIds: {1, 8},
      supplierBranchIds: {
        2: {8},
      },
    );
    await store.saveSupplySupplier(
      _actor,
      id: 9,
      name: 'СеверТорг',
      contactName: '',
      phone: '',
      schedules: {
        8: const SupplySchedule(orderDays: {DateTime.monday}),
      },
    );
    await store.remember(Role.supply);
    final storage = store.supplyStorageCatalog(Role.supply);
    final unassigned = storage.storageGroups.singleWhere(
      (group) => group.isUnassigned,
    );
    await store.saveSupplyStorageStock(
      Role.supply,
      groupId: unassigned.id,
      productId: 12,
      quantity: 5,
      unit: 'кг',
    );

    await tester.pumpWidget(
      OptimaApp(store: store, device: const OptimaPlatform()),
    );
    await tester.pumpAndSettle();
    await _openOrder(tester);
    expect(
      find.byKey(const PageStorageKey('order-quantity-1-2-12')),
      findsNothing,
    );
    await _closeOrder(tester);
    await _tap(tester, find.widgetWithText(Tab, 'Склады'));
    expect(
      find.byKey(ValueKey('storage-group-${unassigned.id}')),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('storage-group-5')), findsOneWidget);
    await _tap(tester, find.byTooltip('Настройки отображения остатков'));
    await _tap(tester, find.text('По поставщикам'));
    expect(
      find.byKey(ValueKey('stock-count-${unassigned.id}-12')),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('stock-supplier-2')), findsOneWidget);
    expect(
      store
          .supplyStorageCatalog(Role.supply)
          .storageGroups
          .singleWhere((group) => group.id == unassigned.id)
          .stock[12]
          ?.quantity,
      5,
    );
    expect(
      store
          .supplyOrderCatalog(Role.supplySaran)
          .products
          .any((product) => product.id == 12),
      isTrue,
    );
  });

  testWidgets(
    'stock and warehouses filter order days for development and supply',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(900, 1400);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final store = _store(multiple: true, unplaced: true);
      final today = DateTime.now().weekday;
      final tomorrow = today % 7 + 1;
      await store.saveSupplySupplier(
        _actor,
        id: 2,
        name: 'Рынок',
        contactName: '',
        phone: '',
        schedules: {
          1: SupplySchedule(orderDays: {tomorrow}, deliveryDays: {today}),
          8: SupplySchedule(orderDays: {today}),
        },
      );
      await store.saveSupplySupplier(
        _actor,
        id: 9,
        name: 'СеверТорг',
        contactName: '',
        phone: '',
        schedules: {
          1: SupplySchedule(orderDays: {today}),
          8: SupplySchedule(orderDays: {tomorrow}),
        },
      );
      await store.setStockGrouping(_actor, bySupplier: false);
      await store.setStockBranchGrouping(_actor, byBranch: true);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SupplyPage(
              store: store,
              device: const OptimaPlatform(),
              branches: store.supplyBranches(_actor),
              edit: null,
              openChat: null,
              reorderBranches: null,
            ),
          ),
        ),
      );

      final warehouseTab = find.widgetWithText(Tab, 'Склады');
      final warehouseCheckbox = find.byKey(
        const ValueKey('storage-orders-today'),
      );
      final primaryWarehouse = find.byKey(
        const PageStorageKey('storage-group-expansion-5'),
      );
      final sugarInWarehouse = find.byKey(
        const ValueKey('storage-product-5-10'),
      );
      final flourInWarehouse = find.byKey(
        const ValueKey('storage-product-5-3'),
      );
      await _tap(tester, warehouseTab);
      await _tap(tester, warehouseCheckbox);
      await _tap(
        tester,
        find.byKey(const PageStorageKey('storage-branch-expansion-1')),
      );
      await _tap(tester, primaryWarehouse);
      expect(sugarInWarehouse, findsOneWidget);
      expect(flourInWarehouse, findsNothing);
      expect(find.byKey(const ValueKey('storage-group-6')), findsNothing);

      final checkbox = find.byKey(const ValueKey('storage-orders-today'));
      final lobody = find.byKey(
        const PageStorageKey('storage-branch-expansion-1'),
      );
      final saran = find.byKey(
        const PageStorageKey('storage-branch-expansion-8'),
      );
      await _tap(tester, find.byTooltip('Настройки отображения остатков'));
      await _tap(tester, find.text('По поставщикам'));

      await _tap(tester, saran);
      expect(find.byKey(const ValueKey('stock-supplier-1-2')), findsNothing);
      expect(find.byKey(const ValueKey('stock-supplier-1-9')), findsOneWidget);
      expect(find.byKey(const ValueKey('stock-supplier-8-2')), findsOneWidget);
      expect(find.byKey(const ValueKey('stock-supplier-8-9')), findsNothing);
      await tester.enterText(
        find.byKey(const PageStorageKey('storage-filter-filterByProduct')),
        'САХ',
      );
      await tester.pumpAndSettle();
      expect(lobody, findsOneWidget);
      expect(saran, findsNothing);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SupplyOperatorPage(
              store: store,
              device: const OptimaPlatform(),
              actor: Role.supply,
            ),
          ),
        ),
      );
      await _tap(tester, warehouseTab);
      await _tap(tester, warehouseCheckbox);
      if (sugarInWarehouse.evaluate().isEmpty)
        await _tap(tester, primaryWarehouse);
      expect(sugarInWarehouse, findsOneWidget);
      expect(flourInWarehouse, findsNothing);
      expect(find.byKey(const ValueKey('storage-group-11')), findsNothing);
      await _tap(tester, sugarInWarehouse);
      await tester.enterText(
        find.descendant(of: sugarInWarehouse, matching: find.byType(TextField)),
        '7,5',
      );
      await tester.tapAt(const Offset(4, 500));
      await tester.pumpAndSettle();

      expect(
        store
            .supplyStorageCatalog(Role.supply)
            .storageGroups
            .singleWhere((group) => group.id == 5)
            .stock[10]
            ?.quantity,
        7.5,
      );
      await _tap(tester, warehouseCheckbox);
      expect(flourInWarehouse, findsOneWidget);

      await _tap(tester, checkbox);
      expect(find.byKey(const ValueKey('stock-count-5-10')), findsOneWidget);
      expect(find.byKey(const ValueKey('stock-count-5-3')), findsNothing);
      expect(find.byKey(const ValueKey('storage-group-6')), findsNothing);
      expect(find.byKey(const ValueKey('storage-group-11')), findsNothing);
      await _tap(tester, find.byTooltip('Настройки отображения остатков'));
      await _tap(tester, find.text('По поставщикам'));
      expect(find.byKey(const ValueKey('stock-supplier-9')), findsOneWidget);
      expect(find.byKey(const ValueKey('stock-supplier-2')), findsNothing);
      final supplierSearch = find.byKey(
        const PageStorageKey('storage-filter-filterByNamePrefix'),
      );
      expect(
        tester.getTopLeft(checkbox).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(supplierSearch).dy),
      );
      await tester.enterText(supplierSearch, 'рынок');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('stock-supplier-9')), findsNothing);
      await _tap(tester, checkbox);
      expect(find.byKey(const ValueKey('stock-supplier-2')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('daily submission marks are separate for each supplier branch', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 1400);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final store = _store(multiple: true);
    final now = DateTime.now();
    final yesterday = DateTime(now.year, now.month, now.day - 1, 12);
    for (final (branch, date) in [(1, yesterday), (8, now)]) {
      await store.confirmSupplyOrder(
        _actor,
        store.quoteSupplyOrder(
          _actor,
          branchId: branch,
          supplierId: 9,
          at: date,
          inputs: const [SupplyOrderInput(productId: 10, quantityMilli: 1000)],
        ),
      );
    }
    expect(store.supplyOrdersSubmittedOn(Role.supply, now), isEmpty);
    expect(store.supplyOrdersSubmittedOn(Role.supplySaran, now), {
      (branchId: 8, supplierId: 9),
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SupplyOrdersPage(
            store: store,
            device: const OptimaPlatform(),
            branches: store.supplyBranches(_actor),
          ),
        ),
      ),
    );
    final north = find.byKey(const PageStorageKey('order-supplier-tile-9'));
    expect(
      find.descendant(of: north, matching: find.text('Сегодня подано 1 из 2')),
      findsOneWidget,
    );
    await _openOrder(tester, 9);
    final dialog = find.byType(Dialog);
    expect(
      find.descendant(of: dialog, matching: find.text('Подана сегодня')),
      findsOneWidget,
    );
    await _tap(tester, find.byKey(const ValueKey('order-dialog-branch')));
    await _tap(tester, find.text('Лободы').last);
    expect(
      find.descendant(of: dialog, matching: find.text('Не подана сегодня')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('clearing product branches removes it from new orders', (
    tester,
  ) async {
    final store = _store();
    Widget app() => MaterialApp(
      home: Scaffold(
        body: SupplyOrdersPage(
          store: store,
          device: const OptimaPlatform(),
          branches: store.supplyBranches(_actor),
        ),
      ),
    );
    final line = find.byKey(const PageStorageKey('order-quantity-1-2-3'));
    await tester.pumpWidget(app());
    await _openOrder(tester);
    expect(line, findsOneWidget);
    await _closeOrder(tester);

    final draft = store.quoteSupplyOrder(
      _actor,
      branchId: 1,
      supplierId: 2,
      inputs: const [SupplyOrderInput(productId: 3, quantityMilli: 1000)],
    );
    await store.confirmSupplyOrder(_actor, draft);
    final product = store
        .supplyCatalog(_actor)
        .products
        .singleWhere((item) => item.id == 3);
    await store.saveSupplyProduct(
      _actor,
      id: product.id,
      name: product.name,
      unit: product.unit,
      orderUnit: product.orderUnit,
      supplierIds: product.supplierIds,
      branchIds: {},
    );
    await tester.pumpWidget(app());
    await _openOrder(tester);
    expect(line, findsNothing);
    expect(
      find.byKey(const PageStorageKey('order-quantity-1-2-4')),
      findsOneWidget,
    );
    expect(
      store
          .supplyOrderCatalog(Role.supply)
          .products
          .any((item) => item.id == product.id),
      isFalse,
    );
    await expectLater(
      store.confirmSupplyOrder(_actor, draft),
      throwsA(isA<OptimaError>()),
    );
    expect(
      store.supplyOrders(_actor).single.lines.single.productId,
      product.id,
    );
  });

  testWidgets('filters saved orders and deletes from both lists', (
    tester,
  ) async {
    final store = _store(multiple: true);
    for (final (branch, supplier, product, day) in [
      (1, 2, 4, 7),
      (8, 9, 10, 8),
    ]) {
      await store.confirmSupplyOrder(
        _actor,
        store.quoteSupplyOrder(
          _actor,
          branchId: branch,
          supplierId: supplier,
          at: DateTime(2026, 12, day, 9),
          inputs: [SupplyOrderInput(productId: product, quantityMilli: 1000)],
        ),
      );
    }
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SupplyOrdersPage(
            store: store,
            device: const OptimaPlatform(),
            branches: store.supplyBranches(_actor),
          ),
        ),
      ),
    );
    final market = find.text('Рынок · Лободы');
    final north = find.text('СеверТорг · Сарань');
    await _tap(tester, find.text('История'));
    expect(market, findsOneWidget);
    expect(north, findsOneWidget);
    await _tap(tester, find.byKey(const ValueKey('order-branch-0')));
    await _tap(tester, find.text('Сарань').last);
    expect(market, findsNothing);
    expect(north, findsOneWidget);
    await tester.enterText(
      find.byKey(const PageStorageKey('order-search-history')),
      'ВЕРт',
    );
    await tester.pumpAndSettle();
    await _tap(tester, find.byKey(const ValueKey('order-filter-orderDays')));
    await _tap(tester, find.text('Вт').last);
    await _tap(tester, find.byKey(const ValueKey('order-filter-deliveryDays')));
    await _tap(tester, find.text('Чт').last);
    expect(north, findsNothing);
    await _tap(tester, find.byKey(const ValueKey('order-filter-deliveryDays')));
    await _tap(tester, find.text('Ср').last);
    expect(north, findsOneWidget);

    await _tap(tester, find.byTooltip('Удалить заявку'));
    await _tap(tester, find.text('Отмена'));
    expect(north, findsOneWidget);
    await _tap(tester, find.byTooltip('Удалить заявку'));
    await _tap(tester, find.text('Удалить'));
    expect(north, findsNothing);
    await _tap(tester, find.text('Ожидаемые поставки'));
    expect(north, findsNothing);
    expect(market, findsOneWidget);
    await _tap(tester, find.byTooltip('Удалить заявку'));
    await _tap(tester, find.text('Удалить'));
    expect(market, findsNothing);
    expect(store.supplyOrders(_actor), isEmpty);
  });

  testWidgets('shows the labeled order button in the supplier list', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 780);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final store = _store();
    await store.deleteSupplyProduct(_actor, 4);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SupplyOrdersPage(
            store: store,
            device: const OptimaPlatform(),
            branches: store.supplyBranches(_actor),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Мука'), findsNothing);
    final button = find.widgetWithText(OutlinedButton, 'Порядок товаров');
    await _tap(tester, button);
    expect(
      find.text('Для сортировки привяжите к поставщику хотя бы два товара.'),
      findsOneWidget,
    );
  });

  testWidgets(
    'supplier order is shared by branches and preserves draft quantities',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(900, 1350);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final store = _store(multiple: true, unplaced: true);
      await store.saveSupplySupplier(
        _actor,
        id: 2,
        name: 'Рынок',
        contactName: '',
        phone: '',
        schedules: {
          for (final branch in [1, 8])
            branch: const SupplySchedule(orderDays: {1}),
        },
      );
      await store.saveSupplyProduct(
        _actor,
        id: 4,
        name: 'Соль',
        unit: 'кг',
        orderUnit: 'кг',
        supplierIds: {2},
        branchIds: {1, 8},
      );
      Future<void> open(Role role) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SupplyOrdersPage(
                key: ValueKey(role),
                store: store,
                device: const OptimaPlatform(),
                branches: store.supplyBranches(role),
                actor: role,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await open(_actor);
      await _tap(tester, find.byKey(const ValueKey('order-branch-0')));
      await _tap(tester, find.text('Лободы').last);
      final quantity = find.byKey(const PageStorageKey('order-quantity-1-2-3'));
      final sorter = find.byKey(const ValueKey('order-product-sort-2'));
      await _openOrder(tester);
      await tester.enterText(quantity, '7');
      await tester.pumpAndSettle();
      await _closeOrder(tester);
      await _tap(tester, sorter);
      final saltHandle = find.byKey(const ValueKey('supplier-order-drag-4'));
      final topHandle = find.byKey(const ValueKey('supplier-order-drag-3'));
      final start = tester.getCenter(saltHandle);
      final top = tester.getCenter(topHandle);
      final drag = await tester.startGesture(start);
      await drag.moveBy(const Offset(0, -8));
      await tester.pumpAndSettle();
      await drag.moveTo(Offset(start.dx, top.dy + 10));
      await tester.pumpAndSettle();
      await drag.up();
      await tester.pumpAndSettle();
      await _tap(tester, find.text('Сохранить'));
      expect(
        store
            .supplyCatalog(_actor)
            .suppliers
            .firstWhere((item) => item.id == 2)
            .orderProductIds,
        [4, 3, 12],
      );
      await _openOrder(tester);
      expect(
        tester
            .widget<EditableText>(
              find.descendant(
                of: quantity,
                matching: find.byType(EditableText),
              ),
            )
            .controller
            .text,
        '7',
      );
      await _closeOrder(tester);

      await store.applyDatabaseEditorJson(
        _actor,
        await store.databaseEditorJson(_actor),
      );
      Future<void> expectOrder(Role role, int branchId, List<int> ids) async {
        await open(role);
        expect(sorter, findsNothing);
        await _openOrder(tester);
        final rows = [
          for (final id in ids)
            tester
                .getTopLeft(
                  find.byKey(ValueKey('supply-order-product-$branchId-2-$id')),
                )
                .dy,
        ];
        expect(rows, orderedEquals(rows.toList()..sort()));
        if (!ids.contains(3)) {
          expect(
            find.byKey(ValueKey('supply-order-product-$branchId-2-3')),
            findsNothing,
          );
        }
        await _closeOrder(tester);
      }

      await expectOrder(Role.supply, 1, [4, 3, 12]);
      await expectOrder(Role.supplySaran, 8, [4, 12]);

      await store.saveSupplyProduct(
        _actor,
        id: 3,
        name: 'Мука',
        unit: 'кг',
        orderUnit: 'мешок',
        supplierIds: {2},
        branchIds: {1, 8},
      );
      await expectOrder(Role.supply, 1, [4, 3, 12]);
      await expectOrder(Role.supplySaran, 8, [4, 3, 12]);
      expect(
        () => store.reorderSupplyOrderProducts(Role.supply, 2, [3, 4, 12]),
        throwsA(isA<OptimaError>()),
      );
    },
  );

  testWidgets(
    'edits pending and received quantities and posts only the receipt difference',
    (tester) async {
      final store = _store();
      final order = await store.confirmSupplyOrder(
        Role.supply,
        store.quoteSupplyOrder(
          Role.supply,
          branchId: 1,
          supplierId: 2,
          inputs: const [SupplyOrderInput(productId: 4, quantityMilli: 1000)],
        ),
      );
      num? stock() => store
          .supplyStorageCatalog(Role.supply)
          .storageGroups
          .singleWhere((group) => group.id == 5)
          .stock[4]
          ?.quantity;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SupplyOrdersPage(
              actor: Role.supply,
              store: store,
              device: const OptimaPlatform(),
              branches: store.supplyBranches(Role.supply),
            ),
          ),
        ),
      );
      await _tap(tester, find.text('Ожидаемые поставки'));
      final market = find.text('Рынок · Лободы');
      Future<void> edit(String quantity) async {
        await _tap(tester, market);
        await _tap(tester, find.text('Изменить заявку'));
        await tester.enterText(
          find.byKey(const ValueKey('saved-order-quantity-4')),
          quantity,
        );
        await _tap(tester, find.text('Сохранить'));
      }

      await edit('3');
      expect(stock(), isNull);
      await _tap(tester, market);
      await _tap(tester, find.text('Отметить полученной'));
      await _tap(
        tester,
        find.widgetWithText(FilledButton, 'Зачислить на склад'),
      );
      expect(stock(), 3);
      expect(market, findsNothing);
      await _tap(tester, find.text('История'));
      await edit('2');
      expect(stock(), 2);
      await store.receiveSupplyOrder(Role.supply, order.id!);
      expect(stock(), 2);
      final current = store.supplyOrders(Role.supply).single;
      expect(current.lines.single.quantityMilli, 2000);
      expect(current.lines.single.receipt?.quantity, 2);
    },
  );

  testWidgets(
    'adds supplier products to a saved order and credits new received lines',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(520, 980);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final store = _store(multiple: true, unplaced: true);
      final order = await store.confirmSupplyOrder(
        Role.supply,
        store.quoteSupplyOrder(
          Role.supply,
          branchId: 1,
          supplierId: 2,
          inputs: const [SupplyOrderInput(productId: 4, quantityMilli: 1000)],
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SupplyOrdersPage(
              actor: Role.supply,
              store: store,
              device: const OptimaPlatform(),
              branches: store.supplyBranches(Role.supply),
            ),
          ),
        ),
      );
      final market = find.text('Рынок · Лободы');
      Finder quantity(int id) =>
          find.byKey(ValueKey('saved-order-quantity-$id'));
      Future<void> openEditor() async {
        await _tap(tester, market);
        await _tap(tester, find.text('Изменить заявку'));
      }

      await _tap(tester, find.text('Ожидаемые поставки'));
      await openEditor();
      expect(find.text('Можно добавить'), findsOneWidget);
      expect(quantity(10), findsNothing);
      final newLine = find.descendant(
        of: quantity(12),
        matching: find.byType(EditableText),
      );
      expect(tester.widget<EditableText>(newLine).controller.text, isEmpty);
      await tester.enterText(quantity(12), '2');
      await _tap(tester, find.text('Сохранить'));
      var updated = store.supplyOrders(_actor).single;
      expect(updated.lines.map((line) => line.productId), [4, 12]);
      expect(updated.lines.last.quantityMilli, 2000);
      expect(updated.lines.every((line) => line.receipt == null), isTrue);
      expect(updated.expectedDay, order.expectedDay);
      expect(updated.confirmedAt, order.confirmedAt);

      await store.receiveSupplyOrder(Role.supply, order.id!);
      await tester.pumpAndSettle();
      await _tap(tester, find.text('История'));
      await openEditor();
      await tester.enterText(quantity(3), '1');
      await tester.pumpAndSettle();
      await _tap(tester, find.text('Склад'));
      await _tap(tester, find.text('Дополнительный склад').last);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Количество к зачислению'),
        '4,5',
      );
      await _tap(tester, find.text('Сохранить'));
      updated = store.supplyOrders(_actor).single;
      expect(updated.lines.map((line) => line.productId), [4, 12, 3]);
      expect(updated.lines.last.unitPrice!.minorUnits, 25050);
      expect(updated.lines.last.receipt?.groupId, 6);
      expect(updated.lines.last.receipt?.quantity, 4.5);
      expect(
        store
            .supplyStorageCatalog(Role.supply)
            .storageGroups
            .singleWhere((group) => group.id == 6)
            .stock[3]
            ?.quantity,
        7,
      );
    },
  );

  testWidgets(
    'compares supplier prices and copies an order using the selected price',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(900, 1100);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final store = _store(multiple: true);
      await store.saveSupplyProduct(
        _actor,
        id: 4,
        name: 'Соль',
        unit: 'кг',
        orderUnit: 'кг',
        supplierIds: {2, 9},
        branchIds: {1},
        supplierPrices: {
          2: SupplyUnitPrice.parse('110')!,
          9: SupplyUnitPrice.parse('80')!,
        },
        supplierAdditionalPrices: {
          2: [SupplyUnitPrice.parse('90')!],
        },
      );
      final backup = await store.databaseEditorJson(_actor);
      await store.applyDatabaseEditorJson(_actor, backup);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SupplyOrdersPage(
              store: store,
              device: const OptimaPlatform(),
              branches: store.supplyBranches(_actor),
            ),
          ),
        ),
      );
      await _openOrder(tester);
      await _tap(tester, find.byKey(const ValueKey('compare-suppliers-1-2-4')));
      expect(find.text('80,00 ₸ / кг · Лучшая цена'), findsOneWidget);
      await _tap(tester, find.text('Закрыть'));
      await _tap(tester, find.byKey(const ValueKey('select-price-1-2-4')));
      await _tap(tester, find.text('90,00 ₸ / кг'));
      await tester.enterText(
        find.byKey(const PageStorageKey('order-quantity-1-2-4')),
        '2',
      );
      await tester.pumpAndSettle();
      expect(find.text('Итого: 180,00 ₸'), findsOneWidget);
      await _tap(tester, find.text('Подтвердить и скопировать'));
      await _tap(
        tester,
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Подтвердить и скопировать'),
        ),
      );
      expect(
        store.supplyOrders(_actor).single.lines.single.priceMinorUnits,
        9000,
      );
      expect(
        store.supplyOrders(Role.supply).single.lines.single.priceMinorUnits,
        isNull,
      );
    },
  );

  testWidgets('moves an approved analog to the other supplier draft', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 1100);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final store = _store(multiple: true);
    await store.saveSupplyProduct(
      _actor,
      id: 4,
      name: 'УК-13Р',
      unit: 'шт',
      orderUnit: 'шт',
      supplierIds: {2},
      branchIds: {1},
      analog: (
        group: 'Контейнер 450 мл',
        note: '',
        approved: true,
        pieces: null,
      ),
    );
    await store.saveSupplyProduct(
      _actor,
      id: 10,
      name: 'РК-10',
      unit: 'коробка',
      orderUnit: 'коробка',
      supplierIds: {9},
      branchIds: {1},
      supplierPrices: {9: SupplyUnitPrice.parse('1000')!},
      analog: (
        group: 'контейнер 450 мл',
        note: 'Подходит крышка',
        approved: true,
        pieces: 100,
      ),
    );
    final json = await store.databaseEditorJson(_actor);
    await store.applyDatabaseEditorJson(_actor, json);
    final analog = store
        .supplyCatalog(_actor)
        .products
        .singleWhere((p) => p.id == 10);
    expect(analog.pricePerPiece(analog.pricesForSupplier(9).single), 10);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SupplyOrdersPage(
            store: store,
            device: const OptimaPlatform(),
            branches: store.supplyBranches(_actor),
          ),
        ),
      ),
    );
    await _openOrder(tester);
    await tester.enterText(
      find.byKey(const PageStorageKey('order-quantity-1-2-4')),
      '20',
    );
    await _tap(tester, find.byKey(const ValueKey('order-analogs-1-2-4')));
    expect(find.textContaining('10 ₸ / шт'), findsOneWidget);
    await _tap(tester, find.text('РК-10'));
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Итоговое количество аналога'),
      '2',
    );
    await _tap(tester, find.text('Перенести в заявку'));
    expect(
      find.byKey(const PageStorageKey('order-quantity-1-9-10')),
      findsOneWidget,
    );
    await _tap(tester, find.text('Подтвердить и скопировать'));
    await _tap(
      tester,
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Подтвердить и скопировать'),
      ),
    );
    final order = store.supplyOrders(_actor).single;
    expect(order.supplierId, 9);
    expect(order.lines.single.name, 'РК-10');
    expect(order.lines.single.quantityMilli, 2000);
  });

  testWidgets('names an analog group and compares the linked supplier prices', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(760, 1000);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final store = _store(multiple: true);
    await store.saveSupplyProduct(
      _actor,
      id: 10,
      name: 'РК-10',
      unit: 'коробка',
      orderUnit: 'коробка',
      supplierIds: {9},
      branchIds: {1},
      supplierPrices: {9: SupplyUnitPrice.parse('1000')!},
      analog: (group: '', note: '', approved: false, pieces: 100),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SupplyPage(
            store: store,
            device: const OptimaPlatform(),
            branches: store.supplyBranches(_actor),
            edit: null,
            openChat: null,
            reorderBranches: null,
          ),
        ),
      ),
    );
    await _tap(tester, find.text('Товары'));
    await _tap(tester, find.text('Группы аналогов'));
    await _tap(tester, find.text('Новая группа аналогов'));
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Название группы'),
      'Контейнер 450 мл',
    );
    await _tap(tester, find.byKey(const ValueKey('analog-member-10')));
    await _tap(tester, find.byKey(const ValueKey('analog-member-4')));
    await _tap(tester, find.text('Сохранить'));
    expect(find.text('Контейнер 450 мл'), findsOneWidget);
    expect(find.text('СеверТорг'), findsOneWidget);
    expect(find.textContaining('10 ₸ / шт · Лучшая цена'), findsOneWidget);
    final group = store.supplyCatalog(_actor).analogGroups.values.single;
    expect(group.map((row) => row.id).toSet(), {4, 10});
    expect(group.every((row) => !row.analogApproved), isTrue);
    await store.saveSupplyAnalogGroup(
      _actor,
      previousName: 'Контейнер 450 мл',
      name: 'Тара 450 мл',
      productIds: {10},
    );
    final catalog = store.supplyCatalog(_actor);
    expect(catalog.analogGroups.keys.single, 'тара 450 мл');
    expect(catalog.products.singleWhere((p) => p.id == 4).analogGroup, isEmpty);
    expect(
      catalog.products.singleWhere((p) => p.id == 10).piecesPerPriceUnit,
      100,
    );
  });

  test(
    'uses named supplier offers and keeps estimated amounts out of totals',
    () async {
      final store = _store();
      await store.saveSupplyProduct(
        _actor,
        id: 3,
        name: 'Минтай',
        unit: 'кг',
        orderUnit: 'ящик',
        unitsPerOrderMilli: 10000,
        supplierIds: {2},
        branchIds: {1},
        supplierOffers: {
          2: [
            SupplySupplierOffer(
              id: 'regular',
              name: 'Основная',
              manufacturer: 'Завод А',
              batch: '',
              documentIds: [],
              price: SupplyUnitPrice.parse('1200')!,
              approxWeightMilli: 12000,
            ),
            SupplySupplierOffer(
              id: 'special',
              name: 'Акция',
              manufacturer: 'Завод Б',
              batch: 'б-15',
              documentIds: [],
              price: SupplyUnitPrice.parse('1000')!,
            ),
          ],
        },
      );
      final catalog = store.supplyOrderCatalog(Role.supply);
      expect(
        catalog.products
            .singleWhere((p) => p.id == 3)
            .offersForSupplier(2)
            .first
            .price,
        isNull,
      );
      final quote = store.quoteSupplyOrder(
        _actor,
        branchId: 1,
        supplierId: 2,
        inputs: const [
          SupplyOrderInput(
            productId: 3,
            quantityMilli: 2000,
            offerId: 'regular',
          ),
        ],
      );
      expect(quote.lines.single.amountMinorUnits, isNull);
      expect(quote.lines.single.approximateAmountMinorUnits, 2880000);
      expect(quote.lines.single.offerName, 'Основная');
      expect(quote.lines.single.batchName, isNull);
      final saved = await store.confirmSupplyOrder(_actor, quote);
      expect(saved.lines.single.manufacturer, 'Завод А');
      expect(saved.lines.single.amountMinorUnits, isNull);
    },
  );

  test('removes three placements without creating an extra unassigned stock balance', () async {
    final store = _store();
    for (final name in ['Тара А', 'Тара Б', 'Тара В']) {
      await store.saveSupplyStorageGroup(_actor, branchId: 1, name: name);
    }
    var catalog = store.supplyCatalog(_actor);
    final ids = [
      for (final name in ['Тара А', 'Тара Б', 'Тара В'])
        catalog.storageGroups.singleWhere((g) => g.name == name).id,
    ];
    await store.saveSupplyProduct(
      _actor,
      name: 'Контейнер',
      unit: 'шт',
      orderUnit: 'шт',
      supplierIds: {2},
      branchIds: {1},
      warehouseIds: ids.toSet(),
    );
    final product = store
        .supplyCatalog(_actor)
        .products
        .singleWhere((p) => p.name == 'Контейнер');
    for (final (index, count) in [5, 3].indexed) {
      await store.saveSupplyStorageStock(
        _actor,
        groupId: ids[index],
        productId: product.id,
        quantity: count,
        unit: 'шт',
      );
    }
    await store.removeSupplyStorageProduct(
      _actor,
      ids[0],
      product.id,
      destinationId: ids[1],
    );
    await store.removeSupplyStorageProduct(_actor, ids[2], product.id);
    catalog = store.supplyCatalog(_actor);
    expect(
      catalog.storageGroups
          .where((g) => g.productIds.contains(product.id))
          .map((g) => g.id),
      [ids[1]],
    );
    expect(
      catalog.storageGroups
          .singleWhere((g) => g.id == ids[1])
          .stock[product.id]
          ?.quantity,
      8,
    );
    await store.removeSupplyStorageProduct(_actor, ids[1], product.id);
    final unassigned = store
        .supplyCatalog(_actor)
        .storageGroups
        .singleWhere((g) => g.productIds.contains(product.id));
    expect(unassigned.isUnassigned, isTrue);
    expect(unassigned.stock[product.id]?.quantity, 8);
  });

  testWidgets('searches products in the order and saves the chosen unit', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 780);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final store = _store();
    await store.saveSupplyProduct(
      _actor,
      id: 3,
      name: 'Мука',
      unit: 'кг',
      orderUnit: 'мешок',
      unitsPerOrderMilli: 25000,
      additionalOrderUnits: ['ящик'],
      supplierIds: {2},
      branchIds: {1},
    );
    final messenger = tester.binding.defaultBinaryMessenger;
    String? copied;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData')
        copied = (call.arguments as Map)['text'] as String;
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SupplyOrdersPage(
            actor: Role.supply,
            store: store,
            device: const OptimaPlatform(),
            branches: store.supplyBranches(Role.supply),
          ),
        ),
      ),
    );
    await _openOrder(tester);
    final search = find.byKey(const ValueKey('supplier-order-product-search'));
    final flour = find.byKey(const PageStorageKey('order-quantity-1-2-3'));
    final salt = find.byKey(const PageStorageKey('order-quantity-1-2-4'));
    await tester.enterText(search, 'ОЛЬ');
    await tester.pumpAndSettle();
    expect(flour, findsNothing);
    await tester.enterText(salt, '1');
    await tester.enterText(search, 'уКА');
    await tester.pumpAndSettle();
    expect(salt, findsNothing);
    expect(
      tester.getTopLeft(flour).dx,
      greaterThan(tester.getTopLeft(find.text('Мука')).dx),
    );
    await tester.enterText(flour, '2');
    await tester.pumpAndSettle();
    await _tap(tester, find.byKey(const ValueKey('order-unit-1-2-3')));
    await _tap(tester, find.text('ящик').last);
    await _closeOrder(tester);
    await _openOrder(tester);
    expect(find.text('ящик'), findsOneWidget);
    await _tap(tester, find.text('Подтвердить и скопировать'));
    await _tap(
      tester,
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Подтвердить и скопировать'),
      ),
    );
    final order = store.supplyOrders(_actor).single;
    expect(order.lines.map((line) => line.orderUnit), ['ящик', 'кг']);
    expect(order.lines.first.amountMinorUnits, isNull);
    expect(order.lines.first.unitsPerOrderMilli, isNull);
    expect(order.totalMinorUnits, 10001);
    expect(copied, contains('Мука - 2ящик'));
    expect(copied, contains('Соль - 1кг'));
  });

  testWidgets('lists shortages and clears the reminder after replenishment', (
    tester,
  ) async {
    final store = _store(multiple: true);
    await store.saveSupplyProduct(
      _actor,
      id: 3,
      name: 'Мука',
      unit: 'кг',
      orderUnit: 'мешок',
      supplierIds: {2},
      branchIds: {1},
      stockLimits: (minimum: 15, maximum: 20),
    );
    expect(store.lowSupplyStock(Role.supplySaran), isEmpty);
    expect(store.lowSupplyStock(Role.supply).single.quantity, 14.5);
    await store.remember(Role.supply);
    final messenger = tester.binding.defaultBinaryMessenger;
    final messages = <String>[];
    messenger.setMockMethodCallHandler(OptimaPlatform.channel, (call) async {
      if (call.method == 'syncStockReminder')
        messages.add((call.arguments as Map)['message'] as String);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(OptimaPlatform.channel, null),
    );
    await tester.pumpWidget(
      OptimaApp(store: store, device: const OptimaPlatform()),
    );
    await tester.pumpAndSettle();
    expect(messages.last, 'Мука · 14,5 кг');
    await _tap(tester, find.widgetWithText(Tab, 'Склады'));
    await _tap(tester, find.text('Товары заканчиваются · 1'));
    expect(find.textContaining('До максимума ещё 5,5 кг'), findsOneWidget);
    await _tap(tester, find.text('Закрыть'));
    await store.saveSupplyStorageStock(
      Role.supply,
      groupId: 5,
      productId: 3,
      quantity: 20,
      unit: 'кг',
    );
    await tester.pumpAndSettle();
    expect(messages.last, isEmpty);
    await store.saveSupplyProduct(
      _actor,
      id: 3,
      name: 'Мука',
      unit: 'кг',
      orderUnit: 'мешок',
      supplierIds: {2},
      branchIds: {1},
      stockLimits: (minimum: 0, maximum: 20),
    );
    await store.saveSupplyStorageStock(
      Role.supply,
      groupId: 5,
      productId: 3,
      quantity: 0,
      unit: 'кг',
    );
    await store.saveSupplyStorageStock(
      Role.supply,
      groupId: 6,
      productId: 3,
      quantity: 0,
      unit: 'кг',
    );
    expect(store.lowSupplyStock(Role.supply).single.quantity, 0);
    expect(messages.last, 'Мука · 0 кг');
  });

  testWidgets('filters supplier schedules and keeps each draft separate', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final store = _store(multiple: true);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SupplyOrdersPage(
            store: store,
            device: const OptimaPlatform(),
            branches: store.supplyBranches(_actor),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final branch = find.byKey(const ValueKey('order-branch-0'));
    await _tap(tester, branch);
    await _tap(tester, find.text('Лободы').last);
    final market = find.byKey(const PageStorageKey('order-supplier-tile-2'));
    final north = find.byKey(const PageStorageKey('order-supplier-tile-9'));
    expect(market, findsOneWidget);
    expect(north, findsOneWidget);

    final flour = find.byKey(const PageStorageKey('order-quantity-1-2-3'));
    await _openOrder(tester);
    await tester.enterText(flour, '2');
    await tester.pumpAndSettle();
    await _closeOrder(tester);
    await _openOrder(tester, 9);
    expect(find.text('Остаток 0 кг'), findsOneWidget);
    final sugar = find.byKey(const PageStorageKey('order-quantity-1-9-10'));
    await tester.enterText(sugar, '7');
    await tester.pumpAndSettle();
    await _closeOrder(tester);

    final search = find.byKey(const PageStorageKey('order-supplier-search'));
    await tester.enterText(search, 'рТО');
    await tester.pumpAndSettle();
    expect(market, findsNothing);
    expect(north, findsOneWidget);
    await _openOrder(tester, 9);
    final sugarInput = find.descendant(
      of: sugar,
      matching: find.byType(EditableText),
    );
    expect(tester.widget<EditableText>(sugarInput).controller.text, '7');
    await _closeOrder(tester);

    await tester.enterText(search, '');
    await tester.pumpAndSettle();
    await _tap(tester, find.byKey(const ValueKey('order-filter-orderDays')));
    await _tap(tester, find.text('Пн').last);
    expect(market, findsOneWidget);
    expect(north, findsNothing);
    await _openOrder(tester);
    final flourInput = find.descendant(
      of: flour,
      matching: find.byType(EditableText),
    );
    expect(tester.widget<EditableText>(flourInput).controller.text, '2');
    await _closeOrder(tester);

    await _tap(tester, find.byKey(const ValueKey('order-filter-deliveryDays')));
    await _tap(tester, find.text('Чт').last);
    expect(market, findsNothing);
    expect(north, findsNothing);
  });

  testWidgets(
    'scrolls expanded warehouses and unassigned products above the navigation bar',
    (tester) async {
      final store = _store(many: true);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SupplyPage(
              store: store,
              device: const OptimaPlatform(),
              branches: store.supplyBranches(_actor),
              edit: null,
              openChat: null,
              reorderBranches: null,
            ),
            bottomNavigationBar: NavigationBar(
              destinations: const [
                NavigationDestination(
                  icon: Icon(Icons.inventory_2_outlined),
                  label: 'Снабжение',
                ),
                NavigationDestination(
                  icon: Icon(Icons.chat_bubble_outline),
                  label: 'Чаты',
                ),
              ],
            ),
          ),
        ),
      );
      await _tap(tester, find.text('Склады'));

      await _tap(tester, find.text('Основной склад'));
      final page = find.byKey(const PageStorageKey('storage-page-scroll'));
      final scroll = find
          .descendant(of: page, matching: find.byType(Scrollable))
          .first;
      await tester.scrollUntilVisible(
        find.text('Филиал не выбран'),
        440,
        scrollable: scroll,
        maxScrolls: 20,
      );
      await _tap(tester, find.text('Филиал не выбран'));
      await tester.scrollUntilVisible(
        find.text('Товары без склада'),
        250,
        scrollable: scroll,
        maxScrolls: 5,
      );
      await _tap(tester, find.text('Товары без склада'));
      await tester.scrollUntilVisible(
        find.text('Последний товар без склада'),
        250,
        scrollable: scroll,
        maxScrolls: 5,
      );
      await tester.pumpAndSettle();
      expect(
        tester.getBottomRight(find.text('Последний товар без склада')).dy,
        lessThan(tester.getTopLeft(find.byType(NavigationBar)).dy),
      );
      expect(tester.takeException(), isNull);
    },
  );
}
