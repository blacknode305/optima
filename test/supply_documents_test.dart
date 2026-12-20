import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:optima/model.dart';
import 'package:optima/platform.dart';
import 'package:optima/supply_page.dart';

const actor = Role.development;
const snapshot = {
  'format': 'dashboardx-data-snapshot-v1',
  'data': {
    'declarations': [
      {
        'id': 'doc-1',
        'documentType': 'eaeu',
        'documentNumber': 'ЕАЭС 123',
        'applicantName': 'Оптима',
        'manufacturerName': 'Изготовитель',
        'startDate': '2024-01-01',
        'endDate': '2024-12-01',
        'productItems': ['Мука', 'Товар из исходника'],
        'attachments': [
          {'name': 'original.jpg', 'size': 100},
        ],
      },
      {
        'id': 'doc-2',
        'documentType': 'veterinary',
        'documentNumber': 'ВЕТ 321',
        'productItems': ['Мука'],
        'endDate': '2099-12-31',
      },
    ],
  },
};

Future<OptimaStore> seededStore() async {
  final store = OptimaStore((_) async {});
  await store.saveSupplyProduct(
    actor,
    name: 'Мука',
    unit: 'кг',
    orderUnit: 'кг',
    supplierIds: {},
    branchIds: {},
  );
  return store;
}

void main() {
  test(
    'links documents and places a product atomically only in its own branches',
    () async {
      final store = OptimaStore((_) async {});
      for (final (index, role) in supplyRoles.take(3).indexed) {
        await store.saveSupplyBranch(
          actor,
          name: 'Филиал ${index + 1}',
          address: 'Адрес',
          city: 'Город',
          contact: 'Контакт',
          phone: '+7 700 000 0000',
          supplier: role,
          chatTitle: 'Снабжение ${index + 1}',
          existingChat: null,
        );
      }
      final branches = store.supplyBranches(actor);
      for (final branch in branches) {
        await store.saveSupplyStorageGroup(
          actor,
          branchId: branch.id,
          name: 'Склад ${branch.id}',
        );
      }
      final assigned = branches.take(2).map((branch) => branch.id).toSet();
      await store.saveSupplyProduct(
        actor,
        name: 'Другой товар',
        unit: 'кг',
        orderUnit: 'кг',
        supplierIds: {},
        branchIds: assigned,
      );
      final catalog = store.supplyCatalog(actor);
      final product = catalog.products.single;
      final warehouses = {
        for (final row in catalog.storageGroups)
          if (!row.isUnassigned) row.branchId!: row.id,
      };
      await expectLater(
        store.placeProductInBranchWarehouses(actor, product.id, warehouses),
        throwsA(isA<OptimaError>()),
      );
      expect(
        store
            .supplyCatalog(actor)
            .storageGroups
            .where((row) => !row.isUnassigned)
            .expand((row) => row.productIds),
        isEmpty,
      );
      await store.placeProductInBranchWarehouses(actor, product.id, {
        for (final id in assigned) id: warehouses[id]!,
      });
      expect(
        store
            .supplyCatalog(actor)
            .storageGroups
            .where(
              (row) => !row.isUnassigned && row.productIds.contains(product.id),
            )
            .map((row) => row.branchId)
            .toSet(),
        assigned,
      );
      await store.applySupplyDocuments(
        actor,
        store.inspectSupplyDocuments(actor, jsonEncode(snapshot)),
      );
      final document = store.supplyCatalog(actor).declarations.first;
      await store.linkProductToSupplyDocuments(actor, product.id, {
        document.id,
      });
      expect(
        store
            .supplyCatalog(actor)
            .declarations
            .singleWhere((row) => row.id == document.id)
            .productIds,
        {product.id},
      );
    },
  );

  test(
    'adds typed DashboardX documents and round-trips photos and numbers',
    () async {
      final store = await seededStore();
      final batch = store.inspectSupplyDocuments(actor, jsonEncode(snapshot));
      expect(batch.count, 2);
      expect(await store.applySupplyDocuments(actor, batch), (
        added: 2,
        skipped: 0,
        linked: 2,
      ));
      expect(await store.applySupplyDocuments(actor, batch), (
        added: 0,
        skipped: 2,
        linked: 0,
      ));
      final old = store
          .supplyCatalog(actor)
          .declarations
          .singleWhere((row) => row.type == SupplyDocumentType.eaeu);
      expect(old.referenceFiles, ['original.jpg']);
      expect(old.productNames, ['Мука', 'Товар из исходника']);
      expect(old.details['manufacturerName'], 'Изготовитель');
      final directory = await Directory.systemTemp.createTemp(
        'optima-document-test-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final payload = [255, 216, 255, 217];
      const photo = ChatAttachment(
        '12345678-1234-1234-1234-123456789abc.jpg',
        'scan.jpg',
        AttachmentKind.image,
        'image/jpeg',
        4,
      );
      await File.fromUri(directory.uri.resolve(photo.storageKey))
          .writeAsBytes(payload);
      await store.saveSupplyDeclaration(
        actor,
        id: old.id,
        organization: old.organization,
        productIds: old.productIds,
        supplierId: null,
        internalNumber: '014',
        attachments: [photo],
      );
      final copy = await store.exportDatabase(actor, directory, directory);
      final restored = OptimaStore((_) async {});
      final dest = await directory.createTemp('restore-');
      await restored.importDatabase(
        actor,
        await restored.inspectDatabase(actor, copy),
        dest,
      );
      final imported = restored
          .supplyCatalog(actor)
          .declarations
          .singleWhere((row) => row.type == SupplyDocumentType.eaeu);
      expect(imported.internalNumber, '014');
      expect(imported.documentNumber, 'ЕАЭС 123');
      expect(imported.endDate, DateTime(2024, 12, 1));
      expect(imported.attachments.single.kind, AttachmentKind.image);
      expect(
        await File.fromUri(
          dest.uri.resolve(imported.attachments.single.storageKey),
        ).readAsBytes(),
        payload,
      );
      final other = restored
          .supplyCatalog(actor)
          .declarations
          .singleWhere((row) => row.type == SupplyDocumentType.veterinary);
      await expectLater(
        restored.saveSupplyDeclaration(
          actor,
          id: other.id,
          organization: '',
          productIds: other.productIds,
          supplierId: null,
          internalNumber: '014',
        ),
        throwsA(
          isA<OptimaError>().having(
            (value) => value.code,
            'code',
            'documentInternalNumberInUse',
          ),
        ),
      );
      expect(
        await restored.deleteSupplyDocument(actor, imported.id),
        hasLength(1),
      );
    },
  );

  testWidgets(
    'saves multiple warehouses with the product and keeps its counted stock',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(640, 990);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final store = OptimaStore((_) async {});
      for (final (index, role) in supplyRoles.take(2).indexed) {
        await store.saveSupplyBranch(
          actor,
          name: 'Филиал ${index + 1}',
          address: 'Адрес',
          city: 'Город',
          contact: 'Контакт',
          phone: '+7 700 000 0000',
          supplier: role,
          chatTitle: 'Снабжение ${index + 1}',
          existingChat: null,
        );
      }
      final branches = store.supplyBranches(actor);
      final branchId = branches.first.id;
      for (final (name, id) in [
        ('Холодильник', branchId),
        ('Кладовая', branchId),
        ('Другой склад', branches.last.id),
      ]) {
        await store.saveSupplyStorageGroup(actor, branchId: id, name: name);
      }
      await store.saveSupplyProduct(
        actor,
        name: 'Мука',
        unit: 'кг',
        orderUnit: 'кг',
        supplierIds: {},
        branchIds: {branchId},
      );
      final product = store.supplyCatalog(actor).products.single;
      final unassigned = store
          .supplyCatalog(actor)
          .storageGroups
          .singleWhere(
            (group) => group.isUnassigned && group.branchId == branchId,
          );
      await store.saveSupplyStorageStock(
        actor,
        groupId: unassigned.id,
        productId: product.id,
        quantity: 7,
        unit: 'кг',
      );
      final outside = store
          .supplyCatalog(actor)
          .storageGroups
          .singleWhere((group) => group.name == 'Другой склад');
      await expectLater(
        store.saveSupplyProduct(
          actor,
          id: product.id,
          name: 'У товара новое имя',
          unit: 'кг',
          orderUnit: 'кг',
          supplierIds: {},
          branchIds: {branchId},
          warehouseIds: {outside.id},
        ),
        throwsA(isA<OptimaError>()),
      );
      expect(store.supplyCatalog(actor).products.single.name, 'Мука');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SupplyPage(
              store: store,
              device: const OptimaPlatform(),
              branches: branches,
              edit: null,
              openChat: null,
              reorderBranches: null,
            ),
          ),
        ),
      );
      await tester.tap(find.text('Товары'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Мука'));
      await tester.pumpAndSettle();
      final edit = find.byIcon(Icons.edit_outlined);
      await tester.ensureVisible(edit);
      await tester.tap(edit);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(FilterChip, 'Другой склад'), findsNothing);
      for (final name in ['Холодильник', 'Кладовая']) {
        final chip = find.widgetWithText(FilterChip, name);
        await tester.ensureVisible(chip);
        await tester.tap(chip);
        await tester.pumpAndSettle();
        expect(tester.widget<FilterChip>(chip).selected, isTrue);
      }
      await tester.tap(find.widgetWithText(FilledButton, 'Сохранить'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      final placed = store
          .supplyCatalog(actor)
          .storageGroups
          .where((group) => group.productIds.contains(product.id));
      expect(
        placed.where((group) => !group.isUnassigned).map((group) => group.name),
        unorderedEquals(['Холодильник', 'Кладовая']),
      );
      expect(
        placed
            .where((group) => group.stock[product.id]?.quantity != null)
            .map((group) => (group.id, group.stock[product.id]!.quantity)),
        [(unassigned.id, 7)],
      );
    },
  );

  testWidgets(
    'shows document numbers in products and filters the document tabs',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(640, 990);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final store = await seededStore();
      await store.applySupplyDocuments(
        actor,
        store.inspectSupplyDocuments(actor, jsonEncode(snapshot)),
      );
      final first = store
          .supplyCatalog(actor)
          .declarations
          .singleWhere((row) => row.type == SupplyDocumentType.eaeu);
      await store.saveSupplyDeclaration(
        actor,
        id: first.id,
        organization: first.organization,
        productIds: first.productIds,
        supplierId: null,
        internalNumber: '014',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SupplyPage(
              store: store,
              device: const OptimaPlatform(),
              branches: const [],
              edit: null,
              openChat: null,
              reorderBranches: null,
            ),
          ),
        ),
      );
      await tester.tap(find.text('Товары'));
      await tester.pumpAndSettle();
      expect(find.textContaining('ЕАЭС 123 · #014'), findsOneWidget);
      await tester.ensureVisible(find.widgetWithText(Tab, 'Декларации'));
      await tester.tap(find.widgetWithText(Tab, 'Декларации'));
      await tester.pumpAndSettle();
      final search = find.widgetWithText(
        TextField,
        'Поиск по номеру или товару',
      );
      await tester.enterText(search, '014');
      await tester.pumpAndSettle();
      await tester.tap(find.text('ЕАЭС 123 · #014'));
      await tester.pumpAndSettle();
      expect(find.text('• Товар из исходника'), findsOneWidget);
      await tester.enterText(search, '');
      await tester.tap(find.widgetWithText(ChoiceChip, 'Ветсправки'));
      await tester.pumpAndSettle();
      expect(find.text('ВЕТ 321'), findsOneWidget);
      final term = find.byType(DropdownButtonFormField<SupplyDocumentTerm>);
      await tester.tap(term);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Истёк').last);
      await tester.pumpAndSettle();
      expect(find.text('ВЕТ 321'), findsNothing);
    },
  );
}
