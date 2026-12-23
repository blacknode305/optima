part of 'model.dart';

enum SupplyDocumentType {
  eaeu('documentDeclarations'),
  veterinary('documentVeterinary'),
  certificate('documentCertificates'),
  specification('documentSpecifications');

  const SupplyDocumentType(this.labelKey);
  final String labelKey;

  static SupplyDocumentType? parse(Object? value) =>
      values.where((type) => type.name == value).firstOrNull;
}

enum SupplyDocumentTerm {
  all('documentTermAll'),
  expired('documentTermExpired'),
  soon('documentTermSoon'),
  valid('documentTermValid'),
  unknown('documentTermUnknown');

  const SupplyDocumentTerm(this.labelKey);
  final String labelKey;

  bool matches(DateTime? end, DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    final boundary = DateTime(now.year, now.month, now.day + 30);
    return switch (this) {
      all => true,
      expired => end != null && end.isBefore(today),
      soon => end != null && !end.isBefore(today) && !end.isAfter(boundary),
      valid => end != null && !end.isBefore(today),
      unknown => end == null,
    };
  }
}

const supplyDocumentDetailKeys = {
  'productType': 'documentProductType',
  'manufacturerName': 'productManufacturer',
  'originCountry': 'documentOrigin',
  'productDescription': 'documentDescription',
  'technicalRegulations': 'documentRegulations',
  'registrationDate': 'documentRegistrationDate',
  'issueDate': 'documentIssueDate',
  'qrUrl': 'documentQrUrl',
  'recipientName': 'documentRecipient',
  'batchDetails': 'documentBatch',
  'quantityPlaces': 'documentPackages',
  'netWeight': 'documentWeight',
  'receiptDate': 'documentReceiptDate',
  'receiptReference': 'documentReceiptReference',
  'supplierNameHint': 'documentSupplierSource',
  'notes': 'supplierNote',
  'reviewStatus': 'documentReviewStatus',
  'qrPresent': 'documentQrPresent',
  'archivedAt': 'documentArchivedAt',
  'archiveReason': 'documentArchiveReason',
  'archiveNote': 'documentArchiveNote',
  'replacementRequestedAt': 'documentReplacementDate',
  'replacesId': 'documentReplaces',
  'importSourceId': 'documentSourceReference',
};

DateTime? parseSupplyDocumentDate(Object? value) {
  if (value is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value))
    return null;
  final day = DateTime.tryParse(value);
  return day != null && supplyOrderDateKey(day) == value ? day : null;
}

Iterable<Json> _supplyDocumentAttachmentRecords(Json record) sync* {
  if (record['file'] case final Json legacy) yield legacy;
  if (record['attachments'] case final List values)
    yield* values.whereType<Json>();
}

bool _validSupplyDocumentFields(Json row) {
  if ((row['documentType'] != null &&
          SupplyDocumentType.parse(row['documentType']) == null) ||
      !_validText(row['documentNumber'] ?? '', 100, allowEmpty: true) ||
      !_validText(row['internalNumber'] ?? '', 48, allowEmpty: true) ||
      (row['documentSourceId'] != null &&
          !_validText(row['documentSourceId'], 100)) ||
      (row['startDate'] != null &&
          parseSupplyDocumentDate(row['startDate']) == null) ||
      (row['endDate'] != null &&
          parseSupplyDocumentDate(row['endDate']) == null))
    return false;
  for (final key in ['productNames', 'referenceFiles']) {
    if (row[key] case final Object list
        when list is! List ||
            list.length > 400 ||
            list.any((value) => !_validText(value, 600))) {
      return false;
    }
  }
  if (row['details'] case final Object details
      when details is! Json ||
          details.entries.any(
            (entry) =>
                !supplyDocumentDetailKeys.containsKey(entry.key) ||
                !_validText(entry.value, 4000, allowEmpty: true),
          ))
    return false;
  final attachments = row['attachments'];
  if ((row['file'] != null &&
          ChatAttachment.parse(row['file'])?.kind != AttachmentKind.file) ||
      (attachments != null &&
          (attachments is! List ||
              attachments.any((entry) => ChatAttachment.parse(entry) == null))))
    return false;
  final keys = <String>{};
  for (final raw in _supplyDocumentAttachmentRecords(row)) {
    final attachment = ChatAttachment.parse(raw);
    if (attachment == null ||
        ![
          AttachmentKind.file,
          AttachmentKind.image,
        ].contains(attachment.kind) ||
        !keys.add(attachment.storageKey))
      return false;
  }
  return true;
}

class SupplyDocumentBatch {
  const SupplyDocumentBatch._(this._rows);
  final List<Json> _rows;
  int get count => _rows.length;
}

// Keep explicit supplier choices when unrelated document properties change.
void _syncTermDocument(
  Json product,
  int id,
  int? supplier, {
  required bool linked,
  bool attach = false,
  bool deleted = false,
}) {
  for (final e
      in (product['supplierTerms'] as Json? ?? <String, dynamic>{}).entries) {
    final t = e.value as Json;
    if (t['documentIds'] == null) continue;
    final ids = (t['documentIds'] as List).cast<int>().toSet();
    if (!linked || supplier != null && e.key != '$supplier') {
      ids.remove(id);
    } else if (attach) {
      ids.add(id);
    }
    t['documentIds'] = ids.toList();
  }
  for (final e
      in (product['supplierOffers'] as Json? ?? <String, dynamic>{}).entries) {
    if (deleted || supplier != null && e.key != '$supplier') {
      for (final offer in (e.value as List).cast<Json>()) {
        (offer['documentIds'] as List?)?.remove(id);
      }
    }
  }
}

extension OptimaSupplyDocuments on OptimaStore {
  Future<void> linkProductToSupplyDocuments(
    Role actor,
    int productId,
    Set<int> documentIds,
  ) {
    _checkSupplyAccess(actor);
    return _write((draft) {
      final product = _catalogRecords(
        draft,
        'products',
      ).where((row) => row['id'] == productId).firstOrNull;
      if (product == null) throw _missingSupplyReference;
      final suppliers = _catalogIntSet(product, 'supplierIds', 'supplierId');
      final documents = {
        for (final row in _catalogRecords(draft, 'declarations'))
          row['id']: row,
      };
      for (final id in documentIds) {
        final document = documents[id];
        if (document == null ||
            (document['supplierId'] != null &&
                !suppliers.contains(document['supplierId']))) {
          throw _missingSupplyReference;
        }
        document['productIds'] = {
          ..._catalogIntSet(document, 'productIds', 'productId'),
          productId,
        }.toList();
        document.remove('productId');
        if ((document['documentType'] ?? 'eaeu') == 'eaeu')
          _syncTermDocument(
            product,
            id,
            document['supplierId'] as int?,
            linked: true,
            attach: true,
          );
      }
    });
  }

  Future<List<ChatAttachment>> deleteSupplyDocument(Role actor, int id) async {
    _checkSupplyAccess(actor);
    late List<ChatAttachment> removed;
    await _write((draft) {
      final records = _catalogRecords(draft, 'declarations');
      final index = records.indexWhere((row) => row['id'] == id);
      if (index < 0) throw _missingSupplyReference;
      final record = records.removeAt(index);
      for (final product in _catalogRecords(draft, 'products')) {
        _syncTermDocument(product, id, null, linked: false, deleted: true);
      }
      removed = OptimaStore._unreferenced(
        draft,
        _supplyDocumentAttachmentRecords(record)
            .map(ChatAttachment.parse)
            .whereType<ChatAttachment>(),
      );
    });
    return removed;
  }

  SupplyDocumentBatch inspectSupplyDocuments(Role actor, String text) {
    _checkSupplyAccess(actor);
    if (utf8.encode(text).length > _backupLimit)
      throw const OptimaError('backupTooLarge');
    try {
      final document = jsonDecode(text);
      if (document is! Json) throw const OptimaError('documentImportInvalid');
      final rows = switch (document['format']) {
        'dashboardx-data-snapshot-v1' =>
          (document['data'] as Json?)?['declarations'],
        'optima-documents-upgrade-v1' => document['documents'],
        _ => null,
      };
      if (rows is! List || rows.isEmpty)
        throw const OptimaError('documentImportInvalid');
      final result = <String, Json>{};
      for (final row in rows) {
        if (row is! Json || !_validText(row['id'], 83))
          throw const OptimaError('documentImportInvalid');
        final type = SupplyDocumentType.parse(row['documentType']);
        if (type == null) throw const OptimaError('documentImportInvalid');
        final source = 'dashboardx:' + (row['id'] as String);
        final details = <String, String>{
          for (final key in supplyDocumentDetailKeys.keys)
            if (_documentImportText(row[key], 4000).isNotEmpty)
              key: _documentImportText(row[key], 4000),
        };
        final itemValues = row['productItems'];
        final products = itemValues is List
            ? itemValues
            : itemValues is String
            ? itemValues.split('\n')
            : const [];
        final values = <String, dynamic>{
          'documentSourceId': source,
          'documentType': type.name,
          'organization': _documentImportText(row['applicantName'], 160),
          'documentNumber': _documentImportText(row['documentNumber'], 100),
          'startDate': parseSupplyDocumentDate(row['startDate']) == null
              ? null
              : row['startDate'],
          'endDate': parseSupplyDocumentDate(row['endDate']) == null
              ? null
              : row['endDate'],
          'details': details,
          'productNames': _documentImportNames(products),
          'referenceFiles': _documentImportNames(
            (row['attachments'] as List? ?? const []).whereType<Json>().map(
              (file) => file['name'],
            ),
          ),
          'attachments': <Json>[],
        };
        if (!_validSupplyDocumentFields(values))
          throw const OptimaError('documentImportInvalid');
        result[source] = values;
      }
      return SupplyDocumentBatch._(List.unmodifiable(result.values));
    } on FormatException {
      throw const OptimaError('documentImportInvalid');
    } on TypeError {
      throw const OptimaError('documentImportInvalid');
    }
  }

  Future<({int added, int skipped, int linked})> applySupplyDocuments(
    Role actor,
    SupplyDocumentBatch batch,
  ) async {
    _checkSupplyAccess(actor);
    var added = 0, skipped = 0, linked = 0;
    await _write((draft) {
      final records = _catalogRecords(draft, 'declarations');
      final existing = {
        for (final row in records)
          if (row['documentSourceId'] != null) row['documentSourceId'],
      };
      final suppliers = <String, List<Json>>{};
      final products = <String, List<Json>>{};
      for (final supplier in _catalogRecords(draft, 'suppliers')) {
        suppliers
            .putIfAbsent(_supplyNameKey(supplier['name'] as String), () => [])
            .add(supplier);
      }
      for (final product in _catalogRecords(draft, 'products')) {
        products
            .putIfAbsent(_supplyNameKey(product['name'] as String), () => [])
            .add(product);
      }
      for (final row in batch._rows) {
        if (!existing.add(row['documentSourceId'])) {
          skipped++;
          continue;
        }
        final hint =
            (row['details'] as Map<String, String>)['supplierNameHint'] ?? '';
        final supplierId =
            suppliers[_supplyNameKey(hint)]?.singleOrNull?['id'] as int?;
        final productIds = <int>{};
        for (final name in row['productNames'] as List<String>) {
          final product = products[_supplyNameKey(name)]
              ?.where(
                (item) =>
                    supplierId == null ||
                    _catalogIntSet(
                      item,
                      'supplierIds',
                      'supplierId',
                    ).contains(supplierId),
              )
              .singleOrNull;
          if (product != null) productIds.add(product['id'] as int);
        }
        records.add({
          'id': OptimaStore._nextId(draft),
          ...row,
          'supplierId': supplierId,
          'productIds': productIds.toList(),
        });
        added++;
        if (productIds.isNotEmpty) linked++;
      }
    });
    return (added: added, skipped: skipped, linked: linked);
  }
}

String _documentImportText(Object? value, int limit) {
  if (value is! String && value is! num && value is! bool) return '';
  final text = value.toString().trim();
  return text.length <= limit ? text : text.substring(0, limit);
}

List<String> _documentImportNames(Iterable<Object?> values) => {
  for (final value in values)
    if (_documentImportText(value, 600).isNotEmpty)
      _documentImportText(value, 600),
}.toList();
