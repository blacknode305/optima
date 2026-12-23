part of 'model.dart';

const _maxOrderTotal = 9007199254740991;
const _maxOrderUnits = 1000000000; // 1 000 000 units at three decimal places.
const _orderScale = 1000;

class SupplyOrderInput {
  const SupplyOrderInput({
    required this.productId,
    required this.quantityMilli,
    this.unitsPerOrderMilli,
    this.orderUnit,
    this.priceTenThousandths,
    this.offerId,
  });

  final int productId;
  final int quantityMilli;
  final int? unitsPerOrderMilli;
  final String? orderUnit;
  final int? priceTenThousandths;
  final String? offerId;
}

class SupplyReceiptPosting {
  const SupplyReceiptPosting({
    required this.groupId,
    required this.unit,
    required this.quantity,
  });

  final int groupId;
  final String unit;
  final num quantity;

  Json _toJson() => {'groupId': groupId, 'unit': unit, 'quantity': quantity};

  static SupplyReceiptPosting? _parse(Object? raw) {
    if (raw is! Json ||
        !_orderId(raw['groupId']) ||
        !_validText(raw['unit'], 24) ||
        !_validReceiptQuantity(raw['quantity']))
      return null;
    return SupplyReceiptPosting(
      groupId: raw['groupId'] as int,
      unit: raw['unit'] as String,
      quantity: raw['quantity'] as num,
    );
  }
}

typedef SupplyReceiptDestination = ({int groupId, String unit, num? actual});

class SupplyOrderLine {
  const SupplyOrderLine._({
    required this.productId,
    required this.name,
    this.manufacturer,
    required this.unit,
    required this.orderUnit,
    required this.quantityMilli,
    required this.unitsPerOrderMilli,
    required this.unitPrice,
    this.receipt,
    this.offerId,
    this.offerName,
    this.batchName,
    this.declarationNumbers = const [],
    this.approxWeightMilli,
    int? factorOverride,
    int? priceOverride,
  }) : _factorOverride = factorOverride,
       _priceOverride = priceOverride;

  final int productId;
  final String name;
  final String? manufacturer;
  final String unit;
  final String orderUnit;
  final int quantityMilli;
  final int? unitsPerOrderMilli;
  final SupplyUnitPrice? unitPrice;
  final SupplyReceiptPosting? receipt;
  final String? offerId, offerName, batchName;
  final List<String> declarationNumbers;
  final int? approxWeightMilli;
  int? get priceMinorUnits => unitPrice?.minorUnits;
  final int? _factorOverride;
  final int? _priceOverride;

  String receiptUnit(String? currentUnit) => approxWeightMilli != null
      ? unit
      : currentUnit ?? (unitsPerOrderMilli == null ? orderUnit : unit);

  num? quantityInStockUnit(String stockUnit, [int? quantity]) {
    final milli = quantity ?? quantityMilli;
    if (milli == 0) return 0;
    if (sameSupplyOrderUnit(orderUnit, stockUnit)) return milli / _orderScale;
    final factor = unitsPerOrderMilli;
    if (factor == null || !sameSupplyOrderUnit(unit, stockUnit)) return null;
    return milli * factor / (_orderScale * _orderScale);
  }

  num? get convertedPriceQuantity =>
      sameSupplyOrderUnit(unit, orderUnit) ? null : quantityInStockUnit(unit);

  SupplyOrderLine _withQuantity(int quantity, SupplyReceiptPosting? posting) =>
      SupplyOrderLine._(
        productId: productId,
        name: name,
        manufacturer: manufacturer,
        unit: unit,
        orderUnit: orderUnit,
        quantityMilli: quantity,
        unitsPerOrderMilli: unitsPerOrderMilli,
        unitPrice: unitPrice,
        receipt: posting,
        offerId: offerId,
        offerName: offerName,
        batchName: batchName,
        declarationNumbers: declarationNumbers,
        approxWeightMilli: approxWeightMilli,
      );

  SupplyOrderLine _forActor(Role actor) => actor == Role.development
      ? this
      : SupplyOrderLine._(
          productId: productId,
          name: name,
          manufacturer: manufacturer,
          unit: unit,
          orderUnit: orderUnit,
          quantityMilli: quantityMilli,
          unitsPerOrderMilli: unitsPerOrderMilli,
          unitPrice: null,
          receipt: receipt,
          offerId: offerId,
          offerName: offerName,
          batchName: batchName,
          declarationNumbers: declarationNumbers,
          approxWeightMilli: approxWeightMilli,
        );

  bool get amountTooLarge =>
      _unboundedAmount?.compareTo(BigInt.from(_maxOrderTotal)) == 1;

  BigInt? get _unboundedAmount {
    if (receipt case final SupplyReceiptPosting posting
        when approxWeightMilli != null &&
            sameSupplyOrderUnit(posting.unit, unit)) {
      return _amountFor((posting.quantity * _orderScale).round(), _orderScale);
    }
    return _amountFor(quantityMilli, unitsPerOrderMilli);
  }

  int? get approximateAmountMinorUnits {
    if (amountMinorUnits != null || approxWeightMilli == null) return null;
    final estimate = _amountFor(quantityMilli, approxWeightMilli);
    return estimate != null && estimate <= BigInt.from(_maxOrderTotal)
        ? estimate.toInt()
        : null;
  }

  BigInt? _amountFor(int quantity, int? factor) {
    final price = unitPrice?.tenThousandths;
    if (price == null || factor == null) return null;
    final scale = BigInt.from(
      _orderScale * _orderScale * SupplyUnitPrice._perMinorUnit,
    );
    return (BigInt.from(price) * BigInt.from(quantity) * BigInt.from(factor) +
            scale ~/ BigInt.two) ~/
        scale;
  }

  int? get amountMinorUnits =>
      amountTooLarge ? null : _unboundedAmount?.toInt();

  Json _toJson() => {
    'productId': productId,
    'name': name,
    if (manufacturer case final maker?) 'manufacturer': maker,
    if (offerId != null) 'offerId': offerId,
    if (offerName != null) 'offerName': offerName,
    if (batchName != null) 'batchName': batchName,
    if (declarationNumbers.isNotEmpty) 'declarationNumbers': declarationNumbers,
    if (approxWeightMilli != null) 'approxWeightMilli': approxWeightMilli,
    'unit': unit,
    'orderUnit': orderUnit,
    'quantityMilli': quantityMilli,
    'unitsPerOrderMilli': unitsPerOrderMilli,
    if (receipt case final posting?) 'receipt': posting._toJson(),
    if (unitPrice case final price?)
      ...price._toJson('priceMinorUnits')
    else
      'priceMinorUnits': null,
  };

  static SupplyOrderLine? _parse(Object? raw) {
    if (raw is! Json ||
        !_orderId(raw['productId']) ||
        !_validText(raw['name'], 100) ||
        (raw['manufacturer'] != null &&
            !_validManufacturer(raw['manufacturer'])) ||
        !_validText(raw['unit'], 24) ||
        !_validText(raw['orderUnit'], 24) ||
        !_orderQuantity(raw['quantityMilli']) ||
        (raw['unitsPerOrderMilli'] != null &&
            !_orderQuantity(raw['unitsPerOrderMilli']))) {
      return null;
    }
    final price = SupplyUnitPrice._fromJson(raw, 'priceMinorUnits');
    final receipt = SupplyReceiptPosting._parse(raw['receipt']);
    final documents = raw['declarationNumbers'] ?? const [];
    if ((raw['offerId'] != null && !_validText(raw['offerId'], 80)) ||
        (raw['offerName'] != null && !_validText(raw['offerName'], 100)) ||
        (raw['batchName'] != null && !_validText(raw['batchName'], 80)) ||
        (raw['approxWeightMilli'] != null &&
            (!_orderQuantity(raw['approxWeightMilli']) ||
                raw['unitsPerOrderMilli'] != null)) ||
        documents is! List ||
        documents.length > 100 ||
        documents.any((number) => !_validText(number, 100)))
      return null;
    if (raw['receipt'] != null && receipt == null) return null;
    if (price == null &&
        (raw['priceMinorUnits'] != null ||
            raw[SupplyUnitPrice._preciseField] != null)) {
      return null;
    }
    final line = SupplyOrderLine._(
      productId: raw['productId'] as int,
      name: raw['name'] as String,
      manufacturer: raw['manufacturer'] as String?,
      unit: raw['unit'] as String,
      orderUnit: raw['orderUnit'] as String,
      quantityMilli: raw['quantityMilli'] as int,
      unitsPerOrderMilli: raw['unitsPerOrderMilli'] as int?,
      unitPrice: price,
      receipt: receipt,
      offerId: raw['offerId'] as String?,
      offerName: raw['offerName'] as String?,
      batchName: raw['batchName'] as String?,
      declarationNumbers: documents.cast<String>(),
      approxWeightMilli: raw['approxWeightMilli'] as int?,
    );
    if (line.amountTooLarge ||
        (sameSupplyOrderUnit(line.unit, line.orderUnit) &&
            line.unitsPerOrderMilli != _orderScale)) {
      return null;
    }
    return line;
  }
}

class SupplyOrder {
  SupplyOrder._({
    this.id,
    required this.branchId,
    required this.branchName,
    required this.supplierId,
    required this.supplierName,
    required this.confirmedAt,
    required this.expectedDay,
    required this.hasDeliverySchedule,
    required Iterable<SupplyOrderLine> lines,
    this.receivedAt,
  }) : lines = List.unmodifiable(lines);

  final int? id;
  final int branchId;
  final String branchName;
  final int supplierId;
  final String supplierName;
  final DateTime confirmedAt;
  final DateTime expectedDay;
  final bool hasDeliverySchedule;
  final List<SupplyOrderLine> lines;
  final DateTime? receivedAt;

  bool get hasStockReceipt => lines.any((line) => line.receipt != null);

  int get pricedLines =>
      lines.where((line) => line.amountMinorUnits != null).length;

  BigInt get _total => lines.fold(
    BigInt.zero,
    (total, line) => total + BigInt.from(line.amountMinorUnits ?? 0),
  );

  int? get totalMinorUnits =>
      pricedLines == 0 || _total > BigInt.from(_maxOrderTotal)
      ? null
      : _total.toInt();

  SupplyOrder _forActor(Role actor) {
    if (actor == Role.development) return this;
    return SupplyOrder._(
      id: id,
      branchId: branchId,
      branchName: branchName,
      supplierId: supplierId,
      supplierName: supplierName,
      confirmedAt: confirmedAt,
      expectedDay: expectedDay,
      hasDeliverySchedule: hasDeliverySchedule,
      receivedAt: receivedAt,
      lines: [for (final line in lines) line._forActor(actor)],
    );
  }

  Json _toJson({int? savedId}) => {
    if ((savedId ?? id) case final orderId?) 'id': orderId,
    'branchId': branchId,
    'branchName': branchName,
    'supplierId': supplierId,
    'supplierName': supplierName,
    'confirmedAt': confirmedAt.millisecondsSinceEpoch,
    'expectedDay': supplyOrderDateKey(expectedDay),
    'hasDeliverySchedule': hasDeliverySchedule,
    'lines': lines.map((line) => line._toJson()).toList(),
    if (receivedAt case final date?) 'receivedAt': date.millisecondsSinceEpoch,
  };

  static SupplyOrder? parse(Object? raw) {
    if (raw is! Json ||
        !_orderId(raw['id']) ||
        !_orderId(raw['branchId']) ||
        !_validText(raw['branchName'], 50) ||
        !_orderId(raw['supplierId']) ||
        !_validText(raw['supplierName'], 100) ||
        !_validTimestamp(raw['confirmedAt']) ||
        raw['hasDeliverySchedule'] is! bool ||
        (raw['receivedAt'] != null && !_validTimestamp(raw['receivedAt']))) {
      return null;
    }
    final dateKey = raw['expectedDay'];
    final date = dateKey is String ? DateTime.tryParse(dateKey) : null;
    final rows = raw['lines'];
    if (date == null ||
        supplyOrderDateKey(date) != dateKey ||
        rows is! List ||
        rows.isEmpty) {
      return null;
    }
    final lines = <SupplyOrderLine>[];
    final ids = <int>{};
    for (final row in rows) {
      final line = SupplyOrderLine._parse(row);
      if (line == null || !ids.add(line.productId)) return null;
      lines.add(line);
    }
    final received = raw['receivedAt'] as int?;
    final confirmed = raw['confirmedAt'] as int;
    if (received != null && received < confirmed) return null;
    if (received == null && lines.any((line) => line.receipt != null))
      return null;
    final order = SupplyOrder._(
      id: raw['id'] as int,
      branchId: raw['branchId'] as int,
      branchName: raw['branchName'] as String,
      supplierId: raw['supplierId'] as int,
      supplierName: raw['supplierName'] as String,
      confirmedAt: DateTime.fromMillisecondsSinceEpoch(confirmed),
      expectedDay: date,
      hasDeliverySchedule: raw['hasDeliverySchedule'] as bool,
      receivedAt: received == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(received),
      lines: lines,
    );
    return order._total <= BigInt.from(_maxOrderTotal) ? order : null;
  }
}

bool _orderId(Object? value) => value is int && value > 0;
bool _orderQuantity(Object? value) =>
    value is int && value > 0 && value <= _maxOrderUnits;
bool _validReceiptQuantity(Object? value) =>
    value is num && value.isFinite && value >= 0 && value <= 1e12;

bool sameSupplyOrderUnit(String first, String second) =>
    first.trim().toLowerCase() == second.trim().toLowerCase();

String supplyOrderDateKey(DateTime day) =>
    '${day.year.toString().padLeft(4, '0')}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';

DateTime nextSupplyDelivery(DateTime orderedAt, Set<int> deliveryDays) {
  final local = orderedAt.toLocal();
  final tomorrow = DateTime(local.year, local.month, local.day + 1);
  if (deliveryDays.isEmpty) return tomorrow;
  for (var offset = 1; offset <= 7; offset++) {
    final day = DateTime(local.year, local.month, local.day + offset);
    if (deliveryDays.contains(day.weekday)) return day;
  }
  return tomorrow;
}

bool supplyProductCanOrder(
  SupplyProduct product,
  int supplierId,
  int branchId,
) =>
    product.supplierIds.contains(supplierId) &&
    product.branchIds.contains(branchId) &&
    (product.supplierBranchIds[supplierId]?.contains(branchId) ?? true);

bool supplySupplierServesBranch(SupplySupplier supplier, int branchId) =>
    supplier.schedules.isEmpty || supplier.schedules.containsKey(branchId);

bool supplySupplierTakesOrdersOn(
  SupplySupplier supplier,
  int branchId,
  int weekday,
) => supplier.schedules[branchId]?.orderDays.contains(weekday) == true;

String supplyPriceUnit(SupplyProduct product) =>
    product.unit.trim().isEmpty ? 'шт' : product.unit.trim();

String supplyOrderUnit(SupplyProduct product) =>
    product.orderUnit.trim().isEmpty
    ? supplyPriceUnit(product)
    : product.orderUnit.trim();

List<String> supplyOrderUnits(SupplyProduct product) {
  final units = <String, String>{};
  for (final unit in [
    supplyOrderUnit(product),
    supplyPriceUnit(product),
    ...product.additionalOrderUnits,
  ]) {
    final name = unit.trim();
    if (name.isNotEmpty) units.putIfAbsent(name.toLowerCase(), () => name);
  }
  return units.values.toList();
}

/// A blank field is omitted. Positive quantities use up to three decimals.
int? parseSupplyOrderQuantity(String raw) {
  final text = raw.trim().replaceAll(',', '.');
  if (!RegExp(r'^\d{1,7}(?:\.\d{1,3})?$').hasMatch(text)) return null;
  final parts = text.split('.');
  final milli =
      int.parse(parts.first) * _orderScale +
      (parts.length == 2 ? int.parse(parts.last.padRight(3, '0')) : 0);
  return milli >= 0 && milli <= _maxOrderUnits ? milli : null;
}

int? supplyOrderLineAmount(
  SupplyProduct product,
  SupplyOrderInput input, {
  required int supplierId,
}) => supplyOrderLineForInput(
  product,
  input,
  supplierId: supplierId,
).amountMinorUnits;

bool supplyOrderLineAmountTooLarge(
  SupplyProduct product,
  SupplyOrderInput input, {
  required int supplierId,
}) => supplyOrderLineForInput(
  product,
  input,
  supplierId: supplierId,
).amountTooLarge;

SupplyOrderLine supplyOrderLineForInput(
  SupplyProduct product,
  SupplyOrderInput input, {
  required int supplierId,
  Map<int, String> documentNumbers = const {},
  Iterable<int> productDocuments = const [],
}) {
  final primary = product.termsFor(supplierId);
  product = product.forSupplier(supplierId, input.offerId);
  final unit = supplyPriceUnit(product);
  final preferred = supplyOrderUnit(product);
  final requested = input.orderUnit;
  final orderUnit = requested == null
      ? preferred
      : supplyOrderUnits(product)
            .where((option) => sameSupplyOrderUnit(option, requested))
            .firstOrNull;
  if (orderUnit == null) throw const OptimaError('orderUnitUnavailable');
  final offer = input.offerId == null
      ? null
      : product
            .offersForSupplier(supplierId)
            .where((row) => row.id == input.offerId)
            .firstOrNull;
  if (input.offerId != null && offer == null)
    throw const OptimaError('orderPriceUnavailable');
  final approximateWeight =
      (offer?.terms == null || product.unitsPerOrderMilli == null) &&
          offer?.approxWeightMilli != null &&
          {'кг', 'kg'}.contains(unit.trim().toLowerCase()) &&
          {
            'ящ',
            'ящик',
            'кор',
            'короб',
            'коробка',
            'box',
            'case',
          }.contains(orderUnit.trim().toLowerCase().replaceAll('.', ''))
      ? offer!.approxWeightMilli
      : null;
  final prices = product.pricesForSupplier(supplierId);
  final requestedPrice = input.priceTenThousandths;
  final price = offer != null
      ? offer.price
      : requestedPrice == null
      ? prices.firstOrNull
      : prices
            .where((price) => price.tenThousandths == requestedPrice)
            .firstOrNull;
  if (requestedPrice != null && price == null)
    throw const OptimaError('orderPriceUnavailable');
  return SupplyOrderLine._(
    productId: product.id,
    name: product.name,
    manufacturer: offer != null && offer.manufacturer.isNotEmpty
        ? offer.manufacturer
        : product.manufacturer,
    offerId: offer?.id,
    offerName: offer?.name,
    batchName: offer?.batch.isNotEmpty == true ? offer!.batch : null,
    declarationNumbers: [
      for (final id
          in offer != null &&
                  (offer.terms != null || offer.documentIds.isNotEmpty)
              ? offer.documentIds
              : (primary?['documentIds'] as List?)?.cast<int>() ??
                    productDocuments)
        if (documentNumbers[id] case final number?) number,
    ],
    approxWeightMilli: approximateWeight,
    unit: unit,
    orderUnit: orderUnit,
    quantityMilli: input.quantityMilli,
    unitsPerOrderMilli: approximateWeight != null
        ? null
        : sameSupplyOrderUnit(unit, orderUnit)
        ? _orderScale
        : input.unitsPerOrderMilli ??
              (sameSupplyOrderUnit(orderUnit, preferred)
                  ? product.unitsPerOrderMilli
                  : null),
    unitPrice: price,
    factorOverride: input.unitsPerOrderMilli,
    priceOverride: requestedPrice,
  );
}

extension OptimaSupplyOrders on OptimaStore {
  bool get includeSupplyOrderPricesInMessages =>
      _state['includeSupplyOrderPricesInMessages'] == true;

  bool includeSupplyOrderManufacturerInMessages(Role actor) {
    _checkSupplyWorkspaceAccess(actor);
    final options = _state['includeSupplyOrderManufacturerInMessages'];
    return options is Json && options[actor.name] == true;
  }

  Future<void> setSupplyOrderMessageOptions(
    Role actor, {
    required bool includeManufacturer,
    bool? includePrices,
  }) {
    _checkSupplyWorkspaceAccess(actor);
    if (includePrices != null) _checkSupplyAccess(actor);
    return _write((draft) {
      final options = draft['includeSupplyOrderManufacturerInMessages'];
      final choices = options is Json ? options : <String, dynamic>{};
      choices[actor.name] = includeManufacturer;
      draft['includeSupplyOrderManufacturerInMessages'] = choices;
      if (includePrices != null)
        draft['includeSupplyOrderPricesInMessages'] = includePrices;
    });
  }

  Future<void> setSupplyOrderMessagePrices(Role actor, bool includePrices) {
    _checkSupplyAccess(actor);
    return _write((draft) {
      draft['includeSupplyOrderPricesInMessages'] = includePrices;
    });
  }

  Future<void> reorderSupplyOrderProducts(
    Role actor,
    int supplierId,
    List<int> productIds,
  ) {
    _checkSupplyAccess(actor);
    final order = List<int>.of(productIds);
    return _write((draft) {
      final supplier = _catalogRecords(
        draft,
        'suppliers',
      ).where((row) => row['id'] == supplierId).firstOrNull;
      if (supplier == null) throw _missingSupplyReference;
      final linked = {
        for (final row in _catalogRecords(draft, 'products'))
          if (_catalogIntSet(
            row,
            'supplierIds',
            'supplierId',
          ).contains(supplierId))
            row['id'] as int,
      };
      if (order.length != linked.length ||
          order.toSet().length != linked.length ||
          !linked.containsAll(order)) {
        throw _invalidCatalogRecord;
      }
      supplier['orderProductIds'] = order;
    });
  }

  SupplyCatalog supplyOrderCatalog(Role actor) {
    _checkSupplyWorkspaceAccess(actor);
    if (actor == Role.development) return supplyCatalog(actor);
    final branchIds = supplyBranches(actor).map((branch) => branch.id).toSet();
    final schedules = <int, Json>{};
    final suppliers = <Json>[];
    for (final row in _catalogRecords(_state, 'suppliers')) {
      final configured = row['schedules'] as Json;
      final visible = <String, dynamic>{
        for (final entry in configured.entries)
          if (branchIds.contains(int.tryParse(entry.key)))
            entry.key: entry.value,
      };
      if (configured.isNotEmpty && visible.isEmpty) continue;
      schedules[row['id'] as int] = visible;
      suppliers.add({
        'id': row['id'],
        'name': row['name'],
        'schedules': visible,
        'orderProductIds': row['orderProductIds'],
      });
    }
    final products = <Json>[];
    for (final row in _catalogRecords(_state, 'products')) {
      final product = SupplyProduct.fromJson(row);
      final visibleBranches = product.branchIds.intersection(branchIds);
      if (visibleBranches.isEmpty) continue;
      final supplierIds = product.supplierIds.where((id) {
        final schedule = schedules[id];
        return schedule != null &&
            visibleBranches.any(
              (branch) =>
                  supplyProductCanOrder(product, id, branch) &&
                  (schedule.isEmpty || schedule.containsKey('$branch')),
            );
      }).toList();
      if (supplierIds.isEmpty) continue;
      products.add({
        ...row,
        'supplierTerms': {
          for (final id in supplierIds)
            if (product.termsFor(id) case final terms?) '$id': terms,
        },
        'supplierOffers': {
          for (final id in supplierIds)
            if (product.offersForSupplier(id).isNotEmpty)
              '$id': product
                  .offersForSupplier(id)
                  .map((offer) => offer._toJson(hidePrice: true))
                  .toList(),
        },
        'unitsPerOrderMilli': null,
        'supplierIds': supplierIds,
        'branchIds': visibleBranches.toList(),
        'supplierBranchIds': {
          for (final entry in product.supplierBranchIds.entries)
            if (supplierIds.contains(entry.key))
              '${entry.key}': entry.value
                  .intersection(visibleBranches)
                  .toList(),
        },
      });
    }
    final productsBySupplier = <int, Set<int>>{};
    for (final row in products) {
      for (final id in row['supplierIds'] as List<int>) {
        productsBySupplier.putIfAbsent(id, () => {}).add(row['id'] as int);
      }
    }
    return SupplyCatalog._({
      'supplyCatalog': {
        ..._initialSupplyCatalog(),
        'suppliers': [
          for (final row in suppliers)
            if ((row['schedules'] as Json).isNotEmpty ||
                productsBySupplier.containsKey(row['id']))
              {
                ...row,
                'orderProductIds': [
                  for (final id
                      in (row['orderProductIds'] as List?) ?? const [])
                    if (productsBySupplier[row['id']]?.contains(id) == true) id,
                ],
              },
        ],
        'products': products,
        'storageGroups': _catalogRecords(
          _state,
          'storageGroups',
        ).where((group) => branchIds.contains(group['branchId'])).toList(),
      },
    });
  }

  List<SupplyOrder> supplyOrders(Role actor) {
    return _supplyOrderRows(actor)
        .map(SupplyOrder.parse)
        .whereType<SupplyOrder>()
        .map((order) => order._forActor(actor))
        .toList();
  }

  Set<({int branchId, int supplierId})> supplyOrdersSubmittedOn(
    Role actor,
    DateTime date,
  ) {
    final day = date.toLocal();
    final start = DateTime(day.year, day.month, day.day).millisecondsSinceEpoch;
    final end = DateTime(
      day.year,
      day.month,
      day.day + 1,
    ).millisecondsSinceEpoch;
    return {
      for (final row in _supplyOrderRows(actor))
        if ((row['confirmedAt'], row['branchId'], row['supplierId'])
            case (final int at, final int branchId, final int supplierId)
            when at >= start && at < end)
          (branchId: branchId, supplierId: supplierId),
    };
  }

  Iterable<Json> _supplyOrderRows(Role actor) {
    _checkSupplyWorkspaceAccess(actor);
    final rows = _catalogRecords(_state, 'orders').reversed;
    if (actor == Role.development) return rows;
    final branchIds = supplyBranches(actor).map((branch) => branch.id).toSet();
    return rows.where((row) => branchIds.contains(row['branchId']));
  }

  SupplyOrder quoteSupplyOrder(
    Role actor, {
    required int branchId,
    required int supplierId,
    required List<SupplyOrderInput> inputs,
    DateTime? at,
  }) {
    _checkSupplyBranchAccess(_state, actor, branchId);
    _checkSupplyOrderOverrides(actor, inputs);
    return _quoteSupplyOrder(
      _state,
      actor,
      branchId,
      supplierId,
      inputs,
      at ?? DateTime.now(),
    )._forActor(actor);
  }

  Future<SupplyOrder> confirmSupplyOrder(Role actor, SupplyOrder quote) async {
    _checkSupplyWorkspaceAccess(actor);
    if (quote.id != null) throw const OptimaError('orderChanged');
    late SupplyOrder saved;
    await _write((draft) {
      _checkSupplyBranchAccess(draft, actor, quote.branchId);
      final checked = _quoteSupplyOrder(
        draft,
        actor,
        quote.branchId,
        quote.supplierId,
        [
          for (final line in quote.lines)
            SupplyOrderInput(
              productId: line.productId,
              quantityMilli: line.quantityMilli,
              orderUnit: line.orderUnit,
              offerId: line.offerId,
              priceTenThousandths: actor == Role.development
                  ? line._priceOverride
                  : null,
              unitsPerOrderMilli: actor == Role.development
                  ? line._factorOverride
                  : null,
            ),
        ],
        quote.confirmedAt,
      );
      if (jsonEncode(checked._forActor(actor)._toJson()) !=
          jsonEncode(quote._toJson())) {
        throw const OptimaError('orderChanged');
      }
      final json = checked._toJson(savedId: OptimaStore._nextId(draft));
      _catalogRecords(draft, 'orders').add(json);
      saved = SupplyOrder.parse(json)!;
    });
    return saved._forActor(actor);
  }

  List<SupplyOrderLine> supplyOrderAddableLines(Role actor, SupplyOrder order) {
    _checkSupplyBranchAccess(_state, actor, order.branchId);
    final catalog = SupplyCatalog._(_state);
    final supplier = catalog.suppliers
        .where((supplier) => supplier.id == order.supplierId)
        .firstOrNull;
    if (supplier == null ||
        (actor != Role.development &&
            !supplySupplierServesBranch(supplier, order.branchId))) {
      return const [];
    }
    final ordered = order.lines.map((line) => line.productId).toSet();
    final products = catalog.products
        .where(
          (product) =>
              !ordered.contains(product.id) &&
              supplyProductCanOrder(product, supplier.id, order.branchId),
        )
        .toList();
    supplier.sortOrderProducts(products);
    return [
      for (final product in products)
        supplyOrderLineForInput(
          product,
          SupplyOrderInput(productId: product.id, quantityMilli: 0),
          supplierId: supplier.id,
        )._forActor(actor),
    ];
  }

  Iterable<SupplyStorageGroup> supplyReceiptGroups(
    Role actor,
    int branchId,
    int productId,
  ) {
    _checkSupplyBranchAccess(_state, actor, branchId);
    return supplyStorageCatalog(actor).storageGroups.where(
      (group) =>
          group.branchId == branchId && group.productIds.contains(productId),
    );
  }

  Future<void> receiveSupplyOrder(
    Role actor,
    int orderId, {
    Map<int, SupplyReceiptPosting> postings = const {},
    SupplyOrder? expected,
  }) {
    _checkSupplyWorkspaceAccess(actor);
    return _writeSupplyStorage((draft) {
      final row = _savedOrderRow(draft, actor, orderId);
      final order = SupplyOrder.parse(row)!;
      if (order.hasStockReceipt) return;
      if (expected != null) _requireCurrentOrder(order, expected, actor);
      final lines = <SupplyOrderLine>[];
      final received = DateTime.now().millisecondsSinceEpoch;
      for (final line in order.lines) {
        final posting =
            postings[line.productId] ??
            _receiptPosting(draft, order.branchId, line);
        if (line.approxWeightMilli != null &&
            !sameSupplyOrderUnit(posting.unit, line.unit)) {
          throw const OptimaError('orderReceiptMeasure');
        }
        _adjustReceiptStock(
          draft,
          order.branchId,
          line.productId,
          posting,
          posting.quantity,
          received,
        );
        lines.add(line._withQuantity(line.quantityMilli, posting));
      }
      final confirmed = row['confirmedAt'] as int;
      final candidate = {
        ...row,
        'lines': lines.map((line) => line._toJson()).toList(),
        'receivedAt':
            row['receivedAt'] ?? (received < confirmed ? confirmed : received),
      };
      if (SupplyOrder.parse(candidate) == null)
        throw const OptimaError('orderAmountTooLarge');
      row.addAll(candidate);
    });
  }

  Future<void> editSupplyOrderQuantities(
    Role actor,
    SupplyOrder expected,
    Map<int, int> quantities, {
    Map<int, num> actual = const {},
    List<SupplyOrderInput> additions = const [],
    Map<int, SupplyReceiptDestination> destinations = const {},
  }) {
    _checkSupplyOrderOverrides(actor, additions);
    return _writeSupplyStorage((draft) {
      final row = _savedOrderRow(draft, actor, expected.id);
      final order = SupplyOrder.parse(row)!;
      _requireCurrentOrder(order, expected, actor);
      final newLines = additions.isEmpty
          ? const <SupplyOrderLine>[]
          : _quoteSupplyOrder(
              draft,
              actor,
              order.branchId,
              order.supplierId,
              additions,
              order.confirmedAt,
            ).lines;
      final existingIds = order.lines.map((line) => line.productId).toSet();
      if (newLines.any((line) => existingIds.contains(line.productId))) {
        throw const OptimaError('orderChanged');
      }
      final lines = <SupplyOrderLine>[];
      final now = DateTime.now().millisecondsSinceEpoch;
      final hasStockReceipt = order.hasStockReceipt;
      for (final line in order.lines) {
        final quantity = quantities[line.productId] ?? line.quantityMilli;
        if (quantity != 0 && !_orderQuantity(quantity))
          throw const OptimaError('orderInvalidQuantity');
        var posting = line.receipt;
        if (posting != null) {
          final newQuantity = quantity == 0
              ? 0
              : actual[line.productId] ??
                    (quantity == line.quantityMilli
                        ? posting.quantity
                        : line.quantityInStockUnit(posting.unit, quantity));
          if (!_validReceiptQuantity(newQuantity))
            throw const OptimaError('orderReceiptMeasure');
          final value = newQuantity!;
          final delta = value - posting.quantity;
          if (delta != 0)
            _adjustReceiptStock(
              draft,
              order.branchId,
              line.productId,
              posting,
              delta,
              now,
            );
          posting = SupplyReceiptPosting(
            groupId: posting.groupId,
            unit: posting.unit,
            quantity: value,
          );
        }
        if (quantity > 0) lines.add(line._withQuantity(quantity, posting));
      }
      for (final line in newLines) {
        if (!hasStockReceipt) {
          lines.add(line);
          continue;
        }
        final posting = _receiptPosting(
          draft,
          order.branchId,
          line,
          destinations[line.productId],
        );
        _adjustReceiptStock(
          draft,
          order.branchId,
          line.productId,
          posting,
          posting.quantity,
          now,
        );
        lines.add(line._withQuantity(line.quantityMilli, posting));
      }
      if (lines.isEmpty) throw const OptimaError('orderNoQuantity');
      final candidate = {
        ...row,
        'lines': lines.map((line) => line._toJson()).toList(),
      };
      if (SupplyOrder.parse(candidate) == null)
        throw const OptimaError('orderAmountTooLarge');
      row['lines'] = candidate['lines'];
    });
  }

  Future<void> deleteSupplyOrder(Role actor, int orderId) {
    _checkSupplyAccess(actor);
    return _write((draft) {
      final orders = _catalogRecords(draft, 'orders');
      final index = orders.indexWhere((row) => row['id'] == orderId);
      if (index == -1) throw const OptimaError('orderUnavailable');
      orders.removeAt(index);
    });
  }
}

void _checkSupplyOrderOverrides(Role actor, List<SupplyOrderInput> inputs) {
  if (actor != Role.development &&
      inputs.any(
        (input) =>
            input.unitsPerOrderMilli != null ||
            input.priceTenThousandths != null,
      )) {
    throw const OptimaError('noAccess');
  }
}

Json _savedOrderRow(Json state, Role actor, int? id) {
  _checkSupplyWorkspaceAccess(actor);
  final row = _catalogRecords(
    state,
    'orders',
  ).where((row) => row['id'] == id).firstOrNull;
  if (row == null) throw const OptimaError('orderUnavailable');
  _checkSupplyBranchAccess(state, actor, row['branchId'] as int);
  return row;
}

void _requireCurrentOrder(
  SupplyOrder current,
  SupplyOrder expected,
  Role actor,
) {
  if (jsonEncode(current._forActor(actor)._toJson()) !=
      jsonEncode(expected._toJson())) {
    throw const OptimaError('orderChanged');
  }
}

SupplyReceiptPosting _receiptPosting(
  Json state,
  int branchId,
  SupplyOrderLine line, [
  SupplyReceiptDestination? destination,
]) {
  final candidates = _catalogRecords(state, 'storageGroups')
      .where(
        (group) =>
            group['branchId'] == branchId &&
            (destination == null || group['id'] == destination.groupId) &&
            (group['productIds'] as List).contains(line.productId),
      )
      .toList();
  if (candidates.length != 1) throw const OptimaError('orderReceiptWarehouse');
  final group = candidates.single;
  final existing = (group['stock'] as Json)['${line.productId}'] as Json?;
  final unit = line.receiptUnit(existing?['unit'] as String?);
  final converted = line.quantityInStockUnit(unit);
  if (destination != null &&
      (!sameSupplyOrderUnit(unit, destination.unit) ||
          (converted != null && destination.actual != null))) {
    throw const OptimaError('orderChanged');
  }
  final quantity = converted ?? destination?.actual;
  if (!_validReceiptQuantity(quantity)) {
    throw const OptimaError('orderReceiptMeasure');
  }
  return SupplyReceiptPosting(
    groupId: group['id'] as int,
    unit: unit,
    quantity: quantity!,
  );
}

void _adjustReceiptStock(
  Json state,
  int branchId,
  int productId,
  SupplyReceiptPosting posting,
  num delta,
  int now,
) {
  if (!_validText(posting.unit, 24) || !_validReceiptQuantity(posting.quantity))
    throw const OptimaError('orderReceiptMeasure');
  final group = _catalogRecords(state, 'storageGroups')
      .where(
        (group) =>
            group['id'] == posting.groupId &&
            group['branchId'] == branchId &&
            (group['productIds'] as List).contains(productId),
      )
      .firstOrNull;
  if (group == null) throw const OptimaError('orderReceiptWarehouse');
  final stock = group['stock'] as Json;
  final current = stock['$productId'] as Json?;
  if (current != null &&
      !sameSupplyOrderUnit(current['unit'] as String, posting.unit))
    throw const OptimaError('orderReceiptMeasure');
  final quantity = ((current?['quantity'] as num?) ?? 0) + delta;
  if (quantity < -1e-8 || quantity > 1e12)
    throw const OptimaError('orderReceiptNegative');
  stock['$productId'] = {
    'quantity': quantity <= 0 ? 0 : quantity,
    'unit': posting.unit,
    'updatedAt': now,
  };
}

SupplyOrder _quoteSupplyOrder(
  Json state,
  Role actor,
  int branchId,
  int supplierId,
  List<SupplyOrderInput> inputs,
  DateTime now,
) {
  final branch = (state['branches'] as List)
      .cast<Json>()
      .where((row) => row['id'] == branchId)
      .map(SupplyBranch.fromJson)
      .firstOrNull;
  final catalog = SupplyCatalog._(state);
  final supplier = catalog.suppliers
      .where((item) => item.id == supplierId)
      .firstOrNull;
  if (supplier == null || branch == null) throw _missingSupplyReference;
  if (actor != Role.development &&
      !supplySupplierServesBranch(supplier, branchId))
    throw _missingSupplyReference;
  if (inputs.isEmpty) throw const OptimaError('orderNoQuantity');
  final eligible = {
    for (final item in catalog.products)
      if (supplyProductCanOrder(item, supplierId, branchId)) item.id: item,
  };
  final documents = {
    for (final doc in catalog.declarations)
      if (doc.supplierId == null || doc.supplierId == supplierId)
        if (doc.documentNumber.isNotEmpty)
          doc.id: doc.documentNumber
        else if (doc.internalNumber.isNotEmpty)
          doc.id: doc.internalNumber,
  };
  final seen = <int>{};
  final lines = <SupplyOrderLine>[];
  for (final input in inputs) {
    final product = eligible[input.productId];
    if (product == null || !seen.add(input.productId))
      throw _missingSupplyReference;
    if (!_orderQuantity(input.quantityMilli) ||
        (input.unitsPerOrderMilli != null &&
            !_orderQuantity(input.unitsPerOrderMilli))) {
      throw const OptimaError('orderInvalidQuantity');
    }
    final line = supplyOrderLineForInput(
      product,
      input,
      supplierId: supplierId,
      documentNumbers: documents,
      productDocuments: catalog.declarations
          .where(
            (d) =>
                d.type == SupplyDocumentType.eaeu &&
                d.productIds.contains(product.id) &&
                (d.supplierId == null || d.supplierId == supplierId),
          )
          .map((d) => d.id)
          .take(100),
    );
    if (line.amountTooLarge) throw const OptimaError('orderAmountTooLarge');
    lines.add(line);
  }
  final days = supplier.schedules[branchId]?.deliveryDays ?? const <int>{};
  final order = SupplyOrder._(
    branchId: branch.id,
    branchName: branch.name,
    supplierId: supplier.id,
    supplierName: supplier.name,
    confirmedAt: now,
    expectedDay: nextSupplyDelivery(now, days),
    hasDeliverySchedule: days.isNotEmpty,
    lines: lines,
  );
  if (order._total > BigInt.from(_maxOrderTotal))
    throw const OptimaError('orderAmountTooLarge');
  return order;
}
