import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'appearance.dart';
import 'model.dart';
import 'platform.dart';
import 'strings.dart';

String formatSupplyDateTime(BuildContext context, DateTime date) {
  final locale = MaterialLocalizations.of(context);
  final local = date.toLocal();
  final time = locale.formatTimeOfDay(
    TimeOfDay.fromDateTime(local),
    alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
  );
  return '${locale.formatCompactDate(local)} · $time';
}

Future<void> editStorageQuantity(
  BuildContext context,
  OptimaStore store,
  Role actor,
  SupplyStorageGroup group,
  SupplyProduct product,
) async {
  final stock =
      group.stock[product.id] ??
      SupplyStorageStock(
        quantity: null,
        unit: product.unit.isEmpty ? 'шт' : product.unit,
      );
  final draft = await showDialog<_StorageStockDraft>(
    context: context,
    builder: (_) => _StorageStockDialog(
      product: product,
      group: group,
      stock: stock,
      language: store.language,
    ),
  );
  if (draft == null || !context.mounted) return;
  await store.saveSupplyStorageStock(
    actor,
    groupId: group.id,
    productId: product.id,
    quantity: draft.quantity,
    unit: draft.unit,
  );
}

class _StorageStockDraft {
  const _StorageStockDraft(this.quantity, this.unit);
  final num? quantity;
  final String unit;
}

class _StorageStockDialog extends StatefulWidget {
  const _StorageStockDialog({
    required this.product,
    required this.group,
    required this.stock,
    required this.language,
  });

  final SupplyProduct product;
  final SupplyStorageGroup group;
  final SupplyStorageStock stock;
  final String language;

  @override
  State<_StorageStockDialog> createState() => _StorageStockDialogState();
}

class _StorageStockDialogState extends State<_StorageStockDialog> {
  final form = GlobalKey<FormState>();
  late final quantity = TextEditingController(
    text: widget.stock.quantity == null
        ? ''
        : widget.stock.quantity.toString().replaceAll('.', ','),
  );
  late final unit = TextEditingController(text: widget.stock.unit);

  String t(String key) => translate(widget.language, key);

  @override
  void dispose() {
    quantity.dispose();
    unit.dispose();
    super.dispose();
  }

  void submit() {
    if (!form.currentState!.validate()) return;
    final raw = quantity.text.trim();
    final parsed = raw.isEmpty ? null : num.parse(raw.replaceAll(',', '.'));
    Navigator.pop(context, _StorageStockDraft(parsed, unit.text.trim()));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    contentPadding: const EdgeInsets.all(22),
    title: Text('${widget.product.name} · ${widget.group.name}'),
    scrollable: true,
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
                controller: quantity,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: t('stockQuantity'),
                  helperText: t('stockNotCounted'),
                ),
                validator: (value) {
                  final raw = value?.trim() ?? '';
                  if (raw.isEmpty) return null;
                  final parsed = num.tryParse(raw.replaceAll(',', '.'));
                  if (parsed == null ||
                      !parsed.isFinite ||
                      parsed < 0 ||
                      parsed > 1e12) {
                    return t('invalidStockQuantity');
                  }
                  return null;
                },
              ),
            ),
            TextFormField(
              controller: unit,
              maxLength: 24,
              decoration: InputDecoration(
                labelText: t('catalogUnit'),
                counterText: '',
              ),
              validator: (value) => value?.trim().isNotEmpty == true
                  ? null
                  : t('catalogRequired'),
            ),
            const SizedBox(height: 10),
            Text(
              widget.stock.updatedAt == null
                  ? t('stockDateOnSave')
                  : '${t('stockUpdatedAt')}: ${formatSupplyDateTime(context, widget.stock.updatedAt!)}',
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
      FilledButton(onPressed: submit, child: Text(t('save'))),
    ],
  );
}

class SupplyOrdersPage extends StatefulWidget {
  const SupplyOrdersPage({
    required this.store,
    required this.device,
    required this.branches,
    this.actor = Role.development,
    this.tabIndex,
    super.key,
  });

  final OptimaStore store;
  final OptimaPlatform device;
  final List<SupplyBranch> branches;
  final Role actor;
  final int? tabIndex;

  @override
  State<SupplyOrdersPage> createState() => _SupplyOrdersPageState();
}

enum _OrderView { compose, expected, history }

enum _OrderAction { copy, whatsApp, receive, edit }

typedef _DraftKey = ({int branchId, int supplierId});
typedef _StockMap = Map<int, Map<String, num>>;
typedef _BranchStock = ({
  _StockMap totals,
  Map<int, List<SupplyStorageGroup>> locations,
});
typedef _AnalogOffer = ({SupplyProduct product, SupplySupplier supplier});

class _OrderEntry {
  String quantity = '';
  String? orderUnit;
  int? selectedPrice;
  String? offerId;

  int? get count => parseSupplyOrderQuantity(quantity);

  SupplyOrderInput input(int productId, int quantityMilli) => SupplyOrderInput(
    productId: productId,
    quantityMilli: quantityMilli,
    orderUnit: orderUnit,
    priceTenThousandths: selectedPrice,
    offerId: offerId?.isNotEmpty == true ? offerId : null,
  );
}

class _OrderFilters {
  final search = TextEditingController();
  int branchId = 0;
  int orderDay = 0;
  int deliveryDay = 0;

  String get query => search.text.trim().toLowerCase();

  bool matchesDays(Iterable<int> orderDays, Iterable<int> deliveryDays) =>
      (orderDay == 0 || orderDays.contains(orderDay)) &&
      (deliveryDay == 0 || deliveryDays.contains(deliveryDay));
}

class _SupplyOrdersPageState extends State<SupplyOrdersPage>
    with AutomaticKeepAliveClientMixin {
  final _filtersByView = {
    for (final view in _OrderView.values) view: _OrderFilters(),
  };
  final Map<_DraftKey, Map<int, _OrderEntry>> _drafts = {};
  _OrderView _view = _OrderView.compose;
  bool _busy = false;
  TabController? _tabs;
  bool _tabWasActive = false;
  Timer? _dayRollover;

  @override
  bool get wantKeepAlive => true;

  OptimaStore get _store => widget.store;
  Role get _actor => widget.actor;
  bool get _showPrices => _actor == Role.development;
  SupplyCatalog get _catalog => _store.supplyOrderCatalog(_actor);
  ColorScheme get _colors => Theme.of(context).colorScheme;
  String t(String key, [Map<String, Object> fields = const {}]) =>
      translate(_store.language, key, fields);
  String _date(DateTime date) =>
      MaterialLocalizations.of(context).formatCompactDate(date);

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
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tabs = widget.tabIndex == null
        ? null
        : DefaultTabController.maybeOf(context);
    if (_tabs == tabs) return;
    _tabs?.removeListener(_refreshOnTab);
    _tabs = tabs;
    _tabWasActive = tabs != null && tabs.index == widget.tabIndex;
    _tabs?.addListener(_refreshOnTab);
  }

  void _refreshOnTab() {
    final active = _tabs?.index == widget.tabIndex;
    final becameActive = active && !_tabWasActive;
    _tabWasActive = active;
    if (becameActive && mounted) setState(() {});
  }

  @override
  void dispose() {
    _dayRollover?.cancel();
    _tabs?.removeListener(_refreshOnTab);
    for (final filters in _filtersByView.values) {
      filters.search.dispose();
    }
    super.dispose();
  }

  void _toast(String key) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(t(key))));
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

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final layout = OptimaLayout.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: layout.supplyInsets(bottom: 4),
          child: Row(
            children: [
              for (final (view, label) in const [
                (_OrderView.compose, 'orderCompose'),
                (_OrderView.expected, 'orderExpected'),
                (_OrderView.history, 'orderHistory'),
              ])
                Padding(
                  padding: EdgeInsets.only(right: layout.supplySpacing),
                  child: ChoiceChip(
                    showCheckmark: false,
                    label: Text(t(label)),
                    selected: _view == view,
                    onSelected: _busy
                        ? null
                        : (_) => setState(() => _view = view),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: _view == _OrderView.compose ? _compose() : _savedOrders(),
        ),
      ],
    );
  }

  Widget _compose() {
    final layout = OptimaLayout.of(context);
    final catalog = _catalog;
    final filters = _filtersByView[_OrderView.compose]!;
    final branchFilter = widget.branches
        .where((branch) => branch.id == filters.branchId)
        .firstOrNull;
    final productsBySupplier = <int, List<SupplyProduct>>{};
    for (final product in catalog.products) {
      for (final supplierId in product.supplierIds) {
        (productsBySupplier[supplierId] ??= []).add(product);
      }
    }
    final visibleBranches = branchFilter == null
        ? widget.branches
        : [branchFilter];
    final query = filters.query;
    final anyDay = filters.orderDay == 0 && filters.deliveryDay == 0;
    final suppliers =
        <({SupplySupplier supplier, List<SupplyBranch> branches})>[];
    for (final supplier in catalog.suppliers) {
      if (!supplier.name.toLowerCase().contains(query)) continue;
      final products = productsBySupplier[supplier.id] ?? const [];
      if (products.length > 1) supplier.sortOrderProducts(products);
      final branches = visibleBranches.where((branch) {
        if (!supplySupplierServesBranch(supplier, branch.id)) return false;
        if (!products.any(
          (product) => supplyProductCanOrder(product, supplier.id, branch.id),
        )) {
          return false;
        }
        final schedule = supplier.schedules[branch.id];
        if (schedule == null) return anyDay;
        return filters.matchesDays(schedule.orderDays, schedule.deliveryDays);
      }).toList();
      if (branches.isNotEmpty ||
          (products.isEmpty && branchFilter == null && anyDay)) {
        suppliers.add((supplier: supplier, branches: branches));
      }
    }
    final submitted = _store.supplyOrdersSubmittedOn(_actor, DateTime.now());
    return CustomScrollView(
      key: const PageStorageKey('supply-order-composer'),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        SliverPadding(
          padding: layout.supplyInsets(bottom: 10),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _filterControls({
                  for (final branch in widget.branches) branch.id: branch.name,
                }),
                SizedBox(height: layout.supplyFilterGap),
                if (widget.branches.isEmpty)
                  _hint(t(_showPrices ? 'noBranches' : 'orderNoAssignedBranch'))
                else if (suppliers.isEmpty)
                  _hint(t('orderNoSuppliers')),
              ],
            ),
          ),
        ),
        if (widget.branches.isNotEmpty && suppliers.isNotEmpty)
          SliverPadding(
            padding: layout.supplyInsets(top: 0, bottom: 32),
            sliver: SliverList.builder(
              itemCount: suppliers.length,
              itemBuilder: (context, index) {
                final match = suppliers[index];
                return _supplierCard(
                  match.supplier,
                  match.branches,
                  productsBySupplier[match.supplier.id] ?? const [],
                  submitted,
                );
              },
            ),
          ),
      ],
    );
  }

  Widget _supplierCard(
    SupplySupplier supplier,
    List<SupplyBranch> branches,
    List<SupplyProduct> products,
    Set<_DraftKey> submitted,
  ) {
    final layout = OptimaLayout.of(context);
    bool isSubmitted(SupplyBranch branch) =>
        submitted.contains((branchId: branch.id, supplierId: supplier.id));
    final submittedCount = branches.where(isSubmitted).length;
    final canEditOrder = _actor == Role.development;
    return Card(
      key: ValueKey('order-supplier-card-${supplier.id}'),
      margin: EdgeInsets.only(bottom: layout.supplySpacing),
      elevation: 0,
      color: _colors.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: _colors.outlineVariant),
      ),
      child: ListTile(
        key: PageStorageKey('order-supplier-tile-${supplier.id}'),
        dense: true,
        minTileHeight: layout.supplyTileHeight,
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: _busy
            ? null
            : () => _openSupplierOrder(supplier, branches, products, submitted),
        title: Text(
          supplier.name,
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        subtitle: branches.isEmpty && !canEditOrder
            ? null
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (branches.isNotEmpty) ...[
                    Text(
                      branches.map((branch) => branch.name).join(' · '),
                      maxLines: 2,
                    ),
                    if (branches.length == 1)
                      _orderStatus(submittedCount == 1)
                    else
                      _orderStatus(
                        submittedCount > 0,
                        label: t('ordersSubmittedTodaySummary', {
                          'count': submittedCount,
                          'total': branches.length,
                        }),
                      ),
                  ],
                  if (canEditOrder)
                    OutlinedButton.icon(
                      key: ValueKey('order-product-sort-${supplier.id}'),
                      onPressed: _busy
                          ? null
                          : () => _editProductOrder(supplier, products),
                      icon: const Icon(Icons.drag_handle_rounded, size: 18),
                      label: Text(t('orderProductSequence')),
                    ),
                ],
              ),
      ),
    );
  }

  Widget _orderStatus(bool submitted, {String? label}) {
    final color = submitted ? _colors.primary : _colors.onSurfaceVariant;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          submitted
              ? Icons.check_circle_rounded
              : Icons.radio_button_unchecked_rounded,
          color: color,
          size: 14,
        ),
        const SizedBox(width: 5),
        Flexible(
          child: Text(
            label ??
                t(submitted ? 'orderSubmittedToday' : 'orderNotSubmittedToday'),
            style: Theme.of(context).textTheme.labelSmall
                ?.copyWith(color: color),
          ),
        ),
      ],
    );
  }

  Future<void> _editProductOrder(
    SupplySupplier supplier,
    List<SupplyProduct> products,
  ) async {
    if (products.length < 2) {
      _toast('orderProductSequenceMinimum');
      return;
    }
    FocusScope.of(context).unfocus();
    final ordered = products.toList();
    final result = await showDialog<List<int>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(t('orderProductSequence')),
          content: SizedBox(
            width: 460,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.55,
              ),
              child: ReorderableListView.builder(
                key: ValueKey('supplier-order-list-${supplier.id}'),
                shrinkWrap: true,
                buildDefaultDragHandles: false,
                itemCount: ordered.length,
                onReorderItem: (oldIndex, newIndex) => setDialogState(() {
                  final product = ordered.removeAt(oldIndex);
                  ordered.insert(newIndex, product);
                }),
                itemBuilder: (context, index) {
                  final product = ordered[index];
                  return ListTile(
                    key: ValueKey('supplier-order-product-${product.id}'),
                    title: Text(product.name),
                    trailing: ReorderableDragStartListener(
                      key: ValueKey('supplier-order-drag-${product.id}'),
                      index: index,
                      child: Tooltip(
                        message: t('storageMoveProduct'),
                        child: const SizedBox.square(
                          dimension: 44,
                          child: Icon(Icons.drag_handle_rounded),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(t('cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(
                dialogContext,
                ordered.map((item) => item.id).toList(),
              ),
              child: Text(t('save')),
            ),
          ],
        ),
      ),
    );
    if (result == null || !mounted) return;
    await _run(
      () => _store.reorderSupplyOrderProducts(_actor, supplier.id, result),
    );
  }

  Future<void> _openSupplierOrder(
    SupplySupplier supplier,
    List<SupplyBranch> branches,
    List<SupplyProduct> supplierProducts,
    Set<_DraftKey> submitted, {
    SupplyProduct? initialProduct,
  }) async {
    FocusScope.of(context).unfocus();
    var branch = branches.firstOrNull;
    var query = initialProduct?.name.toLowerCase() ?? '';
    var submitting = false;
    final stockByBranch = <int, _BranchStock>{};
    final target =
        await showDialog<({_AnalogOffer offer, SupplyBranch branch})>(
          context: context,
          builder: (dialogContext) => StatefulBuilder(
            builder: (context, update) {
              final current = branch;
              return PopScope(
                canPop: !submitting,
                child: Dialog(
                  insetPadding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 10,
                  ),
                  constraints: const BoxConstraints(maxWidth: 680),
                  child: SizedBox(
                    width: 680,
                    height: 680,
                    child: Column(
                      children: [
                        ListTile(
                          title: Text(
                            supplier.name,
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          subtitle: current == null
                              ? null
                              : Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(current.name),
                                    _orderStatus(
                                      submitted.contains((
                                        branchId: current.id,
                                        supplierId: supplier.id,
                                      )),
                                    ),
                                  ],
                                ),
                          trailing: IconButton(
                            tooltip: t('close'),
                            onPressed: submitting
                                ? null
                                : () => Navigator.pop(dialogContext),
                            icon: const Icon(Icons.close_rounded),
                          ),
                        ),
                        Expanded(
                          child: CustomScrollView(
                            key: const ValueKey('supplier-order-form'),
                            keyboardDismissBehavior:
                                ScrollViewKeyboardDismissBehavior.onDrag,
                            slivers: [
                              SliverPadding(
                                padding: const EdgeInsets.fromLTRB(
                                  12,
                                  4,
                                  12,
                                  8,
                                ),
                                sliver: SliverToBoxAdapter(
                                  child: Column(
                                    children: [
                                      if (branches.length > 1) ...[
                                        DropdownButtonFormField<int>(
                                          key: const ValueKey(
                                            'order-dialog-branch',
                                          ),
                                          initialValue: current?.id,
                                          isExpanded: true,
                                          decoration: InputDecoration(
                                            labelText: t('filterByBranch'),
                                          ),
                                          items: [
                                            for (final option in branches)
                                              DropdownMenuItem(
                                                value: option.id,
                                                child: Text(option.name),
                                              ),
                                          ],
                                          onChanged: submitting
                                              ? null
                                              : (id) => update(() {
                                                  branch = branches.firstWhere(
                                                    (option) => option.id == id,
                                                  );
                                                }),
                                        ),
                                        const SizedBox(height: 14),
                                      ],
                                      if (current == null)
                                        _hint(t('orderSupplierNoBranches'))
                                      else
                                        TextFormField(
                                          key: const ValueKey(
                                            'supplier-order-product-search',
                                          ),
                                          enabled: !submitting,
                                          initialValue: initialProduct?.name,
                                          onChanged: (value) => update(
                                            () => query = value
                                                .trim()
                                                .toLowerCase(),
                                          ),
                                          decoration: InputDecoration(
                                            labelText: t('filterByProduct'),
                                            prefixIcon: const Icon(
                                              Icons.search_rounded,
                                              size: 20,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                              if (current != null)
                                ..._branchOrder(
                                  context,
                                  supplier,
                                  current,
                                  supplierProducts,
                                  stockByBranch,
                                  query: query,
                                  update: update,
                                  submitting: submitting,
                                  openAnalog: (offer) => Navigator.pop(
                                    dialogContext,
                                    (offer: offer, branch: current),
                                  ),
                                  submit: (products, draft) async {
                                    if (submitting) return;
                                    FocusScope.of(context).unfocus();
                                    update(() => submitting = true);
                                    try {
                                      if (await _preview(
                                            current,
                                            supplier,
                                            products,
                                            draft,
                                          ) &&
                                          dialogContext.mounted) {
                                        Navigator.pop(dialogContext);
                                      }
                                    } finally {
                                      if (context.mounted)
                                        update(() => submitting = false);
                                    }
                                  },
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        );
    if (target == null || !mounted) return;
    final next = target.offer.supplier;
    final products = _catalog.products
        .where((p) => p.supplierIds.contains(next.id))
        .toList();
    next.sortOrderProducts(products);
    await _openSupplierOrder(
      next,
      [target.branch],
      products,
      submitted,
      initialProduct: target.offer.product,
    );
  }

  List<Widget> _branchOrder(
    BuildContext orderContext,
    SupplySupplier supplier,
    SupplyBranch branch,
    List<SupplyProduct> supplierProducts,
    Map<int, _BranchStock> stockByBranch, {
    required String query,
    required StateSetter update,
    required bool submitting,
    required ValueChanged<_AnalogOffer> openAnalog,
    required Future<void> Function(List<SupplyProduct>, Map<int, _OrderEntry>)
    submit,
  }) {
    final key = (branchId: branch.id, supplierId: supplier.id);
    final draft = _drafts.putIfAbsent(key, () => {});
    final products = supplierProducts
        .where(
          (product) => supplyProductCanOrder(product, supplier.id, branch.id),
        )
        .toList();
    for (final product in products) {
      final entry = draft[product.id];
      if (entry != null) {
        final offers = product.offersForSupplier(supplier.id);
        if (entry.offerId != '' &&
            !offers.any((offer) => offer.id == entry.offerId)) {
          entry.offerId = offers.firstOrNull?.id;
        }
      }
      if (entry?.orderUnit case final selected?) {
        if (!supplyOrderUnits(product).contains(selected))
          entry!.orderUnit = null;
      }
      if (entry?.selectedPrice case final price?) {
        if (!product
            .pricesForSupplier(supplier.id)
            .any((option) => option.tenThousandths == price))
          entry!.selectedPrice = null;
      }
    }
    final visible = products
        .where((product) => product.name.toLowerCase().contains(query))
        .toList();
    final analogs = <String, List<_AnalogOffer>>{};
    final groups = visible
        .where((p) => p.analogGroup.isNotEmpty)
        .map((p) => p.analogGroupKey)
        .toSet();
    if (groups.isNotEmpty) {
      final catalog = _catalog;
      final suppliers = {
        for (final s in catalog.suppliers)
          if (supplySupplierServesBranch(s, branch.id)) s.id: s,
      };
      for (final product in catalog.products) {
        if (!groups.contains(product.analogGroupKey)) continue;
        for (final id in product.supplierIds) {
          final supplier = suppliers[id];
          if (supplier != null &&
              supplyProductCanOrder(product, id, branch.id)) {
            analogs.putIfAbsent(product.analogGroupKey, () => []).add((
              product: product,
              supplier: supplier,
            ));
          }
        }
      }
    }
    final days = supplier.schedules[branch.id]?.deliveryDays ?? const <int>{};
    final snapshot = stockByBranch.putIfAbsent(
      branch.id,
      () => _stockOf(branch.id),
    );
    final stock = snapshot.totals;
    final totals = _draftTotals(supplier.id, products, draft);
    final stockRows = <String>[
      if (_showPrices)
        for (final product in products)
          if (stock[product.id] case final quantities?
              when quantities.isNotEmpty)
            '${product.name} — ${_formatStock(quantities)}',
    ];
    return [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
        sliver: SliverToBoxAdapter(
          child: Text(
            t(
              days.isEmpty
                  ? 'orderExpectedWithoutSchedule'
                  : 'orderExpectedDate',
              {'date': _date(nextSupplyDelivery(DateTime.now(), days))},
            ),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      ),
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        sliver: visible.isEmpty
            ? SliverToBoxAdapter(
                child: _hint(
                  t(
                    products.isEmpty
                        ? 'orderSupplierNoProducts'
                        : 'orderNoMatchingProducts',
                  ),
                ),
              )
            : SliverList.builder(
                itemCount: visible.length,
                itemBuilder: (context, index) {
                  final product = visible[index];
                  return _product(
                    context,
                    key,
                    product,
                    draft.putIfAbsent(
                      product.id,
                      () => _OrderEntry()
                        ..offerId = product
                            .offersForSupplier(supplier.id)
                            .firstOrNull
                            ?.id,
                    ),
                    stock[product.id] ?? const {},
                    locations: snapshot.locations[product.id] ?? const [],
                    refreshStock: () {
                      stockByBranch.remove(branch.id);
                      if (mounted && orderContext.mounted) update(() {});
                    },
                    editStock: () async {
                      await _run(
                        () => _editOrderStock(orderContext, branch.id, product),
                      );
                      if (mounted && orderContext.mounted) {
                        update(() => stockByBranch.remove(branch.id));
                      }
                    },
                    update: update,
                    enabled: !submitting,
                    analogs:
                        (analogs[product.analogGroupKey] ??
                                const <_AnalogOffer>[])
                            .where((offer) => offer.product.id != product.id)
                            .toList(),
                    openAnalog: openAnalog,
                  );
                },
              ),
      ),
      if (products.isNotEmpty)
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          sliver: SliverToBoxAdapter(
            child: _amountBar(
              totals,
              () => submit(products, draft),
              submitting: submitting,
              copyStock: stockRows.isEmpty
                  ? null
                  : () => _copyOrderRows(
                      ['${t('catalogStock')} · ${branch.name}', ...stockRows],
                      'orderStockCopied',
                      editTitle: 'orderCopyStock',
                    ),
              copyProductList: () => _copyOrderRows([
                for (final product in products)
                  '${product.name} — ${supplyPriceUnit(product)}',
              ], 'orderProductListCopied'),
            ),
          ),
        ),
    ];
  }

  Widget _filterControls(Map<int, String> branches) {
    final layout = OptimaLayout.of(context);
    final filters = _filtersByView[_view]!;
    final branchId = branches.containsKey(filters.branchId)
        ? filters.branchId
        : 0;
    final messageSettings = IconButton.outlined(
      tooltip: t('orderMessageSettings'),
      onPressed: _busy ? null : _openMessageSettings,
      icon: const Icon(Icons.settings_outlined, size: 20),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_showPrices) ...[
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<int>(
                  key: ValueKey('order-branch-$branchId'),
                  initialValue: branchId,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: t('filterByBranch')),
                  items: [
                    DropdownMenuItem(value: 0, child: Text(t('filterAll'))),
                    for (final entry in branches.entries)
                      DropdownMenuItem(
                        value: entry.key,
                        child: Text(
                          entry.value,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: _busy
                      ? null
                      : (value) =>
                            setState(() => filters.branchId = value ?? 0),
                ),
              ),
              const SizedBox(width: 8),
              messageSettings,
            ],
          ),
          SizedBox(height: layout.supplyFilterGap),
        ],
        Row(
          children: [
            Expanded(
              child: TextField(
                key: PageStorageKey(
                  _view == _OrderView.compose
                      ? 'order-supplier-search'
                      : 'order-search-${_view.name}',
                ),
                controller: filters.search,
                enabled: !_busy,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: t(
                    _view == _OrderView.compose
                        ? 'filterByNamePrefix'
                        : 'orderFind',
                  ),
                  prefixIcon: const Icon(Icons.search_rounded, size: 20),
                  suffixIcon: filters.search.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: t('clearFilter'),
                          onPressed: () => setState(filters.search.clear),
                          icon: const Icon(Icons.close_rounded, size: 19),
                        ),
                ),
              ),
            ),
            if (!_showPrices) ...[const SizedBox(width: 8), messageSettings],
          ],
        ),
        SizedBox(height: layout.supplyFilterGap),
        LayoutBuilder(
          builder: (context, size) {
            final width = size.maxWidth >= 270
                ? (size.maxWidth - 10) / 2
                : size.maxWidth;
            return Wrap(
              spacing: 10,
              runSpacing: 15,
              children: [
                SizedBox(
                  width: width,
                  child: _dayFilter(
                    'orderDays',
                    filters.orderDay,
                    (value) => filters.orderDay = value,
                  ),
                ),
                SizedBox(
                  width: width,
                  child: _dayFilter(
                    'deliveryDays',
                    filters.deliveryDay,
                    (value) => filters.deliveryDay = value,
                  ),
                ),
              ],
            );
          },
        ),
      ],
    );
  }

  Future<void> _openMessageSettings() async {
    final original = (
      prices: _store.includeSupplyOrderPricesInMessages,
      manufacturer: _store.includeSupplyOrderManufacturerInMessages(_actor),
    );
    var includePrices = original.prices;
    var includeManufacturer = original.manufacturer;
    final value = await showDialog<({bool prices, bool manufacturer})>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: Text(t('orderMessageSettings')),
          content: SizedBox(
            width: 430,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_showPrices)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(t('orderIncludePrices')),
                    value: includePrices,
                    onChanged: (checked) =>
                        update(() => includePrices = checked == true),
                  ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(t('orderIncludeManufacturer')),
                  value: includeManufacturer,
                  onChanged: (checked) =>
                      update(() => includeManufacturer = checked == true),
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
              onPressed: () => Navigator.pop(dialogContext, (
                prices: includePrices,
                manufacturer: includeManufacturer,
              )),
              child: Text(t('save')),
            ),
          ],
        ),
      ),
    );
    if (!mounted || value == null || value == original) return;
    await _run(
      () => _store.setSupplyOrderMessageOptions(
        _actor,
        includeManufacturer: value.manufacturer,
        includePrices: _showPrices ? value.prices : null,
      ),
    );
  }

  Widget _dayFilter(String label, int current, ValueChanged<int> update) =>
      DropdownButtonFormField<int>(
        key: ValueKey('order-filter-$label'),
        initialValue: current,
        isExpanded: true,
        decoration: InputDecoration(labelText: t(label)),
        items: [
          DropdownMenuItem(value: 0, child: Text(t('filterAll'))),
          for (var value = 1; value <= 7; value++)
            DropdownMenuItem(value: value, child: Text(t('weekday$value'))),
        ],
        onChanged: _busy ? null : (value) => setState(() => update(value ?? 0)),
      );

  Future<void> _editOrderStock(
    BuildContext dialog,
    int branchId,
    SupplyProduct product,
  ) async {
    FocusScope.of(dialog).unfocus();
    final groups = _store
        .supplyReceiptGroups(_actor, branchId, product.id)
        .toList();
    if (groups.isEmpty) {
      await showDialog<void>(
        context: dialog,
        builder: (ctx) => AlertDialog(
          title: Text(product.name),
          content: Text(t('orderReceiptWarehouse')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(t('cancel')),
            ),
          ],
        ),
      );
      return;
    }
    final group =
        groups.singleOrNull ??
        await showDialog<SupplyStorageGroup>(
          context: dialog,
          builder: (ctx) => SimpleDialog(
            title: Text(t('storageChooseBalanceTarget')),
            children: [
              for (final item in groups)
                ListTile(
                  title: Text(item.name),
                  subtitle: Text(
                    item.stock[product.id]?.quantity == null
                        ? '—'
                        : '${_number(item.stock[product.id]!.quantity!)} ${item.stock[product.id]!.unit}',
                  ),
                  onTap: () => Navigator.pop(ctx, item),
                ),
            ],
          ),
        );
    if (group == null || !dialog.mounted) return;
    await editStorageQuantity(dialog, _store, _actor, group, product);
  }

  _BranchStock _stockOf(int branchId) {
    final locations = <int, List<SupplyStorageGroup>>{};
    final result = <int, Map<String, num>>{};
    for (final group in _catalog.storageGroups) {
      if (group.branchId != branchId) continue;
      for (final id in group.productIds) {
        locations.putIfAbsent(id, () => []).add(group);
      }
      for (final entry in group.stock.entries) {
        final quantity = entry.value.quantity;
        if (quantity == null) continue;
        final amounts = result.putIfAbsent(entry.key, () => {});
        final unit = entry.value.unit;
        final sameUnit =
            amounts.keys
                .where((key) => sameSupplyOrderUnit(key, unit))
                .firstOrNull ??
            unit;
        amounts.update(
          sameUnit,
          (total) => total + quantity,
          ifAbsent: () => quantity,
        );
      }
    }
    return (totals: result, locations: locations);
  }

  Widget _hint(String text) => DecoratedBox(
    decoration: BoxDecoration(
      color: _colors.surfaceContainer,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Padding(padding: const EdgeInsets.all(11), child: Text(text)),
  );

  Widget _product(
    BuildContext dialogContext,
    _DraftKey key,
    SupplyProduct product,
    _OrderEntry entry,
    Map<String, num> quantities, {
    required List<SupplyStorageGroup> locations,
    required VoidCallback refreshStock,
    required VoidCallback editStock,
    required StateSetter update,
    required bool enabled,
    required List<_AnalogOffer> analogs,
    required ValueChanged<_AnalogOffer> openAnalog,
  }) {
    final layout = OptimaLayout.of(context);
    final inputKey = '${key.branchId}-${key.supplierId}-${product.id}';
    final units = supplyOrderUnits(product);
    final orderUnit = entry.orderUnit ?? units.first;
    final priceUnit = supplyPriceUnit(product);
    final prices = product.pricesForSupplier(key.supplierId);
    final offers = product.offersForSupplier(key.supplierId);
    final offer = offers.where((item) => item.id == entry.offerId).firstOrNull;
    final unitPrice = offer != null
        ? offer.price
        : prices
                  .where((price) => price.tenThousandths == entry.selectedPrice)
                  .firstOrNull ??
              prices.firstOrNull;
    final compare = product.supplierIds.any(
      (id) =>
          id != key.supplierId &&
          supplyProductCanOrder(product, id, key.branchId),
    );
    final count = entry.count ?? 0;
    final calculation = _showPrices && count > 0
        ? supplyOrderLineForInput(
            product,
            entry.input(product.id, count),
            supplierId: key.supplierId,
          )
        : null;
    final amount = calculation?.amountMinorUnits;
    final stock = _formatStock(quantities);
    return Card(
      key: ValueKey('supply-order-product-$inputKey'),
      margin: EdgeInsets.only(bottom: layout.supplySpacing),
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      color: _colors.surfaceContainer,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: _colors.outlineVariant),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: layout.size(10),
          vertical: layout.size(7),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Flexible(
                  child: Text(
                    product.name,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                if (compare)
                  IconButton(
                    key: ValueKey('compare-suppliers-$inputKey'),
                    tooltip: t('orderCompareSuppliers'),
                    iconSize: 19,
                    visualDensity: VisualDensity.compact,
                    onPressed: enabled
                        ? () => _compareProductSuppliers(
                            dialogContext,
                            key,
                            product,
                          )
                        : null,
                    icon: const Icon(Icons.help_outline_rounded),
                  ),
                if (analogs.isNotEmpty)
                  IconButton(
                    key: ValueKey('order-analogs-$inputKey'),
                    tooltip: t('analogOptions'),
                    iconSize: 19,
                    visualDensity: VisualDensity.compact,
                    onPressed: enabled
                        ? () async {
                            final offer = await _selectAnalog(
                              dialogContext,
                              key,
                              product,
                              entry,
                              analogs,
                            );
                            if (offer != null && dialogContext.mounted)
                              openAnalog(offer);
                          }
                        : null,
                    icon: const Icon(Icons.swap_horiz_rounded),
                  ),
              ],
            ),
            TextButton(
              key: ValueKey('order-stock-$inputKey'),
              onPressed: enabled ? editStock : null,
              style: TextButton.styleFrom(padding: EdgeInsets.zero),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.edit_outlined, size: 17),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      "${t('stockQuantity')}: ${stock.isEmpty ? '—' : stock}",
                    ),
                  ),
                ],
              ),
            ),
            if (offers.isNotEmpty)
              DropdownButtonFormField<String>(
                key: ValueKey('order-offer-$inputKey'),
                initialValue: offer?.id ?? '',
                isExpanded: true,
                decoration: InputDecoration(labelText: t('supplyOfferChoice')),
                items: [
                  DropdownMenuItem(
                    value: '',
                    child: Text(t('supplyOfferStandard')),
                  ),
                  for (final item in offers)
                    DropdownMenuItem(
                      value: item.id,
                      child: Text(item.label, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: enabled
                    ? (value) => update(() {
                        entry.offerId = value;
                        entry.selectedPrice = null;
                      })
                    : null,
              ),
            if (_showPrices && unitPrice != null)
              if (offer == null && prices.length > 1)
                ActionChip(
                  key: ValueKey('select-price-$inputKey'),
                  label: Text(
                    '${unitPrice.format(separator: _decimal)} ₸ / $priceUnit',
                  ),
                  avatar: const Icon(Icons.expand_more_rounded, size: 18),
                  tooltip: t('orderSelectPrice'),
                  onPressed: enabled
                      ? () async {
                          final price = await _choosePrice(
                            dialogContext,
                            prices,
                            unitPrice,
                            priceUnit,
                          );
                          if (price != null && dialogContext.mounted)
                            update(() => entry.selectedPrice = price);
                        }
                      : null,
                )
              else
                Text('${unitPrice.format(separator: _decimal)} ₸ / $priceUnit'),
            if (entry.quantity.trim().isNotEmpty && entry.count == null)
              Text(
                t('orderInvalidQuantity'),
                style: TextStyle(color: _colors.error),
              ),
            if (amount != null && calculation?.convertedPriceQuantity != null)
              Text(_calculatedQuantity(calculation!)),
            if (calculation?.approximateAmountMinorUnits case final estimate?)
              Text('${t('supplyOfferEstimate')} · ~${_money(estimate)}'),
            if (calculation != null)
              Text(
                amount != null
                    ? '${t('orderLineAmount')}: ${_money(amount)}'
                    : calculation.amountTooLarge
                    ? t('orderAmountTooLarge')
                    : unitPrice != null
                    ? t(
                        sameSupplyOrderUnit(orderUnit, units.first)
                            ? 'orderMissingFactor'
                            : 'orderMissingUnitConversion',
                        {'unit': priceUnit, 'orderUnit': orderUnit},
                      )
                    : t('orderMissingPrice'),
                style: TextStyle(
                  color: amount == null
                      ? _colors.onSurfaceVariant
                      : _colors.primary,
                ),
              ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 5,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (locations.isEmpty) Text(t('orderReceiptWarehouse')),
                      for (final group in locations)
                        Padding(
                          key: ValueKey('inline-stock-$inputKey-${group.id}'),
                          padding: const EdgeInsets.only(bottom: 6),
                          child: _OrderStockField(
                            label: t('stockQuantity'),
                            warehouse: group.name,
                            invalid: t('invalidStockQuantity'),
                            enabled: enabled,
                            unit:
                                group.stock[product.id]?.unit ??
                                (product.unit.isEmpty ? 'шт' : product.unit),
                            initial: group.stock[product.id]?.quantity,
                            format: _number,
                            save: (quantity, unit) async {
                              try {
                                await _store.saveSupplyStorageStock(
                                  _actor,
                                  groupId: group.id,
                                  productId: product.id,
                                  quantity: quantity,
                                  unit: unit,
                                );
                                refreshStock();
                                return true;
                              } catch (_) {
                                if (mounted) _toast('saveFailed');
                                return false;
                              }
                            },
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 4,
                  child: TextFormField(
                    key: PageStorageKey('order-quantity-$inputKey'),
                    initialValue: entry.quantity,
                    enabled: enabled,
                    textAlign: TextAlign.end,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText: t('orderInputLabel'),
                      floatingLabelBehavior: FloatingLabelBehavior.always,
                      border: const OutlineInputBorder(),
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 10,
                      ),
                    ),
                    onChanged: (value) => update(() => entry.quantity = value),
                  ),
                ),
                const SizedBox(width: 5),
                SizedBox(
                  width: layout.size(54),
                  child: units.length == 1
                      ? Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: Text(orderUnit, textAlign: TextAlign.center),
                        )
                      : Semantics(
                          label: t('productOrderUnit'),
                          child: DropdownButton<String>(
                            key: ValueKey('order-unit-$inputKey'),
                            value: orderUnit,
                            isExpanded: true,
                            menuWidth: 200,
                            items: [
                              for (final unit in units)
                                DropdownMenuItem(
                                  value: unit,
                                  child: Text(
                                    unit,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                            onChanged: enabled
                                ? (value) =>
                                      update(() => entry.orderUnit = value)
                                : null,
                          ),
                        ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<int?> _choosePrice(
    BuildContext context,
    List<SupplyUnitPrice> prices,
    SupplyUnitPrice selected,
    String unit,
  ) => showDialog<int>(
    context: context,
    builder: (context) => SimpleDialog(
      title: Text(t('orderSelectPrice')),
      children: [
        for (final price in prices)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, price.tenThousandths),
            child: Row(
              children: [
                Expanded(
                  child: Text('${price.format(separator: _decimal)} ₸ / $unit'),
                ),
                if (price.tenThousandths == selected.tenThousandths)
                  const Icon(Icons.check_rounded),
              ],
            ),
          ),
      ],
    ),
  );

  Future<_AnalogOffer?> _selectAnalog(
    BuildContext context,
    _DraftKey sourceKey,
    SupplyProduct source,
    _OrderEntry sourceEntry,
    List<_AnalogOffer> offers,
  ) async {
    final offer = await showDialog<_AnalogOffer>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('${t('analogOptions')} · ${source.analogGroup}'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final option in offers)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(option.product.name),
                subtitle: Text(
                  [
                    option.supplier.name,
                    if (option.product.analogNote.isNotEmpty)
                      option.product.analogNote,
                    if (!source.analogApproved ||
                        !option.product.analogApproved)
                      t('analogNeedsReview'),
                    if (_showPrices)
                      for (final price in option.product.pricesForSupplier(
                        option.supplier.id,
                      ))
                        _analogPrice(option.product, price),
                  ].join('\n'),
                ),
                onTap: source.analogApproved && option.product.analogApproved
                    ? () => Navigator.pop(context, option)
                    : null,
                trailing: source.analogApproved && option.product.analogApproved
                    ? const Icon(Icons.chevron_right)
                    : null,
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t('close')),
          ),
        ],
      ),
    );
    if (offer == null || !context.mounted) return null;
    final key = (branchId: sourceKey.branchId, supplierId: offer.supplier.id);
    final existing = _drafts[key]?[offer.product.id];
    final units = supplyOrderUnits(offer.product);
    var unit = units.contains(existing?.orderUnit)
        ? existing!.orderUnit!
        : units.first;
    var quantity = existing?.quantity ?? '';
    final form = GlobalKey<FormState>();
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(offer.product.name),
        scrollable: true,
        content: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(offer.supplier.name),
              if (sourceEntry.quantity.trim().isNotEmpty)
                Text(
                  '${source.name} · ${sourceEntry.quantity} ${sourceEntry.orderUnit ?? supplyOrderUnits(source).first}',
                ),
              const SizedBox(height: 12),
              TextFormField(
                initialValue: quantity,
                decoration: InputDecoration(
                  labelText: t('analogTargetQuantity'),
                ),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                onChanged: (value) => quantity = value,
                validator: (value) =>
                    (parseSupplyOrderQuantity(value ?? '') ?? 0) <= 0
                    ? t('orderInvalidQuantity')
                    : null,
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: unit,
                items: [
                  for (final option in units)
                    DropdownMenuItem(value: option, child: Text(option)),
                ],
                onChanged: (value) {
                  if (value != null) unit = value;
                },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t('cancel')),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) Navigator.pop(context, true);
            },
            child: Text(t('analogMove')),
          ),
        ],
      ),
    );
    if (saved != true || !context.mounted) return null;
    final target = _drafts
        .putIfAbsent(key, () => {})
        .putIfAbsent(offer.product.id, _OrderEntry.new);
    target.quantity = quantity.trim();
    target.orderUnit = unit;
    sourceEntry.quantity = '';
    return offer;
  }

  String _analogPrice(SupplyProduct product, SupplyUnitPrice price) {
    final label =
        '${price.format(separator: _decimal)} ₸ / ${supplyPriceUnit(product)}';
    final piece = product.pricePerPiece(price);
    return piece == null
        ? '$label · ${t('analogUnknownPiecePrice')}'
        : '$label · ${_number(num.parse(piece.toStringAsFixed(4)))} ₸ / ${t('analogPiece')}';
  }

  Future<void> _compareProductSuppliers(
    BuildContext context,
    _DraftKey key,
    SupplyProduct product,
  ) async {
    final suppliers = _catalog.suppliers
        .where(
          (supplier) =>
              supplyProductCanOrder(product, supplier.id, key.branchId) &&
              supplySupplierServesBranch(supplier, key.branchId),
        )
        .toList();
    final minimum = suppliers
        .expand((supplier) => product.pricesForSupplier(supplier.id))
        .map((price) => price.tenThousandths)
        .fold<int?>(
          null,
          (best, price) => best == null || price < best ? price : best,
        );
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(product.name),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final supplier in suppliers)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(supplier.name),
                trailing: supplier.id == key.supplierId
                    ? const Icon(Icons.shopping_cart_outlined)
                    : null,
                subtitle: _showPrices
                    ? Text(
                        [
                          if (product.pricesForSupplier(supplier.id).isEmpty)
                            t('orderMissingPrice'),
                          for (final price in product.pricesForSupplier(
                            supplier.id,
                          ))
                            '${price.format(separator: _decimal)} ₸ / ${supplyPriceUnit(product)}${price.tenThousandths == minimum ? ' · ${t('orderBestPrice')}' : ''}',
                        ].join('\n'),
                      )
                    : null,
              ),
          ],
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

  ({int count, int priced, int? total}) _draftTotals(
    int supplierId,
    List<SupplyProduct> products,
    Map<int, _OrderEntry> draft,
  ) {
    var count = 0;
    var priced = 0;
    var total = BigInt.zero;
    for (final product in products) {
      final entry = draft[product.id];
      final quantity = entry?.count ?? 0;
      if (entry == null || quantity <= 0) continue;
      count++;
      if (!_showPrices) continue;
      final amount = supplyOrderLineAmount(
        product,
        entry.input(product.id, quantity),
        supplierId: supplierId,
      );
      if (amount != null) {
        priced++;
        total += BigInt.from(amount);
      }
    }
    final limit = BigInt.from(9007199254740991);
    return (
      count: count,
      priced: priced,
      total: priced == 0 || total > limit ? null : total.toInt(),
    );
  }

  Widget _amountBar(
    ({int count, int priced, int? total}) totals,
    VoidCallback preview, {
    required bool submitting,
    required VoidCallback? copyStock,
    required VoidCallback copyProductList,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (_showPrices && totals.count > 0)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(
            _totalLabel(totals.priced, totals.count, totals.total),
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
      if (_showPrices) ...[
        OutlinedButton.icon(
          onPressed: submitting ? null : copyProductList,
          icon: const Icon(Icons.format_list_bulleted_rounded, size: 18),
          label: Text(t('orderCopyProductList')),
        ),
        OutlinedButton.icon(
          onPressed: submitting ? null : copyStock,
          icon: const Icon(Icons.content_copy_outlined, size: 18),
          label: Text(t('orderCopyStock')),
        ),
        const SizedBox(height: 6),
      ],
      FilledButton.icon(
        onPressed: submitting || totals.count == 0 ? null : preview,
        icon: const Icon(Icons.content_copy_rounded, size: 18),
        label: Text(t('orderConfirmCopy')),
      ),
    ],
  );

  Future<void> _copyOrderRows(
    List<String> rows,
    String successMessage, {
    String? editTitle,
  }) async {
    final original = rows.join('\n');
    final message = editTitle == null
        ? original
        : await _editMessage(context, t(editTitle), original, 'orderCopy');
    if (message == null || !mounted) return;
    await _run(() async {
      await Clipboard.setData(ClipboardData(text: message));
      _toast(successMessage);
    });
  }

  Future<String?> _editMessage(
    BuildContext context,
    String title,
    String initial,
    String action,
  ) {
    final form = GlobalKey<FormState>();
    var value = initial;
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        scrollable: true,
        content: SizedBox(
          width: 500,
          child: Form(
            key: form,
            child: TextFormField(
              key: const ValueKey('editable-order-message'),
              initialValue: initial,
              decoration: InputDecoration(labelText: t('orderMessageText')),
              minLines: 4,
              maxLines: 10,
              onChanged: (text) => value = text,
              validator: (text) =>
                  (text ?? '').trim().isEmpty ? t('catalogRequired') : null,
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
              if (form.currentState!.validate()) Navigator.pop(context, value);
            },
            child: Text(t(action)),
          ),
        ],
      ),
    );
  }

  String _formatStock(Map<String, num> quantities) => quantities.entries
      .map((item) => '${_number(item.value)} ${item.key}')
      .join(' + ');

  String _totalLabel(int priced, int count, int? total) {
    if (total == null)
      return t(priced > 0 ? 'orderAmountTooLarge' : 'orderTotalUnknown');
    return t(priced == count ? 'orderTotal' : 'orderSubtotal', {
      'amount': _money(total),
    });
  }

  Future<bool> _preview(
    SupplyBranch branch,
    SupplySupplier supplier,
    List<SupplyProduct> products,
    Map<int, _OrderEntry> values,
  ) async {
    final inputs = <SupplyOrderInput>[];
    var saved = false;
    try {
      for (final product in products) {
        final entry = values[product.id];
        if (entry == null || entry.quantity.trim().isEmpty) continue;
        final count = entry.count;
        if (count == null) throw const OptimaError('orderInvalidQuantity');
        if (count == 0) continue;
        inputs.add(entry.input(product.id, count));
      }
      final quote = _store.quoteSupplyOrder(
        _actor,
        branchId: branch.id,
        supplierId: supplier.id,
        inputs: inputs,
      );
      final text = _supplierMessage(quote);
      final result = await _showOrder(quote, draft: true, text: text);
      if (result == null || !mounted) return false;
      await _run(() async {
        await _store.confirmSupplyOrder(_actor, quote);
        final key = (branchId: branch.id, supplierId: supplier.id);
        _drafts.remove(key);
        saved = true;
        if (!mounted) return;
        await Clipboard.setData(ClipboardData(text: result.message));
        _toast('orderCopiedSaved');
        if (result.action == _OrderAction.whatsApp)
          await _whatsApp(result.message);
      });
    } on OptimaError catch (error) {
      _toast(error.code);
    }
    return saved;
  }

  Widget _savedOrders() {
    final layout = OptimaLayout.of(context);
    final onlyPending = _view == _OrderView.expected;
    final filters = _filtersByView[_view]!;
    final query = filters.query;
    final allOrders = _store.supplyOrders(_actor);
    final branches = {
      for (final branch in widget.branches) branch.id: branch.name,
    };
    for (final item in allOrders) {
      branches.putIfAbsent(item.branchId, () => item.branchName);
    }
    final branchId = branches.containsKey(filters.branchId)
        ? filters.branchId
        : 0;
    final orders = allOrders.where((item) {
      return (!onlyPending || item.receivedAt == null) &&
          (branchId == 0 || item.branchId == branchId) &&
          (item.supplierName.toLowerCase().contains(query) ||
              item.branchName.toLowerCase().contains(query)) &&
          filters.matchesDays(
            [item.confirmedAt.weekday],
            [item.expectedDay.weekday],
          );
    }).toList();
    if (onlyPending) {
      orders.sort((a, b) {
        final comparison = a.expectedDay.compareTo(b.expectedDay);
        return comparison != 0
            ? comparison
            : b.confirmedAt.compareTo(a.confirmedAt);
      });
    }
    return ListView.builder(
      key: PageStorageKey('supply-orders-${_view.name}'),
      padding: layout.supplyInsets(bottom: 30),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      itemCount: 1 + (orders.isEmpty ? 1 : orders.length),
      itemBuilder: (context, index) {
        if (index == 0) {
          return Padding(
            padding: EdgeInsets.only(bottom: layout.supplyFilterGap),
            child: _filterControls(branches),
          );
        }
        if (orders.isEmpty)
          return _hint(t(onlyPending ? 'orderNoExpected' : 'orderNoHistory'));
        final actual = index - 1;
        final item = orders[actual];
        final newDay =
            onlyPending &&
            (actual == 0 ||
                !DateUtils.isSameDay(
                  orders[actual - 1].expectedDay,
                  item.expectedDay,
                ));
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (newDay)
              Padding(
                padding: const EdgeInsets.fromLTRB(2, 10, 0, 6),
                child: Text(
                  _date(item.expectedDay),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            _savedCard(item),
          ],
        );
      },
    );
  }

  Widget _savedCard(SupplyOrder item) {
    final status = item.receivedAt != null
        ? t('orderReceived')
        : item.expectedDay.isBefore(DateUtils.dateOnly(DateTime.now()))
        ? t('orderDeliveryOverdue')
        : t('orderWaiting');
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      elevation: 0,
      color: _colors.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: _colors.outlineVariant),
      ),
      child: ListTile(
        title: Text('${item.supplierName} · ${item.branchName}'),
        subtitle: Text(
          [
            '${_date(item.expectedDay)} · $status',
            if (_showPrices)
              _totalLabel(
                item.pricedLines,
                item.lines.length,
                item.totalMinorUnits,
              ),
          ].join('\n'),
        ),
        isThreeLine: _showPrices,
        trailing: _showPrices
            ? IconButton(
                key: ValueKey('delete-supply-order-${item.id}'),
                tooltip: t('orderDelete'),
                onPressed: _busy ? null : () => _deleteSaved(item),
                icon: const Icon(Icons.delete_outline_rounded),
              )
            : null,
        onTap: _busy ? null : () => _openSaved(item),
      ),
    );
  }

  Future<void> _deleteSaved(SupplyOrder item) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(t('orderDelete')),
        content: Text(
          t('orderDeleteDescription', {
            'supplier': item.supplierName,
            'branch': item.branchName,
          }),
        ),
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
    await _run(() async {
      await _store.deleteSupplyOrder(_actor, item.id!);
      _toast('orderDeleted');
    });
  }

  Future<void> _openSaved(SupplyOrder item) async {
    final result = await _showOrder(
      item,
      draft: false,
      text: _orderText(
        item,
        includePrices: _showPrices,
        showUnitPrices: _showPrices,
      ),
    );
    if (result == null || !mounted) return;
    if (result.action == _OrderAction.receive) {
      await _receiveOrder(item);
      return;
    }
    if (result.action == _OrderAction.edit) {
      await _editSavedOrder(item);
      return;
    }
    await _run(() async {
      await Clipboard.setData(ClipboardData(text: result.message));
      _toast('orderCopied');
      if (result.action == _OrderAction.whatsApp)
        await _whatsApp(result.message);
    });
  }

  Future<void> _editSavedOrder(SupplyOrder order) async {
    final form = GlobalKey<FormState>();
    final available = _store.supplyOrderAddableLines(_actor, order);
    final hasStockReceipt = order.hasStockReceipt;
    final amounts = {
      for (final line in order.lines)
        line.productId: _milli(line.quantityMilli),
    };
    final extraAmounts = <int, String>{};
    final actual = <int, num>{};
    final groupCache = <int, List<SupplyStorageGroup>>{};
    final selectedGroups = <int, SupplyStorageGroup>{};
    final destinations = <int, SupplyReceiptDestination>{};
    final additions = <SupplyOrderInput>[];

    List<SupplyStorageGroup> groupsFor(SupplyOrderLine line) =>
        groupCache.putIfAbsent(
          line.productId,
          () => _store
              .supplyReceiptGroups(_actor, order.branchId, line.productId)
              .toList(),
        );

    SupplyStorageGroup? groupFor(SupplyOrderLine line) =>
        selectedGroups[line.productId] ?? groupsFor(line).singleOrNull;

    Widget quantityField(
      SupplyOrderLine line,
      Map<int, String> values, {
      VoidCallback? onChange,
      bool optional = false,
    }) => TextFormField(
      key: ValueKey('saved-order-quantity-${line.productId}'),
      initialValue: values[line.productId],
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(
        labelText: line.name,
        suffixText: line.orderUnit,
      ),
      onChanged: (text) {
        values[line.productId] = text;
        onChange?.call();
      },
      validator: (text) {
        if (optional && (text ?? '').trim().isEmpty) return null;
        return parseSupplyOrderQuantity(text ?? '') == null
            ? t('orderInvalidQuantity')
            : null;
      },
    );

    List<Widget> extraReceiptFields(
      SupplyOrderLine line,
      int quantity,
      StateSetter update,
    ) {
      final groups = groupsFor(line);
      final group = groupFor(line);
      final unit = group == null
          ? null
          : line.receiptUnit(group.stock[line.productId]?.unit);
      return [
        const SizedBox(height: 8),
        if (groups.length == 1)
          Text(groups.single.name)
        else
          DropdownButtonFormField<SupplyStorageGroup>(
            key: ValueKey(('saved-order-warehouse', line.productId)),
            initialValue: group,
            isExpanded: true,
            decoration: InputDecoration(labelText: t('orderStockWarehouse')),
            items: [
              for (final choice in groups)
                DropdownMenuItem(value: choice, child: Text(choice.name)),
            ],
            validator: (value) => value != null
                ? null
                : t(
                    groups.isEmpty
                        ? 'orderReceiptWarehouse'
                        : 'orderChooseReceiptWarehouse',
                  ),
            onChanged: groups.isEmpty
                ? null
                : (value) =>
                      update(() => selectedGroups[line.productId] = value!),
          ),
        if (unit != null)
          if (line.quantityInStockUnit(unit, quantity)
              case final stockQuantity?)
            Text('${t('orderActualReceipt')} · ${_number(stockQuantity)} $unit')
          else ...[
            const SizedBox(height: 12),
            TextFormField(
              key: ValueKey(('added-receipt', line.productId, group!.id)),
              decoration: InputDecoration(
                labelText: t('orderActualReceipt'),
                suffixText: unit,
              ),
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              validator: (text) => _parseStockAmount(text) == null
                  ? t('orderReceiptMeasure')
                  : null,
              onSaved: (text) =>
                  actual[line.productId] = _parseStockAmount(text)!,
            ),
          ],
      ];
    }

    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: Text(t('orderEditQuantities')),
          scrollable: true,
          content: SizedBox(
            width: 500,
            child: Form(
              key: form,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('${order.supplierName} · ${order.branchName}'),
                  if (hasStockReceipt) ...[
                    const SizedBox(height: 8),
                    Text(t('orderReceiptCorrectionHint')),
                  ],
                  const SizedBox(height: 16),
                  Text(
                    t('orderEditExistingLines'),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  for (final line in order.lines) ...[
                    const SizedBox(height: 14),
                    quantityField(line, amounts),
                    if (line.receipt case final posting?
                        when line.quantityInStockUnit(posting.unit) ==
                            null) ...[
                      const SizedBox(height: 12),
                      TextFormField(
                        initialValue: _number(posting.quantity),
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: InputDecoration(
                          labelText: t('orderActualReceipt'),
                          suffixText: posting.unit,
                        ),
                        onSaved: (text) =>
                            actual[line.productId] = _parseStockAmount(text)!,
                        validator: (text) => _parseStockAmount(text) == null
                            ? t('orderReceiptMeasure')
                            : null,
                      ),
                    ],
                  ],
                  if (available.isNotEmpty) ...[
                    const SizedBox(height: 20),
                    Text(
                      t('orderEditAvailableLines'),
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    for (final line in available) ...[
                      const SizedBox(height: 14),
                      quantityField(
                        line,
                        extraAmounts,
                        optional: true,
                        onChange: hasStockReceipt ? () => update(() {}) : null,
                      ),
                      if ((
                            hasStockReceipt,
                            parseSupplyOrderQuantity(
                              extraAmounts[line.productId] ?? '',
                            ),
                          )
                          case (true, final quantity?) when quantity > 0)
                        ...extraReceiptFields(line, quantity, update),
                    ],
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(t('cancel')),
            ),
            FilledButton(
              onPressed: () {
                if (!form.currentState!.validate()) return;
                form.currentState!.save();
                for (final line in available) {
                  final quantity = parseSupplyOrderQuantity(
                    extraAmounts[line.productId] ?? '',
                  );
                  if (quantity == null || quantity == 0) continue;
                  additions.add(
                    SupplyOrderInput(
                      productId: line.productId,
                      quantityMilli: quantity,
                      orderUnit: line.orderUnit,
                    ),
                  );
                  if (hasStockReceipt) {
                    final group = groupFor(line)!;
                    destinations[line.productId] = (
                      groupId: group.id,
                      unit: line.receiptUnit(group.stock[line.productId]?.unit),
                      actual: actual[line.productId],
                    );
                  }
                }
                Navigator.pop(dialogContext, true);
              },
              child: Text(t('save')),
            ),
          ],
        ),
      ),
    );
    if (saved != true || !mounted) return;
    await _run(() async {
      await _store.editSupplyOrderQuantities(
        _actor,
        order,
        {
          for (final entry in amounts.entries)
            entry.key: parseSupplyOrderQuantity(entry.value)!,
        },
        actual: actual,
        additions: additions,
        destinations: destinations,
      );
      _toast('orderUpdated');
    });
  }

  Future<void> _receiveOrder(SupplyOrder order) async {
    final form = GlobalKey<FormState>();
    final groups = {
      for (final line in order.lines)
        line.productId: _store
            .supplyReceiptGroups(_actor, order.branchId, line.productId)
            .toList(),
    };
    final selected = <int, SupplyStorageGroup>{
      for (final entry in groups.entries)
        if (entry.value.length == 1) entry.key: entry.value.single,
    };
    final actual = <int, num>{};
    String measure(SupplyOrderLine line, SupplyStorageGroup group) =>
        line.receiptUnit(group.stock[line.productId]?.unit);

    final postings = await showDialog<Map<int, SupplyReceiptPosting>>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: Text(t('orderPostReceipt')),
          scrollable: true,
          content: SizedBox(
            width: 520,
            child: Form(
              key: form,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(order.branchName),
                  for (final line in order.lines) ...[
                    const SizedBox(height: 14),
                    Text(
                      '${line.name} · ${_milli(line.quantityMilli)} ${line.orderUnit}',
                    ),
                    if (groups[line.productId]!.isEmpty)
                      Text(
                        t('orderReceiptWarehouse'),
                        style: TextStyle(color: _colors.error),
                      )
                    else if (groups[line.productId]!.length == 1)
                      Text(groups[line.productId]!.single.name)
                    else
                      DropdownButtonFormField<int>(
                        initialValue: selected[line.productId]?.id,
                        isExpanded: true,
                        decoration: InputDecoration(
                          labelText: t('orderStockWarehouse'),
                        ),
                        items: [
                          for (final group in groups[line.productId]!)
                            DropdownMenuItem(
                              value: group.id,
                              child: Text(group.name),
                            ),
                        ],
                        onChanged: (id) => update(() {
                          selected[line.productId] = groups[line.productId]!
                              .firstWhere((group) => group.id == id);
                          actual.remove(line.productId);
                        }),
                      ),
                    if (selected[line.productId] case final group?)
                      if (line.quantityInStockUnit(measure(line, group))
                          case final quantity?)
                        Text(
                          '${t('orderActualReceipt')} · ${_number(quantity)} ${measure(line, group)}',
                        )
                      else
                        TextFormField(
                          key: ValueKey((line.productId, group.id)),
                          decoration: InputDecoration(
                            labelText: t('orderActualReceipt'),
                            suffixText: measure(line, group),
                          ),
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          validator: (text) => _parseStockAmount(text) == null
                              ? t('orderReceiptMeasure')
                              : null,
                          onSaved: (text) =>
                              actual[line.productId] = _parseStockAmount(text)!,
                        ),
                  ],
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
              onPressed: selected.length != order.lines.length
                  ? null
                  : () {
                      if (!form.currentState!.validate()) return;
                      form.currentState!.save();
                      final postings = <int, SupplyReceiptPosting>{};
                      for (final line in order.lines) {
                        final group = selected[line.productId]!;
                        final unit = measure(line, group);
                        postings[line.productId] = SupplyReceiptPosting(
                          groupId: group.id,
                          unit: unit,
                          quantity:
                              line.quantityInStockUnit(unit) ??
                              actual[line.productId]!,
                        );
                      }
                      Navigator.pop(context, postings);
                    },
              child: Text(t('orderPostReceipt')),
            ),
          ],
        ),
      ),
    );
    if (postings == null || !mounted) return;
    await _run(() async {
      await _store.receiveSupplyOrder(
        _actor,
        order.id!,
        expected: order,
        postings: postings,
      );
      _toast('orderReceived');
    });
  }

  num? _parseStockAmount(String? input) {
    final quantity = num.tryParse((input ?? '').trim().replaceAll(',', '.'));
    return quantity != null &&
            quantity.isFinite &&
            quantity >= 0 &&
            quantity <= 1e12
        ? quantity
        : null;
  }

  Future<({_OrderAction action, String message})?> _showOrder(
    SupplyOrder item, {
    required bool draft,
    required String text,
  }) {
    var visibleText = text;
    var outgoing = _supplierMessage(item);
    var shortMessage = _supplierMessage(item, short: true);
    final expandedMessage = outgoing != shortMessage;
    return showDialog<({_OrderAction action, String message})>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: Text(t(draft ? 'orderConfirm' : 'catalogOrders')),
          scrollable: true,
          content: SizedBox(
            width: 460,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SelectableText(visibleText),
                if (!draft)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(
                      t('orderConfirmedOn', {
                        'date': formatSupplyDateTime(context, item.confirmedAt),
                      }),
                    ),
                  ),
                Wrap(
                  spacing: 8,
                  children: [
                    TextButton.icon(
                      icon: const Icon(Icons.edit_note_rounded),
                      label: Text(t('orderEditMessage')),
                      onPressed: () async {
                        final edited = await _editMessage(
                          context,
                          t('orderEditMessage'),
                          outgoing,
                          'save',
                        );
                        if (edited != null && context.mounted) {
                          update(() {
                            visibleText = outgoing = edited;
                            if (!expandedMessage) shortMessage = edited;
                          });
                        }
                      },
                    ),
                    if (!draft)
                      TextButton(
                        onPressed: () => Navigator.pop(dialogContext, (
                          action: _OrderAction.edit,
                          message: outgoing,
                        )),
                        child: Text(t('orderEditQuantities')),
                      ),
                    if (!draft && !item.hasStockReceipt)
                      TextButton(
                        onPressed: () => Navigator.pop(dialogContext, (
                          action: _OrderAction.receive,
                          message: outgoing,
                        )),
                        child: Text(
                          t(
                            item.receivedAt == null
                                ? 'orderMarkReceived'
                                : 'orderPostReceipt',
                          ),
                        ),
                      ),
                  ],
                ),
                if (item.receivedAt case final date?)
                  Text(
                    t('orderReceivedOn', {
                      'date': formatSupplyDateTime(context, date),
                    }),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(t(draft ? 'cancel' : 'close')),
            ),
            OutlinedButton.icon(
              onPressed: () async {
                final message = expandedMessage
                    ? await _editMessage(
                        context,
                        t('orderEditMessage'),
                        shortMessage,
                        'orderOpenWhatsApp',
                      )
                    : shortMessage;
                if (message != null && dialogContext.mounted) {
                  Navigator.pop(dialogContext, (
                    action: _OrderAction.whatsApp,
                    message: message,
                  ));
                }
              },
              icon: const Icon(Icons.chat_rounded, size: 18),
              label: Text(draft ? t('orderConfirmWhatsApp') : 'WhatsApp'),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.pop(dialogContext, (
                action: _OrderAction.copy,
                message: outgoing,
              )),
              icon: const Icon(Icons.content_copy_rounded, size: 18),
              label: Text(t(draft ? 'orderConfirmCopy' : 'orderCopy')),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _whatsApp(String text) async {
    final link = Uri.https('wa.me', '/', {'text': text});
    final opened = await widget.device.openWhatsApp(link);
    if (!opened) _toast('whatsappUnavailable');
  }

  String _supplierMessage(SupplyOrder item, {bool short = false}) {
    final detailed =
        !short && _showPrices && _store.includeSupplyOrderPricesInMessages;
    final includeManufacturer = _store.includeSupplyOrderManufacturerInMessages(
      _actor,
    );
    final currentManufacturers = {
      if (includeManufacturer &&
          item.lines.any((line) => line.manufacturer == null))
        for (final product in _catalog.products)
          product.id: product.manufacturer,
    };
    String productLabel(SupplyOrderLine line) {
      final manufacturer =
          line.manufacturer ?? currentManufacturers[line.productId] ?? '';
      final variant = [
        if ((includeManufacturer || line.offerId != null) &&
            manufacturer.isNotEmpty)
          manufacturer,
        if (line.offerName case final name?) name,
        if (line.batchName case final batch?) batch,
      ];
      return variant.isEmpty
          ? line.name
          : '${line.name} (${variant.join(' · ')})';
    }

    final day = item.expectedDay;
    final date = _store.language == 'ru'
        ? '${day.day.toString().padLeft(2, '0')}.${day.month.toString().padLeft(2, '0')}.${day.year}'
        : _date(day);
    return [
      if (detailed) ...[
        t('orderMessageSupplier', {'supplier': item.supplierName}),
        '${t('filterByBranch')}: ${item.branchName}',
        t('orderMessageShipment', {'date': date}),
      ] else ...[
        t('orderMessageGreeting'),
        t('orderMessageForBranch', {'branch': item.branchName}),
      ],
      '',
      for (final line in item.lines)
        [
          '· ${productLabel(line)} - ${_milli(line.quantityMilli)}${line.orderUnit}',
          if (detailed) ...[
            if (line.unitPrice case final price?)
              '${price.format(separator: _decimal)} ₸ / ${line.unit}',
            if (line.amountMinorUnits case final amount?) ...[
              if (line.convertedPriceQuantity != null)
                _calculatedQuantity(line),
              _money(amount),
            ],
          ],
        ].join(' · '),
      if (detailed) ...[
        '',
        _totalLabel(item.pricedLines, item.lines.length, item.totalMinorUnits),
      ],
    ].join('\n');
  }

  String _orderText(
    SupplyOrder item, {
    required bool includePrices,
    bool showUnitPrices = false,
  }) => [
    t('orderMessageHeading', {'supplier': item.supplierName}),
    '${t('filterByBranch')}: ${item.branchName}',
    t(
      item.hasDeliverySchedule
          ? 'orderExpectedDate'
          : 'orderExpectedWithoutSchedule',
      {'date': _date(item.expectedDay)},
    ),
    '',
    for (final line in item.lines)
      [
        '· ${line.name} — ${_milli(line.quantityMilli)} ${line.orderUnit}',
        if (line.offerName case final name?)
          [
            line.manufacturer ?? '',
            name,
            line.batchName ?? '',
            ...line.declarationNumbers,
          ].where((part) => part.isNotEmpty).join(' · '),
        if (showUnitPrices)
          if (line.unitPrice case final price?)
            '${price.format(separator: _decimal)} ₸ / ${line.unit}',
        if (includePrices)
          if (line.amountMinorUnits case final amount?) ...[
            if (line.convertedPriceQuantity != null) _calculatedQuantity(line),
            _money(amount),
          ] else if (line.approximateAmountMinorUnits case final estimate?)
            '${t('supplyOfferEstimate')} ~${_money(estimate)}'
          else if (line.unitPrice != null && line.unitsPerOrderMilli == null)
            t('orderMissingUnitConversion', {
              'unit': line.unit,
              'orderUnit': line.orderUnit,
            }),
      ].join(' · '),
    if (includePrices) ...[
      '',
      _totalLabel(item.pricedLines, item.lines.length, item.totalMinorUnits),
    ],
  ].join('\n');

  String _calculatedQuantity(SupplyOrderLine line) =>
      '${t('orderCalculatedQuantity')}: ${_number(line.convertedPriceQuantity!)} ${line.unit}';

  String get _decimal => _store.language == 'en' ? '.' : ',';
  String _number(num value) {
    final raw = value.toString().replaceFirst(RegExp(r'\.0$'), '');
    return raw.replaceFirst('.', _decimal);
  }

  String _milli(int value) {
    final fraction = (value % 1000)
        .toString()
        .padLeft(3, '0')
        .replaceFirst(RegExp(r'0+$'), '');
    return '${value ~/ 1000}${fraction.isEmpty ? '' : '$_decimal$fraction'}';
  }

  String _money(int minorUnits) {
    final fraction = (minorUnits % 100).toString().padLeft(2, '0');
    return '${minorUnits ~/ 100}$_decimal$fraction ₸';
  }
}

class _OrderStockField extends StatefulWidget {
  const _OrderStockField({
    required this.label,
    required this.warehouse,
    required this.invalid,
    required this.enabled,
    required this.unit,
    required this.initial,
    required this.format,
    required this.save,
  });
  final String label, warehouse, invalid, unit;
  final bool enabled;
  final num? initial;
  final String Function(num) format;
  final Future<bool> Function(num?, String) save;
  @override
  State<_OrderStockField> createState() => _OrderStockFieldState();
}

class _OrderStockFieldState extends State<_OrderStockField> {
  late final controller = TextEditingController(text: display());
  String display() =>
      widget.initial == null ? '' : widget.format(widget.initial!);
  bool dirty = false;
  bool saving = false;
  bool failed = false;
  num? get parsed => num.tryParse(controller.text.trim().replaceAll(',', '.'));
  bool get invalid =>
      controller.text.trim().isNotEmpty &&
      (parsed == null || !parsed!.isFinite || parsed! < 0 || parsed! > 1e12);

  @override
  void didUpdateWidget(_OrderStockField old) {
    super.didUpdateWidget(old);
    if (!dirty && old.initial != widget.initial) controller.text = display();
  }

  Future<void> commit() async {
    if (!mounted || !dirty || saving || invalid) return;
    setState(() {
      saving = true;
      failed = false;
    });
    final ok = await widget.save(parsed, widget.unit);
    if (!mounted) return;
    setState(() {
      saving = false;
      dirty = !ok;
      failed = !ok;
    });
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    onFocusChange: (active) {
      if (!active) commit();
    },
    child: TextFormField(
      controller: controller,
      enabled: widget.enabled,
      readOnly: saving,
      selectAllOnFocus: true,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      textInputAction: TextInputAction.done,
      onFieldSubmitted: (_) => commit(),
      onChanged: (_) => setState(() {
        dirty = true;
        failed = false;
      }),
      decoration: InputDecoration(
        labelText: widget.label,
        floatingLabelBehavior: FloatingLabelBehavior.always,
        border: const OutlineInputBorder(),
        contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
        isDense: true,
        hintText: '—',
        helperText: widget.warehouse,
        helperMaxLines: 3,
        suffixText: widget.unit,
        errorText: invalid ? widget.invalid : null,
        errorMaxLines: 3,
        suffixIconConstraints: const BoxConstraints(
          minWidth: 28,
          minHeight: 30,
        ),
        suffixIcon: saving
            ? const SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : dirty && !invalid
            ? IconButton(
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(),
                onPressed: commit,
                icon: Icon(failed ? Icons.refresh : Icons.check, size: 18),
              )
            : null,
      ),
    ),
  );
}
