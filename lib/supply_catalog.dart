part of 'model.dart';

const _catalogSections = [
  'suppliers',
  'products',
  'prices',
  'declarations',
  'warehouses',
  'storageGroups',
  'orders',
];

Json _initialSupplyCatalog() => {
  for (final section in _catalogSections) section: <Json>[],
};

List<Json> _catalogRecords(Json state, String section) =>
    ((state['supplyCatalog'] as Json)[section] as List).cast<Json>();

void _ensureSupplyCatalog(Json state) {
  final current = state['supplyCatalog'];
  if (current is! Json) {
    state['supplyCatalog'] = _initialSupplyCatalog();
    return;
  }
  for (final section in _catalogSections) {
    current.putIfAbsent(section, () => <Json>[]);
  }
  final products = _catalogRecords(state, 'products');
  final prices = _catalogRecords(state, 'prices');
  final pricedLinks = {
    for (final price in prices) (price['productId'], price['supplierId']),
  };
  for (final product in products) {
    product.putIfAbsent('orderUnit', () => product['unit'] ?? '');
    final productId = product['id'];
    final oldPrice = product['priceMinorUnits'];
    if (productId is! int || !_validSupplyPrice(oldPrice)) continue;
    final suppliers = _catalogIntSet(product, 'supplierIds', 'supplierId');
    if (suppliers.isEmpty) continue;
    for (final supplierId in suppliers) {
      if (pricedLinks.add((productId, supplierId))) {
        prices.add({
          'productId': productId,
          'supplierId': supplierId,
          'minorUnits': oldPrice,
        });
      }
    }
    product.remove('priceMinorUnits');
  }
}

Json? _findUnassignedStorageGroup(
  List<Json> groups,
  int? branchId, {
  int? productId,
}) => groups
    .where(
      (group) =>
          group['isUnassigned'] == true &&
          group['branchId'] == branchId &&
          (productId == null ||
              (group['productIds'] as List).contains(productId)),
    )
    .firstOrNull;

Json _ensureUnassignedStorageGroup(Json state, int? branchId) {
  final groups = _catalogRecords(state, 'storageGroups');
  final existing = _findUnassignedStorageGroup(groups, branchId);
  if (existing != null) return existing;
  final group = <String, dynamic>{
    'id': OptimaStore._nextId(state),
    if (branchId == null &&
        !groups.any((row) => row['sourceId'] == '__unassigned__'))
      'sourceId': '__unassigned__',
    'name': 'Без склада',
    'branchId': branchId,
    'isUnassigned': true,
    'productIds': <int>[],
    'stock': <String, dynamic>{},
  };
  groups.add(group);
  return group;
}

// A branch product stays countable while it has no warehouse placement.
void _syncUnassignedBranchProducts(Json state) {
  final branchIds = (state['branches'] as List)
      .whereType<Json>()
      .map((row) => row['id'])
      .whereType<int>()
      .toSet();
  if (branchIds.isEmpty) return;
  final physicalProducts = <int, Set<int>>{};
  final groups = _catalogRecords(state, 'storageGroups');
  for (final group in groups) {
    if (group['branchId'] case final int branchId
        when group['isUnassigned'] != true) {
      physicalProducts
          .putIfAbsent(branchId, () => {})
          .addAll((group['productIds'] as List? ?? const []).whereType<int>());
    }
  }
  final productsByBranch = <int, Set<int>>{};
  for (final group in groups) {
    if (group['branchId'] case final int branchId
        when branchIds.contains(branchId)) {
      final ids = (group['productIds'] as List? ?? const []);
      if (ids.isNotEmpty &&
          group['isUnassigned'] == true &&
          physicalProducts.containsKey(branchId)) {
        final stock = group['stock'] as Json?;
        ids.removeWhere((id) {
          if (!physicalProducts[branchId]!.contains(id) ||
              (stock?['$id'] as Json?)?['quantity'] != null)
            return false;
          stock?.remove('$id');
          return true;
        });
      }
      productsByBranch
          .putIfAbsent(branchId, () => {})
          .addAll(ids.whereType<int>());
    }
  }
  final unassignedByBranch = <int, Json>{};
  for (final product in _catalogRecords(state, 'products')) {
    final productId = product['id'];
    if (productId is! int) continue;
    for (final branchId in _catalogIntSet(product, 'branchIds', 'branchId')) {
      if (!branchIds.contains(branchId) ||
          !productsByBranch.putIfAbsent(branchId, () => {}).add(productId))
        continue;
      final group = unassignedByBranch.putIfAbsent(
        branchId,
        () => _ensureUnassignedStorageGroup(state, branchId),
      );
      (group['productIds'] as List).add(productId);
    }
  }
}

class SupplySchedule {
  const SupplySchedule({
    this.orderDays = const {},
    this.deliveryDays = const {},
    this.note = '',
  });

  factory SupplySchedule.fromJson(Json data) {
    final oldDays = (data['days'] as List? ?? const []).cast<int>().toSet();
    return SupplySchedule(
      orderDays: (data['orderDays'] as List? ?? const []).cast<int>().toSet(),
      deliveryDays: (data['deliveryDays'] as List? ?? oldDays.toList())
          .cast<int>()
          .toSet(),
      note: data['note'] as String? ?? '',
    );
  }

  final Set<int> orderDays;
  final Set<int> deliveryDays;
  final String note;

  Json toJson() => {
    'orderDays': orderDays.toList()..sort(),
    'deliveryDays': deliveryDays.toList()..sort(),
    'note': note,
  };
}

class SupplySupplier {
  SupplySupplier.fromJson(Json data)
    : id = data['id'] as int,
      name = data['name'] as String,
      contactName = data['contactName'] as String? ?? '',
      phone = data['phone'] as String? ?? '',
      whatsapp = data['whatsapp'] as String? ?? '',
      orderProductIds = ((data['orderProductIds'] as List?) ?? const [])
          .whereType<int>()
          .toList(growable: false),
      schedules = (data['schedules'] as Json).map(
        (id, value) =>
            MapEntry(int.parse(id), SupplySchedule.fromJson(value as Json)),
      ),
      pendingSchedules = ((data['pendingSchedules'] as Json?) ?? const {}).map(
        (name, value) => MapEntry(name, SupplySchedule.fromJson(value as Json)),
      );

  final int id;
  final String name;
  final String contactName;
  final String phone;
  final String whatsapp;
  final List<int> orderProductIds;
  final Map<int, SupplySchedule> schedules;
  final Map<String, SupplySchedule> pendingSchedules;

  Uri? get whatsappPhoneLink => whatsappPhoneUri(phone);

  void sortOrderProducts(List<SupplyProduct> products) {
    final ranks = {
      for (final (index, productId) in orderProductIds.indexed)
        productId: index,
    };
    products.sort((a, b) {
      final rank = (ranks[a.id] ?? ranks.length).compareTo(
        ranks[b.id] ?? ranks.length,
      );
      if (rank != 0) return rank;
      final name = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      return name != 0 ? name : a.id.compareTo(b.id);
    });
  }
}

class UpgradeSupplierRecord {
  const UpgradeSupplierRecord({
    required this.name,
    required this.contactName,
    required this.phone,
    required this.schedules,
  });

  final String name;
  final String contactName;
  final String phone;
  final Map<String, SupplySchedule> schedules;
}

class UpgradeProductRecord {
  const UpgradeProductRecord({
    required this.sourceId,
    required this.name,
    required this.unit,
  });

  final String sourceId;
  final String name;
  final String unit;
}

class UpgradeStorageGroupRecord {
  const UpgradeStorageGroupRecord({
    required this.sourceId,
    required this.name,
    required this.productSourceIds,
    this.unassigned = false,
  });

  final String sourceId;
  final String name;
  final List<String> productSourceIds;
  final bool unassigned;
}

class UpgradeStockRecord {
  const UpgradeStockRecord({
    required this.groupSourceId,
    required this.productSourceId,
    required this.quantity,
    required this.unit,
  });

  final String groupSourceId;
  final String productSourceId;
  final num? quantity;
  final String unit;
}

class DatabaseUpgradePreview {
  const DatabaseUpgradePreview({
    required this.suppliers,
    required this.products,
    required this.storageGroups,
    required this.stockRows,
    required this.matchedSchedules,
    required this.pendingSchedules,
  });

  final List<UpgradeSupplierRecord> suppliers;
  final List<UpgradeProductRecord> products;
  final List<UpgradeStorageGroupRecord> storageGroups;
  final List<UpgradeStockRecord> stockRows;
  final int matchedSchedules;
  final int pendingSchedules;
}

class DatabaseUpgradeResult {
  const DatabaseUpgradeResult({
    required this.suppliers,
    required this.products,
    required this.storageGroups,
    required this.stockRows,
    required this.pendingSchedules,
  });

  final int suppliers;
  final int products;
  final int storageGroups;
  final int stockRows;
  final int pendingSchedules;
}

// Per-supplier and per-option measurements. Never merge unvalidated keys into a product.
const _termKeys = {
  'unit',
  'orderUnit',
  'unitsPerOrderMilli',
  'additionalOrderUnits',
  'minimumStock',
  'maximumStock',
  'manufacturer',
  'documentIds',
  'piecesPerPriceUnit',
};
bool _validTerms(Object? row) =>
    row is Json &&
    row.keys.every(_termKeys.contains) &&
    _validText(row['unit'], 24) &&
    _validText(row['orderUnit'], 24) &&
    _validManufacturer(row['manufacturer'] ?? '') &&
    _validAdditionalOrderUnits(row['additionalOrderUnits'] ?? []) &&
    _validStockLimits(row['minimumStock'], row['maximumStock']) &&
    _validProductAnalogs('', '', false, row['piecesPerPriceUnit']) &&
    (row['unitsPerOrderMilli'] == null ||
        (_orderQuantity(row['unitsPerOrderMilli']) &&
            !sameSupplyOrderUnit(row['unit'], row['orderUnit']))) &&
    (row['documentIds'] == null ||
        (row['documentIds'] is List &&
            (row['documentIds'] as List).every((id) => id is int && id > 0)));
bool _validSupplierTerms(Object? map, Set<int> ids) =>
    map == null ||
    map is Json &&
        map.entries.every(
          (e) => ids.any((id) => '$id' == e.key) && _validTerms(e.value),
        );

class SupplySupplierOffer {
  const SupplySupplierOffer({
    required this.id,
    required this.name,
    required this.manufacturer,
    required this.batch,
    required this.documentIds,
    this.price,
    this.terms,
    this.approxWeightMilli,
  });

  final String id, name, manufacturer, batch;
  final List<int> documentIds;
  final SupplyUnitPrice? price;
  final Json? terms;
  final int? approxWeightMilli;

  String get label =>
      [manufacturer, name, batch].where((text) => text.isNotEmpty).join(' · ');

  Json _toJson({bool hidePrice = false}) => {
    'id': id,
    'name': name,
    'manufacturer': manufacturer,
    'batch': batch,
    'documentIds': documentIds,
    if (terms != null) 'terms': terms,
    if (!hidePrice && price != null) ...price!._toJson('minorUnits'),
    if (approxWeightMilli != null) 'approxWeightMilli': approxWeightMilli,
  };

  static SupplySupplierOffer? _parse(
    Object? value, {
    bool allowHiddenPrice = false,
  }) {
    if (value is! Json ||
        (value['terms'] != null && !_validTerms(value['terms'])) ||
        !_validText(value['id'], 80) ||
        !_validText(value['name'], 100) ||
        !_validManufacturer(value['manufacturer'] ?? '') ||
        !_validText(value['batch'] ?? '', 80, allowEmpty: true) ||
        (value['approxWeightMilli'] != null &&
            !_orderQuantity(value['approxWeightMilli'])))
      return null;
    final docs = value['documentIds'] ?? const [];
    final price = SupplyUnitPrice._fromJson(value, 'minorUnits');
    if (docs is! List ||
        docs.any((id) => id is! int || id <= 0) ||
        (!allowHiddenPrice && price == null))
      return null;
    return SupplySupplierOffer(
      id: value['id'] as String,
      name: value['name'] as String,
      manufacturer: value['manufacturer'] as String? ?? '',
      batch: value['batch'] as String? ?? '',
      terms: value['terms'] as Json?,
      documentIds: docs.cast<int>().toSet().toList(),
      price: price,
      approxWeightMilli: value['approxWeightMilli'] as int?,
    );
  }
}

class SupplyProduct {
  SupplyProduct.fromJson(
    Json data, {
    this.supplierPrices = const {},
    this.supplierAdditionalPrices = const {},
  }) : _row = data,
       id = data['id'] as int,
       name = data['name'] as String,
       commonName = data['commonName'] as String? ?? '',
       familyId = data['familyId'] as int? ?? data['id'] as int,
       manufacturer = data['manufacturer'] as String? ?? '',
       analogGroup = data['analogGroup'] as String? ?? '',
       analogNote = data['analogNote'] as String? ?? '',
       analogApproved = data['analogApproved'] == true,
       piecesPerPriceUnit = data['piecesPerPriceUnit'] as int?,
       unit = data['unit'] as String? ?? '',
       orderUnit =
           data['orderUnit'] as String? ?? data['unit'] as String? ?? '',
       unitsPerOrderMilli = data['unitsPerOrderMilli'] as int?,
       minimumStock = data['minimumStock'] as num?,
       maximumStock = data['maximumStock'] as num?,
       additionalOrderUnits = List<String>.unmodifiable(
         (data['additionalOrderUnits'] as List?)?.whereType<String>() ??
             const [],
       ),
       sourceId = data['sourceId'] as String?,
       supplierOffers = ((data['supplierOffers'] as Json?) ?? const {}).map(
         (id, rows) => MapEntry(
           int.parse(id),
           (rows as List)
               .map(
                 (row) =>
                     SupplySupplierOffer._parse(row, allowHiddenPrice: true),
               )
               .whereType<SupplySupplierOffer>()
               .toList(),
         ),
       ),
       supplierIds = _catalogIntSet(data, 'supplierIds', 'supplierId'),
       supplierBranchIds = ((data['supplierBranchIds'] as Json?) ?? const {})
           .map(
             (id, branches) => MapEntry(
               int.parse(id),
               (branches as List).cast<int>().toSet(),
             ),
           ),
       branchIds = _catalogIntSet(data, 'branchIds', 'branchId');

  final int id;
  final String name;
  final String commonName;
  final int familyId;
  final String manufacturer;

  bool matchesDeclarationFilter(
    Iterable<SupplyDeclaration> documents,
    int supplierId,
    int filter,
  ) {
    if (supplierId != 0 && !supplierIds.contains(supplierId)) return false;
    if (filter == 0) return true;
    final ids = supplierId != 0
        ? [supplierId]
        : supplierIds.isEmpty
        ? [0]
        : supplierIds;
    return ids.any((id) {
      final has = documents.any(
        (doc) =>
            doc.type == SupplyDocumentType.eaeu &&
            (doc.supplierId == null || doc.supplierId == id) &&
            (((termsFor(id)?['documentIds'] as List?)?.contains(doc.id) ??
                    doc.productIds.contains(this.id)) ||
                offersForSupplier(id)
                    .any((offer) => offer.documentIds.contains(doc.id))),
      );
      return filter == 1 ? has : !has;
    });
  }

  final String analogGroup;
  final String analogNote;
  final bool analogApproved;
  final int? piecesPerPriceUnit;
  final String unit;
  final String orderUnit;
  final int? unitsPerOrderMilli;
  final num? minimumStock;
  final num? maximumStock;
  final List<String> additionalOrderUnits;
  final String? sourceId;
  final Set<int> supplierIds;
  final Json _row;
  Json? termsFor(int supplierId) =>
      (_row['supplierTerms'] as Json?)?['$supplierId'] as Json?;
  Json get defaultTerms => {
    'unit': supplyPriceUnit(this),
    'orderUnit': supplyOrderUnit(this),
    'manufacturer': manufacturer,
    'additionalOrderUnits': additionalOrderUnits,
    'unitsPerOrderMilli': unitsPerOrderMilli,
    'minimumStock': minimumStock,
    'maximumStock': maximumStock,
    'piecesPerPriceUnit': piecesPerPriceUnit,
  };
  SupplyProduct forSupplier(int supplierId, [String? offerId]) {
    final offer = offerId == null
        ? null
        : offersForSupplier(supplierId)
              .where((o) => o.id == offerId)
              .firstOrNull;
    final terms = offer?.terms ?? termsFor(supplierId);
    if (terms == null) return this;
    return SupplyProduct.fromJson(
      {
        ..._row,
        for (final key in _termKeys)
          if (key != 'documentIds') key: terms[key],
      },
      supplierPrices: supplierPrices,
      supplierAdditionalPrices: supplierAdditionalPrices,
    );
  }

  final Map<int, List<SupplySupplierOffer>> supplierOffers;
  final Map<int, Set<int>> supplierBranchIds;
  final Map<int, SupplyUnitPrice> supplierPrices;
  final Map<int, List<SupplyUnitPrice>> supplierAdditionalPrices;
  final Set<int> branchIds;

  List<SupplyUnitPrice> pricesForSupplier(int supplierId) => [
    if (supplierPrices[supplierId] case final price?) price,
    ...?supplierAdditionalPrices[supplierId],
  ];
  List<SupplySupplierOffer> offersForSupplier(int supplierId) =>
      supplierOffers[supplierId] ?? const [];

  String get analogGroupKey => _analogGroupKey(analogGroup);

  num? pricePerPiece(SupplyUnitPrice price) {
    final measure = supplyPriceUnit(this)
        .trim()
        .toLowerCase()
        .replaceAll('.', '');
    if (const {'шт', 'штука', 'штук', 'pc', 'pcs', 'дана'}.contains(measure)) {
      return price.tenThousandths / 10000;
    }
    final pieces = piecesPerPriceUnit;
    if (pieces == null ||
        !const {
          'кор',
          'короб',
          'коробка',
          'ящ',
          'ящик',
          'уп',
          'упак',
          'упаковка',
          'пач',
          'пачка',
          'меш',
          'мешок',
          'блок',
          'box',
          'pack',
          'case',
        }.contains(measure))
      return null;
    return price.tenThousandths / (10000 * pieces);
  }
}

Set<int> _catalogIntSet(Json data, String pluralKey, String legacyKey) {
  final raw =
      data[pluralKey] ??
      (data[legacyKey] is int ? <Object?>[data[legacyKey]] : const <Object?>[]);
  return raw is List ? raw.whereType<int>().toSet() : <int>{};
}

List<int>? _catalogIntList(Json data, String pluralKey, String legacyKey) {
  final raw =
      data[pluralKey] ??
      (data[legacyKey] is int ? <Object?>[data[legacyKey]] : null);
  if (raw is! List || raw.any((value) => value is! int)) {
    return null;
  }
  final values = raw.cast<int>();
  return values.length == values.toSet().length ? values : null;
}

class SupplyUnitPrice {
  const SupplyUnitPrice._(this.tenThousandths);

  static const _scale = 10000;
  static const _perMinorUnit = 100;
  static const _preciseField = 'unitPriceTenThousandths';
  static const _maximum = maxSupplyPriceMinorUnits * _perMinorUnit;

  final int tenThousandths;

  int get minorUnits => (tenThousandths + _perMinorUnit ~/ 2) ~/ _perMinorUnit;

  static SupplyUnitPrice? parse(String input) {
    final text = input.trim().replaceAll(',', '.');
    if (!RegExp(r'^\d{1,9}(?:\.\d{1,4})?$').hasMatch(text)) return null;
    final parts = text.split('.');
    final fractional = parts.length == 2
        ? int.parse(parts.last.padRight(4, '0'))
        : 0;
    final value = int.parse(parts.first) * _scale + fractional;
    return value <= _maximum ? SupplyUnitPrice._(value) : null;
  }

  String format({String separator = ','}) {
    final fraction = (tenThousandths % _scale)
        .toString()
        .padLeft(4, '0')
        .replaceFirst(RegExp(r'0{1,2}$'), '');
    return '${tenThousandths ~/ _scale}$separator$fraction';
  }

  Json _toJson(String minorField) => {
    minorField: minorUnits,
    if (tenThousandths % _perMinorUnit != 0) _preciseField: tenThousandths,
  };

  static SupplyUnitPrice? _fromJson(Json data, String minorField) {
    final minor = data[minorField];
    if (!_validSupplyPrice(minor)) return null;
    final precise = data[_preciseField];
    if (precise == null)
      return SupplyUnitPrice._((minor as int) * _perMinorUnit);
    if (precise is! int || precise < 0 || precise > _maximum) return null;
    final price = SupplyUnitPrice._(precise);
    return price.minorUnits == minor ? price : null;
  }
}

class SupplyPrice {
  SupplyPrice.fromJson(Json data)
    : productId = data['productId'] as int,
      supplierId = data['supplierId'] as int,
      unitPrice = SupplyUnitPrice._fromJson(data, 'minorUnits')!,
      additional = [
        for (final row in (data['additional'] as List?) ?? const [])
          SupplyUnitPrice._fromJson(row as Json, 'minorUnits')!,
      ];

  final int productId;
  final int supplierId;
  final SupplyUnitPrice unitPrice;
  final List<SupplyUnitPrice> additional;
  int get minorUnits => unitPrice.minorUnits;
}

class SupplyDeclaration {
  SupplyDeclaration.fromJson(Json data)
    : id = data['id'] as int,
      productIds = _catalogIntSet(data, 'productIds', 'productId'),
      organization = data['organization'] as String? ?? '',
      supplierId = data['supplierId'] as int?,
      type =
          SupplyDocumentType.parse(data['documentType']) ??
          SupplyDocumentType.eaeu,
      documentNumber = data['documentNumber'] as String? ?? '',
      internalNumber = data['internalNumber'] as String? ?? '',
      startDate = parseSupplyDocumentDate(data['startDate']),
      endDate = parseSupplyDocumentDate(data['endDate']),
      details = Map<String, String>.unmodifiable(
        (data['details'] as Json? ?? {}).cast<String, String>(),
      ),
      productNames = List<String>.unmodifiable(
        (data['productNames'] as List?)?.cast<String>() ?? const [],
      ),
      referenceFiles = List<String>.unmodifiable(
        (data['referenceFiles'] as List?)?.cast<String>() ?? const [],
      ),
      attachments = List<ChatAttachment>.unmodifiable(
        _supplyDocumentAttachmentRecords(data)
            .map(ChatAttachment.parse)
            .whereType<ChatAttachment>(),
      );

  final int id;
  final Set<int> productIds;
  final String organization;
  final int? supplierId;
  final SupplyDocumentType type;
  final String documentNumber;
  final String internalNumber;
  final DateTime? startDate;
  final DateTime? endDate;
  final Map<String, String> details;
  final List<String> productNames;
  final List<String> referenceFiles;
  final List<ChatAttachment> attachments;

  ChatAttachment? get file =>
      attachments.where((item) => item.kind == AttachmentKind.file).firstOrNull;
  String get label => documentNumber.isNotEmpty
      ? documentNumber
      : internalNumber.isNotEmpty
      ? internalNumber
      : attachments.firstOrNull?.name ?? '';
}

class SupplyWarehouse {
  SupplyWarehouse.fromJson(Json data)
    : id = data['id'] as int,
      name = data['name'] as String,
      branchId = data['branchId'] as int,
      location = data['location'] as String;

  final int id;
  final String name;
  final int branchId;
  final String location;
}

class SupplyStorageStock {
  const SupplyStorageStock({
    required this.quantity,
    required this.unit,
    this.updatedAt,
  });

  factory SupplyStorageStock.fromJson(Json data) => SupplyStorageStock(
    quantity: data['quantity'] as num?,
    unit: data['unit'] as String,
    updatedAt: _validTimestamp(data['updatedAt'])
        ? DateTime.fromMillisecondsSinceEpoch(data['updatedAt'] as int)
        : null,
  );

  final num? quantity;
  final String unit;
  final DateTime? updatedAt;

  Json toJson() => {
    'quantity': quantity,
    'unit': unit,
    if (updatedAt case final date?) 'updatedAt': date.millisecondsSinceEpoch,
  };
}

class SupplyStorageGroup {
  SupplyStorageGroup.fromJson(Json data)
    : id = data['id'] as int,
      sourceId = data['sourceId'] as String?,
      name = data['name'] as String,
      branchId = data['branchId'] as int?,
      isUnassigned = data['isUnassigned'] as bool? ?? false,
      productIds = (data['productIds'] as List? ?? const []).cast<int>(),
      stock = ((data['stock'] as Json?) ?? const <String, dynamic>{}).map(
        (id, value) =>
            MapEntry(int.parse(id), SupplyStorageStock.fromJson(value as Json)),
      );

  final int id;
  final String? sourceId;
  final String name;
  final int? branchId;
  final bool isUnassigned;
  final List<int> productIds;
  final Map<int, SupplyStorageStock> stock;
}

class SupplyCatalog {
  const SupplyCatalog._(this._state);

  final Json _state;

  Iterable<T> _records<T>(String section, T Function(Json) parse) =>
      _catalogRecords(_state, section).reversed.map(parse);

  List<SupplySupplier> get suppliers =>
      _records('suppliers', SupplySupplier.fromJson).toList()
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  Iterable<SupplyProduct> get products {
    final pricesByProduct = <int, Map<int, SupplyUnitPrice>>{};
    final additionalByProduct = <int, Map<int, List<SupplyUnitPrice>>>{};
    for (final price in prices) {
      pricesByProduct.putIfAbsent(price.productId, () => {})[price.supplierId] =
          price.unitPrice;
      if (price.additional.isNotEmpty) {
        additionalByProduct.putIfAbsent(
          price.productId,
          () => {},
        )[price.supplierId] = price.additional;
      }
    }
    return _records(
      'products',
      (row) => SupplyProduct.fromJson(
        row,
        supplierPrices: pricesByProduct[row['id']] ?? const {},
        supplierAdditionalPrices: additionalByProduct[row['id']] ?? const {},
      ),
    );
  }

  Iterable<SupplyPrice> get prices => _records('prices', SupplyPrice.fromJson);
  Map<String, List<SupplyProduct>> get analogGroups {
    final groups = <String, List<SupplyProduct>>{};
    for (final product in products) {
      final group = product.analogGroupKey;
      if (group.isNotEmpty) groups.putIfAbsent(group, () => []).add(product);
    }
    return groups;
  }

  Iterable<SupplyDeclaration> get declarations =>
      _records('declarations', SupplyDeclaration.fromJson);
  Iterable<SupplyWarehouse> get warehouses =>
      _records('warehouses', SupplyWarehouse.fromJson);
  Iterable<SupplyStorageGroup> get storageGroups =>
      _records('storageGroups', SupplyStorageGroup.fromJson);
}

const _invalidCatalogRecord = OptimaError('invalidSupplyRecord');
const _missingSupplyReference = OptimaError('missingSupplyReference');

typedef SupplyStockShortage = ({
  int branchId,
  String branchName,
  String productName,
  String unit,
  num quantity,
  num minimum,
  num? maximum,
});

num? parseSupplyStockLimit(String text) {
  final value = num.tryParse(text.trim().replaceAll(',', '.'));
  return _validReceiptQuantity(value) ? value : null;
}

bool _validStockLimits(Object? minimum, Object? maximum) =>
    (minimum == null || _validReceiptQuantity(minimum)) &&
    (maximum == null || _validReceiptQuantity(maximum)) &&
    (minimum is! num || maximum is! num || minimum <= maximum);

extension OptimaSupplyCatalog on OptimaStore {
  List<SupplyStockShortage> lowSupplyStock(Role actor) {
    if (actor != Role.development && !supplyRoles.contains(actor)) return [];
    final products = {
      for (final row in _catalogRecords(_state, 'products'))
        if (row['minimumStock'] != null ||
            row['supplierTerms'] != null ||
            row['supplierOffers'] != null)
          row['id'] as int: SupplyProduct.fromJson(row),
    };
    final suppliers = {
      for (final s in _catalogRecords(_state, 'suppliers')) s['id']: s['name'],
    };
    final branches = {for (final b in supplyBranches(actor)) b.id: b.name};
    final stocks = <(int, int), List<SupplyStorageStock>>{};
    for (final group in _catalogRecords(_state, 'storageGroups')) {
      final branch = group['branchId'];
      if (branch is! int || !branches.containsKey(branch)) continue;
      for (final e in (group['stock'] as Json).entries) {
        final id = int.tryParse(e.key);
        if (id == null || !products.containsKey(id)) continue;
        final stock = SupplyStorageStock.fromJson(e.value as Json);
        if (stock.quantity != null)
          stocks.putIfAbsent((branch, id), () => []).add(stock);
      }
    }
    final shortages = <SupplyStockShortage>[];
    for (final entry in stocks.entries) {
      final (branch, id) = entry.key;
      final product = products[id]!;
      void evaluate(SupplyProduct p, String suffix) {
        if (p.minimumStock == null) return;
        num total = 0;
        for (final stock in entry.value) {
          final q = stock.quantity!;
          if (q == 0 || sameSupplyOrderUnit(stock.unit, supplyPriceUnit(p)))
            total += q;
          else if (sameSupplyOrderUnit(stock.unit, supplyOrderUnit(p)) &&
              p.unitsPerOrderMilli != null) {
            total += q * p.unitsPerOrderMilli! / 1000;
          } else {
            return;
          }
        }
        if (total <= p.minimumStock!)
          shortages.add((
            branchId: branch,
            branchName: branches[branch]!,
            productName: p.name + suffix,
            unit: supplyPriceUnit(p),
            quantity: total,
            minimum: p.minimumStock!,
            maximum: p.maximumStock,
          ));
      }

      final scoped = product.supplierIds.any(
        (s) => product.termsFor(s) != null,
      );
      if (!scoped) {
        evaluate(product, '');
      }
      for (final supplier in product.supplierIds) {
        if (!supplyProductCanOrder(product, supplier, branch)) continue;
        final suffix = ' · ${suppliers[supplier]}';
        if (scoped) evaluate(product.forSupplier(supplier), suffix);
        for (final offer in product.offersForSupplier(supplier)) {
          if (offer.terms != null)
            evaluate(
              product.forSupplier(supplier, offer.id),
              '$suffix · ${offer.label}',
            );
        }
      }
    }
    return shortages..sort((a, b) {
      final branch = a.branchName.compareTo(b.branchName);
      return branch != 0 ? branch : a.productName.compareTo(b.productName);
    });
  }

  Future<void> _writeSupplyStorage(void Function(Json) change) =>
      _write((draft) {
        change(draft);
        _syncUnassignedBranchProducts(draft);
      });

  SupplyCatalog supplyCatalog(Role actor) {
    _checkSupplyAccess(actor);
    return SupplyCatalog._(_state);
  }

  SupplyCatalog supplyStorageCatalog(Role actor) {
    _checkSupplyWorkspaceAccess(actor);
    if (actor == Role.development) return supplyCatalog(actor);

    final branchId = _supplyBranchRows(_state, actor).firstOrNull?['id'];
    final groups = _catalogRecords(_state, 'storageGroups')
        .where((group) => branchId != null && group['branchId'] == branchId)
        .toList();
    final productIds = {
      for (final group in groups) ...(group['productIds'] as List).cast<int>(),
    };
    final products = _catalogRecords(
      _state,
      'products',
    ).where((row) => productIds.contains(row['id'])).toList();
    final supplierIds = {
      for (final product in products)
        ..._catalogIntSet(product, 'supplierIds', 'supplierId'),
    };
    return SupplyCatalog._({
      'supplyCatalog': {
        ..._initialSupplyCatalog(),
        'storageGroups': groups,
        'suppliers': [
          for (final row in _catalogRecords(_state, 'suppliers'))
            if (supplierIds.contains(row['id']))
              {
                'id': row['id'],
                'name': row['name'],
                'schedules': {
                  if ((row['schedules'] as Json)['$branchId']
                      case final Json schedule)
                    '$branchId': schedule,
                },
              },
        ],
        'products': [
          for (final row in products)
            {
              ...row,
              'unitsPerOrderMilli': null,
              'supplierBranchIds': {
                for (final entry
                    in ((row['supplierBranchIds'] as Json?) ?? const {})
                        .entries)
                  entry.key: [
                    if ((entry.value as List).contains(branchId)) branchId,
                  ],
              },
            },
        ],
      },
    });
  }

  bool stockGroupedBySupplier(Role actor) {
    _checkSupplyWorkspaceAccess(actor);
    return (_state['stockGrouping'] as Json?)?[actor.name] == 'supplier';
  }

  Future<void> setStockGrouping(Role actor, {required bool bySupplier}) {
    _checkSupplyWorkspaceAccess(actor);
    return _write((draft) {
      final choices =
          draft.putIfAbsent('stockGrouping', () => <String, dynamic>{}) as Json;
      choices[actor.name] = bySupplier ? 'supplier' : 'warehouse';
    });
  }

  bool stockGroupedByBranch(Role actor) =>
      actor == Role.development && _state['stockGroupByBranch'] == true;

  Future<void> setStockBranchGrouping(Role actor, {required bool byBranch}) {
    _checkSupplyAccess(actor);
    return _write((draft) => draft['stockGroupByBranch'] = byBranch);
  }

  Future<void> deleteSupplySupplier(Role actor, int id) {
    _checkSupplyAccess(actor);
    return _write((draft) {
      final suppliers = _catalogRecords(draft, 'suppliers');
      if (!suppliers.any((supplier) => supplier['id'] == id)) {
        throw _missingSupplyReference;
      }
      suppliers.removeWhere((supplier) => supplier['id'] == id);
      for (final product in _catalogRecords(draft, 'products')) {
        final ids = _catalogIntSet(product, 'supplierIds', 'supplierId');
        if (ids.remove(id)) {
          product['supplierIds'] = ids.toList();
          product.remove('supplierId');
          (product['supplierBranchIds'] as Json?)?.remove('$id');
          (product['supplierTerms'] as Json?)?.remove('$id');
          (product['supplierOffers'] as Json?)?.remove('$id');
        }
      }
      _catalogRecords(
        draft,
        'prices',
      ).removeWhere((price) => price['supplierId'] == id);
      for (final declaration in _catalogRecords(draft, 'declarations')) {
        if (declaration['supplierId'] == id) declaration['supplierId'] = null;
      }
    });
  }

  Future<void> saveSupplySupplier(
    Role actor, {
    int? id,
    required String name,
    required String contactName,
    required String phone,
    String? whatsapp,
    required Map<int, SupplySchedule> schedules,
    Map<String, SupplySchedule> pendingSchedules = const {},
  }) {
    _checkSupplyAccess(actor);
    final label = name.trim();
    final contact = contactName.trim();
    final contactPhone = phone.trim();
    final contactWhatsapp = whatsapp?.trim();
    final encoded = {
      for (final entry in schedules.entries)
        entry.key.toString(): entry.value.toJson(),
    };
    final encodedPending = {
      for (final entry in pendingSchedules.entries)
        entry.key: entry.value.toJson(),
    };
    if (!_validText(label, 100) ||
        !_validText(contact, 70, allowEmpty: true) ||
        !_validOptionalProfilePhone(contactPhone) ||
        (contactWhatsapp != null &&
            contactWhatsapp.isNotEmpty &&
            whatsappContactUri(contactWhatsapp) == null) ||
        !encoded.values.every(_validSupplySchedule) ||
        !encodedPending.entries.every(
          (entry) =>
              _validText(entry.key, 50) && _validSupplySchedule(entry.value),
        )) {
      throw _invalidCatalogRecord;
    }
    return _write((draft) {
      if (encoded.keys.any((branch) => !_hasBranch(draft, int.parse(branch)))) {
        throw _missingSupplyReference;
      }
      _saveCatalogRecord(draft, 'suppliers', id, {
        'name': label,
        'contactName': contact,
        'phone': contactPhone,
        if (contactWhatsapp != null) 'whatsapp': contactWhatsapp,
        'schedules': encoded,
        'pendingSchedules': encodedPending,
      });
    });
  }

  Future<DatabaseUpgradePreview> inspectDatabaseUpgrade(
    Role actor,
    String source,
  ) async {
    _checkSupplyAccess(actor);
    if (utf8.encode(source).length > 32 * 1024 * 1024) {
      throw const OptimaError('backupTooLarge');
    }
    try {
      final document = jsonDecode(source);
      if (document is! Json ||
          document['format'] != 'optima-database-upgrade' ||
          document['version'] != 1 ||
          document['suppliers'] is! List ||
          document['products'] is! List ||
          document['storageGroups'] is! List ||
          document['stockRows'] is! List) {
        throw const OptimaError('databaseUpgradeInvalid');
      }
      final branchNames = (_state['branches'] as List)
          .cast<Json>()
          .map((branch) => _supplyNameKey(branch['name'] as String))
          .toSet();
      final parsedSuppliers = <UpgradeSupplierRecord>[];
      var matchedSchedules = 0;
      var pendingSchedules = 0;
      final names = <String>{};
      for (final raw in document['suppliers'] as List) {
        if (raw is! Json ||
            raw['name'] is! String ||
            raw['contactName'] is! String ||
            raw['phone'] is! String ||
            raw['schedules'] is! List) {
          throw const OptimaError('databaseUpgradeInvalid');
        }
        final name = (raw['name'] as String).trim();
        final contactName = (raw['contactName'] as String).trim();
        final phone = (raw['phone'] as String).trim();
        if (!_validText(name, 100) ||
            !_validText(contactName, 70, allowEmpty: true) ||
            !_validOptionalProfilePhone(phone) ||
            !names.add(_supplyNameKey(name))) {
          throw const OptimaError('databaseUpgradeInvalid');
        }
        final schedules = <String, SupplySchedule>{};
        for (final rawSchedule in raw['schedules'] as List) {
          if (rawSchedule is! Json ||
              rawSchedule['branchName'] is! String ||
              rawSchedule['orderDays'] is! List ||
              rawSchedule['deliveryDays'] is! List ||
              rawSchedule['note'] is! String) {
            throw const OptimaError('databaseUpgradeInvalid');
          }
          final branchName = (rawSchedule['branchName'] as String).trim();
          final schedule = SupplySchedule(
            orderDays: _upgradeDays(rawSchedule['orderDays']),
            deliveryDays: _upgradeDays(rawSchedule['deliveryDays']),
            note: (rawSchedule['note'] as String).trim(),
          );
          if ((rawSchedule['orderDays'] as List).any(
                (day) => day is! int || day < 1 || day > 7,
              ) ||
              (rawSchedule['deliveryDays'] as List).any(
                (day) => day is! int || day < 1 || day > 7,
              )) {
            throw const OptimaError('databaseUpgradeInvalid');
          }
          if (schedule.orderDays.isEmpty &&
              schedule.deliveryDays.isEmpty &&
              schedule.note.isEmpty) {
            continue;
          }
          if (!_validText(branchName, 50) ||
              !_validSupplySchedule(schedule.toJson()) ||
              schedules.containsKey(branchName)) {
            throw const OptimaError('databaseUpgradeInvalid');
          }
          schedules[branchName] = schedule;
          if (branchNames.contains(_supplyNameKey(branchName))) {
            matchedSchedules++;
          } else {
            pendingSchedules++;
          }
        }
        parsedSuppliers.add(
          UpgradeSupplierRecord(
            name: name,
            contactName: contactName,
            phone: phone,
            schedules: schedules,
          ),
        );
      }
      final parsedProducts = <UpgradeProductRecord>[];
      final productSourceIds = <String>{};
      for (final raw in document['products'] as List) {
        if (raw is! Json ||
            raw['sourceId'] is! String ||
            raw['name'] is! String ||
            raw['unit'] is! String) {
          throw const OptimaError('databaseUpgradeInvalid');
        }
        final sourceId = (raw['sourceId'] as String).trim();
        final name = (raw['name'] as String).trim();
        final unit = (raw['unit'] as String).trim();
        if (!_validText(sourceId, 80) ||
            !_validText(name, 100) ||
            !_validText(unit, 24) ||
            !productSourceIds.add(sourceId)) {
          throw const OptimaError('databaseUpgradeInvalid');
        }
        parsedProducts.add(
          UpgradeProductRecord(sourceId: sourceId, name: name, unit: unit),
        );
      }
      final parsedGroups = <UpgradeStorageGroupRecord>[];
      final groupSourceIds = <String>{};
      for (final raw in document['storageGroups'] as List) {
        if (raw is! Json ||
            raw['sourceId'] is! String ||
            raw['name'] is! String ||
            raw['productSourceIds'] is! List) {
          throw const OptimaError('databaseUpgradeInvalid');
        }
        final sourceId = (raw['sourceId'] as String).trim();
        final name = (raw['name'] as String).trim();
        final productIds = (raw['productSourceIds'] as List)
            .map((value) => value is String ? value.trim() : '')
            .toList();
        if (!_validText(sourceId, 80) ||
            !_validText(name, 100) ||
            !groupSourceIds.add(sourceId) ||
            productIds.any((value) => !productSourceIds.contains(value)) ||
            productIds.length != productIds.toSet().length) {
          throw const OptimaError('databaseUpgradeInvalid');
        }
        parsedGroups.add(
          UpgradeStorageGroupRecord(
            sourceId: sourceId,
            name: name,
            productSourceIds: productIds,
            unassigned: raw['unassigned'] == true,
          ),
        );
      }
      final parsedStockRows = <UpgradeStockRecord>[];
      final stockKeys = <String>{};
      for (final raw in document['stockRows'] as List) {
        if (raw is! Json ||
            raw['groupSourceId'] is! String ||
            raw['productSourceId'] is! String ||
            raw['unit'] is! String ||
            (raw['quantity'] != null && raw['quantity'] is! num)) {
          throw const OptimaError('databaseUpgradeInvalid');
        }
        final groupSourceId = (raw['groupSourceId'] as String).trim();
        final productSourceId = (raw['productSourceId'] as String).trim();
        final quantity = raw['quantity'] as num?;
        final unit = (raw['unit'] as String).trim();
        final group = parsedGroups
            .where((entry) => entry.sourceId == groupSourceId)
            .firstOrNull;
        if (group == null ||
            !group.productSourceIds.contains(productSourceId) ||
            !_validText(unit, 24) ||
            (quantity != null &&
                (!quantity.isFinite || quantity < 0 || quantity > 1e12)) ||
            !stockKeys.add('$groupSourceId:$productSourceId')) {
          throw const OptimaError('databaseUpgradeInvalid');
        }
        parsedStockRows.add(
          UpgradeStockRecord(
            groupSourceId: groupSourceId,
            productSourceId: productSourceId,
            quantity: quantity,
            unit: unit,
          ),
        );
      }
      if (parsedSuppliers.isEmpty && parsedProducts.isEmpty) {
        throw const OptimaError('databaseUpgradeInvalid');
      }
      return DatabaseUpgradePreview(
        suppliers: parsedSuppliers,
        products: parsedProducts,
        storageGroups: parsedGroups,
        stockRows: parsedStockRows,
        matchedSchedules: matchedSchedules,
        pendingSchedules: pendingSchedules,
      );
    } on FormatException {
      throw const OptimaError('databaseUpgradeInvalid');
    }
  }

  Future<DatabaseUpgradeResult> applyDatabaseUpgrade(
    Role actor,
    DatabaseUpgradePreview preview,
  ) async {
    _checkSupplyAccess(actor);
    late int importedSuppliers;
    late int importedProducts;
    late int importedGroups;
    late int importedStockRows;
    late int pendingSchedules;
    await _writeSupplyStorage((draft) {
      _ensureSupplyCatalog(draft);
      final branches = (draft['branches'] as List).cast<Json>();
      final branchIds = {
        for (final branch in branches)
          _supplyNameKey(branch['name'] as String): branch['id'] as int,
      };
      final rows = _catalogRecords(draft, 'suppliers');
      final supplierByName = {
        for (final row in rows) _supplyNameKey(row['name'] as String): row,
      };
      pendingSchedules = 0;
      for (final imported in preview.suppliers) {
        final key = _supplyNameKey(imported.name);
        var row = supplierByName[key];
        if (row == null) {
          row = {
            'id': OptimaStore._nextId(draft),
            'name': imported.name,
            'contactName': imported.contactName,
            'phone': imported.phone,
            'whatsapp': '',
            'schedules': <String, dynamic>{},
            'pendingSchedules': <String, dynamic>{},
          };
          rows.add(row);
          supplierByName[key] = row;
        } else {
          row['name'] = imported.name;
          if (imported.contactName.isNotEmpty) {
            row['contactName'] = imported.contactName;
          }
          if (imported.phone.isNotEmpty) row['phone'] = imported.phone;
          row['schedules'] ??= <String, dynamic>{};
          row['pendingSchedules'] ??= <String, dynamic>{};
        }
        final savedSchedules = (row['schedules'] as Json);
        final waiting = (row['pendingSchedules'] as Json);
        for (final entry in imported.schedules.entries) {
          final branchId = branchIds[_supplyNameKey(entry.key)];
          if (branchId == null) {
            waiting[entry.key] = entry.value.toJson();
            pendingSchedules++;
          } else {
            savedSchedules[branchId.toString()] = entry.value.toJson();
            waiting.remove(entry.key);
          }
        }
      }
      importedSuppliers = preview.suppliers.length;

      final products = _catalogRecords(draft, 'products');
      final productBySourceId = {
        for (final product in products)
          if (product['sourceId'] is String)
            product['sourceId'] as String: product,
      };
      final productIds = <String, int>{};
      for (final imported in preview.products) {
        var product = productBySourceId[imported.sourceId];
        if (product == null) {
          product = {
            'id': OptimaStore._nextId(draft),
            'sourceId': imported.sourceId,
            'name': imported.name,
            'unit': imported.unit,
            'orderUnit': imported.unit,
            'supplierIds': <int>[],
            'branchIds': <int>[],
          };
          products.add(product);
          productBySourceId[imported.sourceId] = product;
        } else {
          product['name'] = imported.name;
          product['unit'] = imported.unit;
          product['orderUnit'] ??= imported.unit;
          product['supplierIds'] ??= <int>[];
          product['branchIds'] ??= <int>[];
        }
        productIds[imported.sourceId] = product['id'] as int;
      }
      importedProducts = preview.products.length;

      final storageGroups = _catalogRecords(draft, 'storageGroups');
      final groupBySourceId = {
        for (final group in storageGroups)
          if (group['sourceId'] is String) group['sourceId'] as String: group,
      };
      final importedProductIds = productIds.values.toSet();
      for (final group in storageGroups) {
        if (group['sourceId'] == null) continue;
        (group['productIds'] as List).removeWhere(importedProductIds.contains);
        final stock = group['stock'] as Json;
        for (final productId in importedProductIds) {
          stock.remove(productId.toString());
        }
      }
      for (final imported in preview.storageGroups) {
        var group = groupBySourceId[imported.sourceId];
        if (group == null) {
          group = {
            'id': OptimaStore._nextId(draft),
            'sourceId': imported.sourceId,
            'name': imported.name,
            'branchId': null,
            'isUnassigned': imported.unassigned,
            'productIds': <int>[],
            'stock': <String, dynamic>{},
          };
          storageGroups.add(group);
          groupBySourceId[imported.sourceId] = group;
        } else {
          group['name'] = imported.name;
          group['isUnassigned'] = imported.unassigned;
          group['productIds'] ??= <int>[];
          group['stock'] ??= <String, dynamic>{};
        }
        final savedProductIds = (group['productIds'] as List).cast<int>();
        for (final sourceId in imported.productSourceIds) {
          final productId = productIds[sourceId];
          if (productId == null)
            throw const OptimaError('databaseUpgradeInvalid');
          if (!savedProductIds.contains(productId))
            savedProductIds.add(productId);
        }
      }
      final stockRowsByKey = {
        for (final imported in preview.stockRows)
          '${imported.groupSourceId}:${imported.productSourceId}': imported,
      };
      for (final imported in preview.stockRows) {
        final group = groupBySourceId[imported.groupSourceId]!;
        final productId = productIds[imported.productSourceId]!;
        (group['stock'] as Json)[productId.toString()] = {
          'quantity': imported.quantity,
          'unit': imported.unit,
        };
      }
      importedGroups = preview.storageGroups.length;
      importedStockRows = stockRowsByKey.length;
    });
    return DatabaseUpgradeResult(
      suppliers: importedSuppliers,
      products: importedProducts,
      storageGroups: importedGroups,
      stockRows: importedStockRows,
      pendingSchedules: pendingSchedules,
    );
  }

  // Split only on explicit request. A shared physical balance cannot
  // automatically be attributed to either vendor.
  Future<void> separateSupplierProduct(
    Role actor,
    int productId,
    int supplierId,
  ) {
    _checkSupplyAccess(actor);
    return _writeSupplyStorage((draft) {
      final row = _catalogRecords(
        draft,
        'products',
      ).where((p) => p['id'] == productId).firstOrNull;
      if (row == null) throw _missingSupplyReference;
      final product = SupplyProduct.fromJson(row);
      if (product.supplierIds.length < 2 ||
          !product.supplierIds.contains(supplierId))
        throw _missingSupplyReference;
      final branches =
          product.supplierBranchIds[supplierId] ?? product.branchIds;
      final label = product.commonName.isEmpty
          ? product.name
          : product.commonName;
      final terms = (row['supplierTerms'] as Json?)?.remove('$supplierId');
      final offers = (row['supplierOffers'] as Json?)?.remove('$supplierId');
      final next = _saveCatalogRecord(draft, 'products', null, {
        for (final key in [
          'name',
          'manufacturer',
          'unit',
          'orderUnit',
          'unitsPerOrderMilli',
          'minimumStock',
          'maximumStock',
          'analogGroup',
          'analogNote',
          'analogApproved',
          'piecesPerPriceUnit',
          'additionalOrderUnits',
        ])
          if (row.containsKey(key)) key: row[key],
        'commonName': label,
        'familyId': product.familyId,
        'supplierIds': [supplierId],
        'branchIds': branches.toList(),
        'supplierBranchIds': {'$supplierId': branches.toList()},
        'supplierTerms': {if (terms != null) '$supplierId': terms},
        'supplierOffers': {if (offers != null) '$supplierId': offers},
      });
      row['commonName'] = label;
      row['supplierIds'] = product.supplierIds
          .where((id) => id != supplierId)
          .toList();
      row.remove('supplierId');
      (row['supplierBranchIds'] as Json?)?.remove('$supplierId');
      for (final price in _catalogRecords(draft, 'prices')) {
        if (price['supplierId'] == supplierId &&
            price['productId'] == productId)
          price['productId'] = next;
      }
      for (final supplier in _catalogRecords(draft, 'suppliers')) {
        if (supplier['id'] != supplierId) continue;
        final order = supplier['orderProductIds'] as List?;
        if (order != null && order.contains(productId))
          order[order.indexOf(productId)] = next;
      }
      for (final doc in _catalogRecords(draft, 'declarations')) {
        if (doc['supplierId'] != supplierId) continue;
        final ids = _catalogIntSet(doc, 'productIds', 'productId').toSet();
        if (ids.remove(productId)) {
          doc['productIds'] = [...ids, next];
          doc.remove('productId');
        }
      }
    });
  }

  Future<void> saveSupplyProduct(
    Role actor, {
    int? id,
    String? sourceId,
    required String name,
    required String unit,
    required String orderUnit,
    String? manufacturer,
    String? commonName,
    int? familyId,
    Set<int>? declarationIds,
    Map<int, Map<int, SupplySchedule>> scheduleChanges = const {},
    int? unitsPerOrderMilli,
    List<String>? additionalOrderUnits,
    ({num? minimum, num? maximum})? stockLimits,
    required Set<int> supplierIds,
    required Set<int> branchIds,
    Map<int, SupplyUnitPrice>? supplierPrices,
    Map<int, List<SupplyUnitPrice>>? supplierAdditionalPrices,
    Map<int, Set<int>>? supplierBranchIds,
    Set<int> warehouseIds = const {},
    ({String group, String note, bool approved, int? pieces})? analog,
    Json? supplierTerms,
    Map<int, List<SupplySupplierOffer>>? supplierOffers,
  }) {
    _checkSupplyAccess(actor);
    final label = name.trim();
    final maker = manufacturer?.trim();
    final measure = unit.trim();
    final orderMeasure = orderUnit.trim();
    final source = sourceId?.trim();
    final extraUnits = additionalOrderUnits
        ?.map((unit) => unit.trim())
        .toList();
    if ((commonName != null &&
            !_validText(commonName.trim(), 100, allowEmpty: true)) ||
        !_validText(label, 100) ||
        (maker != null && !_validManufacturer(maker)) ||
        (analog != null &&
            !_validProductAnalogs(
              analog.group,
              analog.note,
              analog.approved,
              analog.pieces,
            )) ||
        !_validText(measure, 24) ||
        !_validText(orderMeasure, 24, allowEmpty: true) ||
        (extraUnits != null && !_validAdditionalOrderUnits(extraUnits)) ||
        (stockLimits != null &&
            !_validStockLimits(stockLimits.minimum, stockLimits.maximum)) ||
        (unitsPerOrderMilli != null && !_orderQuantity(unitsPerOrderMilli)) ||
        (supplierPrices != null &&
            !supplierPrices.keys.every(supplierIds.contains)) ||
        !_validSupplierTerms(supplierTerms, supplierIds) ||
        (supplierOffers != null &&
            !_validSupplyOffers({
              for (final entry in supplierOffers.entries)
                '${entry.key}': entry.value
                    .map((offer) => offer._toJson())
                    .toList(),
            }, supplierIds)) ||
        (supplierAdditionalPrices != null &&
            !supplierAdditionalPrices.keys.every(
              (id) => supplierPrices?.containsKey(id) == true,
            )) ||
        (source != null && !_validText(source, 80))) {
      throw _invalidCatalogRecord;
    }
    final selectedSuppliers = supplierIds.toList()..sort();
    final selectedBranches = branchIds.toList()..sort();
    return _writeSupplyStorage((draft) {
      final availableSuppliers = _catalogRecords(
        draft,
        'suppliers',
      ).map((record) => record['id'] as int).toSet();
      final availableBranches = (draft['branches'] as List)
          .cast<Json>()
          .map((branch) => branch['id'] as int)
          .toSet();
      if (!selectedSuppliers.every(availableSuppliers.contains) ||
          !selectedBranches.every(availableBranches.contains)) {
        throw _missingSupplyReference;
      }
      final previous = id == null
          ? null
          : _catalogRecords(
              draft,
              'products',
            ).where((row) => row['id'] == id).firstOrNull;
      final removedBranches = previous == null
          ? const <int>{}
          : _catalogIntSet(
              previous,
              'branchIds',
              'branchId',
            ).difference(branchIds);
      final branchAssignments =
          supplierBranchIds ??
          (previous == null
              ? const <int, Set<int>>{}
              : SupplyProduct.fromJson(previous).supplierBranchIds);
      final productId = _saveCatalogRecord(draft, 'products', id, {
        'name': label,
        if (commonName != null) 'commonName': commonName.trim(),
        if (familyId != null) 'familyId': familyId,
        if (maker != null) 'manufacturer': maker,
        if (analog != null) ...{
          'analogGroup': analog.group.trim(),
          'analogNote': analog.note.trim(),
          'analogApproved': analog.approved,
          'piecesPerPriceUnit': analog.pieces,
        },
        'unit': measure,
        'orderUnit': orderMeasure.isEmpty ? measure : orderMeasure,
        if (extraUnits != null) 'additionalOrderUnits': extraUnits,
        if (stockLimits != null) ...{
          'minimumStock': stockLimits.minimum,
          'maximumStock': stockLimits.maximum,
        },
        'unitsPerOrderMilli':
            orderMeasure.isEmpty || sameSupplyOrderUnit(measure, orderMeasure)
            ? null
            : unitsPerOrderMilli,
        if (source != null) 'sourceId': source,
        'supplierTerms': {
          for (final e
              in (supplierTerms ??
                      previous?['supplierTerms'] as Json? ??
                      <String, dynamic>{})
                  .entries)
            if (supplierIds.contains(int.tryParse(e.key))) e.key: e.value,
        },
        'supplierOffers': {
          for (final entry
              in (supplierOffers ??
                      (previous == null
                          ? const <int, List<SupplySupplierOffer>>{}
                          : SupplyProduct.fromJson(previous).supplierOffers))
                  .entries)
            if (supplierIds.contains(entry.key) && entry.value.isNotEmpty)
              '${entry.key}': entry.value
                  .map((offer) => offer._toJson())
                  .toList(),
        },
        'supplierIds': selectedSuppliers,
        'branchIds': selectedBranches,
        'supplierBranchIds': {
          for (final entry in branchAssignments.entries)
            if (supplierIds.contains(entry.key))
              '${entry.key}': entry.value.intersection(branchIds).toList()
                ..sort(),
        },
      });
      final prices = _catalogRecords(draft, 'prices');
      final previousAdditional = {
        for (final price in prices)
          if (price['productId'] == productId && price['additional'] != null)
            price['supplierId']: price['additional'],
      };
      prices.removeWhere(
        (price) =>
            price['productId'] == productId &&
            (supplierPrices != null ||
                !supplierIds.contains(price['supplierId'])),
      );
      if (supplierPrices != null) {
        prices.addAll([
          for (final entry in supplierPrices.entries)
            {
              'supplierId': entry.key,
              'productId': productId,
              ...entry.value._toJson('minorUnits'),
              if (supplierAdditionalPrices == null &&
                  previousAdditional.containsKey(entry.key))
                'additional': previousAdditional[entry.key]
              else if (supplierAdditionalPrices?[entry.key] case final extras?
                  when extras.isNotEmpty)
                'additional': [
                  for (final price in extras) price._toJson('minorUnits'),
                ],
            },
        ]);
      }
      if (id != null) {
        _removeProductFromSupplierOrder(draft, id, keepSuppliers: supplierIds);
        for (final group in _catalogRecords(draft, 'storageGroups')) {
          if (group['isUnassigned'] != true ||
              !removedBranches.contains(group['branchId']))
            continue;
          final stock = group['stock'] as Json;
          if ((stock['$id'] as Json?)?['quantity'] == null) {
            (group['productIds'] as List).remove(id);
            stock.remove('$id');
          }
        }
        final saved = _catalogRecords(
          draft,
          'products',
        ).where((product) => product['id'] == id).firstOrNull;
        saved?.remove('supplierId');
        saved?.remove('branchId');
        if (supplierIds.isNotEmpty) saved?.remove('priceMinorUnits');
      }
      if (commonName != null && familyId != null) {
        for (final row in _catalogRecords(draft, 'products')) {
          if ((row['familyId'] ?? row['id']) == familyId)
            row['commonName'] = commonName.trim();
        }
      }
      if (declarationIds != null) {
        final missing = declarationIds.toSet();
        for (final doc in _catalogRecords(draft, 'declarations')) {
          if ((doc['documentType'] ?? 'eaeu') != 'eaeu') continue;
          final ids = _catalogIntSet(doc, 'productIds', 'productId').toSet();
          final was = ids.contains(productId);
          if (missing.remove(doc['id'])) {
            if (!was &&
                doc['supplierId'] != null &&
                !supplierIds.contains(doc['supplierId']))
              throw _missingSupplyReference;
            ids.add(productId);
          } else {
            ids.remove(productId);
          }
          if (was != ids.contains(productId)) {
            doc['productIds'] = ids.toList();
            doc.remove('productId');
          }
        }
        if (missing.isNotEmpty) throw _missingSupplyReference;
      }
      for (final entry in scheduleChanges.entries) {
        if (!supplierIds.contains(entry.key)) throw _missingSupplyReference;
        final supplier = _catalogRecords(
          draft,
          'suppliers',
        ).firstWhere((row) => row['id'] == entry.key);
        final schedules = supplier['schedules'] as Json;
        for (final change in entry.value.entries) {
          if (!availableBranches.contains(change.key))
            throw _missingSupplyReference;
          final value = change.value;
          if (value.orderDays.isEmpty &&
              value.deliveryDays.isEmpty &&
              value.note.isEmpty) {
            schedules.remove('${change.key}');
          } else {
            if (!_validSupplySchedule(value.toJson()))
              throw _invalidCatalogRecord;
            schedules['${change.key}'] = value.toJson();
          }
        }
      }
      if (warehouseIds.isNotEmpty) {
        final product = _catalogRecords(
          draft,
          'products',
        ).firstWhere((row) => row['id'] == productId);
        final groups = _catalogRecords(draft, 'storageGroups');
        final selected = groups
            .where(
              (group) =>
                  group['isUnassigned'] != true &&
                  branchIds.contains(group['branchId']) &&
                  warehouseIds.contains(group['id']),
            )
            .toList();
        if (selected.length != warehouseIds.length) {
          throw _missingSupplyReference;
        }
        final destinations = groups
            .where(
              (group) =>
                  group['isUnassigned'] != true &&
                  (warehouseIds.contains(group['id']) ||
                      (group['productIds'] as List).contains(productId)),
            )
            .toList();
        final destinationCounts = <Object?, int>{};
        for (final group in destinations) {
          destinationCounts.update(
            group['branchId'],
            (count) => count + 1,
            ifAbsent: () => 1,
          );
        }
        for (final group in selected) {
          if ((group['productIds'] as List).contains(productId)) continue;
          _placeSupplyStorageProduct(
            draft,
            actor,
            group,
            product,
            allowBranchStock: destinationCounts[group['branchId']] == 1,
            allowGlobal: destinations.length == 1,
          );
        }
      }
    });
  }

  Future<void> saveSupplyAnalogGroup(
    Role actor, {
    String? previousName,
    required String name,
    required Set<int> productIds,
  }) {
    _checkSupplyAccess(actor);
    final title = name.trim();
    if (!_validManufacturer(title) ||
        title.isEmpty ||
        (previousName == null && productIds.isEmpty))
      throw _invalidCatalogRecord;
    final key = _analogGroupKey(title);
    final previous = previousName == null
        ? null
        : _analogGroupKey(previousName);
    return _write((draft) {
      final products = _catalogRecords(draft, 'products');
      String groupOf(Json row) =>
          _analogGroupKey(row['analogGroup'] as String? ?? '');
      if (key != previous && products.any((row) => groupOf(row) == key)) {
        throw const OptimaError('analogGroupNameInUse');
      }
      if (previous != null &&
          !products.any((row) => groupOf(row) == previous)) {
        throw _missingSupplyReference;
      }
      final selected = products
          .where((row) => productIds.contains(row['id']))
          .toList();
      if (selected.length != productIds.length ||
          selected.any((row) {
            final group = groupOf(row);
            return group.isNotEmpty && group != previous;
          }))
        throw _missingSupplyReference;
      for (final row in products) {
        if (productIds.contains(row['id'])) {
          row['analogGroup'] = title;
        } else if (previous != null && groupOf(row) == previous) {
          row.remove('analogGroup');
          row.remove('analogNote');
          row.remove('analogApproved');
        }
      }
    });
  }

  Future<void> deleteSupplyProduct(Role actor, int id) {
    _checkSupplyAccess(actor);
    return _write((draft) {
      final products = _catalogRecords(draft, 'products');
      if (!products.any((product) => product['id'] == id)) {
        throw _missingSupplyReference;
      }
      products.removeWhere((product) => product['id'] == id);
      _removeProductFromSupplierOrder(draft, id);
      _catalogRecords(
        draft,
        'prices',
      ).removeWhere((price) => price['productId'] == id);
      for (final declaration in _catalogRecords(draft, 'declarations')) {
        final productIds = _catalogIntSet(
          declaration,
          'productIds',
          'productId',
        );
        if (productIds.remove(id)) {
          declaration['productIds'] = productIds.toList();
          declaration.remove('productId');
        }
      }
      for (final group in _catalogRecords(draft, 'storageGroups')) {
        (group['productIds'] as List).remove(id);
        (group['stock'] as Json).remove(id.toString());
      }
    });
  }

  Future<void> saveSupplyStorageGroup(
    Role actor, {
    int? id,
    required int branchId,
    required String name,
  }) {
    _checkSupplyAccess(actor);
    final label = name.trim();
    if (!_validText(label, 100)) throw _invalidCatalogRecord;
    return _writeSupplyStorage((draft) {
      if (!_hasBranch(draft, branchId)) throw _missingSupplyReference;
      final groups = _catalogRecords(draft, 'storageGroups');
      if (groups.any(
        (group) =>
            group['id'] != id &&
            group['branchId'] == branchId &&
            (group['name'] as String).trim().toLowerCase() ==
                label.toLowerCase(),
      )) {
        throw const OptimaError('storageGroupExists');
      }
      if (id == null) {
        groups.add({
          'id': OptimaStore._nextId(draft),
          'name': label,
          'branchId': branchId,
          'productIds': <int>[],
          'stock': <String, dynamic>{},
          'isUnassigned': false,
        });
      } else {
        final group = groups.where((row) => row['id'] == id).firstOrNull;
        if (group == null || group['isUnassigned'] == true) {
          throw _missingSupplyReference;
        }
        group['name'] = label;
        group['branchId'] = branchId;
      }
    });
  }

  Future<void> deleteSupplyStorageGroup(Role actor, int id) {
    _checkSupplyAccess(actor);
    return _writeSupplyStorage((draft) {
      final groups = _catalogRecords(draft, 'storageGroups');
      final group = groups.where((row) => row['id'] == id).firstOrNull;
      if (group == null || group['isUnassigned'] == true) {
        throw _missingSupplyReference;
      }
      final unassigned = _ensureUnassignedStorageGroup(
        draft,
        group['branchId'] as int?,
      );
      final unassignedIds = (unassigned['productIds'] as List).cast<int>();
      final unassignedStock = unassigned['stock'] as Json;
      final sourceIds = (group['productIds'] as List).cast<int>();
      final sourceStock = group['stock'] as Json;
      for (final productId in sourceIds) {
        if (!unassignedIds.contains(productId)) unassignedIds.add(productId);
        unassignedStock.putIfAbsent(
          productId.toString(),
          () =>
              sourceStock[productId.toString()] ??
              {'quantity': null, 'unit': 'шт'},
        );
      }
      groups.remove(group);
    });
  }

  Future<void> placeUnassignedStorageGroup(
    Role actor,
    int groupId,
    int? branchId,
  ) {
    _checkSupplyAccess(actor);
    return _writeSupplyStorage((draft) {
      if (branchId != null && !_hasBranch(draft, branchId))
        throw _missingSupplyReference;
      final groups = _catalogRecords(draft, 'storageGroups');
      final group = groups.where((row) => row['id'] == groupId).firstOrNull;
      if (group == null || group['isUnassigned'] != true)
        throw _missingSupplyReference;
      if (group['branchId'] == branchId) return;
      final existing = _findUnassignedStorageGroup(groups, branchId);
      if (existing != null) {
        if (existing['sourceId'] != null && group['sourceId'] != null) {
          throw const OptimaError('storageUnassignedExists');
        }
        final sourceIds = (group['productIds'] as List).cast<int>();
        final sourceStock = group['stock'] as Json;
        final existingStock = existing['stock'] as Json;
        for (final productId in (existing['productIds'] as List).cast<int>()) {
          final source = sourceStock['$productId'] as Json?;
          final stored = existingStock['$productId'] as Json?;
          if (source?['quantity'] != null && stored?['quantity'] != null) {
            throw const OptimaError('storageUnassignedStockConflict');
          }
          if (!sourceIds.contains(productId)) sourceIds.add(productId);
          if (stored != null && source?['quantity'] == null)
            sourceStock['$productId'] = stored;
        }
        if (existing['sourceId'] != null)
          group['sourceId'] = existing['sourceId'];
        groups.remove(existing);
      }
      group['branchId'] = branchId;
    });
  }

  Future<void> reorderSupplyStorageGroups(Role actor, List<int> ids) {
    _checkSupplyAccess(actor);
    return _write((draft) {
      final groups = _catalogRecords(draft, 'storageGroups');
      final byId = {for (final group in groups) group['id'] as int: group};
      if (ids.length != groups.length ||
          ids.toSet().length != ids.length ||
          !ids.toSet().containsAll(byId.keys)) {
        throw _invalidCatalogRecord;
      }
      draft['supplyCatalog']['storageGroups'] = [
        for (final id in ids.reversed) byId[id]!,
      ];
    });
  }

  Future<void> addSupplyStorageProduct(
    Role actor,
    int groupId,
    int productId,
  ) => _writeSupplyStorage((draft) {
    _checkSupplyWorkspaceAccess(actor);
    final group = _catalogRecords(
      draft,
      'storageGroups',
    ).where((row) => row['id'] == groupId).firstOrNull;
    final product = _catalogRecords(
      draft,
      'products',
    ).where((row) => row['id'] == productId).firstOrNull;
    if (group == null || product == null) throw _missingSupplyReference;
    _placeSupplyStorageProduct(draft, actor, group, product);
  });

  Future<void> placeProductInBranchWarehouses(
    Role actor,
    int productId,
    Map<int, int> warehouses,
  ) {
    _checkSupplyAccess(actor);
    return _writeSupplyStorage((draft) {
      final product = _catalogRecords(
        draft,
        'products',
      ).where((row) => row['id'] == productId).firstOrNull;
      if (product == null) throw _missingSupplyReference;
      final branches = _catalogIntSet(product, 'branchIds', 'branchId');
      final groups = {
        for (final row in _catalogRecords(draft, 'storageGroups'))
          row['id']: row,
      };
      for (final entry in warehouses.entries) {
        final group = groups[entry.value];
        if (group == null ||
            group['isUnassigned'] == true ||
            group['branchId'] != entry.key ||
            !branches.contains(entry.key)) {
          throw _missingSupplyReference;
        }
        if ((group['productIds'] as List).contains(productId)) continue;
        _placeSupplyStorageProduct(
          draft,
          actor,
          group,
          product,
          allowGlobal: warehouses.length == 1,
        );
      }
    });
  }

  Future<void> moveSupplyStorageProduct(
    Role actor, {
    required int fromGroupId,
    required int toGroupId,
    required int productId,
  }) => _writeSupplyStorage((draft) {
    _checkSupplyWorkspaceAccess(actor);
    final groups = _catalogRecords(draft, 'storageGroups');
    final source = groups.where((row) => row['id'] == fromGroupId).firstOrNull;
    final target = groups.where((row) => row['id'] == toGroupId).firstOrNull;
    if (source == null || target == null || fromGroupId == toGroupId) {
      throw _missingSupplyReference;
    }
    if (actor != Role.development) {
      _checkSupplyBranchAccess(draft, actor, source['branchId'] as int?);
      _checkSupplyBranchAccess(draft, actor, target['branchId'] as int?);
      if (source['isUnassigned'] != true || target['isUnassigned'] == true) {
        throw const OptimaError('noAccess');
      }
    }
    _moveStorageEntry(
      draft,
      source,
      target,
      productId,
      merge:
          source['isUnassigned'] == true &&
          source['branchId'] == target['branchId'],
    );
  });

  bool storageRemovalHasStock(Role actor, int groupId, int productId) {
    _checkSupplyAccess(actor);
    final group = _catalogRecords(
      _state,
      'storageGroups',
    ).where((row) => row['id'] == groupId).firstOrNull;
    return group != null &&
        _storageEntryNeedsTransfer(_state, group, productId);
  }

  Future<void> removeSupplyStorageProduct(
    Role actor,
    int groupId,
    int productId, {
    int? destinationId,
  }) => _writeSupplyStorage((draft) {
    _checkSupplyAccess(actor);
    final groups = _catalogRecords(draft, 'storageGroups');
    final group = groups.where((row) => row['id'] == groupId).firstOrNull;
    if (group == null) throw _missingSupplyReference;
    if (group['isUnassigned'] == true) return;
    final productIds = (group['productIds'] as List).cast<int>();
    if (!productIds.contains(productId)) throw _missingSupplyReference;
    final branchId = group['branchId'] as int?;
    final remaining = groups
        .where(
          (row) =>
              row['id'] != groupId &&
              row['branchId'] == branchId &&
              row['isUnassigned'] != true &&
              (row['productIds'] as List).contains(productId),
        )
        .toList();
    if (remaining.isEmpty) {
      if (destinationId != null) throw _missingSupplyReference;
      _moveStorageEntry(
        draft,
        group,
        _ensureUnassignedStorageGroup(draft, branchId),
        productId,
        merge: true,
      );
    } else if (_storageEntryNeedsTransfer(draft, group, productId)) {
      final target = remaining
          .where((row) => row['id'] == destinationId)
          .firstOrNull;
      if (target == null) throw const OptimaError('storageChooseBalanceTarget');
      _moveStorageEntry(draft, group, target, productId, merge: true);
    } else {
      productIds.remove(productId);
      (group['stock'] as Json).remove('$productId');
    }
  });

  Future<void> reorderSupplyStorageProducts(
    Role actor,
    int groupId,
    List<int> productIds,
  ) => _write((draft) {
    _checkSupplyAccess(actor);
    final group = _catalogRecords(
      draft,
      'storageGroups',
    ).where((row) => row['id'] == groupId).firstOrNull;
    if (group == null) throw _missingSupplyReference;
    final savedIds = (group['productIds'] as List).cast<int>();
    if (productIds.length != savedIds.length ||
        productIds.toSet().length != productIds.length ||
        !productIds.toSet().containsAll(savedIds)) {
      throw _invalidCatalogRecord;
    }
    group['productIds'] = productIds;
  });

  Future<void> saveSupplyStorageStock(
    Role actor, {
    required int groupId,
    required int productId,
    required num? quantity,
    required String unit,
  }) {
    _checkSupplyWorkspaceAccess(actor);
    final measure = unit.trim();
    if ((quantity != null &&
            (!quantity.isFinite || quantity < 0 || quantity > 1e12)) ||
        !_validText(measure, 24)) {
      throw _invalidCatalogRecord;
    }
    return _write((draft) {
      final group = _catalogRecords(
        draft,
        'storageGroups',
      ).where((row) => row['id'] == groupId).firstOrNull;
      if (group == null) throw _missingSupplyReference;
      if (actor != Role.development) {
        _checkSupplyBranchAccess(draft, actor, group['branchId'] as int?);
      }
      if (!(group['productIds'] as List).contains(productId)) {
        throw _missingSupplyReference;
      }
      (group['stock'] as Json)[productId.toString()] = {
        'quantity': quantity,
        'unit': measure,
        if (quantity != null)
          'updatedAt': DateTime.now().millisecondsSinceEpoch,
      };
    });
  }

  Future<void> saveSupplyPrice(
    Role actor, {
    required int supplierId,
    required int productId,
    required int minorUnits,
  }) {
    _checkSupplyAccess(actor);
    if (!_validSupplyPrice(minorUnits)) throw _invalidCatalogRecord;
    return _write((draft) {
      if (!_catalogRecords(draft, 'products').any(
        (product) =>
            product['id'] == productId &&
            _catalogIntSet(
              product,
              'supplierIds',
              'supplierId',
            ).contains(supplierId),
      )) {
        throw _missingSupplyReference;
      }
      final prices = _catalogRecords(draft, 'prices');
      final existing = prices
          .where(
            (price) =>
                price['productId'] == productId &&
                price['supplierId'] == supplierId,
          )
          .firstOrNull;
      if (existing == null) {
        prices.add({
          'supplierId': supplierId,
          'productId': productId,
          'minorUnits': minorUnits,
        });
      } else {
        existing['minorUnits'] = minorUnits;
        existing.remove(SupplyUnitPrice._preciseField);
      }
    });
  }

  Future<List<ChatAttachment>> saveSupplyDeclaration(
    Role actor, {
    int? id,
    required Set<int> productIds,
    required String organization,
    required int? supplierId,
    ChatAttachment? file,
    List<ChatAttachment>? attachments,
    SupplyDocumentType? type,
    String? documentNumber,
    String? internalNumber,
    DateTime? startDate,
    DateTime? endDate,
    bool editDates = false,
    Map<String, String>? details,
    List<String>? productNames,
  }) async {
    _checkSupplyAccess(actor);
    final organizationName = organization.trim();
    final selectedProducts = productIds.toList();
    if (!_validText(organizationName, 160, allowEmpty: true)) {
      throw _invalidCatalogRecord;
    }
    var removed = <ChatAttachment>[];
    await _write((draft) {
      final availableProducts = _catalogRecords(draft, 'products')
          .where(
            (product) =>
                supplierId == null ||
                _catalogIntSet(
                  product,
                  'supplierIds',
                  'supplierId',
                ).contains(supplierId),
          )
          .map((product) => product['id'])
          .toSet();
      if (!selectedProducts.every(availableProducts.contains) ||
          (supplierId != null &&
              !_catalogRecords(
                draft,
                'suppliers',
              ).any((supplier) => supplier['id'] == supplierId))) {
        throw _missingSupplyReference;
      }
      final previous = _catalogRecords(
        draft,
        'declarations',
      ).where((record) => record['id'] == id).firstOrNull;
      final oldAttachments = _supplyDocumentAttachmentRecords(
        previous ?? const {},
      ).map(ChatAttachment.parse).whereType<ChatAttachment>().toList();
      final chosenAttachments =
          attachments ?? (file == null ? oldAttachments : [file]);
      final values =
          <String, dynamic>{
              if (previous != null) ...previous,
              'productIds': selectedProducts,
              'organization': organizationName,
              'supplierId': supplierId,
              'attachments': chosenAttachments
                  .map((item) => item.toJson())
                  .toList(),
              if (type != null) 'documentType': type.name,
              if (documentNumber != null)
                'documentNumber': documentNumber.trim(),
              if (internalNumber != null)
                'internalNumber': internalNumber.trim(),
              if (editDates)
                'startDate': startDate == null
                    ? null
                    : supplyOrderDateKey(startDate),
              if (editDates)
                'endDate': endDate == null ? null : supplyOrderDateKey(endDate),
              if (details != null) 'details': details,
              if (productNames != null) 'productNames': productNames,
            }
            ..remove('file')
            ..remove('productId');
      if (!_validSupplyDocumentFields(values) ||
          (id == null &&
              selectedProducts.isEmpty &&
              (productNames?.isEmpty ?? true)) ||
          (id == null &&
              chosenAttachments.isEmpty &&
              (documentNumber?.trim().isEmpty ?? true) &&
              (internalNumber?.trim().isEmpty ?? true)))
        throw _invalidCatalogRecord;
      final number = (values['internalNumber'] as String? ?? '').toLowerCase();
      if (number.isNotEmpty &&
          _catalogRecords(draft, 'declarations').any(
            (record) =>
                record['id'] != id &&
                (record['internalNumber'] as String? ?? '')
                        .trim()
                        .toLowerCase() ==
                    number,
          ))
        throw const OptimaError('documentInternalNumberInUse');
      final oldProducts = previous == null
          ? <int>{}
          : _catalogIntSet(previous, 'productIds', 'productId');
      final changedSupplier =
          previous?['supplierId'] != supplierId ||
          previous?['documentType'] != values['documentType'];
      final savedId = _saveCatalogRecord(draft, 'declarations', id, values);
      for (final product in _catalogRecords(draft, 'products')) {
        _syncTermDocument(
          product,
          savedId,
          supplierId,
          linked:
              (values['documentType'] ?? 'eaeu') == 'eaeu' &&
              selectedProducts.contains(product['id']),
          attach: changedSupplier || !oldProducts.contains(product['id']),
        );
      }
      previous?.remove('file');
      previous?.remove('productId');
      removed = OptimaStore._unreferenced(draft, oldAttachments);
    });
    return removed;
  }

  Future<void> saveSupplyWarehouse(
    Role actor, {
    int? id,
    required String name,
    required int branchId,
    required String location,
  }) {
    _checkSupplyAccess(actor);
    final label = name.trim();
    final address = location.trim();
    if (!_validText(label, 100) || !_validText(address, 200))
      throw _invalidCatalogRecord;
    return _write((draft) {
      if (!_hasBranch(draft, branchId)) throw _missingSupplyReference;
      _saveCatalogRecord(draft, 'warehouses', id, {
        'name': label,
        'branchId': branchId,
        'location': address,
      });
    });
  }
}

void _placeSupplyStorageProduct(
  Json draft,
  Role actor,
  Json group,
  Json product, {
  bool allowBranchStock = true,
  bool allowGlobal = true,
}) {
  final productId = product['id'] as int;
  final productIds = (group['productIds'] as List).cast<int>();
  if (productIds.contains(productId))
    throw const OptimaError('storageProductAlreadyThere');
  final groups = _catalogRecords(draft, 'storageGroups');
  final branchId = group['branchId'] as int?;
  final branchStock = _findUnassignedStorageGroup(
    groups,
    branchId,
    productId: productId,
  );
  if (actor != Role.development) {
    _checkSupplyBranchAccess(draft, actor, branchId);
    if (group['isUnassigned'] == true || branchStock == null)
      throw const OptimaError('noAccess');
  }
  productIds.add(productId);
  final unassigned = group['isUnassigned'] == true
      ? null
      : (allowBranchStock ? branchStock : null) ??
            (actor == Role.development && allowGlobal
                ? _findUnassignedStorageGroup(
                    groups,
                    null,
                    productId: productId,
                  )
                : null);
  final stock = (unassigned?['stock'] as Json?)?.remove('$productId');
  (unassigned?['productIds'] as List?)?.remove(productId);
  final unit = (product['unit'] as String?)?.trim() ?? '';
  (group['stock'] as Json)['$productId'] =
      stock ?? {'quantity': null, 'unit': unit.isEmpty ? 'шт' : unit};
}

Iterable<Json> _storageReceipts(Json draft, int groupId, int productId) sync* {
  for (final order in _catalogRecords(draft, 'orders')) {
    for (final line in (order['lines'] as List).cast<Json>()) {
      if (line['receipt'] case final Json posting
          when line['productId'] == productId) {
        if (posting['groupId'] == groupId) yield posting;
      }
    }
  }
}

bool _storageEntryNeedsTransfer(Json draft, Json source, int productId) {
  final entry = (source['stock'] as Json)['$productId'] as Json?;
  return ((entry?['quantity'] as num?) ?? 0) > 0 ||
      _storageReceipts(draft, source['id'] as int, productId).isNotEmpty;
}

void _moveStorageEntry(
  Json draft,
  Json source,
  Json target,
  int productId, {
  required bool merge,
}) {
  final sourceIds = (source['productIds'] as List).cast<int>();
  final targetIds = (target['productIds'] as List).cast<int>();
  if (!sourceIds.contains(productId)) throw _missingSupplyReference;
  if (!merge && targetIds.contains(productId))
    throw const OptimaError('storageProductAlreadyThere');
  final id = '$productId';
  final first = (source['stock'] as Json)[id] as Json?;
  final second = (target['stock'] as Json)[id] as Json?;
  final sourceReceipts = _storageReceipts(
    draft,
    source['id'] as int,
    productId,
  ).toList();
  if (sourceReceipts.isNotEmpty && source['branchId'] != target['branchId']) {
    throw const OptimaError('storageReceiptSameBranch');
  }
  final entries = [
    first,
    second,
  ].whereType<Json>().where((entry) => entry['quantity'] != null).toList();
  final unit = second?['quantity'] != null
      ? second!['unit'] as String
      : (first?['unit'] ??
                second?['unit'] ??
                sourceReceipts.firstOrNull?['unit'] ??
                'шт')
            as String;
  if (entries.any(
        (entry) => !sameSupplyOrderUnit(entry['unit'] as String, unit),
      ) ||
      [
        ...sourceReceipts,
        ..._storageReceipts(draft, target['id'] as int, productId),
      ].any(
        (posting) => !sameSupplyOrderUnit(posting['unit'] as String, unit),
      )) {
    throw const OptimaError('storageMergeDifferentUnits');
  }
  final quantity = entries.fold<num>(
    0,
    (sum, entry) => sum + (entry['quantity'] as num),
  );
  if (!_validReceiptQuantity(quantity)) throw _invalidCatalogRecord;
  final dates =
      entries.map((entry) => entry['updatedAt']).whereType<int>().toList()
        ..sort();
  (target['stock'] as Json)[id] = entries.isEmpty
      ? (first ?? second ?? {'quantity': null, 'unit': unit})
      : {
          'quantity': quantity,
          'unit': unit,
          if (dates.length == entries.length) 'updatedAt': dates.first,
        };
  if (!targetIds.contains(productId)) targetIds.add(productId);
  sourceIds.remove(productId);
  (source['stock'] as Json).remove(id);
  for (final posting in sourceReceipts) {
    posting['groupId'] = target['id'];
  }
}

String _supplyNameKey(String value) =>
    value.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();

String _analogGroupKey(String value) =>
    _supplyNameKey(value).replaceAll('ё', 'е');

Set<int> _upgradeDays(Object? value) {
  if (value is! List) return const {};
  final result = <int>{};
  for (final day in value) {
    if (day is int && day >= 1 && day <= 7) result.add(day);
  }
  return result;
}

void _attachPendingSupplySchedules(
  Json draft,
  int branchId,
  String branchName,
) {
  final key = _supplyNameKey(branchName);
  for (final supplier in _catalogRecords(draft, 'suppliers')) {
    final pending = supplier['pendingSchedules'];
    if (pending is! Json) continue;
    final name = pending.keys
        .where((candidate) => _supplyNameKey(candidate) == key)
        .firstOrNull;
    if (name == null) continue;
    final schedules = supplier['schedules'] is Json
        ? supplier['schedules'] as Json
        : <String, dynamic>{};
    supplier['schedules'] = schedules;
    schedules[branchId.toString()] = pending.remove(name);
  }
}

void _checkSupplyAccess(Role actor) {
  if (actor != Role.development) throw const OptimaError('noAccess');
}

bool _hasBranch(Json state, int branchId) => (state['branches'] as List)
    .cast<Json>()
    .any((branch) => branch['id'] == branchId);

void _removeProductFromSupplierOrder(
  Json state,
  int productId, {
  Set<int> keepSuppliers = const {},
}) {
  for (final supplier in _catalogRecords(state, 'suppliers')) {
    if (!keepSuppliers.contains(supplier['id'])) {
      (supplier['orderProductIds'] as List?)?.remove(productId);
    }
  }
}

int _saveCatalogRecord(Json draft, String section, int? id, Json values) {
  final records = _catalogRecords(draft, section);
  if (id == null) {
    final newId = OptimaStore._nextId(draft);
    records.add({'id': newId, ...values});
    return newId;
  }
  final record = records.where((row) => row['id'] == id).firstOrNull;
  if (record == null) throw _missingSupplyReference;
  record.addAll(values);
  return id;
}

const maxSupplyPriceMinorUnits = 99999999999;

bool _validSupplyPrice(Object? value) =>
    value is int && value >= 0 && value <= maxSupplyPriceMinorUnits;

bool _validSupplySchedule(Object? value) {
  if (value is! Json) return false;
  final oldDays = value['days'];
  final orderValue = value['orderDays'] ?? const <int>[];
  final deliveryValue = value['deliveryDays'] ?? oldDays ?? const <int>[];
  final note = value['note'] ?? '';
  if (note is! String) return false;
  if (orderValue is! List || deliveryValue is! List) return false;
  final minute = value['minute'];
  final orderDays = orderValue;
  final deliveryDays = deliveryValue;
  bool validDays(List days) =>
      days.length <= 7 &&
      days.length == days.toSet().length &&
      days.every((day) => day is int && day >= 1 && day <= 7);
  return (orderDays.isNotEmpty || deliveryDays.isNotEmpty || note.isNotEmpty) &&
      validDays(orderDays) &&
      validDays(deliveryDays) &&
      _validText(note, 500, allowEmpty: true) &&
      (minute == null || minute is int && minute >= 0 && minute < 24 * 60);
}

bool _validAdditionalOrderUnits(Object? units) =>
    units is List &&
    units.every(
      (unit) =>
          unit is String &&
          _validText(unit, 24) &&
          !unit.contains(RegExp(r'[\r\n]')),
    );

bool _validProductAnalogs(
  Object? group,
  Object? note,
  Object? approved,
  Object? pieces,
) =>
    _validText(group, 100, allowEmpty: true) &&
    _validText(note, 180, allowEmpty: true) &&
    approved is bool &&
    ((group as String).trim().isNotEmpty || (!approved && note == '')) &&
    (pieces == null || (pieces is int && pieces >= 1 && pieces <= 1000000));

bool _validSupplyOffers(Object? value, Set<int> supplierIds) {
  if (value == null) return true;
  return value is Json &&
      value.entries.every((entry) {
        final supplier = int.tryParse(entry.key);
        final rows = entry.value;
        if ('$supplier' != entry.key ||
            !supplierIds.contains(supplier) ||
            rows is! List ||
            rows.length > 100)
          return false;
        final parsed = rows
            .map(SupplySupplierOffer._parse)
            .whereType<SupplySupplierOffer>()
            .toList();
        return rows.length == parsed.length &&
            parsed.map((offer) => offer.id).toSet().length == rows.length;
      });
}

bool _validManufacturer(Object? manufacturer) =>
    manufacturer is String &&
    _validText(manufacturer, 100, allowEmpty: true) &&
    !manufacturer.contains(RegExp(r'[\r\n]'));

bool _validSupplyCatalog(Json state, bool Function(Object?) validId) {
  final catalog = state['supplyCatalog'];
  if (catalog is! Json ||
      _catalogSections.any((section) {
        final rows = catalog[section];
        return rows is! List || rows.any((row) => row is! Json);
      }))
    return false;

  final branches = {
    for (final branch in (state['branches'] as List).cast<Json>())
      branch['id'] as int,
  };
  final suppliers = <int>{};
  for (final supplier in _catalogRecords(state, 'suppliers')) {
    final schedules = supplier['schedules'];
    final pendingSchedules =
        supplier['pendingSchedules'] ?? const <String, dynamic>{};
    if (!validId(supplier['id']) ||
        !_validText(supplier['name'], 100) ||
        !_validText(supplier['contactName'] ?? '', 70, allowEmpty: true) ||
        !_validOptionalProfilePhone(supplier['phone'] ?? '') ||
        (supplier['whatsapp'] != null &&
            supplier['whatsapp'] != '' &&
            (supplier['whatsapp'] is! String ||
                whatsappContactUri(supplier['whatsapp'] as String) == null)) ||
        schedules is! Json ||
        pendingSchedules is! Json ||
        pendingSchedules.entries.any(
          (entry) =>
              !_validText(entry.key, 50) || !_validSupplySchedule(entry.value),
        )) {
      return false;
    }
    for (final entry in schedules.entries) {
      final id = int.tryParse(entry.key);
      if (id == null ||
          '$id' != entry.key ||
          !branches.contains(id) ||
          !_validSupplySchedule(entry.value)) {
        return false;
      }
    }
    suppliers.add(supplier['id'] as int);
  }

  final productSuppliers = <int, Set<int>>{};
  final productSourceIds = <String>{};
  for (final product in _catalogRecords(state, 'products')) {
    final supplierIds = _catalogIntList(product, 'supplierIds', 'supplierId');
    final branchIds = _catalogIntList(product, 'branchIds', 'branchId');
    if (!validId(product['id']) ||
        !_validText(product['name'], 100) ||
        !_validText(product['commonName'] ?? '', 100, allowEmpty: true) ||
        (product['familyId'] != null &&
            (product['familyId'] is! int ||
                (product['familyId'] as int) <= 0)) ||
        (product['manufacturer'] != null &&
            !_validManufacturer(product['manufacturer'])) ||
        !_validProductAnalogs(
          product['analogGroup'] ?? '',
          product['analogNote'] ?? '',
          product['analogApproved'] ?? false,
          product['piecesPerPriceUnit'],
        ) ||
        !_validText(product['unit'] ?? '', 24, allowEmpty: true) ||
        !_validText(
          product['orderUnit'] ?? product['unit'] ?? '',
          24,
          allowEmpty: true,
        ) ||
        (product['unitsPerOrderMilli'] != null &&
            !_orderQuantity(product['unitsPerOrderMilli'])) ||
        (product['additionalOrderUnits'] != null &&
            !_validAdditionalOrderUnits(product['additionalOrderUnits'])) ||
        !_validStockLimits(product['minimumStock'], product['maximumStock']) ||
        (product['priceMinorUnits'] != null &&
            !_validSupplyPrice(product['priceMinorUnits'])) ||
        (product['sourceId'] != null &&
            (product['sourceId'] is! String ||
                !_validText(product['sourceId'], 80) ||
                !productSourceIds.add(product['sourceId'] as String))) ||
        supplierIds == null ||
        branchIds == null ||
        !supplierIds.every(suppliers.contains) ||
        !branchIds.every(branches.contains)) {
      return false;
    }
    productSuppliers[product['id'] as int] = supplierIds.toSet();
    if (!_validSupplierTerms(product['supplierTerms'], supplierIds.toSet()))
      return false;
    if (!_validSupplyOffers(product['supplierOffers'], supplierIds.toSet()))
      return false;
    final supplierBranches = product['supplierBranchIds'];
    if (supplierBranches != null) {
      if (supplierBranches is! Json) return false;
      for (final entry in supplierBranches.entries) {
        final supplierId = int.tryParse(entry.key);
        final assigned = entry.value;
        if (supplierId == null ||
            entry.key != '$supplierId' ||
            !supplierIds.contains(supplierId) ||
            assigned is! List ||
            assigned.toSet().length != assigned.length ||
            !assigned.every((id) => id is int && branchIds.contains(id))) {
          return false;
        }
      }
    }
  }

  for (final supplier in _catalogRecords(state, 'suppliers')) {
    final order = supplier['orderProductIds'];
    if (order != null &&
        (order is! List ||
            order.toSet().length != order.length ||
            !order.every(
              (id) =>
                  id is int &&
                  productSuppliers[id]?.contains(supplier['id']) == true,
            ))) {
      return false;
    }
  }

  for (final group in _catalogRecords(state, 'storageGroups')) {
    final productIds = group['productIds'];
    final stock = group['stock'] ?? const <String, dynamic>{};
    final sourceId = group['sourceId'];
    if (!validId(group['id']) ||
        !_validText(group['name'], 100) ||
        (sourceId != null && !_validText(sourceId, 80)) ||
        (group['branchId'] != null &&
            (group['branchId'] is! int ||
                !branches.contains(group['branchId'] as int))) ||
        (group['isUnassigned'] != null && group['isUnassigned'] is! bool) ||
        productIds is! List ||
        productIds.any((id) => id is! int) ||
        productIds.length != productIds.toSet().length ||
        !productIds.every(productSuppliers.containsKey) ||
        stock is! Json) {
      return false;
    }
    final productIdSet = productIds.cast<int>().toSet();
    for (final entry in stock.entries) {
      final productId = int.tryParse(entry.key);
      final value = entry.value;
      final quantity = value is Json ? value['quantity'] : null;
      final unit = value is Json ? value['unit'] : null;
      if (productId == null ||
          '$productId' != entry.key ||
          !productIdSet.contains(productId) ||
          value is! Json ||
          (quantity != null &&
              (quantity is! num ||
                  !quantity.isFinite ||
                  quantity < 0 ||
                  quantity > 1e12)) ||
          (value['updatedAt'] != null &&
              !_validTimestamp(value['updatedAt'])) ||
          !_validText(unit, 24)) {
        return false;
      }
    }
  }

  final priced = <String>{};
  for (final price in _catalogRecords(state, 'prices')) {
    final product = price['productId'];
    final supplier = price['supplierId'];
    final productSupplierIds = product is int
        ? productSuppliers[product]
        : null;
    if (product is! int ||
        supplier is! int ||
        productSupplierIds == null ||
        !productSupplierIds.contains(supplier) ||
        !priced.add('$product:$supplier') ||
        SupplyUnitPrice._fromJson(price, 'minorUnits') == null ||
        (price['additional'] != null &&
            (price['additional'] is! List ||
                !(price['additional'] as List).every(
                  (row) =>
                      row is Json &&
                      SupplyUnitPrice._fromJson(row, 'minorUnits') != null,
                )))) {
      return false;
    }
  }

  final documentNumbers = <String>{};
  final importedDocuments = <String>{};
  for (final declaration in _catalogRecords(state, 'declarations')) {
    final productIds = _catalogIntList(declaration, 'productIds', 'productId');
    final supplierId = declaration['supplierId'];
    if (!validId(declaration['id']) ||
        productIds == null ||
        !productIds.every(productSuppliers.containsKey) ||
        !_validText(declaration['organization'] ?? '', 160, allowEmpty: true) ||
        (supplierId != null &&
            (supplierId is! int || !suppliers.contains(supplierId))) ||
        !_validSupplyDocumentFields(declaration)) {
      return false;
    }
    final number = (declaration['internalNumber'] as String? ?? '')
        .trim()
        .toLowerCase();
    if (number.isNotEmpty && !documentNumbers.add(number)) return false;
    if (declaration['documentSourceId'] case final String source
        when !importedDocuments.add(source))
      return false;
  }

  for (final order in _catalogRecords(state, 'orders')) {
    if (!validId(order['id']) || SupplyOrder.parse(order) == null) return false;
  }

  return _catalogRecords(state, 'warehouses').every(
    (warehouse) =>
        validId(warehouse['id']) &&
        _validText(warehouse['name'], 100) &&
        warehouse['branchId'] is int &&
        branches.contains(warehouse['branchId']) &&
        _validText(warehouse['location'], 200),
  );
}
