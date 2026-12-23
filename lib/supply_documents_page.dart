import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'appearance.dart';
import 'model.dart';
import 'platform.dart';
import 'strings.dart';

String supplyDocumentNumber(SupplyDeclaration document) => [
  if (document.documentNumber.isNotEmpty) document.documentNumber,
  if (document.internalNumber.isNotEmpty) '#${document.internalNumber}',
].join(' · ');

String supplyDocumentTitle(SupplyDeclaration document, String language) {
  final number = supplyDocumentNumber(document);
  return number.isNotEmpty
      ? number
      : document.label.isNotEmpty
      ? document.label
      : translate(language, document.type.labelKey);
}

String _dateLabel(BuildContext context, DateTime? date) => date == null
    ? '—'
    : MaterialLocalizations.of(context).formatCompactDate(date);

String _documentDetailValue(String key, String value, String language) {
  if (key == 'qrPresent') {
    return translate(language, value == 'true' ? 'documentYes' : 'documentNo');
  }
  if (key == 'reviewStatus' && value == 'needs_review') {
    return translate(language, 'documentNeedsReview');
  }
  return value;
}

List<String> _documentProducts(
  SupplyCatalog catalog,
  SupplyDeclaration document,
) => {
  for (final product in catalog.products)
    if (document.productIds.contains(product.id) ||
        product.supplierOffers.values
            .expand((o) => o)
            .any((o) => o.documentIds.contains(document.id)))
      product.name,
  ...document.productNames,
}.toList();

Future<void> showSupplyDocument(
  BuildContext context,
  OptimaStore store,
  OptimaPlatform device,
  SupplyDeclaration document,
) {
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      scrollable: true,
      title: Text(supplyDocumentTitle(document, store.language)),
      content: SizedBox(
        width: 510,
        child: _SupplyDocumentDetails(
          store: store,
          device: device,
          document: document,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: Text(translate(store.language, 'close')),
        ),
      ],
    ),
  );
}

class SupplyDocumentsPage extends StatefulWidget {
  const SupplyDocumentsPage({
    required this.store,
    required this.device,
    super.key,
  });

  final OptimaStore store;
  final OptimaPlatform device;

  @override
  State<SupplyDocumentsPage> createState() => _SupplyDocumentsPageState();
}

class _SupplyDocumentsPageState extends State<SupplyDocumentsPage> {
  final _search = TextEditingController();
  SupplyDocumentType? _type = SupplyDocumentType.eaeu;
  SupplyDocumentTerm _term = SupplyDocumentTerm.all;
  DateTime? _deadline;
  bool _busy = false;

  OptimaStore get _store => widget.store;
  OptimaPlatform get _device => widget.device;
  String t(String key, [Map<String, Object> fields = const {}]) =>
      translate(_store.language, key, fields);

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _toast(String key, [Map<String, Object> fields = const {}]) {
    if (mounted)
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(t(key, fields))));
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } on OptimaError catch (error) {
      _toast(error.code);
    } on PlatformException {
      _toast('deviceUnavailable');
    } on FileSystemException {
      _toast('saveFailed');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import() => _run(() async {
    final path = await _device.pickBackup();
    if (path == null) return;
    final file = File(path);
    try {
      if (await file.length() > 64 * 1024 * 1024)
        throw const OptimaError('backupTooLarge');
      final batch = _store.inspectSupplyDocuments(
        Role.development,
        await file.readAsString(),
      );
      if (!mounted) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(t('documentImport')),
          content: Text(t('documentImportPrompt', {'count': batch.count})),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(t('cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(t('apply')),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      final result = await _store.applySupplyDocuments(Role.development, batch);
      _toast('documentImported', {
        'added': result.added,
        'skipped': result.skipped,
        'linked': result.linked,
      });
    } finally {
      await file.delete().catchError((Object _) => file);
    }
  });

  Future<void> _edit([SupplyDeclaration? document]) => _run(() async {
    final draft = await showDialog<_DocumentEdit>(
      context: context,
      builder: (_) => _SupplyDocumentEditor(
        store: _store,
        device: _device,
        type: _type ?? SupplyDocumentType.eaeu,
        existing: document,
      ),
    );
    if (draft == null) return;
    var committed = false;
    try {
      if (!mounted) return;
      final removed = await _store.saveSupplyDeclaration(
        Role.development,
        id: document?.id,
        organization: draft.organization,
        productIds: draft.productIds,
        supplierId: draft.supplierId,
        type: draft.type,
        documentNumber: draft.number,
        internalNumber: draft.internal,
        startDate: draft.start,
        endDate: draft.end,
        editDates: true,
        details: draft.details,
        productNames: draft.names,
        attachments: draft.attachments,
      );
      committed = true;
      _type = draft.type;
      for (final file in removed) {
        await _device.discardAttachment(file);
      }
    } finally {
      final kept = committed
          ? draft.attachments.map((item) => item.storageKey).toSet()
          : const <String>{};
      for (final file in draft.staged) {
        if (!kept.contains(file.storageKey))
          await _device.discardAttachment(file);
      }
    }
  });

  Future<void> _delete(SupplyDeclaration document) => _run(() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(t('documentDelete')),
        content: Text(supplyDocumentTitle(document, _store.language)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(t('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(t('delete')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final removed = await _store.deleteSupplyDocument(
      Role.development,
      document.id,
    );
    for (final item in removed) {
      await _device.discardAttachment(item);
    }
  });

  Future<void> _chooseDeadline() async {
    final date = await showDatePicker(
      context: context,
      firstDate: DateTime(1900),
      lastDate: DateTime(2200),
      initialDate: _deadline ?? DateTime.now(),
    );
    if (mounted && date != null) setState(() => _deadline = date);
  }

  @override
  Widget build(BuildContext context) {
    final catalog = _store.supplyCatalog(Role.development);
    final query = _search.text.trim().toLowerCase();
    final now = DateTime.now();
    final records =
        catalog.declarations
            .where(
              (record) =>
                  (_type == null || record.type == _type) &&
                  _term.matches(record.endDate, now) &&
                  (_deadline == null ||
                      (record.endDate?.isAfter(_deadline!) == false)) &&
                  (query.isEmpty ||
                      [
                        record.documentNumber,
                        record.internalNumber,
                        record.organization,
                        record.details['manufacturerName'] ?? '',
                        ..._documentProducts(catalog, record),
                      ].any((value) => value.toLowerCase().contains(query))),
            )
            .toList()
          ..sort((first, second) {
            final compared = (first.endDate ?? DateTime(9999)).compareTo(
              second.endDate ?? DateTime(9999),
            );
            return compared == 0 ? second.id.compareTo(first.id) : compared;
          });
    final layout = OptimaLayout.of(context);
    return ListView.builder(
      key: const PageStorageKey('supply-documents'),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: layout.supplyInsets(),
      itemCount: 1 + (records.isEmpty ? 1 : records.length),
      itemBuilder: (context, index) {
        if (index == 0) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 5,
                children: [
                  ChoiceChip(
                    label: Text(t('documentAllTypes')),
                    selected: _type == null,
                    onSelected: _busy
                        ? null
                        : (_) => setState(() => _type = null),
                  ),
                  for (final type in SupplyDocumentType.values)
                    ChoiceChip(
                      label: Text(t(type.labelKey)),
                      selected: type == _type,
                      onSelected: _busy
                          ? null
                          : (_) => setState(() => _type = type),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                children: [
                  FilledButton.icon(
                    icon: const Icon(Icons.add_rounded),
                    onPressed: _busy ? null : () => _edit(),
                    label: Text(t('documentNew')),
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.upload_file_outlined),
                    onPressed: _busy ? null : _import,
                    label: Text(t('documentImport')),
                  ),
                ],
              ),
              const SizedBox(height: 13),
              TextField(
                controller: _search,
                decoration: InputDecoration(
                  labelText: t('documentSearch'),
                  prefixIcon: const Icon(Icons.search_rounded),
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 13),
              DropdownButtonFormField<SupplyDocumentTerm>(
                initialValue: _term,
                isExpanded: true,
                decoration: InputDecoration(labelText: t('documentTerm')),
                items: [
                  for (final term in SupplyDocumentTerm.values)
                    DropdownMenuItem(
                      value: term,
                      child: Text(t(term.labelKey)),
                    ),
                ],
                onChanged: _busy
                    ? null
                    : (term) => setState(
                        () => _term = term ?? SupplyDocumentTerm.all,
                      ),
              ),
              Wrap(
                spacing: 4,
                children: [
                  TextButton.icon(
                    onPressed: _busy ? null : _chooseDeadline,
                    icon: const Icon(Icons.calendar_today_outlined, size: 16),
                    label: Text(
                      _deadline == null
                          ? t('documentDeadline')
                          : '${t('documentDeadline')} · ${_dateLabel(context, _deadline)}',
                    ),
                  ),
                  if (_deadline != null)
                    IconButton(
                      tooltip: t('clearFilter'),
                      onPressed: () => setState(() => _deadline = null),
                      icon: const Icon(Icons.close_rounded),
                    ),
                ],
              ),
              const SizedBox(height: 10),
            ],
          );
        }
        if (records.isEmpty) return Text(t('catalogNoFilterResults'));
        final item = records[index - 1];
        final term = [
          SupplyDocumentTerm.expired,
          SupplyDocumentTerm.soon,
          SupplyDocumentTerm.unknown,
          SupplyDocumentTerm.valid,
        ].firstWhere((term) => term.matches(item.endDate, now));
        final color = switch (term) {
          SupplyDocumentTerm.expired => Colors.red,
          SupplyDocumentTerm.soon => Colors.orange,
          SupplyDocumentTerm.valid => Colors.green,
          _ => Colors.blueGrey,
        };
        final status = [
          if (term == SupplyDocumentTerm.valid) t(term.labelKey),
          if (item.endDate != null)
            '${t('documentEndDate')} · ${_dateLabel(context, item.endDate)}'
          else
            t('documentTermUnknown'),
          if (SupplyDocumentTerm.expired.matches(item.endDate, now))
            t(SupplyDocumentTerm.expired.labelKey),
          if (SupplyDocumentTerm.soon.matches(item.endDate, now))
            t(SupplyDocumentTerm.soon.labelKey),
          if (item.organization.isNotEmpty) item.organization,
        ];
        return Card(
          color: Color.alphaBlend(
            color.withValues(alpha: 0.10),
            Theme.of(context).colorScheme.surface,
          ),
          key: ValueKey('supply-document-${item.id}'),
          elevation: 0,
          margin: const EdgeInsets.only(bottom: 6),
          child: ExpansionTile(
            key: PageStorageKey('document-details-${item.id}'),
            dense: true,
            leading: Icon(Icons.description_outlined, color: color),
            title: Text(supplyDocumentTitle(item, _store.language)),
            subtitle: Text(
              status.join(' · '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
            childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
            children: [
              _SupplyDocumentDetails(
                store: _store,
                device: _device,
                document: item,
              ),
              Wrap(
                spacing: 6,
                children: [
                  TextButton.icon(
                    onPressed: _busy ? null : () => _edit(item),
                    icon: const Icon(Icons.edit_outlined),
                    label: Text(t('editCatalog')),
                  ),
                  TextButton.icon(
                    onPressed: _busy ? null : () => _delete(item),
                    icon: const Icon(Icons.delete_outline),
                    label: Text(t('delete')),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class _SupplyDocumentDetails extends StatelessWidget {
  const _SupplyDocumentDetails({
    required this.store,
    required this.device,
    required this.document,
  });

  final OptimaStore store;
  final OptimaPlatform device;
  final SupplyDeclaration document;

  @override
  Widget build(BuildContext context) {
    final catalog = store.supplyCatalog(Role.development);
    final supplier = catalog.suppliers
        .where((item) => item.id == document.supplierId)
        .firstOrNull;
    final products = _documentProducts(catalog, document);
    String t(String key) => translate(store.language, key);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (document.documentNumber.isNotEmpty)
          Text('${t('documentNumber')} · ${document.documentNumber}'),
        if (document.internalNumber.isNotEmpty)
          Text('${t('documentInternalNumber')} · ${document.internalNumber}'),
        if (document.startDate != null)
          Text(
            '${t('documentStartDate')} · ${_dateLabel(context, document.startDate)}',
          ),
        if (document.endDate != null)
          Text(
            '${t('documentEndDate')} · ${_dateLabel(context, document.endDate)}',
          ),
        if (document.organization.isNotEmpty)
          Text('${t('declarationOrganization')} · ${document.organization}'),
        if (supplier != null)
          Text('${t('declarationSupplier')} · ${supplier.name}'),
        if (products.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            t('declarationProducts'),
            style: Theme.of(context).textTheme.labelLarge,
          ),
          for (final name in products) Text('• ' + name),
        ],
        if (document.details.isNotEmpty)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            childrenPadding: const EdgeInsets.only(bottom: 6),
            expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
            title: Text(t('documentCharacteristics')),
            children: [
              for (final entry in document.details.entries)
                Padding(
                  padding: const EdgeInsets.only(bottom: 5),
                  child: Text(
                    '${t(supplyDocumentDetailKeys[entry.key] ?? entry.key)} · ${_documentDetailValue(entry.key, entry.value, store.language)}',
                  ),
                ),
            ],
          ),
        for (final item in document.attachments)
          _DocumentAttachment(store: store, device: device, attachment: item),
        if (document.referenceFiles.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            t('documentReferenceFiles'),
            style: Theme.of(context).textTheme.labelLarge,
          ),
          Text(document.referenceFiles.join(' · ')),
        ],
      ],
    );
  }
}

class _DocumentAttachment extends StatefulWidget {
  const _DocumentAttachment({
    required this.store,
    required this.device,
    required this.attachment,
  });
  final OptimaStore store;
  final OptimaPlatform device;
  final ChatAttachment attachment;
  @override
  State<_DocumentAttachment> createState() => _DocumentAttachmentState();
}

class _DocumentAttachmentState extends State<_DocumentAttachment> {
  late final Future<String?> _directory = widget.device.attachmentDirectory();

  @override
  Widget build(BuildContext context) {
    final item = widget.attachment;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (item.kind == AttachmentKind.image)
            FutureBuilder<String?>(
              future: _directory,
              builder: (context, snapshot) => snapshot.data == null
                  ? const SizedBox.shrink()
                  : Image.file(
                      File.fromUri(
                        Directory(snapshot.data!).uri.resolve(item.storageKey),
                      ),
                      height: 140,
                      alignment: AlignmentDirectional.centerStart,
                      fit: BoxFit.contain,
                      cacheHeight: 420,
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
            ),
          TextButton.icon(
            icon: const Icon(Icons.open_in_new_rounded),
            label: Text(item.name),
            onPressed: () async {
              try {
                await widget.device.openAttachment(item);
              } on PlatformException {
                if (context.mounted)
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        translate(widget.store.language, 'deviceUnavailable'),
                      ),
                    ),
                  );
              }
            },
          ),
        ],
      ),
    );
  }
}

class _DocumentEdit {
  const _DocumentEdit({
    required this.type,
    required this.organization,
    required this.number,
    required this.internal,
    required this.start,
    required this.end,
    required this.supplierId,
    required this.productIds,
    required this.names,
    required this.details,
    required this.attachments,
    required this.staged,
  });
  final SupplyDocumentType type;
  final String organization, number, internal;
  final DateTime? start, end;
  final int? supplierId;
  final Set<int> productIds;
  final List<String> names;
  final Map<String, String> details;
  final List<ChatAttachment> attachments, staged;
}

class _SupplyDocumentEditor extends StatefulWidget {
  const _SupplyDocumentEditor({
    required this.store,
    required this.device,
    required this.type,
    this.existing,
  });
  final OptimaStore store;
  final OptimaPlatform device;
  final SupplyDocumentType type;
  final SupplyDeclaration? existing;

  @override
  State<_SupplyDocumentEditor> createState() => _SupplyDocumentEditorState();
}

class _SupplyDocumentEditorState extends State<_SupplyDocumentEditor> {
  static const _editableDetails = [
    'productType',
    'manufacturerName',
    'originCountry',
    'productDescription',
    'technicalRegulations',
    'registrationDate',
    'issueDate',
    'qrUrl',
    'recipientName',
    'batchDetails',
    'quantityPlaces',
    'netWeight',
    'receiptDate',
    'receiptReference',
    'supplierNameHint',
    'notes',
  ];
  final _form = GlobalKey<FormState>();
  late final _catalog = widget.store.supplyCatalog(Role.development);
  late final _products = _catalog.products.toList();
  late SupplyDocumentType _type = widget.existing?.type ?? widget.type;
  late int? _supplier = widget.existing?.supplierId;
  late final _ids = {...?widget.existing?.productIds};
  late final _attachments = [...?widget.existing?.attachments];
  final _staged = <ChatAttachment>[];
  late final _organization = TextEditingController(
    text: widget.existing?.organization ?? '',
  );
  late final _number = TextEditingController(
    text: widget.existing?.documentNumber ?? '',
  );
  late final _internal = TextEditingController(
    text: widget.existing?.internalNumber ?? '',
  );
  late final _start = TextEditingController(
    text: _dateText(widget.existing?.startDate),
  );
  late final _end = TextEditingController(
    text: _dateText(widget.existing?.endDate),
  );
  late final _names = TextEditingController(
    text: widget.existing?.productNames.join('\n') ?? '',
  );
  late final _details = {
    for (final key in _editableDetails)
      key: TextEditingController(text: widget.existing?.details[key] ?? ''),
  };
  final _productSearch = TextEditingController();
  final _productFocus = FocusNode();
  bool _picking = false;
  bool _submitted = false;
  String? _error;

  String t(String key) => translate(widget.store.language, key);
  String _dateText(DateTime? day) => day == null ? '' : supplyOrderDateKey(day);
  bool _matchesSupplier(SupplyProduct product) =>
      _supplier == null || product.supplierIds.contains(_supplier);

  @override
  void dispose() {
    for (final control in [
      _organization,
      _number,
      _internal,
      _start,
      _end,
      _names,
      _productSearch,
      ..._details.values,
    ]) {
      control.dispose();
    }
    _productFocus.dispose();
    if (!_submitted) {
      for (final attachment in _staged) {
        unawaited(_discard(attachment));
      }
    }
    super.dispose();
  }

  Future<void> _discard(ChatAttachment attachment) async {
    try {
      await widget.device.discardAttachment(attachment);
    } on PlatformException {
      // The staged copy can be cleared with the application's cache.
    }
  }

  Future<void> _attach(AttachmentKind kind) async {
    if (_picking) return;
    setState(() => _picking = true);
    try {
      final file = await widget.device.pickAttachment(kind);
      if (file == null) return;
      if (!mounted) {
        await _discard(file);
        return;
      }
      setState(() {
        _staged.add(file);
        _attachments.add(file);
      });
    } on PlatformException {
      if (mounted) setState(() => _error = 'deviceUnavailable');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _pickDate(TextEditingController field) async {
    final first = DateTime(1900), last = DateTime(2200);
    final current =
        parseSupplyDocumentDate(field.text.trim()) ?? DateTime.now();
    final value = await showDatePicker(
      context: context,
      firstDate: first,
      lastDate: last,
      initialDate: current.isBefore(first) || current.isAfter(last)
          ? DateTime.now()
          : current,
    );
    if (value != null && mounted) field.text = _dateText(value);
  }

  Widget _field(
    String label,
    TextEditingController controller,
    int max, {
    int lines = 1,
  }) => Padding(
    padding: const EdgeInsets.only(top: 13),
    child: TextFormField(
      controller: controller,
      maxLength: max,
      maxLines: lines,
      decoration: InputDecoration(labelText: t(label), counterText: ''),
    ),
  );

  Widget _dateField(String label, TextEditingController controller) => Padding(
    padding: const EdgeInsets.only(top: 13),
    child: TextFormField(
      controller: controller,
      keyboardType: TextInputType.datetime,
      decoration: InputDecoration(
        labelText: t(label),
        hintText: 'YYYY-MM-DD',
        suffixIcon: IconButton(
          tooltip: t(label),
          onPressed: () => _pickDate(controller),
          icon: const Icon(Icons.calendar_today_outlined),
        ),
      ),
      validator: (value) =>
          (value ?? '').trim().isEmpty ||
              parseSupplyDocumentDate(value!.trim()) != null
          ? null
          : t('documentInvalidDate'),
    ),
  );

  void _submit() {
    if (!_form.currentState!.validate()) return;
    final names = _names.text
        .split('\n')
        .map((name) => name.trim())
        .where((name) => name.isNotEmpty)
        .toSet()
        .toList();
    final start = parseSupplyDocumentDate(_start.text.trim());
    final end = parseSupplyDocumentDate(_end.text.trim());
    final number = _number.text.trim();
    final internal = _internal.text.trim();
    final catalog = widget.store.supplyCatalog(Role.development);
    final duplicate =
        internal.isNotEmpty &&
        catalog.declarations.any(
          (row) =>
              row.id != widget.existing?.id &&
              row.internalNumber.toLowerCase() == internal.toLowerCase(),
        );
    final error =
        start != null &&
            end != null &&
            end.isBefore(start) &&
            (_dateText(widget.existing?.startDate) != _start.text.trim() ||
                _dateText(widget.existing?.endDate) != _end.text.trim())
        ? 'documentDateOrder'
        : duplicate
        ? 'documentInternalNumberInUse'
        : names.length > 400 || names.any((name) => name.length > 600)
        ? 'invalidSupplyRecord'
        : widget.existing == null && _ids.isEmpty && names.isEmpty
        ? 'declarationProductsRequired'
        : widget.existing == null &&
              number.isEmpty &&
              internal.isEmpty &&
              _attachments.isEmpty
        ? 'documentIdentityRequired'
        : null;
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    final details = {...?widget.existing?.details};
    for (final entry in _details.entries) {
      final text = entry.value.text.trim();
      if (text.isEmpty) {
        details.remove(entry.key);
      } else {
        details[entry.key] = text;
      }
    }
    _submitted = true;
    Navigator.pop(
      context,
      _DocumentEdit(
        type: _type,
        organization: _organization.text.trim(),
        number: number,
        internal: internal,
        start: start,
        end: end,
        supplierId: _supplier,
        productIds: {..._ids},
        names: names,
        details: details,
        attachments: [..._attachments],
        staged: [..._staged],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final suppliers = _catalog.suppliers;
    return AlertDialog(
      scrollable: true,
      title: Text(t(widget.existing == null ? 'documentNew' : 'editCatalog')),
      content: SizedBox(
        width: 520,
        child: Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButtonFormField<SupplyDocumentType>(
                initialValue: _type,
                isExpanded: true,
                decoration: InputDecoration(labelText: t('documentType')),
                items: [
                  for (final type in SupplyDocumentType.values)
                    DropdownMenuItem(
                      value: type,
                      child: Text(t(type.labelKey)),
                    ),
                ],
                onChanged: (type) =>
                    setState(() => _type = type ?? widget.type),
              ),
              _field('documentNumber', _number, 100),
              _field('documentInternalNumber', _internal, 48),
              Row(
                children: [
                  Expanded(child: _dateField('documentStartDate', _start)),
                  const SizedBox(width: 10),
                  Expanded(child: _dateField('documentEndDate', _end)),
                ],
              ),
              _field('declarationOrganization', _organization, 160),
              const SizedBox(height: 13),
              DropdownButtonFormField<int>(
                initialValue: _supplier ?? 0,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: t('declarationSupplier'),
                ),
                items: [
                  DropdownMenuItem(
                    value: 0,
                    child: Text(t('documentNoSupplier')),
                  ),
                  for (final supplier in suppliers)
                    DropdownMenuItem(
                      value: supplier.id,
                      child: Text(
                        supplier.name,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (id) => setState(() {
                  _supplier = id == 0 ? null : id;
                  _productSearch.clear();
                  _ids.retainAll(
                    _products.where(_matchesSupplier).map((item) => item.id),
                  );
                }),
              ),
              const SizedBox(height: 13),
              Autocomplete<SupplyProduct>(
                textEditingController: _productSearch,
                focusNode: _productFocus,
                displayStringForOption: (item) => item.name,
                optionsBuilder: (entry) {
                  final query = entry.text.trim().toLowerCase();
                  if (query.isEmpty) return const [];
                  return _products
                      .where(
                        (item) =>
                            _matchesSupplier(item) &&
                            !_ids.contains(item.id) &&
                            item.name.toLowerCase().contains(query),
                      )
                      .take(12);
                },
                onSelected: (item) {
                  _productSearch.clear();
                  setState(() => _ids.add(item.id));
                },
                fieldViewBuilder: (context, controller, focus, submit) =>
                    TextField(
                      controller: controller,
                      focusNode: focus,
                      onSubmitted: (_) => submit(),
                      decoration: InputDecoration(
                        labelText: t('declarationProducts'),
                        prefixIcon: const Icon(Icons.search_rounded),
                      ),
                    ),
              ),
              Wrap(
                spacing: 5,
                children: [
                  for (final product in _products)
                    if (_ids.contains(product.id))
                      InputChip(
                        label: Text(product.name),
                        onDeleted: () =>
                            setState(() => _ids.remove(product.id)),
                      ),
                ],
              ),
              _field('documentProductNames', _names, 20000, lines: 3),
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: Text(t('documentCharacteristics')),
                children: [
                  for (final entry in _details.entries)
                    _field(
                      supplyDocumentDetailKeys[entry.key]!,
                      entry.value,
                      4000,
                      lines: ['productDescription', 'notes'].contains(entry.key)
                          ? 3
                          : 1,
                    ),
                ],
              ),
              Wrap(
                spacing: 6,
                children: [
                  OutlinedButton.icon(
                    onPressed: _picking
                        ? null
                        : () => _attach(AttachmentKind.file),
                    icon: const Icon(Icons.attach_file),
                    label: Text(t('chooseDeclaration')),
                  ),
                  OutlinedButton.icon(
                    onPressed: _picking
                        ? null
                        : () => _attach(AttachmentKind.image),
                    icon: const Icon(Icons.image_outlined),
                    label: Text(t('documentAddPhoto')),
                  ),
                ],
              ),
              for (final attachment in _attachments)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    attachment.kind == AttachmentKind.image
                        ? Icons.image_outlined
                        : Icons.description_outlined,
                  ),
                  title: Text(attachment.name),
                  trailing: IconButton(
                    tooltip: t('remove'),
                    onPressed: () =>
                        setState(() => _attachments.remove(attachment)),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ),
              if (_error case final error?)
                Text(
                  t(error),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t('cancel')),
        ),
        FilledButton(
          onPressed: _picking ? null : _submit,
          child: Text(t('save')),
        ),
      ],
    );
  }
}
