import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'appearance.dart';
import 'model.dart';
import 'platform.dart';
import 'role_directory_page.dart';
import 'strings.dart';
import 'supply_analog_groups.dart';
import 'supply_documents_page.dart';
import 'supply_offer_editor.dart';
import 'supply_orders_page.dart';

class SupplyPage extends StatelessWidget {
  static const _ordersTabIndex = 5;
  const SupplyPage({
    required this.store,
    required this.device,
    required this.branches,
    required this.edit,
    required this.openChat,
    required this.reorderBranches,
    super.key,
  });

  final OptimaStore store;
  final OptimaPlatform device;
  final List<SupplyBranch> branches;
  final void Function(SupplyBranch?)? edit;
  final void Function(SupplyBranch)? openChat;
  final Future<void> Function(List<int>)? reorderBranches;
  String t(String key) => translate(store.language, key);

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 7,
    child: Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
          child: TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              for (final key in [
                'catalogBranches',
                'catalogSuppliers',
                'catalogProducts',
                'catalogStorageMap',
                'catalogStock',
                'catalogOrders',
                'catalogDeclarations',
              ])
                Tab(height: OptimaLayout.of(context).size(44), text: t(key)),
            ],
          ),
        ),
        Expanded(
          child: TabBarView(
            children: [
              _branchList(context),
              for (final section in [
                CatalogSection.suppliers,
                CatalogSection.products,
              ])
                _CatalogList(
                  store: store,
                  device: device,
                  branches: branches,
                  section: section,
                ),
              _StorageMapPage(store: store, device: device),
              _StockCollectionPage(store: store, branches: branches),
              SupplyOrdersPage(
                store: store,
                device: device,
                branches: branches,
                tabIndex: _ordersTabIndex,
              ),
              SupplyDocumentsPage(store: store, device: device),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _branchList(BuildContext context) => Column(
    key: const Key('supply-page'),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
        child: _header(
          store,
          'catalogBranches',
          'newBranch',
          edit == null ? null : () => edit!(null),
        ),
      ),
      if (branches.isEmpty)
        Expanded(child: Center(child: Text(t('noBranches'))))
      else
        Expanded(
          child: ReorderableListView.builder(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            buildDefaultDragHandles: false,
            itemCount: branches.length,
            onReorderItem: (oldIndex, newIndex) {
              final saveOrder = reorderBranches;
              if (saveOrder == null) return;
              final ordered = [...branches];
              final moved = ordered.removeAt(oldIndex);
              ordered.insert(newIndex, moved);
              unawaited(saveOrder(ordered.map((branch) => branch.id).toList()));
            },
            itemBuilder: (context, index) {
              final branch = branches[index];
              final whatsapp =
                  store.profile(branch.role).whatsappPhoneLink ??
                  whatsappPhoneUri(branch.phone);
              return Card(
                key: ValueKey('supply-branch-${branch.id}'),
                margin: const EdgeInsets.only(bottom: 10),
                elevation: 0,
                color: Theme.of(context).colorScheme.surface,
                shape: RoundedRectangleBorder(
                  side: BorderSide(
                    color: Theme.of(context).colorScheme.outlineVariant,
                  ),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: ExpansionTile(
                  leading: reorderBranches == null
                      ? null
                      : Tooltip(
                          message: t('reorderBranchesHint'),
                          child: ReorderableDragStartListener(
                            index: index,
                            child: const Icon(Icons.drag_handle_rounded),
                          ),
                        ),
                  title: Text(
                    branch.name,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${t('branchAddress')}: ${branch.city}, ${branch.address}',
                          ),
                          Text('${t('branchContact')}: ${branch.contact}'),
                          SelectableText(
                            '${t('branchPhone')}: ${branch.phone}',
                          ),
                          Text(
                            '${t('branchRole')}: ${roleTitle(store, branch.role)}',
                          ),
                          Row(
                            children: [
                              IconButton(
                                tooltip: t(
                                  branch.chatId == null
                                      ? 'createBranchChat'
                                      : 'openBranchChat',
                                ),
                                onPressed: openChat == null
                                    ? null
                                    : () => openChat!(branch),
                                icon: const Icon(
                                  Icons.chat_bubble_outline_rounded,
                                ),
                              ),
                              IconButton(
                                tooltip: t(
                                  whatsapp == null
                                      ? 'whatsappUnavailable'
                                      : 'openWhatsApp',
                                ),
                                onPressed: whatsapp == null
                                    ? null
                                    : () async {
                                        final opened = await device
                                            .openWhatsApp(whatsapp);
                                        if (!opened && context.mounted) {
                                          ScaffoldMessenger.of(context)
                                              .showSnackBar(
                                                SnackBar(
                                                  content: Text(
                                                    t('whatsappUnavailable'),
                                                  ),
                                                ),
                                              );
                                        }
                                      },
                                icon: const Icon(Icons.chat_rounded),
                              ),
                              IconButton(
                                tooltip: t('editBranch'),
                                onPressed: edit == null
                                    ? null
                                    : () => edit!(branch),
                                icon: const Icon(Icons.edit_outlined),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
    ],
  );
}

enum CatalogSection { suppliers, products, warehouses }

class _CatalogList extends StatefulWidget {
  const _CatalogList({
    required this.store,
    required this.device,
    required this.branches,
    required this.section,
  });
  final OptimaStore store;
  final OptimaPlatform device;
  final List<SupplyBranch> branches;
  final CatalogSection section;
  @override
  State<_CatalogList> createState() => _CatalogListState();
}

class _CatalogListState extends State<_CatalogList> {
  static const _withoutSchedule = -1;

  bool busy = false;
  final supplierSearch = TextEditingController();
  final productSearch = TextEditingController();
  int productSupplierFilter = 0;
  int declarationFilter = 0;
  int supplierBranchFilter = 0;
  int supplierOrderDayFilter = 0;
  int supplierDeliveryDayFilter = 0;
  String t(String key) => translate(widget.store.language, key);
  SupplyCatalog get catalog => widget.store.supplyCatalog(Role.development);
  List<Object> get records => switch (widget.section) {
    CatalogSection.suppliers => catalog.suppliers.cast<Object>().toList(),
    CatalogSection.products => catalog.products.cast<Object>().toList(),
    CatalogSection.warehouses => catalog.warehouses.cast<Object>().toList(),
  };
  int idOf(Object item) => switch (item) {
    SupplySupplier x => x.id,
    SupplyProduct x => x.id,
    SupplyWarehouse x => x.id,
    _ => 0,
  };
  String get titleKey => switch (widget.section) {
    CatalogSection.suppliers => 'catalogSuppliers',
    CatalogSection.products => 'catalogProducts',
    CatalogSection.warehouses => 'catalogWarehouses',
  };
  String get actionKey => switch (widget.section) {
    CatalogSection.suppliers => 'newSupplier',
    CatalogSection.products => 'newProduct',
    CatalogSection.warehouses => 'newWarehouse',
  };

  List<Object> get visibleRecords {
    if (widget.section == CatalogSection.products) {
      final query = productSearch.text.trim().toLowerCase();
      final docs = catalog.declarations.toList();
      final suppliers = {
        for (final supplier in catalog.suppliers) supplier.id: supplier.name,
      };
      return records
          .cast<SupplyProduct>()
          .where(
            (product) =>
                product.matchesDeclarationFilter(
                  docs,
                  suppliers.containsKey(productSupplierFilter)
                      ? productSupplierFilter
                      : 0,
                  declarationFilter,
                ) &&
                (query.isEmpty ||
                    [
                      product.commonName,
                      product.name,
                      product.manufacturer,
                      for (final id in product.supplierIds) suppliers[id] ?? '',
                      for (final offers in product.supplierOffers.values)
                        for (final offer in offers) offer.label,
                    ].any((text) => text.toLowerCase().contains(query))),
          )
          .toList();
    }
    if (widget.section != CatalogSection.suppliers) return records;
    final prefix = supplierSearch.text.trim().toLowerCase();
    bool matchesDay(int filter, Set<int> days) => switch (filter) {
      0 => true,
      _withoutSchedule => days.isEmpty,
      _ => days.contains(filter),
    };
    bool matchesSchedule(SupplySchedule schedule) =>
        matchesDay(supplierOrderDayFilter, schedule.orderDays) &&
        matchesDay(supplierDeliveryDayFilter, schedule.deliveryDays);

    final lookingForMissing =
        supplierOrderDayFilter == _withoutSchedule ||
        supplierDeliveryDayFilter == _withoutSchedule;
    return records.where((item) {
      final supplier = item as SupplySupplier;
      if (prefix.isNotEmpty && !supplier.name.toLowerCase().contains(prefix)) {
        return false;
      }
      if (supplierBranchFilter != 0) {
        final schedule = supplier.schedules[supplierBranchFilter];
        return schedule != null
            ? matchesSchedule(schedule)
            : lookingForMissing && matchesSchedule(const SupplySchedule());
      }
      final schedules = supplier.schedules.values;
      return schedules.isEmpty
          ? matchesSchedule(const SupplySchedule())
          : schedules.any(matchesSchedule);
    }).toList();
  }

  @override
  void dispose() {
    supplierSearch.dispose();
    productSearch.dispose();
    super.dispose();
  }

  Future<void> edit([Object? target, SupplyProduct? family]) async {
    if (busy) return;
    final id = target == null ? null : idOf(target);
    final existing = target;
    final draft = await showDialog<_CatalogDraft>(
      context: context,
      builder: (_) => _CatalogEditor(
        store: widget.store,
        branches: widget.branches,
        section: widget.section,
        existing: existing,
        family: family,
      ),
    );
    if (draft == null || !mounted) return;
    setState(() => busy = true);
    try {
      switch (widget.section) {
        case CatalogSection.suppliers:
          await widget.store.saveSupplySupplier(
            Role.development,
            id: id,
            name: draft.values['name'] as String,
            contactName: draft.values['contactName'] as String,
            phone: draft.values['phone'] as String,
            schedules: draft.values['schedules'] as Map<int, SupplySchedule>,
            pendingSchedules:
                draft.values['pendingSchedules'] as Map<String, SupplySchedule>,
          );
        case CatalogSection.products:
          await widget.store.saveSupplyProduct(
            Role.development,
            id: id,
            commonName: draft.values['commonName'] as String?,
            familyId:
                family?.familyId ??
                (target is SupplyProduct ? target.familyId : null),
            declarationIds: draft.values['declarationIds'] as Set<int>?,
            scheduleChanges:
                draft.values['scheduleChanges']
                    as Map<int, Map<int, SupplySchedule>>,
            sourceId: draft.values['sourceId'] as String?,
            name: draft.values['name'] as String,
            unit: draft.values['unit'] as String,
            orderUnit: draft.values['orderUnit'] as String,
            manufacturer: draft.values['manufacturer'] as String,
            unitsPerOrderMilli: draft.values['unitsPerOrderMilli'] as int?,
            stockLimits:
                draft.values['stockLimits'] as ({num? minimum, num? maximum}),
            additionalOrderUnits:
                draft.values['additionalOrderUnits'] as List<String>,
            supplierIds: draft.values['supplierIds'] as Set<int>,
            branchIds: draft.values['branchIds'] as Set<int>,
            supplierPrices:
                draft.values['supplierPrices'] as Map<int, SupplyUnitPrice>,
            supplierAdditionalPrices:
                draft.values['supplierAdditionalPrices']
                    as Map<int, List<SupplyUnitPrice>>,
            supplierBranchIds:
                draft.values['supplierBranchIds'] as Map<int, Set<int>>,
            warehouseIds: draft.values['warehouseIds'] as Set<int>,
            supplierOffers:
                draft.values['supplierOffers']
                    as Map<int, List<SupplySupplierOffer>>,
            analog:
                draft.values['analog']
                    as ({
                      String group,
                      String note,
                      bool approved,
                      int? pieces,
                    }),
          );
        case CatalogSection.warehouses:
          await widget.store.saveSupplyWarehouse(
            Role.development,
            id: id,
            name: draft.values['name'] as String,
            branchId: draft.values['branchId'] as int,
            location: draft.values['location'] as String,
          );
      }
    } on OptimaError catch (error) {
      if (mounted) _toast(t(error.code));
    } on PlatformException {
      if (mounted) _toast(t('deviceUnavailable'));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _toast(String value) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(value)));

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
    children: [
      _header(widget.store, titleKey, actionKey, busy ? null : () => edit()),
      if (widget.section == CatalogSection.suppliers) _supplierFilters(),
      if (widget.section == CatalogSection.products) ...[
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            onPressed: busy ? null : () => _openAnalogGroups(),
            icon: const Icon(Icons.swap_horiz_rounded),
            label: Text(t('analogGroups')),
          ),
        ),
        _supplierFilterDropdown(
          'catalogSupplier',
          catalog.suppliers.any((v) => v.id == productSupplierFilter)
              ? productSupplierFilter
              : 0,
          [
            for (final supplier in catalog.suppliers)
              (supplier.id, supplier.name),
          ],
          (value) => setState(() => productSupplierFilter = value),
        ),
        const SizedBox(height: 12),
        _supplierFilterDropdown('catalogDeclarations', declarationFilter, [
          (1, t('withDeclaration')),
          (2, t('withoutDeclaration')),
        ], (value) => setState(() => declarationFilter = value)),
        const SizedBox(height: 12),
        _productFilters(),
      ],
      if (records.isEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 16),
          child: Text(t('catalogEmpty')),
        ),
      if (records.isNotEmpty && visibleRecords.isEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 16),
          child: Text(t('catalogNoFilterResults')),
        ),
      if (widget.section == CatalogSection.products)
        ..._productFamilies(visibleRecords.cast<SupplyProduct>())
      else
        for (final item in visibleRecords) _tile(item),
    ],
  );

  List<(int, String)> get _supplierDayOptions => [
    (_withoutSchedule, t('supplierNoSchedule')),
    for (var day = 1; day <= 7; day++) (day, t('weekday$day')),
  ];

  Widget _supplierFilters() => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _supplierFilterDropdown('filterByBranch', supplierBranchFilter, [
          for (final branch in widget.branches) (branch.id, branch.name),
        ], (value) => setState(() => supplierBranchFilter = value)),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: _supplierFilterDropdown(
                'orderDays',
                supplierOrderDayFilter,
                _supplierDayOptions,
                (value) => setState(() => supplierOrderDayFilter = value),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: _supplierFilterDropdown(
                'deliveryDays',
                supplierDeliveryDayFilter,
                _supplierDayOptions,
                (value) => setState(() => supplierDeliveryDayFilter = value),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        TextField(
          controller: supplierSearch,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            labelText: t('filterByNamePrefix'),
            prefixIcon: const Icon(Icons.search_rounded, size: 20),
            suffixIcon: supplierSearch.text.isEmpty
                ? null
                : IconButton(
                    tooltip: t('clearFilter'),
                    onPressed: () => setState(supplierSearch.clear),
                    icon: const Icon(Icons.close_rounded),
                    visualDensity: VisualDensity.compact,
                  ),
          ),
        ),
      ],
    ),
  );

  Widget _productFilters() => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: TextField(
      controller: productSearch,
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        labelText: t('filterProducts'),
        prefixIcon: const Icon(Icons.search_rounded),
        suffixIcon: productSearch.text.isEmpty
            ? null
            : IconButton(
                tooltip: t('clearFilter'),
                onPressed: () => setState(productSearch.clear),
                icon: const Icon(Icons.close_rounded),
                visualDensity: VisualDensity.compact,
              ),
      ),
    ),
  );

  Widget _supplierFilterDropdown(
    String label,
    int selected,
    List<(int, String)> options,
    ValueChanged<int> onChanged,
  ) => DropdownButtonFormField<int>(
    key: ValueKey((label, selected)),
    initialValue: selected,
    isExpanded: true,
    decoration: InputDecoration(
      labelText: t(label),
      contentPadding: OptimaLayout.of(context).inputPadding(horizontal: 9),
    ),
    items: [
      DropdownMenuItem(value: 0, child: Text(t('filterAll'))),
      for (final (value, label) in options)
        DropdownMenuItem(
          value: value,
          child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
    ],
    onChanged: (value) => onChanged(value ?? 0),
  );

  Widget _tile(Object item) => switch (item) {
    SupplySupplier supplier => _supplierTile(supplier),
    SupplyProduct product => _productTile(product),
    SupplyWarehouse warehouse => Card(
      child: ListTile(
        title: Text(warehouse.name),
        subtitle: Text(warehouse.location),
        trailing: IconButton(
          tooltip: t('editCatalog'),
          onPressed: busy ? null : () => edit(warehouse),
          icon: const Icon(Icons.edit_outlined),
        ),
      ),
    ),
    _ => const SizedBox.shrink(),
  };

  Widget _compactCatalogCard(
    String key,
    String title,
    List<Widget> children, {
    String? subtitle,
  }) => Card(
    margin: const EdgeInsets.only(bottom: 5),
    elevation: 0,
    color: Theme.of(context).colorScheme.surface,
    shape: RoundedRectangleBorder(
      side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
      borderRadius: BorderRadius.circular(12),
    ),
    child: ExpansionTile(
      key: PageStorageKey(key),
      dense: true,
      minTileHeight: 42,
      tilePadding: const EdgeInsetsDirectional.fromSTEB(12, 0, 10, 0),
      title: Text(title),
      subtitle: subtitle == null
          ? null
          : Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis),
      expandedAlignment: AlignmentDirectional.centerStart,
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      childrenPadding: const EdgeInsets.fromLTRB(12, 2, 12, 5),
      children: children,
    ),
  );

  Widget _supplierTile(SupplySupplier supplier) {
    final whatsapp = supplier.whatsappPhoneLink;
    final schedules = [
      for (final branch in widget.branches)
        if (supplier.schedules[branch.id] case final schedule?)
          (branch.name, schedule),
      for (final entry in supplier.pendingSchedules.entries)
        ('${entry.key} · ${t('scheduleNeedsBranch')}', entry.value),
    ];
    return _compactCatalogCard('supplier-${supplier.id}', supplier.name, [
      if (supplier.contactName.isNotEmpty)
        Text('${t('supplierContactName')}: ${supplier.contactName}'),
      if (supplier.phone.isNotEmpty)
        SelectableText(
          '${t('supplierPhone')}: ${supplier.phone}',
          // Editable text restores a scroll offset, separate from the tile.
          key: PageStorageKey('supplier-phone-${supplier.id}'),
        ),
      if (schedules.isEmpty) Text(t('scheduleNotSet')),
      for (final (index, (branchName, schedule)) in schedules.indexed)
        ExpansionTile(
          key: PageStorageKey('supplier-schedule-$index-$branchName'),
          tilePadding: EdgeInsets.zero,
          dense: true,
          title: Text(branchName),
          subtitle: Text(_scheduleSummary(schedule)),
          childrenPadding: const EdgeInsets.fromLTRB(10, 2, 0, 8),
          expandedAlignment: AlignmentDirectional.centerStart,
          expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${t('supplierNote')}: ${schedule.note.isEmpty ? '—' : schedule.note}',
            ),
          ],
        ),
      Row(
        children: [
          IconButton(
            tooltip: t('editCatalog'),
            onPressed: busy ? null : () => edit(supplier),
            icon: const Icon(Icons.edit_outlined),
          ),
          IconButton(
            tooltip: t(
              whatsapp == null ? 'whatsappUnavailable' : 'openWhatsApp',
            ),
            onPressed: busy || whatsapp == null
                ? null
                : () async {
                    try {
                      final opened = await widget.device.openWhatsApp(whatsapp);
                      if (!opened && mounted) _toast(t('whatsappUnavailable'));
                    } on PlatformException {
                      if (mounted) _toast(t('whatsappUnavailable'));
                    }
                  },
            icon: const Icon(Icons.chat_rounded),
          ),
          IconButton(
            tooltip: t('deleteSupplier'),
            onPressed: busy ? null : () => _deleteSupplier(supplier),
            icon: const Icon(Icons.delete_outline_rounded),
          ),
        ],
      ),
    ]);
  }

  Iterable<Widget> _productFamilies(List<SupplyProduct> rows) sync* {
    final groups = <int, List<SupplyProduct>>{};
    for (final item in rows) {
      groups.putIfAbsent(item.familyId, () => []).add(item);
    }
    for (final group in groups.values) {
      final first = group.first;
      if (group.length == 1 && first.commonName.isEmpty) {
        yield _productTile(first);
      } else {
        yield _compactCatalogCard(
          'family-${first.familyId}',
          first.commonName.isEmpty ? first.name : first.commonName,
          [for (final product in group) _productTile(product)],
          subtitle: group.map((p) => p.name).join(' · '),
        );
      }
    }
  }

  Widget _productTile(SupplyProduct product) {
    final offerDocs = product.supplierOffers.values
        .expand((list) => list)
        .expand((offer) => offer.documentIds)
        .toSet();
    final documents = catalog.declarations
        .where(
          (document) =>
              document.productIds.contains(product.id) ||
              offerDocs.contains(document.id),
        )
        .toList();
    final numbers = documents
        .map(supplyDocumentNumber)
        .where((number) => number.isNotEmpty);
    final activeBranches = widget.branches
        .where((branch) => product.branchIds.contains(branch.id))
        .toList();
    final placements = catalog.storageGroups
        .where((group) => group.productIds.contains(product.id))
        .toList();
    final supplierNames = catalog.suppliers
        .where((supplier) => product.supplierIds.contains(supplier.id))
        .map((s) => s.name);
    return _compactCatalogCard('catalog-product-${product.id}', product.name, [
      TextButton.icon(
        onPressed: busy ? null : () => edit(null, product),
        icon: const Icon(Icons.add),
        label: Text(t('addSupplierVariant')),
      ),
      for (final document in documents)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            icon: const Icon(Icons.description_outlined, size: 18),
            label: Text(supplyDocumentTitle(document, widget.store.language)),
            onPressed: () => showSupplyDocument(
              context,
              widget.store,
              widget.device,
              document,
            ),
          ),
        ),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton.icon(
          icon: const Icon(Icons.link_rounded, size: 18),
          label: Text(t('documentLinkProduct')),
          onPressed: busy ? null : () => _linkDocuments(product),
        ),
      ),
      if (product.manufacturer.isNotEmpty)
        Text('${t('productManufacturer')}: ${product.manufacturer}'),
      if (product.analogGroup.isNotEmpty) ...[
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            onPressed: busy
                ? null
                : () => _openAnalogGroups(product.analogGroupKey),
            icon: const Icon(Icons.swap_horiz_rounded),
            label: Text(product.analogGroup),
          ),
        ),
        if (product.analogNote.isNotEmpty) Text(product.analogNote),
      ],
      Text('${t('catalogUnit')}: ${product.unit}'),
      Text('${t('productOrderUnit')}: ${product.orderUnit}'),
      if (product.minimumStock case final minimum?)
        Text(
          '${t('stockMinimum')} · ${_formatStorageQuantity(minimum)} ${product.unit}',
        ),
      if (product.maximumStock case final maximum?)
        Text(
          '${t('stockMaximum')} · ${_formatStorageQuantity(maximum)} ${product.unit}',
        ),
      if (product.unitsPerOrderMilli case final factor?)
        Text(
          '1 ${product.orderUnit} = '
          '${_formatStorageQuantity(factor / 1000).replaceFirst(RegExp(r',0$'), '')} ${product.unit}',
        ),
      if (product.additionalOrderUnits.isNotEmpty)
        Text(
          '${t('productAdditionalOrderUnits')}: ${product.additionalOrderUnits.join(' · ')}',
        ),
      for (final supplier in catalog.suppliers)
        if (product.supplierIds.contains(supplier.id))
          _productSupplierDetails(product, supplier),
      if (activeBranches.isNotEmpty) ...[
        const Divider(height: 16),
        Text(
          t('productWarehousePlacement'),
          style: Theme.of(context).textTheme.labelLarge,
        ),
        for (final branch in activeBranches)
          if (placements
                  .where((group) => group.branchId == branch.id)
                  .map((group) => group.name)
                  .join(' · ')
              case final names)
            Text('${branch.name} · ${names.isEmpty ? '—' : names}'),
      ],
      Row(
        children: [
          IconButton(
            tooltip: t('editCatalog'),
            onPressed: busy ? null : () => edit(product),
            icon: const Icon(Icons.edit_outlined),
          ),
          IconButton(
            tooltip: t('deleteProduct'),
            onPressed: busy ? null : () => _deleteProduct(product),
            icon: const Icon(Icons.delete_outline_rounded),
          ),
        ],
      ),
    ], subtitle: [...supplierNames, ...numbers].join(' · '));
  }

  Future<void> _openAnalogGroups([String? initialGroup]) async {
    final product = await showSupplyAnalogGroups(
      context,
      widget.store,
      initialGroup: initialGroup,
    );
    if (!mounted) return;
    setState(() {});
    if (product != null) await edit(product);
  }

  Future<void> _applyProductLink(Future<void> Function() action) async {
    if (busy || !mounted) return;
    setState(() => busy = true);
    try {
      await action();
    } on OptimaError catch (error) {
      if (mounted) _toast(t(error.code));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _linkDocuments(SupplyProduct product) async {
    final options = catalog.declarations
        .where(
          (row) =>
              !row.productIds.contains(product.id) &&
              (row.supplierId == null ||
                  product.supplierIds.contains(row.supplierId)),
        )
        .toList();
    final selected = <int>{};
    var query = '';
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, update) {
          final visible = options
              .where(
                (row) => [
                  supplyDocumentTitle(row, widget.store.language),
                  row.organization,
                ].any((value) => value.toLowerCase().contains(query)),
              )
              .toList();
          return AlertDialog(
            title: Text(t('documentLinkProduct')),
            scrollable: true,
            content: SizedBox(
              width: 490,
              child: Column(
                children: [
                  TextField(
                    onChanged: (value) =>
                        update(() => query = value.trim().toLowerCase()),
                    decoration: InputDecoration(labelText: t('documentSearch')),
                  ),
                  if (visible.isEmpty) Text(t('catalogNoFilterResults')),
                  for (final row in visible)
                    CheckboxListTile(
                      dense: true,
                      title: Text(
                        supplyDocumentTitle(row, widget.store.language),
                      ),
                      subtitle: Text(t(row.type.labelKey)),
                      value: selected.contains(row.id),
                      onChanged: (value) => update(() {
                        if (value == true) {
                          selected.add(row.id);
                        } else {
                          selected.remove(row.id);
                        }
                      }),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: Text(t('cancel')),
              ),
              FilledButton(
                onPressed: selected.isEmpty
                    ? null
                    : () => Navigator.pop(dialogContext, true),
                child: Text(t('save')),
              ),
            ],
          );
        },
      ),
    );
    if (result == true)
      await _applyProductLink(
        () => widget.store.linkProductToSupplyDocuments(
          Role.development,
          product.id,
          selected,
        ),
      );
  }

  Future<void> _splitProduct(
    SupplyProduct product,
    SupplySupplier supplier,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${product.name} · ${supplier.name}'),
        content: Text(t('splitMessage')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(t('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(t('splitSupplier')),
          ),
        ],
      ),
    );
    if (ok == true && mounted)
      await _applyProductLink(
        () => widget.store.separateSupplierProduct(
          Role.development,
          product.id,
          supplier.id,
        ),
      );
  }

  Widget _productSupplierDetails(
    SupplyProduct product,
    SupplySupplier supplier,
  ) {
    final branchIds =
        product.supplierBranchIds[supplier.id] ?? product.branchIds;
    final branches = widget.branches
        .where((branch) => branchIds.contains(branch.id))
        .map((branch) => branch.name)
        .join(', ');
    final decimal = widget.store.language == 'en' ? '.' : ',';
    final prices = product
        .pricesForSupplier(supplier.id)
        .map(
          (price) => '${price.format(separator: decimal)} ₸ / ${product.unit}',
        )
        .join(' · ');
    return Column(
      key: ValueKey('product-${product.id}-supplier-details-${supplier.id}'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(height: 16),
        Text(
          supplier.name,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 3),
        if (product.supplierIds.length > 1)
          TextButton(
            onPressed: busy ? null : () => _splitProduct(product, supplier),
            child: Text(t('splitSupplier')),
          ),
        Text('${t('catalogPrices')}: ${prices.isEmpty ? '—' : prices}'),
        for (final offer in product.offersForSupplier(supplier.id))
          Text(
            '${offer.label} · ${offer.price?.format(separator: decimal) ?? '—'} ₸ / ${product.unit}',
          ),
        Text('${t('catalogBranches')}: ${branches.isEmpty ? '—' : branches}'),
      ],
    );
  }

  Future<void> _deleteProduct(SupplyProduct product) =>
      _deleteAfterConfirmation(
        _confirmProductDeletion(context, widget.store, product),
        () => widget.store.deleteSupplyProduct(Role.development, product.id),
      );

  Future<void> _deleteSupplier(SupplySupplier supplier) =>
      _deleteAfterConfirmation(
        showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text(t('deleteSupplier')),
            content: Text(
              translate(widget.store.language, 'deleteSupplierPrompt', {
                'name': supplier.name,
              }),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: Text(t('cancel')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: Text(t('delete')),
              ),
            ],
          ),
        ),
        () => widget.store.deleteSupplySupplier(Role.development, supplier.id),
      );

  Future<void> _deleteAfterConfirmation(
    Future<bool?> confirmation,
    Future<void> Function() delete,
  ) async {
    if (await confirmation != true || !mounted || busy) return;
    setState(() => busy = true);
    try {
      await delete();
    } on OptimaError catch (error) {
      if (mounted) _toast(t(error.code));
    } on PlatformException {
      if (mounted) _toast(t('deviceUnavailable'));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String _dayNames(Set<int> days) =>
      days.isEmpty ? '—' : days.map((day) => t('weekday$day')).join(', ');

  String _scheduleSummary(SupplySchedule schedule) {
    final order = schedule.orderDays.isEmpty
        ? '—'
        : _dayNames(schedule.orderDays);
    final delivery = schedule.deliveryDays.isEmpty
        ? '—'
        : _dayNames(schedule.deliveryDays);
    return '${t('orderDays')}: $order\n${t('deliveryDays')}: $delivery';
  }
}

class SupplyOperatorPage extends StatelessWidget {
  const SupplyOperatorPage({
    required this.store,
    required this.device,
    required this.actor,
    super.key,
  });

  final OptimaStore store;
  final OptimaPlatform device;
  final Role actor;

  @override
  Widget build(BuildContext context) {
    final branches = store.supplyBranches(actor);
    final branch = branches.firstOrNull;
    if (branch == null) {
      return Center(
        child: Text(translate(store.language, 'orderNoAssignedBranch')),
      );
    }
    return DefaultTabController(
      key: ValueKey(branch.id),
      length: 3,
      initialIndex: 2,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Text(
              branch.name,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          TabBar(
            tabs: [
              for (final label in [
                'catalogStorageMap',
                'catalogStock',
                'catalogOrders',
              ])
                Tab(
                  height: OptimaLayout.of(context).size(44),
                  text: translate(store.language, label),
                ),
            ],
          ),
          Expanded(
            child: TabBarView(
              children: [
                _StorageMapPage(store: store, device: device, actor: actor),
                _StockCollectionPage(
                  store: store,
                  branches: branches,
                  actor: actor,
                ),
                SupplyOrdersPage(
                  store: store,
                  device: device,
                  branches: branches,
                  actor: actor,
                  tabIndex: 2,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StorageBranchFilter extends StatelessWidget {
  const _StorageBranchFilter({
    required this.branches,
    required this.branchId,
    required this.language,
    required this.onChanged,
    super.key,
  });

  final List<SupplyBranch> branches;
  final int branchId;
  final String language;
  final ValueChanged<int?>? onChanged;

  @override
  Widget build(BuildContext context) => DropdownButtonFormField<int>(
    key: ValueKey(branchId),
    initialValue: branchId,
    isExpanded: true,
    decoration: InputDecoration(
      labelText: translate(language, 'filterByBranch'),
    ),
    items: [
      DropdownMenuItem(value: 0, child: Text(translate(language, 'filterAll'))),
      for (final branch in branches)
        DropdownMenuItem(
          value: branch.id,
          child: Text(
            branch.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
    ],
    onChanged: onChanged,
  );
}

typedef _StockEntry = ({
  SupplyStorageGroup group,
  SupplyProduct product,
  Set<int> supplierIds,
});
typedef _StockSection = ({
  String id,
  String title,
  String? branchName,
  List<_StockEntry> entries,
});

enum _StockFreshness { today, earlier, missing }

_StockFreshness _stockFreshness(SupplyStorageStock? stock, DateTime today) {
  if (stock?.quantity == null) return _StockFreshness.missing;
  return DateUtils.isSameDay(stock?.updatedAt?.toLocal(), today)
      ? _StockFreshness.today
      : _StockFreshness.earlier;
}

class _StockCollectionPage extends StatefulWidget {
  const _StockCollectionPage({
    required this.store,
    required this.branches,
    this.actor = Role.development,
  });

  final OptimaStore store;
  final List<SupplyBranch> branches;
  final Role actor;

  @override
  State<_StockCollectionPage> createState() => _StockCollectionPageState();
}

class _StockCollectionPageState extends State<_StockCollectionPage> {
  final _warehouseSearch = TextEditingController();
  final _supplierSearch = TextEditingController();
  int _branchId = 0;
  String _query = '';
  bool _todayOrdersOnly = false;
  bool _busy = false;
  Timer? _dayRollover;

  String t(String key, [Map<String, Object> fields = const {}]) =>
      translate(widget.store.language, key, fields);

  void _showShortages(List<SupplyStockShortage> items) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(t('stockLowTitle')),
        scrollable: true,
        content: SizedBox(
          width: 480,
          child: items.isEmpty
              ? Text(t('stockLowEmpty'))
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final item in items)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(item.productName),
                        subtitle: Text(
                          [
                            if (widget.actor == Role.development)
                              item.branchName,
                            t('stockLowItem', {
                              'quantity': _formatStorageQuantity(item.quantity),
                              'minimum': _formatStorageQuantity(item.minimum),
                              'unit': item.unit,
                            }),
                            if (item.maximum case final maximum?
                                when maximum > item.quantity)
                              t('stockReplenishToMax', {
                                'quantity': _formatStorageQuantity(
                                  maximum - item.quantity,
                                ),
                                'unit': item.unit,
                              }),
                          ].join('\n'),
                        ),
                      ),
                  ],
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t('close')),
          ),
        ],
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _scheduleDayRollover();
  }

  void _scheduleDayRollover() {
    final now = DateTime.now();
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    _dayRollover = Timer(tomorrow.difference(now), () {
      if (!mounted) return;
      setState(() {});
      _scheduleDayRollover();
    });
  }

  @override
  void dispose() {
    _dayRollover?.cancel();
    _warehouseSearch.dispose();
    _supplierSearch.dispose();
    super.dispose();
  }

  Future<void> _edit(SupplyStorageGroup group, SupplyProduct product) => _run(
    () => editStorageQuantity(
      context,
      widget.store,
      widget.actor,
      group,
      product,
    ),
  );

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } on OptimaError catch (error) {
      _showError(t(error.code));
    } on PlatformException {
      _showError(t('deviceUnavailable'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openDisplaySettings(bool bySupplier, bool byBranch) async {
    final selected = await showDialog<({bool bySupplier, bool byBranch})>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: Text(t('stockDisplaySettings')),
        children: [
          for (final (value, key) in [
            (false, 'stockByWarehouse'),
            (true, 'stockBySupplier'),
          ])
            ListTile(
              title: Text(t(key)),
              trailing: bySupplier == value ? const Icon(Icons.check) : null,
              onTap: () => Navigator.pop(dialogContext, (
                bySupplier: value,
                byBranch: byBranch,
              )),
            ),
          if (widget.actor == Role.development) ...[
            const Divider(),
            for (final (value, key) in [
              (false, 'stockFlatList'),
              (true, 'stockByBranch'),
            ])
              ListTile(
                title: Text(t(key)),
                trailing: byBranch == value ? const Icon(Icons.check) : null,
                onTap: () => Navigator.pop(dialogContext, (
                  bySupplier: bySupplier,
                  byBranch: value,
                )),
              ),
          ],
        ],
      ),
    );
    if (!mounted || selected == null) return;
    if (selected.bySupplier != bySupplier) {
      await _run(
        () => widget.store.setStockGrouping(
          widget.actor,
          bySupplier: selected.bySupplier,
        ),
      );
    } else if (selected.byBranch != byBranch) {
      await _run(
        () => widget.store.setStockBranchGrouping(
          widget.actor,
          byBranch: selected.byBranch,
        ),
      );
    }
  }

  List<_StockSection> _supplierSections(
    List<_StockSection> warehouses,
    List<SupplySupplier> suppliers,
  ) {
    final grouped = <int, List<_StockEntry>>{};
    for (final warehouse in warehouses) {
      for (final entry in warehouse.entries) {
        for (final supplierId in entry.supplierIds) {
          grouped.putIfAbsent(supplierId, () => []).add(entry);
        }
      }
    }
    for (final entries in grouped.values) {
      entries.sort(
        (a, b) => a.product.name.toLowerCase().compareTo(
          b.product.name.toLowerCase(),
        ),
      );
    }
    return [
      for (final supplier in suppliers)
        if (grouped[supplier.id] case final entries?)
          (
            id: '${supplier.id}',
            title: supplier.name,
            branchName: null,
            entries: entries,
          ),
    ];
  }

  void _showError(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final layout = OptimaLayout.of(context);
    final branchNames = {
      for (final branch in widget.branches) branch.id: branch.name,
    };
    final branchId = branchNames.containsKey(_branchId) ? _branchId : 0;
    final catalog = widget.store.supplyOrderCatalog(widget.actor);
    final bySupplier = widget.store.stockGroupedBySupplier(widget.actor);
    final byBranch = widget.store.stockGroupedByBranch(widget.actor);
    final showBranches = byBranch && branchId == 0;
    final groupSearch = bySupplier ? _supplierSearch : _warehouseSearch;
    final groupQuery = groupSearch.text.trim().toLowerCase();
    final today = DateTime.now();
    final suppliers = catalog.suppliers;
    final supplierById = {
      for (final supplier in suppliers) supplier.id: supplier,
    };
    final productById = {
      for (final product in catalog.products) product.id: product,
    };
    final shortages = widget.store
        .lowSupplyStock(widget.actor)
        .where((item) => branchId == 0 || item.branchId == branchId)
        .toList();
    final hasLimits =
        shortages.isNotEmpty ||
        productById.values.any((product) => product.minimumStock != null);
    final warehouses = <_StockSection>[];
    final warehousesByBranch = <int, List<_StockSection>>{};
    final groups = catalog.storageGroups.toList();
    for (final group in [
      ...groups.where((group) => !group.isUnassigned),
      ...groups.where((group) => group.isUnassigned),
    ]) {
      final groupBranchId = group.branchId;
      if (groupBranchId == null || !branchNames.containsKey(groupBranchId)) {
        continue;
      }
      if (branchId != 0 && groupBranchId != branchId) continue;
      final entries = <_StockEntry>[];
      for (final productId in group.productIds) {
        final product = productById[productId];
        if (product == null || !product.name.toLowerCase().contains(_query)) {
          continue;
        }
        final supplierIds = product.supplierIds.where((id) {
          final supplier = supplierById[id];
          return supplier != null &&
              supplySupplierServesBranch(supplier, groupBranchId) &&
              supplyProductCanOrder(product, id, groupBranchId) &&
              (!_todayOrdersOnly ||
                  supplySupplierTakesOrdersOn(
                    supplier,
                    groupBranchId,
                    today.weekday,
                  ));
        }).toSet();
        if (supplierIds.isEmpty) continue;
        entries.add((group: group, product: product, supplierIds: supplierIds));
      }
      if (entries.isEmpty) continue;
      final section = (
        id: '${group.id}',
        title: group.name,
        branchName: branchNames[groupBranchId],
        entries: entries,
      );
      if (showBranches) {
        warehousesByBranch.putIfAbsent(groupBranchId, () => []).add(section);
      } else {
        warehouses.add(section);
      }
    }

    List<_StockSection> visibleSections(List<_StockSection> warehouses) =>
        (bySupplier ? _supplierSections(warehouses, suppliers) : warehouses)
            .where(
              (section) => section.title.toLowerCase().contains(groupQuery),
            )
            .toList();

    final sections = showBranches
        ? const <_StockSection>[]
        : visibleSections(warehouses);
    final branchSections = [
      if (showBranches)
        for (final branch in widget.branches)
          (
            branch: branch,
            sections: visibleSections(
              warehousesByBranch[branch.id] ?? const [],
            ),
          ),
    ].where((group) => group.sections.isNotEmpty).toList();
    final bodyCount = showBranches ? branchSections.length : sections.length;

    return ListView.builder(
      key: const PageStorageKey('supply-stock-collection'),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: layout.supplyInsets(),
      itemCount: 1 + bodyCount,
      itemBuilder: (context, index) {
        if (index == 0) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.actor == Role.development) ...[
                _StorageBranchFilter(
                  key: const ValueKey('stock-branch-filter'),
                  branchId: branchId,
                  branches: widget.branches,
                  language: widget.store.language,
                  onChanged: _busy
                      ? null
                      : (value) => setState(() => _branchId = value ?? 0),
                ),
                SizedBox(height: layout.supplyFilterGap),
              ],
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      key: const ValueKey('stock-product-search'),
                      initialValue: _query,
                      enabled: !_busy,
                      decoration: InputDecoration(
                        labelText: t('filterByProduct'),
                        prefixIcon: const Icon(Icons.search_rounded, size: 20),
                      ),
                      onChanged: (value) =>
                          setState(() => _query = value.trim().toLowerCase()),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.outlined(
                    tooltip: t('stockDisplaySettings'),
                    onPressed: _busy
                        ? null
                        : () => _openDisplaySettings(bySupplier, byBranch),
                    icon: const Icon(Icons.settings_outlined, size: 20),
                  ),
                ],
              ),
              SizedBox(height: layout.supplyFilterGap),
              TextField(
                key: ValueKey(
                  bySupplier
                      ? 'stock-supplier-search'
                      : 'stock-warehouse-search',
                ),
                controller: groupSearch,
                enabled: !_busy,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: t(
                    bySupplier ? 'filterByNamePrefix' : 'filterByStorage',
                  ),
                  prefixIcon: const Icon(Icons.search_rounded, size: 20),
                  suffixIcon: groupSearch.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: t('clearFilter'),
                          onPressed: _busy
                              ? null
                              : () => setState(groupSearch.clear),
                          icon: const Icon(Icons.close_rounded, size: 19),
                        ),
                ),
              ),
              CheckboxListTile(
                key: const ValueKey('stock-orders-today'),
                value: _todayOrdersOnly,
                onChanged: _busy
                    ? null
                    : (value) =>
                          setState(() => _todayOrdersOnly = value ?? false),
                title: Text(t('stockOrdersTodayOnly')),
                dense: true,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
              ),
              if (hasLimits)
                OutlinedButton.icon(
                  onPressed: () => _showShortages(shortages),
                  icon: const Icon(Icons.inventory_2_outlined, size: 18),
                  label: Text('${t('stockLowTitle')} · ${shortages.length}'),
                ),
              const SizedBox(height: 6),
              if (bodyCount == 0)
                Text(
                  t(
                    groups.isEmpty
                        ? 'noStorageGroups'
                        : _query.isEmpty &&
                              groupQuery.isEmpty &&
                              !_todayOrdersOnly
                        ? 'stockNoOrderableProducts'
                        : 'storageNoFilterResults',
                  ),
                ),
            ],
          );
        }
        if (showBranches) {
          final group = branchSections[index - 1];
          final colors = Theme.of(context).colorScheme;
          return Card(
            key: ValueKey('stock-branch-${group.branch.id}'),
            margin: EdgeInsets.only(bottom: layout.supplySpacing),
            elevation: 0,
            color: colors.surface,
            shape: RoundedRectangleBorder(
              side: BorderSide(color: colors.outlineVariant),
              borderRadius: BorderRadius.circular(14),
            ),
            child: ExpansionTile(
              key: PageStorageKey('stock-branch-expansion-${group.branch.id}'),
              dense: true,
              minTileHeight: layout.supplyTileHeight,
              leading: const Icon(Icons.store_outlined),
              title: Text(group.branch.name),
              childrenPadding: layout.supplyInsets(top: 0, bottom: 8),
              children: [
                for (final section in group.sections)
                  _section(
                    section,
                    branchNames,
                    today,
                    bySupplier: bySupplier,
                    initiallyExpanded: false,
                    scopeBranchId: group.branch.id,
                  ),
              ],
            ),
          );
        }
        return _section(
          sections[index - 1],
          branchNames,
          today,
          bySupplier: bySupplier,
          initiallyExpanded: index == 1,
        );
      },
    );
  }

  Widget _section(
    _StockSection section,
    Map<int, String> branchNames,
    DateTime today, {
    required bool bySupplier,
    required bool initiallyExpanded,
    int? scopeBranchId,
  }) {
    final colors = Theme.of(context).colorScheme;
    final layout = OptimaLayout.of(context);
    var fresh = 0;
    var earlier = 0;
    for (final entry in section.entries) {
      switch (_stockFreshness(entry.group.stock[entry.product.id], today)) {
        case _StockFreshness.today:
          fresh++;
        case _StockFreshness.earlier:
          earlier++;
        case _StockFreshness.missing:
          break;
      }
    }
    final total = section.entries.length;
    final missing = total - fresh - earlier;
    final subtitle = [
      if (scopeBranchId == null)
        if (section.branchName case final name?) name,
      if (total > 0) t('stockTodayOf', {'count': fresh, 'total': total}),
      if (earlier > 0) t('stockEarlierCount', {'count': earlier}),
      if (missing > 0) t('stockMissingCount', {'count': missing}),
    ];
    final kind = bySupplier ? 'supplier' : 'warehouse';
    final scope = scopeBranchId == null ? '' : '$scopeBranchId-';
    return Card(
      key: ValueKey('stock-$kind-$scope${section.id}'),
      margin: EdgeInsets.only(bottom: layout.supplySpacing),
      color: colors.surfaceContainer,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        key: PageStorageKey('stock-$kind-tiles-$scope${section.id}'),
        dense: true,
        minTileHeight: layout.supplyTileHeight,
        initiallyExpanded: initiallyExpanded,
        title: Text(section.title),
        subtitle: subtitle.isEmpty ? null : Text(subtitle.join(' · ')),
        children: [
          for (final entry in section.entries)
            _stockRow(
              entry.group,
              entry.product,
              today,
              location: bySupplier
                  ? [
                      if (scopeBranchId == null)
                        if (branchNames[entry.group.branchId] case final name?)
                          name,
                      entry.group.name,
                    ].join(' · ')
                  : null,
            ),
        ],
      ),
    );
  }

  Widget _stockRow(
    SupplyStorageGroup group,
    SupplyProduct product,
    DateTime today, {
    String? location,
  }) {
    final stock = group.stock[product.id];
    final quantity = stock?.quantity;
    final updated = stock?.updatedAt;
    final colors = Theme.of(context).colorScheme;
    final tint = switch (_stockFreshness(stock, today)) {
      _StockFreshness.missing => colors.onSurfaceVariant,
      _StockFreshness.today => const Color(0xFF3CA370),
      _StockFreshness.earlier => null,
    };
    return ListTile(
      key: ValueKey('stock-count-${group.id}-${product.id}'),
      dense: true,
      minVerticalPadding: OptimaLayout.of(context).size(4),
      tileColor: tint == null
          ? colors.surfaceContainer
          : Color.alphaBlend(
              tint.withValues(
                alpha: colors.brightness == Brightness.dark ? 0.22 : 0.15,
              ),
              colors.surfaceContainer,
            ),
      title: Text(product.name),
      subtitle: Text(
        [
          if (location != null) location,
          if (quantity == null)
            t('stockNotCounted')
          else
            '${_formatStorageQuantity(quantity)} ${stock!.unit}',
          if (updated != null)
            '${t('stockUpdatedAt')}: ${formatSupplyDateTime(context, updated)}',
        ].join('\n'),
      ),
      trailing: const Icon(Icons.edit_outlined, size: 19),
      enabled: !_busy,
      onTap: _busy ? null : () => _edit(group, product),
    );
  }
}

class _StorageMapPage extends StatefulWidget {
  const _StorageMapPage({
    required this.store,
    required this.device,
    this.actor = Role.development,
  });

  final OptimaStore store;
  final OptimaPlatform device;
  final Role actor;

  @override
  State<_StorageMapPage> createState() => _StorageMapPageState();
}

enum _StorageProductAction { stock, edit, move, remove, delete }

class _StorageMapPageState extends State<_StorageMapPage> {
  bool busy = false;
  int _branchId = 0;
  bool _todayOrdersOnly = false;
  final productFilter = TextEditingController();
  final storageFilter = TextEditingController();
  final _scroll = ScrollController();
  final _viewport = GlobalKey();
  bool _dragging = false;
  double _dragScrollStep = 0;
  Timer? _dragScroll;
  Map<int, SupplyProduct> _productsById = {};
  Map<int, List<SupplyStorageGroup>> _locationsByProduct = {};
  Map<int, Set<int>> _todaySuppliersByBranch = {};

  OptimaStore get store => widget.store;
  String t(String key, [Map<String, Object> fields = const {}]) =>
      translate(store.language, key, fields);
  bool get _canManage => widget.actor == Role.development;
  SupplyCatalog get catalog => store.supplyStorageCatalog(widget.actor);
  List<SupplyBranch> get branches => store.supplyBranches(widget.actor);

  @override
  void dispose() {
    _endStorageDrag();
    _scroll.dispose();
    productFilter.dispose();
    storageFilter.dispose();
    super.dispose();
  }

  bool _matches(String value, String query) =>
      query.isEmpty || value.toLowerCase().contains(query.toLowerCase());

  List<SupplyStorageGroup> get groups {
    final result = catalog.storageGroups.toList();
    return [
      ...result.where((group) => !group.isUnassigned),
      ...result.where((group) => group.isUnassigned),
    ];
  }

  List<SupplyStorageGroup> _groupsForBranch(int? branchId) =>
      groups.where((group) => group.branchId == branchId).toList();

  List<SupplyStorageGroup> _visibleGroupsForBranch(int? branchId) =>
      _groupsForBranch(branchId)
          .where((group) => _matches(group.name, storageFilter.text.trim()))
          .where(
            (group) =>
                (!_todayOrdersOnly && productFilter.text.trim().isEmpty) ||
                _products(group).isNotEmpty,
          )
          .toList();

  bool _matchesOrderDay(SupplyProduct product, int? branchId) {
    if (!_todayOrdersOnly) return true;
    if (branchId == null) return false;
    final suppliers = _todaySuppliersByBranch[branchId];
    return suppliers != null &&
        product.supplierIds.any(
          (id) =>
              suppliers.contains(id) &&
              supplyProductCanOrder(product, id, branchId),
        );
  }

  List<SupplyProduct> _products(SupplyStorageGroup group) {
    return group.productIds
        .map((id) => _productsById[id])
        .whereType<SupplyProduct>()
        .where(
          (product) =>
              _matches(product.name, productFilter.text.trim()) &&
              _matchesOrderDay(product, group.branchId),
        )
        .toList();
  }

  void _startStorageDrag() => _dragging = true;

  void _endStorageDrag() {
    _dragging = false;
    _dragScrollStep = 0;
    _dragScroll?.cancel();
    _dragScroll = null;
  }

  void _trackStorageDrag(PointerMoveEvent event) {
    if (!_dragging || !_scroll.hasClients) return;
    final box = _viewport.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final y = box.globalToLocal(event.position).dy;
    final edge = (box.size.height / 5).clamp(1, 64).toDouble();
    final bottom = box.size.height - edge;
    _dragScrollStep = y < edge
        ? -((edge - y) / edge).clamp(0, 1).toDouble() * 12
        : y > bottom
        ? ((y - bottom) / edge).clamp(0, 1).toDouble() * 12
        : 0;
    if (_dragScrollStep == 0) {
      _dragScroll?.cancel();
      _dragScroll = null;
      return;
    }
    _dragScroll ??= Timer.periodic(const Duration(milliseconds: 16), (_) {
      if (!_scroll.hasClients || !_dragging) {
        _endStorageDrag();
        return;
      }
      final position = _scroll.position;
      if (!position.hasContentDimensions) return;
      final next = (position.pixels + _dragScrollStep)
          .clamp(position.minScrollExtent, position.maxScrollExtent)
          .toDouble();
      if (next != position.pixels) _scroll.jumpTo(next);
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await action();
      if (mounted) setState(() {});
    } on OptimaError catch (error) {
      if (mounted) _toast(t(error.code));
    } on PlatformException {
      if (mounted) _toast(t('deviceUnavailable'));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _toast(String message) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));

  Future<void> _createGroup([SupplyStorageGroup? existing]) async {
    if (busy || existing?.isUnassigned == true) return;
    final availableBranches = branches;
    if (availableBranches.isEmpty) {
      _toast(t('noBranches'));
      return;
    }
    final draft = await showDialog<_StorageGroupDraft>(
      context: context,
      builder: (_) => _StorageGroupDialog(
        title: t(existing == null ? 'newStorageGroup' : 'editStorageGroup'),
        label: t('warehouseName'),
        initialValue: existing?.name ?? '',
        branches: availableBranches,
        initialBranchId: existing?.branchId ?? _branchId,
        language: store.language,
      ),
    );
    if (draft == null || !mounted) return;
    await _run(
      () => store.saveSupplyStorageGroup(
        Role.development,
        id: existing?.id,
        branchId: draft.branchId,
        name: draft.name,
      ),
    );
  }

  Future<void> _deleteGroup(SupplyStorageGroup group) async {
    if (group.isUnassigned) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        contentPadding: const EdgeInsets.all(20),
        title: Text(t('deleteStorageGroup')),
        content: Text(t('deleteStorageGroupPrompt', {'name': group.name})),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(t('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(t('delete')),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await _run(
        () => store.deleteSupplyStorageGroup(Role.development, group.id),
      );
    }
  }

  Future<void> _placeUnassignedGroup(SupplyStorageGroup group) async {
    if (busy || !group.isUnassigned) return;
    final options = [
      (0, t('storageNoBranch')),
      for (final branch in branches) (branch.id, branch.name),
    ];
    final selected = await showDialog<int>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(t('storageAssignBranch')),
        scrollable: true,
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (id, name) in options)
                ListTile(
                  title: Text(name),
                  trailing: (group.branchId ?? 0) == id
                      ? const Icon(Icons.check)
                      : null,
                  onTap: () => Navigator.pop(dialogContext, id),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(t('cancel')),
          ),
        ],
      ),
    );
    if (!mounted || selected == null) return;
    await _run(
      () => store.placeUnassignedStorageGroup(
        widget.actor,
        group.id,
        selected == 0 ? null : selected,
      ),
    );
  }

  Future<void> _reorderGroups(
    List<SupplyStorageGroup> categoryGroups,
    int oldIndex,
    int newIndex,
  ) async {
    if (oldIndex == newIndex ||
        oldIndex < 0 ||
        oldIndex >= categoryGroups.length ||
        newIndex < 0 ||
        newIndex >= categoryGroups.length) {
      return;
    }
    final orderedCategory = [...categoryGroups];
    final moved = orderedCategory.removeAt(oldIndex);
    orderedCategory.insert(newIndex, moved);
    final ordered = groups;
    final categoryIds = categoryGroups.map((group) => group.id).toSet();
    final positions = [
      for (var index = 0; index < ordered.length; index++)
        if (categoryIds.contains(ordered[index].id)) index,
    ];
    for (var index = 0; index < positions.length; index++) {
      ordered[positions[index]] = orderedCategory[index];
    }
    await _run(
      () => store.reorderSupplyStorageGroups(
        Role.development,
        ordered.map((group) => group.id).toList(),
      ),
    );
  }

  Future<void> _reorderProducts(
    SupplyStorageGroup group,
    int oldIndex,
    int newIndex,
  ) async {
    if (group.isUnassigned ||
        oldIndex == newIndex ||
        oldIndex < 0 ||
        oldIndex >= group.productIds.length ||
        newIndex < 0 ||
        newIndex >= group.productIds.length) {
      return;
    }
    final ids = [...group.productIds];
    final item = ids.removeAt(oldIndex);
    ids.insert(newIndex, item);
    await _run(
      () => store.reorderSupplyStorageProducts(Role.development, group.id, ids),
    );
  }

  Future<void> _chooseMove(SupplyStorageGroup source, int productId) async {
    final options = groups
        .where(
          (group) =>
              group.id != source.id &&
              (!group.productIds.contains(productId) ||
                  (source.isUnassigned &&
                      group.branchId == source.branchId &&
                      !group.isUnassigned)) &&
              (_canManage ||
                  (group.branchId == source.branchId && !group.isUnassigned)),
        )
        .toList();
    if (options.isEmpty) {
      _toast(t('noOtherStorageGroups'));
      return;
    }
    final destination = await showDialog<SupplyStorageGroup>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        contentPadding: const EdgeInsets.all(18),
        title: Text(t('moveProductToStorage')),
        content: SizedBox(
          width: 480,
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final group in options)
                ListTile(
                  leading: const Icon(Icons.warehouse_outlined),
                  title: Text(group.name),
                  subtitle: Text(
                    branches
                            .where((branch) => branch.id == group.branchId)
                            .firstOrNull
                            ?.name ??
                        t('storageNoBranch'),
                  ),
                  onTap: () => Navigator.pop(dialogContext, group),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(t('cancel')),
          ),
        ],
      ),
    );
    if (destination == null || !mounted) return;
    await _run(
      () => store.moveSupplyStorageProduct(
        widget.actor,
        fromGroupId: source.id,
        toGroupId: destination.id,
        productId: productId,
      ),
    );
  }

  Future<void> _editQuantity(SupplyStorageGroup group, SupplyProduct product) =>
      _run(
        () => editStorageQuantity(context, store, widget.actor, group, product),
      );

  Future<void> _editProduct(SupplyProduct product) async {
    final draft = await showDialog<_CatalogDraft>(
      context: context,
      builder: (_) => _CatalogEditor(
        store: store,
        branches: store.supplyBranches(Role.development),
        section: CatalogSection.products,
        existing: product,
      ),
    );
    if (draft == null || !mounted) return;
    await _run(
      () => store.saveSupplyProduct(
        Role.development,
        id: product.id,
        commonName: draft.values['commonName'] as String?,
        familyId: product.familyId,
        declarationIds: draft.values['declarationIds'] as Set<int>?,
        scheduleChanges:
            draft.values['scheduleChanges']
                as Map<int, Map<int, SupplySchedule>>,
        sourceId: product.sourceId,
        name: draft.values['name'] as String,
        unit: draft.values['unit'] as String,
        orderUnit: draft.values['orderUnit'] as String,
        manufacturer: draft.values['manufacturer'] as String,
        unitsPerOrderMilli: draft.values['unitsPerOrderMilli'] as int?,
        stockLimits:
            draft.values['stockLimits'] as ({num? minimum, num? maximum}),
        additionalOrderUnits:
            draft.values['additionalOrderUnits'] as List<String>,
        supplierIds: draft.values['supplierIds'] as Set<int>,
        branchIds: draft.values['branchIds'] as Set<int>,
        supplierPrices:
            draft.values['supplierPrices'] as Map<int, SupplyUnitPrice>,
        supplierAdditionalPrices:
            draft.values['supplierAdditionalPrices']
                as Map<int, List<SupplyUnitPrice>>,
        supplierBranchIds:
            draft.values['supplierBranchIds'] as Map<int, Set<int>>,
        warehouseIds: draft.values['warehouseIds'] as Set<int>,
        supplierOffers:
            draft.values['supplierOffers']
                as Map<int, List<SupplySupplierOffer>>,
        analog:
            draft.values['analog']
                as ({String group, String note, bool approved, int? pieces}),
      ),
    );
  }

  Future<void> _deleteProduct(SupplyProduct product) async {
    final confirmed = await _confirmProductDeletion(context, store, product);
    if (confirmed != true || !mounted) return;
    await _run(() => store.deleteSupplyProduct(Role.development, product.id));
  }

  Future<void> _removeProduct(
    SupplyStorageGroup group,
    SupplyProduct product,
  ) async {
    final remaining = groups
        .where(
          (item) =>
              item.id != group.id &&
              !item.isUnassigned &&
              item.branchId == group.branchId &&
              item.productIds.contains(product.id),
        )
        .toList();
    final chooseDestination =
        remaining.isNotEmpty &&
        store.storageRemovalHasStock(Role.development, group.id, product.id);
    int? destination = chooseDestination && remaining.length == 1
        ? remaining.first.id
        : null;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          contentPadding: const EdgeInsets.all(20),
          title: Text(t('removeFromStorage')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                t(
                  remaining.isEmpty
                      ? 'removeFromStoragePrompt'
                      : 'removeFromStorageOther',
                  {'product': product.name, 'group': group.name},
                ),
              ),
              if (chooseDestination) ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<int>(
                  initialValue: destination,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: t('storageChooseBalanceTarget'),
                  ),
                  items: [
                    for (final target in remaining)
                      DropdownMenuItem(
                        value: target.id,
                        child: Text(target.name),
                      ),
                  ],
                  onChanged: (value) => update(() => destination = value),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(t('cancel')),
            ),
            FilledButton(
              onPressed: chooseDestination && destination == null
                  ? null
                  : () => Navigator.pop(dialogContext, true),
              child: Text(t('remove')),
            ),
          ],
        ),
      ),
    );
    if (confirmed == true && mounted && !group.isUnassigned) {
      await _run(
        () => store.removeSupplyStorageProduct(
          Role.development,
          group.id,
          product.id,
          destinationId: destination,
        ),
      );
    }
  }

  Widget _groupCard(
    SupplyStorageGroup group,
    int index, {
    required bool reorderable,
  }) {
    final layout = OptimaLayout.of(context);
    final groupProducts = _products(group);
    final canAttach = _canManage || !group.isUnassigned;
    final unassignedProducts = {
      for (final source in _groupsForBranch(group.branchId))
        if (source.isUnassigned && source.id != group.id) ...source.productIds,
    };
    final availableProducts =
        _productsById.values
            .where(
              (product) =>
                  !group.productIds.contains(product.id) &&
                  (_canManage || unassignedProducts.contains(product.id)) &&
                  _matchesOrderDay(product, group.branchId),
            )
            .toList()
          ..sort((a, b) {
            final aForBranch =
                a.branchIds.contains(group.branchId) ||
                unassignedProducts.contains(a.id);
            final bForBranch =
                b.branchIds.contains(group.branchId) ||
                unassignedProducts.contains(b.id);
            if (aForBranch != bForBranch) return aForBranch ? -1 : 1;
            return a.name.toLowerCase().compareTo(b.name.toLowerCase());
          });
    return Card(
      key: ValueKey('storage-group-${group.id}'),
      margin: EdgeInsets.only(bottom: layout.supplySpacing),
      elevation: 0,
      color: Theme.of(context).colorScheme.surface,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(12),
      ),
      child: ExpansionTile(
        key: PageStorageKey('storage-group-expansion-${group.id}'),
        dense: true,
        minTileHeight: layout.supplyTileHeight,
        tilePadding: const EdgeInsetsDirectional.fromSTEB(10, 0, 8, 0),
        leading: reorderable
            ? Tooltip(
                message: t('storageMoveGroup'),
                child: ReorderableDragStartListener(
                  index: index,
                  child: SizedBox(
                    width: layout.size(40),
                    height: layout.supplyTileHeight,
                    child: const Center(child: Icon(Icons.drag_handle_rounded)),
                  ),
                ),
              )
            : Icon(
                group.isUnassigned
                    ? Icons.inventory_2_outlined
                    : Icons.warehouse_outlined,
              ),
        title: Text(group.name, maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: Text(
          t('storageProductCount', {'count': groupProducts.length}),
        ),
        trailing: !_canManage
            ? null
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  PopupMenuButton<String>(
                    tooltip: t('storageActions'),
                    onSelected: (action) {
                      switch (action) {
                        case 'edit':
                          unawaited(_createGroup(group));
                        case 'delete':
                          unawaited(_deleteGroup(group));
                        case 'place':
                          unawaited(_placeUnassignedGroup(group));
                      }
                    },
                    itemBuilder: (_) => [
                      if (group.isUnassigned)
                        PopupMenuItem(
                          value: 'place',
                          child: Text(t('storageAssignBranch')),
                        )
                      else ...[
                        PopupMenuItem(
                          value: 'edit',
                          child: Text(t('editStorageGroup')),
                        ),
                        PopupMenuItem(
                          value: 'delete',
                          child: Text(t('deleteStorageGroup')),
                        ),
                      ],
                    ],
                  ),
                  const Icon(Icons.expand_more_rounded),
                ],
              ),
        childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
        children: [
          if (canAttach)
            Padding(
              padding: const EdgeInsets.only(top: 12, bottom: 28),
              child: Autocomplete<SupplyProduct>(
                key: ValueKey('storage-product-search-${group.id}'),
                displayStringForOption: (product) => product.name,
                optionsBuilder: (value) {
                  final query = value.text.trim().toLowerCase();
                  return availableProducts
                      .where(
                        (product) => product.name.toLowerCase().contains(query),
                      )
                      .take(15);
                },
                onSelected: (product) {
                  unawaited(
                    _run(
                      () => store.addSupplyStorageProduct(
                        widget.actor,
                        group.id,
                        product.id,
                      ),
                    ),
                  );
                },
                fieldViewBuilder: (context, controller, focusNode, submit) =>
                    TextField(
                      key: PageStorageKey('storage-product-entry-${group.id}'),
                      controller: controller,
                      focusNode: focusNode,
                      onSubmitted: (_) => submit(),
                      decoration: InputDecoration(
                        labelText: t('addProductToStorage'),
                        prefixIcon: const Icon(Icons.search_rounded),
                      ),
                    ),
                optionsViewBuilder: (context, onSelected, options) =>
                    _storageAutocompleteOptions(
                      context,
                      options,
                      (product) => '${product.name} · ${product.unit}',
                      onSelected,
                    ),
              ),
            ),
          if (groupProducts.isEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(t('noStorageProducts')),
              ),
            )
          else
            _productList(group, groupProducts),
        ],
      ),
    );
  }

  Widget _productList(SupplyStorageGroup group, List<SupplyProduct> products) {
    final canReorder =
        _canManage &&
        !group.isUnassigned &&
        products.length > 1 &&
        !_todayOrdersOnly &&
        productFilter.text.trim().isEmpty;
    if (!canReorder) {
      return Column(
        children: [
          for (var index = 0; index < products.length; index++)
            _productRow(group, products[index], index, reorderable: false),
        ],
      );
    }
    return ReorderableListView.builder(
      key: PageStorageKey('storage-product-scroll-${group.id}'),
      primary: false,
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.zero,
      shrinkWrap: true,
      buildDefaultDragHandles: false,
      itemCount: products.length,
      onReorderStart: (_) => _startStorageDrag(),
      onReorderEnd: (_) => _endStorageDrag(),
      onReorderItem: (oldIndex, newIndex) =>
          unawaited(_reorderProducts(group, oldIndex, newIndex)),
      itemBuilder: (context, index) =>
          _productRow(group, products[index], index, reorderable: !busy),
    );
  }

  Widget _productRow(
    SupplyStorageGroup group,
    SupplyProduct product,
    int index, {
    required bool reorderable,
  }) {
    final layout = OptimaLayout.of(context);
    final stock = group.stock[product.id];
    final otherLocations =
        (_locationsByProduct[product.id] ?? const <SupplyStorageGroup>[])
            .where((other) => other.id != group.id)
            .map((other) => other.name)
            .toList();
    final quantityText = stock?.quantity == null
        ? t('stockNotCounted')
        : '${t('stockQuantity')}: ${_formatStorageQuantity(stock!.quantity!)} ${stock.unit}';
    final subtitle = [
      '${t('catalogUnit')}: ${product.unit.isEmpty ? 'шт' : product.unit}',
      quantityText,
      if (stock?.updatedAt case final date?)
        '${t('stockUpdatedAt')}: ${formatSupplyDateTime(context, date)}'
      else if (stock?.quantity != null)
        t('stockDateUnknown'),
      if (otherLocations.isNotEmpty)
        '${t('otherStorageLocations')}: ${otherLocations.join(', ')}',
    ].join('\n');
    return Card(
      key: ValueKey('storage-product-${group.id}-${product.id}'),
      margin: EdgeInsets.only(bottom: layout.supplySpacing),
      elevation: 0,
      color: Theme.of(context).colorScheme.surfaceContainer,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(10),
      ),
      child: ListTile(
        dense: true,
        minVerticalPadding: layout.size(4),
        contentPadding: const EdgeInsetsDirectional.fromSTEB(8, 0, 4, 0),
        leading: reorderable
            ? Tooltip(
                message: t('storageMoveProduct'),
                child: ReorderableDragStartListener(
                  index: index,
                  child: SizedBox(
                    width: layout.size(36),
                    height: layout.supplyTileHeight,
                    child: const Center(child: Icon(Icons.drag_handle_rounded)),
                  ),
                ),
              )
            : null,
        title: Text(product.name),
        subtitle: Text(subtitle),
        isThreeLine: true,
        onTap: busy ? null : () => _editQuantity(group, product),
        trailing: !_canManage && !group.isUnassigned
            ? IconButton(
                tooltip: t('editStockQuantity'),
                onPressed: busy ? null : () => _editQuantity(group, product),
                icon: const Icon(Icons.edit_outlined, size: 20),
              )
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  PopupMenuButton<_StorageProductAction>(
                    onSelected: (action) async {
                      switch (action) {
                        case _StorageProductAction.stock:
                          await _editQuantity(group, product);
                        case _StorageProductAction.edit:
                          await _editProduct(product);
                        case _StorageProductAction.move:
                          await _chooseMove(group, product.id);
                        case _StorageProductAction.remove:
                          await _removeProduct(group, product);
                        case _StorageProductAction.delete:
                          await _deleteProduct(product);
                      }
                    },
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: _StorageProductAction.stock,
                        child: Text(t('editStockQuantity')),
                      ),
                      if (_canManage)
                        PopupMenuItem(
                          value: _StorageProductAction.edit,
                          child: Text(t('editProduct')),
                        ),
                      PopupMenuItem(
                        value: _StorageProductAction.move,
                        child: Text(t('moveProductToStorage')),
                      ),
                      if (_canManage && !group.isUnassigned)
                        PopupMenuItem(
                          value: _StorageProductAction.remove,
                          child: Text(t('removeFromStorage')),
                        ),
                      if (_canManage)
                        PopupMenuItem(
                          value: _StorageProductAction.delete,
                          child: Text(t('deleteProduct')),
                        ),
                    ],
                  ),
                ],
              ),
      ),
    );
  }

  Widget _filterField(TextEditingController controller, String label) =>
      TextField(
        key: PageStorageKey('storage-filter-$label'),
        controller: controller,
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(
          labelText: t(label),
          prefixIcon: const Icon(Icons.search_rounded),
          suffixIcon: controller.text.isEmpty
              ? null
              : IconButton(
                  tooltip: t('clearFilter'),
                  onPressed: () => setState(controller.clear),
                  icon: const Icon(Icons.close_rounded),
                ),
        ),
      );

  Widget _branchCategory(
    SupplyBranch? branch,
    List<SupplyStorageGroup> visibleGroups,
  ) {
    final layout = OptimaLayout.of(context);
    final regularGroups = visibleGroups
        .where((group) => !group.isUnassigned)
        .toList();
    final canReorder =
        regularGroups.length > 1 &&
        !_todayOrdersOnly &&
        productFilter.text.trim().isEmpty &&
        storageFilter.text.trim().isEmpty;
    return Card(
      key: ValueKey('storage-branch-${branch?.id ?? 'unassigned'}'),
      margin: EdgeInsets.only(bottom: layout.supplySpacing),
      elevation: 0,
      color: Theme.of(context).colorScheme.surface,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(14),
      ),
      child: ExpansionTile(
        key: PageStorageKey('storage-branch-expansion-${branch?.id}'),
        dense: true,
        minTileHeight: layout.supplyTileHeight,
        leading: Icon(
          branch == null ? Icons.help_outline_rounded : Icons.store_outlined,
        ),
        title: Text(branch?.name ?? t('storageNoBranch')),
        subtitle: Text(
          t('storageCategoryCount', {'count': visibleGroups.length}),
        ),
        childrenPadding: layout.supplyInsets(top: 0, bottom: 8),
        children: [
          if (canReorder)
            ReorderableListView.builder(
              key: PageStorageKey('storage-warehouse-scroll-${branch?.id}'),
              primary: false,
              physics: const NeverScrollableScrollPhysics(),
              padding: EdgeInsets.zero,
              shrinkWrap: true,
              buildDefaultDragHandles: false,
              itemCount: regularGroups.length,
              onReorderStart: (_) => _startStorageDrag(),
              onReorderEnd: (_) => _endStorageDrag(),
              onReorderItem: (oldIndex, newIndex) =>
                  unawaited(_reorderGroups(regularGroups, oldIndex, newIndex)),
              itemBuilder: (context, index) =>
                  _groupCard(regularGroups[index], index, reorderable: !busy),
            )
          else
            for (final group in regularGroups)
              _groupCard(group, 0, reorderable: false),
          for (final group in visibleGroups.where(
            (group) => group.isUnassigned,
          ))
            _groupCard(group, 0, reorderable: false),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final layout = OptimaLayout.of(context);
    final allGroups = groups;
    final availableBranches = branches;
    final branchId = availableBranches.any((branch) => branch.id == _branchId)
        ? _branchId
        : 0;
    final storageCatalog = catalog;
    final suppliers = _todayOrdersOnly
        ? storageCatalog.suppliers
        : const <SupplySupplier>[];
    final weekday = DateTime.now().weekday;
    _todaySuppliersByBranch = {
      if (_todayOrdersOnly)
        for (final branch in availableBranches)
          branch.id: {
            for (final supplier in suppliers)
              if (supplySupplierTakesOrdersOn(supplier, branch.id, weekday))
                supplier.id,
          },
    };
    _productsById = {
      for (final product in storageCatalog.products) product.id: product,
    };
    _locationsByProduct = {};
    for (final group in allGroups) {
      for (final productId in group.productIds) {
        (_locationsByProduct[productId] ??= []).add(group);
      }
    }
    final categories = <Widget>[];
    for (final branch in availableBranches) {
      if (branchId != 0 && branch.id != branchId) continue;
      final visible = _visibleGroupsForBranch(branch.id);
      if (visible.isNotEmpty) {
        if (_canManage) {
          categories.add(_branchCategory(branch, visible));
        } else {
          categories.addAll(
            visible.map((group) => _groupCard(group, 0, reorderable: false)),
          );
        }
      }
    }
    if (_canManage && branchId == 0) {
      final unassignedVisible = _visibleGroupsForBranch(null);
      if (unassignedVisible.isNotEmpty) {
        categories.add(_branchCategory(null, unassignedVisible));
      }
    }
    return Listener(
      key: _viewport,
      onPointerMove: _trackStorageDrag,
      onPointerUp: (_) => _endStorageDrag(),
      onPointerCancel: (_) => _endStorageDrag(),
      child: ListView(
        key: const PageStorageKey('storage-page-scroll'),
        controller: _scroll,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: layout.supplyInsets(bottom: 44),
        children: [
          if (_canManage) ...[
            _header(
              store,
              'catalogStorageMap',
              'newStorageGroup',
              busy ? null : () => _createGroup(),
            ),
            _StorageBranchFilter(
              key: const ValueKey('warehouse-branch-filter'),
              branches: availableBranches,
              branchId: branchId,
              language: store.language,
              onChanged: busy
                  ? null
                  : (value) => setState(() => _branchId = value ?? 0),
            ),
            SizedBox(height: layout.supplyFilterGap),
          ],
          _filterField(productFilter, 'filterByProduct'),
          SizedBox(height: layout.supplyFilterGap),
          _filterField(storageFilter, 'filterByStorage'),
          CheckboxListTile(
            key: const ValueKey('storage-orders-today'),
            value: _todayOrdersOnly,
            onChanged: busy
                ? null
                : (value) => setState(() => _todayOrdersOnly = value ?? false),
            title: Text(t('stockOrdersTodayOnly')),
            dense: true,
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
          ),
          SizedBox(height: layout.supplyFilterGap),
          if (allGroups.isEmpty)
            Text(t('noStorageGroups'))
          else if (categories.isEmpty)
            Text(t('storageNoFilterResults'))
          else
            ...categories,
        ],
      ),
    );
  }
}

Future<bool?> _confirmProductDeletion(
  BuildContext context,
  OptimaStore store,
  SupplyProduct product,
) {
  String t(String key, [Map<String, Object> fields = const {}]) =>
      translate(store.language, key, fields);
  final locations = store
      .supplyCatalog(Role.development)
      .storageGroups
      .where((group) => group.productIds.contains(product.id))
      .map((group) => group.name)
      .toSet()
      .join(', ');
  return showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      contentPadding: const EdgeInsets.all(20),
      title: Text(t('deleteProduct')),
      content: Text(
        t('deleteProductFromBasePrompt', {
          'name': product.name,
          'locations': locations.isEmpty ? t('noStorageLocation') : locations,
        }),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: Text(t('cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialogContext, true),
          child: Text(t('delete')),
        ),
      ],
    ),
  );
}

String _formatStorageQuantity(num quantity) =>
    quantity.toString().replaceAll('.', ',');

Widget _storageAutocompleteOptions<T extends Object>(
  BuildContext context,
  Iterable<T> options,
  String Function(T) label,
  ValueChanged<T> onSelected,
) => Align(
  alignment: Alignment.topLeft,
  child: Material(
    elevation: 5,
    borderRadius: BorderRadius.circular(12),
    clipBehavior: Clip.antiAlias,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 260, maxWidth: 520),
      child: ListView.builder(
        key: const PageStorageKey('storage-autocomplete-scroll'),
        primary: false,
        padding: EdgeInsets.zero,
        shrinkWrap: true,
        itemCount: options.length,
        itemBuilder: (context, index) {
          final option = options.elementAt(index);
          return ListTile(
            dense: true,
            title: Text(label(option)),
            onTap: () => onSelected(option),
          );
        },
      ),
    ),
  ),
);

class _StorageGroupDraft {
  const _StorageGroupDraft(this.name, this.branchId);
  final String name;
  final int branchId;
}

class _StorageGroupDialog extends StatefulWidget {
  const _StorageGroupDialog({
    required this.title,
    required this.label,
    required this.initialValue,
    required this.branches,
    required this.initialBranchId,
    required this.language,
  });

  final String title;
  final String label;
  final String initialValue;
  final List<SupplyBranch> branches;
  final int? initialBranchId;
  final String language;

  @override
  State<_StorageGroupDialog> createState() => _StorageGroupDialogState();
}

class _StorageGroupDialogState extends State<_StorageGroupDialog> {
  final form = GlobalKey<FormState>();
  late final controller = TextEditingController(text: widget.initialValue);
  late int? branchId =
      widget.branches.any((branch) => branch.id == widget.initialBranchId)
      ? widget.initialBranchId
      : null;

  String t(String key) => translate(widget.language, key);

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    contentPadding: const EdgeInsets.all(22),
    title: Text(widget.title),
    content: SizedBox(
      width: 500,
      child: Form(
        key: form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 28),
              child: TextFormField(
                controller: controller,
                maxLength: 100,
                decoration: InputDecoration(
                  labelText: widget.label,
                  counterText: '',
                ),
                validator: (value) => value?.trim().isNotEmpty == true
                    ? null
                    : t('catalogRequired'),
              ),
            ),
            DropdownButtonFormField<int>(
              initialValue: branchId,
              isExpanded: true,
              decoration: InputDecoration(labelText: t('warehouseBranch')),
              items: [
                for (final branch in widget.branches)
                  DropdownMenuItem(value: branch.id, child: Text(branch.name)),
              ],
              onChanged: (value) => setState(() => branchId = value),
              validator: (value) => value == null ? t('branchRequired') : null,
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
        onPressed: () {
          if (form.currentState!.validate() && branchId != null) {
            Navigator.pop(
              context,
              _StorageGroupDraft(controller.text.trim(), branchId!),
            );
          }
        },
        child: Text(t('save')),
      ),
    ],
  );
}

Widget _header(
  OptimaStore store,
  String title,
  String action,
  VoidCallback? callback,
) => Padding(
  padding: const EdgeInsets.only(bottom: 10),
  child: Wrap(
    alignment: WrapAlignment.spaceBetween,
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: 10,
    runSpacing: 8,
    children: [
      Text(
        translate(store.language, title),
        style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
      ),
      FilledButton.icon(
        onPressed: callback,
        icon: const Icon(Icons.add_rounded),
        label: Text(translate(store.language, action)),
      ),
    ],
  ),
);

class _CatalogDraft {
  const _CatalogDraft(this.values);
  final Map<String, Object?> values;
}

class _CatalogEditor extends StatefulWidget {
  const _CatalogEditor({
    required this.store,
    required this.branches,
    required this.section,
    this.existing,
    this.family,
  });
  final OptimaStore store;
  final List<SupplyBranch> branches;
  final CatalogSection section;
  final Object? existing;
  final SupplyProduct? family;
  @override
  State<_CatalogEditor> createState() => _CatalogEditorState();
}

class _CatalogEditorState extends State<_CatalogEditor> {
  final form = GlobalKey<FormState>();
  SupplySupplier? get existingSupplier => switch (widget.existing) {
    SupplySupplier value => value,
    _ => null,
  };
  SupplyProduct? get existingProduct => switch (widget.existing) {
    SupplyProduct value => value,
    _ => null,
  };
  SupplyWarehouse? get existingWarehouse => switch (widget.existing) {
    SupplyWarehouse value => value,
    _ => null,
  };
  late final contactName = TextEditingController(
    text: existingSupplier?.contactName ?? '',
  );
  late final phone = TextEditingController(text: existingSupplier?.phone ?? '');
  late final commonName = TextEditingController(
    text:
        existingProduct?.commonName ??
        (widget.family?.commonName.isNotEmpty == true
            ? widget.family!.commonName
            : widget.family?.name ?? ''),
  );
  late final selectedDocuments = <int>{
    for (final d in widget.store.supplyCatalog(Role.development).declarations)
      if (d.type == SupplyDocumentType.eaeu &&
          d.productIds.contains(existingProduct?.id))
        d.id,
  };
  final scheduleChanges = <int, Map<int, SupplySchedule>>{};
  late final name = TextEditingController(
    text: switch (widget.existing) {
      SupplySupplier x => x.name,
      SupplyProduct x => x.name,
      SupplyWarehouse x => x.name,
      _ => '',
    },
  );
  late final unit = TextEditingController(text: existingProduct?.unit ?? '');
  late final manufacturer = TextEditingController(
    text: existingProduct?.manufacturer ?? '',
  );
  late final analogGroup = TextEditingController(
    text: existingProduct?.analogGroup ?? '',
  );
  late final analogNote = TextEditingController(
    text: existingProduct?.analogNote ?? '',
  );
  late final piecesPerPriceUnit = TextEditingController(
    text: existingProduct?.piecesPerPriceUnit?.toString() ?? '',
  );
  late bool analogApproved = existingProduct?.analogApproved ?? false;
  late final minimumStock = TextEditingController(
    text: existingProduct?.minimumStock?.toString() ?? '',
  );
  late final maximumStock = TextEditingController(
    text: existingProduct?.maximumStock?.toString() ?? '',
  );
  late final orderUnit = TextEditingController(
    text: existingProduct?.orderUnit ?? existingProduct?.unit ?? '',
  );
  late final additionalOrderUnits = TextEditingController(
    text: existingProduct?.additionalOrderUnits.join('\n') ?? '',
  );
  List<String> get _extraOrderUnits => additionalOrderUnits.text
      .split('\n')
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty)
      .toList();
  late final orderUnitFactor = TextEditingController(
    text: switch (existingProduct?.unitsPerOrderMilli) {
      final int factor => (factor / 1000).toString().replaceFirst(
        RegExp(r'\.0$'),
        '',
      ),
      null => '',
    },
  );
  bool get _usesOrderUnitFactor =>
      unit.text.trim().isNotEmpty &&
      orderUnit.text.trim().isNotEmpty &&
      !sameSupplyOrderUnit(unit.text, orderUnit.text);

  void _productUnitChanged(String _) => setState(orderUnitFactor.clear);

  late final location = TextEditingController(
    text: existingWarehouse?.location ?? '',
  );
  late int? branchId = switch (widget.existing) {
    SupplyWarehouse x => x.branchId,
    _ => null,
  };
  late final Set<int> productSupplierIds = {
    ...(existingProduct?.supplierIds ?? const <int>{}),
  };
  late final _availableBranchIds = widget.branches
      .map((branch) => branch.id)
      .toSet();
  late final _defaultSupplierBranches =
      existingProduct?.branchIds ?? _availableBranchIds;
  late final productSupplierBranches = {
    for (final entry
        in (existingProduct?.supplierBranchIds ?? const <int, Set<int>>{})
            .entries)
      entry.key: entry.value.toSet(),
  };
  final selectedWarehouseIds = <int>{};

  Map<int, Set<int>> get _supplierBranches => {
    for (final id in productSupplierIds)
      id: (productSupplierBranches[id] ?? _defaultSupplierBranches)
          .intersection(_availableBranchIds),
  };

  Set<int> get _productBranches => productSupplierIds.isEmpty
      ? (existingProduct?.branchIds ?? const <int>{}).intersection(
          _availableBranchIds,
        )
      : _supplierBranches.values.expand((ids) => ids).toSet();

  final productSupplierPrices = <int, List<TextEditingController>>{};
  late final productOffers = {
    for (final entry
        in existingProduct?.supplierOffers.entries ??
            const <MapEntry<int, List<SupplySupplierOffer>>>[])
      entry.key: [...entry.value],
  };
  List<TextEditingController> _supplierPrices(int supplierId) =>
      productSupplierPrices.putIfAbsent(supplierId, () {
        final prices =
            existingProduct?.pricesForSupplier(supplierId) ?? const [];
        return [
          if (prices.isEmpty) TextEditingController(),
          for (final price in prices)
            TextEditingController(
              text: price.format(
                separator: widget.store.language == 'en' ? '.' : ',',
              ),
            ),
        ];
      });
  TextEditingController? productSupplierSearchController;
  late final days = <int, Set<int>>{
    for (final e
        in (existingSupplier?.schedules ?? const <int, SupplySchedule>{})
            .entries)
      e.key: {...e.value.orderDays},
  };
  late final deliveryDays = <int, Set<int>>{
    for (final e
        in (existingSupplier?.schedules ?? const <int, SupplySchedule>{})
            .entries)
      e.key: {...e.value.deliveryDays},
  };
  late final notes = <int, String>{
    for (final e
        in (existingSupplier?.schedules ?? const <int, SupplySchedule>{})
            .entries)
      e.key: e.value.note,
  };
  String t(String key, [Map<String, Object> fields = const {}]) =>
      translate(widget.store.language, key, fields);

  @override
  void dispose() {
    commonName.dispose();
    name.dispose();
    unit.dispose();
    manufacturer.dispose();
    analogGroup.dispose();
    analogNote.dispose();
    piecesPerPriceUnit.dispose();
    minimumStock.dispose();
    maximumStock.dispose();
    orderUnit.dispose();
    additionalOrderUnits.dispose();
    orderUnitFactor.dispose();
    contactName.dispose();
    phone.dispose();
    location.dispose();
    for (final controllers in productSupplierPrices.values) {
      for (final controller in controllers) {
        controller.dispose();
      }
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    backgroundColor: widget.section == CatalogSection.products
        ? Theme.of(context).brightness == Brightness.dark
              ? const Color(0xff20384f)
              : const Color(0xffe8f3fc)
        : null,
    contentPadding: const EdgeInsets.all(16),
    scrollable: true,
    title: Text(
      t(switch (widget.section) {
        CatalogSection.suppliers =>
          widget.existing == null ? 'newSupplier' : 'editCatalog',
        CatalogSection.products =>
          widget.existing == null ? 'newProduct' : 'editCatalog',
        CatalogSection.warehouses =>
          widget.existing == null ? 'newWarehouse' : 'editCatalog',
      }),
    ),
    content: SizedBox(
      width: 500,
      child: Form(
        key: form,
        child: Column(mainAxisSize: MainAxisSize.min, children: fields()),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(t('cancel')),
      ),
      FilledButton(onPressed: submit, child: Text(t('save'))),
    ],
  );

  List<Widget> fields() {
    final catalog = widget.store.supplyCatalog(Role.development);
    switch (widget.section) {
      case CatalogSection.suppliers:
        return [
          text(name, 'catalogName', 100),
          text(contactName, 'supplierContactName', 70, allowEmpty: true),
          text(
            phone,
            'supplierPhone',
            32,
            keyboard: TextInputType.phone,
            allowEmpty: true,
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(t('supplierSchedules')),
          ),
          if (widget.branches.isEmpty) Text(t('noBranches')),
          for (final branch in widget.branches)
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text(branch.name),
              subtitle: Text(_branchScheduleSummary(branch.id)),
              children: [
                _daySelector(branch.id, days, 'orderDays'),
                const SizedBox(height: 16),
                _daySelector(branch.id, deliveryDays, 'deliveryDays'),
                const SizedBox(height: 16),
                Padding(
                  padding: const EdgeInsets.only(bottom: 28),
                  child: TextFormField(
                    key: ValueKey('supplier-note-${branch.id}'),
                    initialValue: notes[branch.id] ?? '',
                    maxLength: 500,
                    minLines: 2,
                    maxLines: 3,
                    decoration: InputDecoration(
                      labelText: t('supplierNote'),
                      counterText: '',
                    ),
                    onChanged: (value) => notes[branch.id] = value,
                  ),
                ),
              ],
            ),
        ];
      case CatalogSection.products:
        return [
          text(commonName, 'commonProductName', 100, allowEmpty: true),
          _productSupplierSelector(catalog),
          if (productSupplierIds.length > 1) Text(t('sharedLegacy')),
          text(
            name,
            productSupplierIds.isEmpty ? 'catalogName' : 'supplierProductName',
            100,
          ),
          text(manufacturer, 'productManufacturer', 100, allowEmpty: true),
          text(unit, 'catalogUnit', 24, onChanged: _productUnitChanged),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(t('stockLimitsHint')),
          ),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: text(
                  minimumStock,
                  'stockMinimum',
                  18,
                  allowEmpty: true,
                  keyboard: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: text(
                  maximumStock,
                  'stockMaximum',
                  18,
                  allowEmpty: true,
                  keyboard: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                ),
              ),
            ],
          ),
          text(
            orderUnit,
            'productOrderUnit',
            24,
            allowEmpty: true,
            onChanged: _productUnitChanged,
          ),
          if (_usesOrderUnitFactor)
            text(
              orderUnitFactor,
              'productOrderUnitFactor',
              11,
              keyboard: const TextInputType.numberWithOptions(decimal: true),
              allowEmpty: true,
              helperText: t('productOrderUnitFactorHint', {
                'unit': unit.text.trim(),
                'orderUnit': orderUnit.text.trim(),
              }),
            ),
          Padding(
            padding: const EdgeInsets.only(bottom: 28),
            child: TextFormField(
              controller: additionalOrderUnits,
              keyboardType: TextInputType.multiline,
              minLines: 2,
              maxLines: 4,
              decoration: InputDecoration(
                labelText: t('productAdditionalOrderUnits'),
                helperText: t('productAdditionalOrderUnitsHint'),
                helperMaxLines: 2,
              ),
              validator: (_) => _extraOrderUnits.any((unit) => unit.length > 24)
                  ? t('productAdditionalOrderUnitsInvalid')
                  : null,
            ),
          ),
          ..._productAnalogFields(catalog),
          _productWarehouseSelector(catalog),
        ];
      case CatalogSection.warehouses:
        return [
          text(name, 'warehouseName', 100),
          branchDrop('warehouseBranch'),
          text(location, 'warehouseLocation', 200),
        ];
    }
  }

  String _branchScheduleSummary(int branchId) {
    final orders = days[branchId]?.map((d) => t('weekday$d')).join(', ') ?? '';
    final deliveries =
        deliveryDays[branchId]?.map((d) => t('weekday$d')).join(', ') ?? '';
    final note = notes[branchId]?.trim() ?? '';
    if (orders.isEmpty && deliveries.isEmpty && note.isEmpty) {
      return t('scheduleNotSet');
    }
    return '${t('orderDays')}: ${orders.isEmpty ? '—' : orders}\n'
        '${t('deliveryDays')}: ${deliveries.isEmpty ? '—' : deliveries}'
        '${note.isEmpty ? '' : '\n${t('supplierNote')}: $note'}';
  }

  Widget _daySelector(
    int branchId,
    Map<int, Set<int>> schedule,
    String label,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Align(alignment: Alignment.centerLeft, child: Text(t(label))),
      Wrap(
        spacing: 4,
        children: [
          for (var day = 1; day <= 7; day++)
            FilterChip(
              label: Text(t('weekday$day')),
              selected: schedule[branchId]?.contains(day) ?? false,
              onSelected: (selected) => setState(() {
                final selectedDays = schedule.putIfAbsent(
                  branchId,
                  () => <int>{},
                );
                selected ? selectedDays.add(day) : selectedDays.remove(day);
              }),
            ),
        ],
      ),
    ],
  );

  Widget text(
    TextEditingController c,
    String label,
    int max, {
    TextInputType keyboard = TextInputType.text,
    bool allowEmpty = false,
    ValueChanged<String>? onChanged,
    String? helperText,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 28),
    child: TextFormField(
      controller: c,
      keyboardType: keyboard,
      maxLength: max,
      onChanged: onChanged,
      decoration: InputDecoration(
        labelText: t(label),
        helperText: helperText,
        helperMaxLines: 2,
        counterText: '',
      ),
      validator: (v) {
        final value = v?.trim() ?? '';
        if (value.isEmpty) {
          return allowEmpty ? null : t('catalogRequired');
        }
        if (label == 'supplierPhone' &&
            (!RegExp(r'^[+0-9(). -]+$').hasMatch(value) ||
                !RegExp(r'[0-9]').hasMatch(value))) {
          return t('invalidSupplierPhone');
        }
        if (label == 'catalogUnitPrice' &&
            SupplyUnitPrice.parse(value) == null) {
          return t('invalidSupplyPrice');
        }
        if (label == 'productOrderUnitFactor' &&
            (parseSupplyOrderQuantity(value) ?? 0) <= 0) {
          return t('orderInvalidQuantity');
        }
        if (label == 'stockMinimum' || label == 'stockMaximum') {
          final limit = parseSupplyStockLimit(value);
          if (limit == null) return t('stockLimitInvalid');
          final minimum = parseSupplyStockLimit(minimumStock.text);
          if (label == 'stockMaximum' && minimum != null && limit < minimum) {
            return t('stockLimitOrder');
          }
        }
        return null;
      },
    ),
  );

  Widget branchDrop(String label) => Padding(
    padding: const EdgeInsets.only(top: 12, bottom: 28),
    child: DropdownButtonFormField<int>(
      initialValue: widget.branches.any((x) => x.id == branchId)
          ? branchId
          : null,
      isExpanded: true,
      decoration: InputDecoration(labelText: t(label)),
      items: [
        for (final b in widget.branches)
          DropdownMenuItem(value: b.id, child: Text(b.name)),
      ],
      onChanged: (v) => setState(() => branchId = v),
      validator: (v) => v == null ? t('catalogRequired') : null,
    ),
  );

  Widget _productSupplierSelector(SupplyCatalog catalog) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (productSupplierIds.isEmpty && widget.family != null)
        FormField<int>(
          validator: (_) =>
              productSupplierIds.isEmpty ? t('catalogRequired') : null,
          builder: (state) => state.hasError
              ? Text(
                  state.errorText!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                )
              : const SizedBox.shrink(),
        ),
      if (productSupplierIds.isEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 28),
          child: Autocomplete<SupplySupplier>(
            displayStringForOption: (supplier) => supplier.name,
            optionsBuilder: (value) {
              final query = value.text.trim().toLowerCase();
              final used = {
                if (widget.family != null)
                  for (final item in catalog.products)
                    if (item.familyId == widget.family!.familyId)
                      ...item.supplierIds,
              };
              return catalog.suppliers
                  .where(
                    (supplier) =>
                        supplier.name.toLowerCase().contains(query) &&
                        !productSupplierIds.contains(supplier.id) &&
                        !used.contains(supplier.id),
                  )
                  .take(12);
            },
            onSelected: (supplier) {
              productSupplierSearchController?.clear();
              setState(() => productSupplierIds.add(supplier.id));
            },
            fieldViewBuilder: (context, controller, focusNode, submit) {
              productSupplierSearchController = controller;
              return TextField(
                controller: controller,
                focusNode: focusNode,
                onSubmitted: (_) => submit(),
                decoration: InputDecoration(
                  labelText: t('supplierSearchPrefix'),
                  prefixIcon: const Icon(Icons.search_rounded),
                ),
              );
            },
            optionsViewBuilder: (context, onSelected, options) =>
                _autocompleteOptions(
                  context,
                  options,
                  (supplier) => supplier.name,
                  onSelected,
                ),
          ),
        ),
      for (final supplier in catalog.suppliers)
        if (productSupplierIds.contains(supplier.id))
          _productSupplier(supplier),
      if (catalog.suppliers.isEmpty) Text(t('catalogEmpty')),
    ],
  );

  List<Widget> _productAnalogFields(SupplyCatalog catalog) {
    final groups = {
      for (final product in catalog.products)
        if (product.analogGroup.isNotEmpty)
          product.analogGroupKey: product.analogGroup,
    }.values.toList()..sort();
    return [
      const SizedBox(height: 14),
      TextFormField(
        controller: analogGroup,
        maxLength: 100,
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(
          labelText: t('analogGroup'),
          counterText: '',
          suffixIcon: groups.isEmpty
              ? null
              : PopupMenuButton<String>(
                  tooltip: t('analogExistingGroups'),
                  icon: const Icon(Icons.arrow_drop_down),
                  onSelected: (group) =>
                      setState(() => analogGroup.text = group),
                  itemBuilder: (_) => [
                    for (final group in groups)
                      PopupMenuItem(value: group, child: Text(group)),
                  ],
                ),
        ),
      ),
      if (analogGroup.text.trim().isNotEmpty) ...[
        const SizedBox(height: 12),
        TextFormField(
          controller: analogNote,
          maxLength: 180,
          decoration: InputDecoration(
            labelText: t('analogNote'),
            counterText: '',
          ),
        ),
        SwitchListTile(
          title: Text(t('analogApproved')),
          contentPadding: EdgeInsets.zero,
          value: analogApproved,
          onChanged: (value) => setState(() => analogApproved = value),
        ),
      ],
      const SizedBox(height: 12),
      TextFormField(
        controller: piecesPerPriceUnit,
        keyboardType: TextInputType.number,
        decoration: InputDecoration(labelText: t('analogPieces')),
        validator: (text) {
          if (text == null || text.trim().isEmpty) return null;
          final pieces = int.tryParse(text.trim());
          return pieces == null || pieces < 1 || pieces > 1000000
              ? t('analogPiecesInvalid')
              : null;
        },
      ),
    ];
  }

  Widget _productWarehouseSelector(SupplyCatalog catalog) {
    final branches = _productBranches;
    final productId = existingProduct?.id;
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Divider(),
          Text(
            t('productWarehousePlacement'),
            style: Theme.of(context).textTheme.titleSmall,
          ),
          if (branches.isEmpty) Text(t('productChooseWarehouseBranches')),
          for (final branch in widget.branches.where(
            (branch) => branches.contains(branch.id),
          )) ...[
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                branch.name,
                style: Theme.of(context).textTheme.labelLarge,
              ),
            ),
            if (!catalog.storageGroups.any(
              (group) => !group.isUnassigned && group.branchId == branch.id,
            ))
              Text(t('productNoAvailableWarehouse')),
            Wrap(
              spacing: 8,
              children: [
                for (final group in catalog.storageGroups.where(
                  (group) => !group.isUnassigned && group.branchId == branch.id,
                ))
                  FilterChip(
                    key: ValueKey('product-warehouse-${group.id}'),
                    label: Text(group.name),
                    selected:
                        group.productIds.contains(productId) ||
                        selectedWarehouseIds.contains(group.id),
                    onSelected: group.productIds.contains(productId)
                        ? null
                        : (selected) => setState(() {
                            if (selected) {
                              selectedWarehouseIds.add(group.id);
                            } else {
                              selectedWarehouseIds.remove(group.id);
                            }
                          }),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _editOffer(int supplierId, [SupplySupplierOffer? source]) async {
    final documents = widget.store
        .supplyCatalog(Role.development)
        .declarations
        .where(
          (doc) =>
              (doc.supplierId == null || doc.supplierId == supplierId) &&
              (doc.documentNumber.isNotEmpty || doc.internalNumber.isNotEmpty),
        );
    final result = await editSupplyOffer(
      context,
      widget.store,
      source,
      documents,
    );
    if (result == null || !mounted) return;
    setState(() {
      final offers = productOffers.putIfAbsent(supplierId, () => []);
      final index = offers.indexWhere((offer) => offer.id == result.id);
      if (index < 0) {
        offers.add(result);
      } else {
        offers[index] = result;
      }
    });
  }

  Widget _documentPicker(SupplySupplier supplier) {
    final docs = widget.store
        .supplyCatalog(Role.development)
        .declarations
        .where(
          (d) =>
              d.type == SupplyDocumentType.eaeu &&
              (d.supplierId == null || d.supplierId == supplier.id),
        )
        .toList();
    return ExpansionTile(
      title: Text(
        '${t("catalogDeclarations")} · ${docs.where((d) => selectedDocuments.contains(d.id)).length}',
      ),
      tilePadding: EdgeInsets.zero,
      children: [
        if (docs.isEmpty) Text(t('catalogEmpty')),
        for (final doc in docs)
          CheckboxListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text(supplyDocumentTitle(doc, widget.store.language)),
            subtitle: Text(doc.organization),
            value: selectedDocuments.contains(doc.id),
            onChanged: (checked) => setState(() {
              if (checked == true) {
                selectedDocuments.add(doc.id);
              } else {
                selectedDocuments.remove(doc.id);
              }
            }),
          ),
      ],
    );
  }

  Widget _scheduleEditor(SupplySupplier supplier, Set<int> branches) {
    final changes = scheduleChanges.putIfAbsent(supplier.id, () => {});
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: Text(t('supplierSchedules')),
      subtitle: Text(t('scheduleShared')),
      children: [
        for (final branch in widget.branches.where(
          (b) => branches.contains(b.id),
        ))
          Builder(
            builder: (context) {
              final value =
                  changes[branch.id] ??
                  supplier.schedules[branch.id] ??
                  const SupplySchedule();
              return ExpansionTile(
                title: Text(branch.name),
                children: [
                  for (final delivery in [false, true]) ...[
                    Text(t(delivery ? 'deliveryDays' : 'orderDays')),
                    Wrap(
                      spacing: 4,
                      children: [
                        for (var d = 1; d <= 7; d++)
                          FilterChip(
                            label: Text(t('weekday$d')),
                            selected:
                                (delivery
                                        ? value.deliveryDays
                                        : value.orderDays)
                                    .contains(d),
                            onSelected: (yes) => setState(() {
                              final set = {
                                ...(delivery
                                    ? value.deliveryDays
                                    : value.orderDays),
                              };
                              if (yes) {
                                set.add(d);
                              } else {
                                set.remove(d);
                              }
                              changes[branch.id] = SupplySchedule(
                                orderDays: delivery ? value.orderDays : set,
                                deliveryDays: delivery
                                    ? set
                                    : value.deliveryDays,
                                note: value.note,
                              );
                            }),
                          ),
                      ],
                    ),
                  ],
                ],
              );
            },
          ),
      ],
    );
  }

  Widget _productSupplier(SupplySupplier supplier) {
    final branches =
        productSupplierBranches[supplier.id] ?? _defaultSupplierBranches;
    final allBranchesSelected = branches.containsAll(_availableBranchIds);
    final colors = Theme.of(context).colorScheme;
    return Card(
      key: ValueKey('product-supplier-${supplier.id}'),
      margin: const EdgeInsets.only(bottom: 10),
      color: colors.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: colors.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text(supplier.name)),
                IconButton(
                  tooltip: t('orderAddPrice'),
                  onPressed: () => setState(
                    () =>
                        _supplierPrices(supplier.id)
                            .add(TextEditingController()),
                  ),
                  icon: const Icon(Icons.add_rounded),
                ),
                IconButton(
                  tooltip: t('remove'),
                  onPressed: () => setState(() {
                    productSupplierIds.remove(supplier.id);
                    for (final doc
                        in widget.store
                            .supplyCatalog(Role.development)
                            .declarations) {
                      if (doc.supplierId == supplier.id)
                        selectedDocuments.remove(doc.id);
                    }
                  }),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            _documentPicker(supplier),
            _scheduleEditor(supplier, branches),
            for (final (index, controller) in _supplierPrices(
              supplier.id,
            ).indexed)
              Row(
                key: ObjectKey(controller),
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: text(
                      controller,
                      'catalogUnitPrice',
                      18,
                      keyboard: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      allowEmpty: true,
                    ),
                  ),
                  if (index > 0)
                    IconButton(
                      tooltip: t('remove'),
                      onPressed: () {
                        setState(
                          () => _supplierPrices(supplier.id).remove(controller),
                        );
                        WidgetsBinding.instance.addPostFrameCallback(
                          (_) => controller.dispose(),
                        );
                      },
                      icon: const Icon(Icons.remove_circle_outline_rounded),
                    ),
                ],
              ),
            for (final offer
                in productOffers[supplier.id] ?? const <SupplySupplierOffer>[])
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(offer.label),
                subtitle: Text(
                  '${offer.price?.format() ?? '—'} ₸${offer.approxWeightMilli == null ? '' : ' · ~${offer.approxWeightMilli! / 1000} кг'}',
                ),
                onTap: () => _editOffer(supplier.id, offer),
                trailing: IconButton(
                  tooltip: t('remove'),
                  icon: const Icon(Icons.close),
                  onPressed: () =>
                      setState(() => productOffers[supplier.id]!.remove(offer)),
                ),
              ),
            TextButton.icon(
              onPressed: () => _editOffer(supplier.id),
              icon: const Icon(Icons.add),
              label: Text(t('supplyOffer')),
            ),
            if (widget.branches.isNotEmpty) ...[
              Text(t('productSupplierBranches')),
              TextButton(
                key: ValueKey('toggle-supplier-branches-${supplier.id}'),
                onPressed: () => setState(() {
                  productSupplierBranches[supplier.id] = allBranchesSelected
                      ? <int>{}
                      : _availableBranchIds.toSet();
                }),
                child: Text(
                  t(
                    allBranchesSelected
                        ? 'productClearSupplierBranches'
                        : 'productSelectAllSupplierBranches',
                  ),
                ),
              ),
              Wrap(
                spacing: 6,
                children: [
                  for (final branch in widget.branches)
                    FilterChip(
                      label: Text(branch.name),
                      selected: branches.contains(branch.id),
                      onSelected: (selected) => setState(() {
                        final assigned = productSupplierBranches.putIfAbsent(
                          supplier.id,
                          _defaultSupplierBranches.toSet,
                        );
                        if (selected) {
                          assigned.add(branch.id);
                        } else {
                          assigned.remove(branch.id);
                        }
                      }),
                    ),
                ],
              ),
            ] else
              Text(t('noBranches')),
          ],
        ),
      ),
    );
  }

  Widget _autocompleteOptions<T extends Object>(
    BuildContext context,
    Iterable<T> options,
    String Function(T) label,
    ValueChanged<T> onSelected,
  ) => Align(
    alignment: Alignment.topLeft,
    child: Material(
      elevation: 5,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 260, maxWidth: 520),
        child: ListView.builder(
          padding: EdgeInsets.zero,
          shrinkWrap: true,
          itemCount: options.length,
          itemBuilder: (context, index) {
            final option = options.elementAt(index);
            return ListTile(
              dense: true,
              title: Text(label(option)),
              onTap: () => onSelected(option),
            );
          },
        ),
      ),
    ),
  );

  void submit() {
    if (!form.currentState!.validate()) return;
    final values = <String, Object?>{};
    switch (widget.section) {
      case CatalogSection.suppliers:
        values['name'] = name.text.trim();
        values['contactName'] = contactName.text.trim();
        values['phone'] = phone.text.trim();
        values['schedules'] = {
          for (final e in days.entries)
            if (e.value.isNotEmpty ||
                (deliveryDays[e.key]?.isNotEmpty ?? false) ||
                (notes[e.key]?.trim().isNotEmpty ?? false))
              e.key: SupplySchedule(
                orderDays: e.value,
                deliveryDays: deliveryDays[e.key] ?? const <int>{},
                note: notes[e.key]?.trim() ?? '',
              ),
        };
        values['pendingSchedules'] =
            existingSupplier?.pendingSchedules ?? <String, SupplySchedule>{};
      case CatalogSection.products:
        final branches = _productBranches;
        final prices = <int, List<SupplyUnitPrice>>{};
        for (final id in productSupplierIds) {
          final unique = <int, SupplyUnitPrice>{};
          for (final field in _supplierPrices(id)) {
            if (SupplyUnitPrice.parse(field.text) case final price?) {
              unique[price.tenThousandths] = price;
            }
          }
          if (unique.isNotEmpty) prices[id] = unique.values.toList();
        }
        values.addAll({
          'commonName': commonName.text.trim(),
          'declarationIds': selectedDocuments,
          'scheduleChanges': <int, Map<int, SupplySchedule>>{
            for (final id in productSupplierIds)
              if (scheduleChanges.containsKey(id)) id: scheduleChanges[id]!,
          },
          'name': name.text.trim(),
          'unit': unit.text.trim(),
          'manufacturer': manufacturer.text.trim(),
          'analog': (
            group: analogGroup.text.trim(),
            note: analogGroup.text.trim().isEmpty ? '' : analogNote.text.trim(),
            approved: analogGroup.text.trim().isNotEmpty && analogApproved,
            pieces: int.tryParse(piecesPerPriceUnit.text.trim()),
          ),
          'orderUnit': orderUnit.text.trim(),
          'additionalOrderUnits': _extraOrderUnits,
          'stockLimits': (
            minimum: parseSupplyStockLimit(minimumStock.text),
            maximum: parseSupplyStockLimit(maximumStock.text),
          ),
          'unitsPerOrderMilli': _usesOrderUnitFactor
              ? parseSupplyOrderQuantity(orderUnitFactor.text)
              : null,
          'supplierPrices': {
            for (final entry in prices.entries) entry.key: entry.value.first,
          },
          'supplierAdditionalPrices': {
            for (final entry in prices.entries)
              entry.key: entry.value.skip(1).toList(),
          },
          'supplierBranchIds': _supplierBranches,
          'supplierOffers': {
            for (final id in productSupplierIds)
              id: productOffers[id] ?? <SupplySupplierOffer>[],
          },
          'sourceId': existingProduct?.sourceId,
          'supplierIds': {...productSupplierIds},
          'branchIds': branches,
          'warehouseIds': {
            for (final group
                in widget.store.supplyCatalog(Role.development).storageGroups)
              if (!group.isUnassigned &&
                  branches.contains(group.branchId) &&
                  selectedWarehouseIds.contains(group.id))
                group.id,
          },
        });
      case CatalogSection.warehouses:
        values.addAll({
          'name': name.text.trim(),
          'branchId': branchId,
          'location': location.text.trim(),
        });
    }
    Navigator.pop(context, _CatalogDraft(values));
  }
}

class SupplyBranchDraft {
  const SupplyBranchDraft(
    this.name,
    this.address,
    this.city,
    this.contact,
    this.phone,
    this.role,
    this.chat,
  );
  final String name, address, city, contact, phone;
  final Role role;
  final int? chat;
}

class SupplyBranchEditor extends StatefulWidget {
  const SupplyBranchEditor({required this.store, this.branch, super.key});
  final OptimaStore store;
  final SupplyBranch? branch;
  @override
  State<SupplyBranchEditor> createState() => _SupplyBranchEditorState();
}

class _SupplyBranchEditorState extends State<SupplyBranchEditor> {
  final form = GlobalKey<FormState>();
  late final name = TextEditingController(text: widget.branch?.name);
  late final address = TextEditingController(text: widget.branch?.address);
  late final city = TextEditingController(text: widget.branch?.city);
  late final contact = TextEditingController(text: widget.branch?.contact);
  late final phone = TextEditingController(text: widget.branch?.phone);
  late Role supplier = widget.branch?.role ?? supplyRoles.first;
  late int? chat = widget.branch?.chatId;
  String t(String key) => translate(widget.store.language, key);

  @override
  void dispose() {
    name.dispose();
    address.dispose();
    city.dispose();
    contact.dispose();
    phone.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final chats = widget.store.supplyChats(Role.development, supplier);
    return AlertDialog(
      contentPadding: const EdgeInsets.all(16),
      scrollable: true,
      title: Text(t(widget.branch == null ? 'newBranch' : 'editBranch')),
      content: SizedBox(
        width: 500,
        child: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final item in [
                ('branchName', name, 50),
                ('branchAddress', address, 160),
                ('branchCity', city, 70),
                ('branchContact', contact, 70),
                ('branchPhone', phone, 32),
              ])
                Padding(
                  padding: const EdgeInsets.only(bottom: 28),
                  child: TextFormField(
                    controller: item.$2,
                    maxLength: item.$3,
                    keyboardType: item.$1 == 'branchPhone'
                        ? TextInputType.phone
                        : TextInputType.text,
                    decoration: InputDecoration(
                      labelText: t(item.$1),
                      counterText: '',
                    ),
                    validator: (v) {
                      final value = v?.trim() ?? '';
                      if (value.isEmpty) return t('branchRequired');
                      if (item.$1 == 'branchPhone' &&
                          (!RegExp(r'^[+0-9(). -]+$').hasMatch(value) ||
                              !RegExp(r'[0-9]').hasMatch(value))) {
                        return t('branchInvalidPhone');
                      }
                      return null;
                    },
                  ),
                ),
              DropdownButtonFormField<Role>(
                initialValue: supplier,
                isExpanded: true,
                decoration: InputDecoration(labelText: t('branchSupplier')),
                items: [
                  for (final role in supplyRoles)
                    DropdownMenuItem(
                      value: role,
                      child: Text(
                        roleTitle(widget.store, role, short: true),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (v) => setState(() {
                  if (v != null) {
                    supplier = v;
                    chat = null;
                  }
                }),
              ),
              const SizedBox(height: 24),
              DropdownButtonFormField<int?>(
                initialValue: chats.any((x) => x.id == chat) ? chat : null,
                isExpanded: true,
                decoration: InputDecoration(labelText: t('branchChat')),
                items: [
                  DropdownMenuItem<int?>(
                    value: null,
                    child: Text(t('createBranchChat')),
                  ),
                  for (final room in chats)
                    DropdownMenuItem(value: room.id, child: Text(room.name)),
                ],
                onChanged: (v) => setState(() => chat = v),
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
          onPressed: () {
            if (form.currentState!.validate())
              Navigator.pop(
                context,
                SupplyBranchDraft(
                  name.text.trim(),
                  address.text.trim(),
                  city.text.trim(),
                  contact.text.trim(),
                  phone.text.trim(),
                  supplier,
                  chat,
                ),
              );
          },
          child: Text(t('save')),
        ),
      ],
    );
  }
}
