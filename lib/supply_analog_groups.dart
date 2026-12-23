import 'package:material_ui/material_ui.dart';

import 'model.dart';
import 'strings.dart';

Future<SupplyProduct?> showSupplyAnalogGroups(
  BuildContext context,
  OptimaStore store, {
  String? initialGroup,
}) {
  var selected = initialGroup;
  String t(String key) => translate(store.language, key);

  return showDialog<SupplyProduct>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, update) {
        final catalog = store.supplyCatalog(Role.development);
        final groups = catalog.analogGroups;
        final current = groups[selected];
        final title = current?.first.analogGroup;
        final suppliers = {for (final row in catalog.suppliers) row.id: row};
        final bestPrice = current
            ?.expand(
              (product) => product.supplierIds.expand(
                (id) => _supplierQuotes(
                  product,
                  id,
                ).map((quote) => quote.measure.pricePerPiece(quote.price)),
              ),
            )
            .whereType<num>()
            .fold<num?>(
              null,
              (best, price) => best == null || price < best ? price : best,
            );
        final groupList = groups.entries.toList()
          ..sort((a, b) => a.key.compareTo(b.key));
        final products = current?.toList()
          ?..sort(
            (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
          );

        Future<void> editGroup() async {
          final saved = await _editGroup(context, store, selected, current);
          if (saved == null || !context.mounted) return;
          final updated = store.supplyCatalog(Role.development).analogGroups;
          update(
            () => selected = updated.entries
                .where((e) => e.value.first.analogGroup == saved)
                .firstOrNull
                ?.key,
          );
        }

        return AlertDialog(
          title: Text(title ?? t('analogGroups')),
          scrollable: true,
          content: SizedBox(
            width: 510,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (products == null) ...[
                  if (groupList.isEmpty) Text(t('analogNoGroups')),
                  for (final entry in groupList)
                    ListTile(
                      title: Text(entry.value.first.analogGroup),
                      trailing: Text('${entry.value.length}'),
                      onTap: () => update(() => selected = entry.key),
                    ),
                ] else
                  for (final product in products)
                    Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: TextButton(
                                onPressed: () =>
                                    Navigator.pop(dialogContext, product),
                                child: Text(product.name),
                              ),
                            ),
                            if (!product.analogApproved)
                              Text(t('analogNeedsReview')),
                            if (product.analogNote.isNotEmpty)
                              Text(product.analogNote),
                            if (product.supplierIds.isEmpty)
                              Text(t('analogNoSuppliers')),
                            for (final id in product.supplierIds)
                              if (suppliers[id] case final supplier?) ...[
                                const SizedBox(height: 6),
                                Text(
                                  supplier.name,
                                  style: Theme.of(context).textTheme.labelLarge,
                                ),
                                if (_supplierQuotes(product, id).isEmpty)
                                  Text(t('orderMissingPrice')),
                                for (final quote in _supplierQuotes(
                                  product,
                                  id,
                                ))
                                  Text(
                                    '${quote.name.isEmpty ? '' : '${quote.name} · '}${_comparePrice(quote.measure, quote.price, bestPrice, store.language)}',
                                  ),
                              ],
                          ],
                        ),
                      ),
                    ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(t('close')),
            ),
            if (current != null)
              TextButton(
                onPressed: () => update(() => selected = null),
                child: Text(t('analogGroups')),
              ),
            FilledButton(
              onPressed: editGroup,
              child: Text(
                t(current == null ? 'analogNewGroup' : 'analogEditGroup'),
              ),
            ),
          ],
        );
      },
    ),
  );
}

Iterable<({String name, SupplyUnitPrice price, SupplyProduct measure})>
_supplierQuotes(SupplyProduct product, int supplierId) sync* {
  for (final price in product.pricesForSupplier(supplierId)) {
    yield (name: '', price: price, measure: product.forSupplier(supplierId));
  }
  for (final offer in product.offersForSupplier(supplierId)) {
    if (offer.price case final price?)
      yield (
        name: offer.label,
        price: price,
        measure: product.forSupplier(supplierId, offer.id),
      );
  }
}

String _comparePrice(
  SupplyProduct product,
  SupplyUnitPrice price,
  num? best,
  String language,
) {
  final separator = language == 'en' ? '.' : ',';
  final raw =
      '${price.format(separator: separator)} ₸ / ${supplyPriceUnit(product)}';
  final normalized = product.pricePerPiece(price);
  if (normalized == null)
    return '$raw · ${translate(language, 'analogUnknownPiecePrice')}';
  final amount = normalized
      .toStringAsFixed(4)
      .replaceFirst(RegExp(r'0+$'), '')
      .replaceFirst(RegExp(r'\.$'), '')
      .replaceFirst('.', separator);
  final label = '$amount ₸ / ${translate(language, 'analogPiece')}';
  return '${raw == label ? raw : '$raw · $label'}${normalized == best ? ' · ${translate(language, 'orderBestPrice')}' : ''}';
}

Future<String?> _editGroup(
  BuildContext context,
  OptimaStore store,
  String? key,
  List<SupplyProduct>? current,
) {
  final previous = current?.first.analogGroup;
  var title = previous ?? '';
  var query = '';
  var saving = false;
  String? error;
  final selected = {
    for (final product in current ?? const <SupplyProduct>[]) product.id,
  };
  final choices =
      store
          .supplyCatalog(Role.development)
          .products
          .where((p) => p.analogGroupKey.isEmpty || p.analogGroupKey == key)
          .toList()
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  String t(String key) => translate(store.language, key);

  return showDialog<String>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, update) {
        final visible = choices
            .where((p) => p.name.toLowerCase().contains(query))
            .toList();
        return AlertDialog(
          title: Text(
            t(previous == null ? 'analogNewGroup' : 'analogEditGroup'),
          ),
          scrollable: true,
          content: SizedBox(
            width: 510,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  initialValue: title,
                  onChanged: (value) => update(() => title = value),
                  maxLength: 100,
                  enabled: !saving,
                  decoration: InputDecoration(
                    labelText: t('analogGroupName'),
                    counterText: '',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  onChanged: (value) =>
                      update(() => query = value.toLowerCase().trim()),
                  decoration: InputDecoration(
                    labelText: t('filterByProduct'),
                    prefixIcon: const Icon(Icons.search),
                  ),
                ),
                const SizedBox(height: 8),
                Text('${t('analogLinkedProducts')} · ${selected.length}'),
                SizedBox(
                  height: 250,
                  child: ListView.builder(
                    itemCount: visible.length,
                    itemBuilder: (context, index) {
                      final product = visible[index];
                      return CheckboxListTile(
                        key: ValueKey('analog-member-${product.id}'),
                        dense: true,
                        title: Text(product.name),
                        value: selected.contains(product.id),
                        onChanged: saving
                            ? null
                            : (value) => update(() {
                                if (value == true) {
                                  selected.add(product.id);
                                } else {
                                  selected.remove(product.id);
                                }
                              }),
                      );
                    },
                  ),
                ),
                if (error != null)
                  Text(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(dialogContext),
              child: Text(t('cancel')),
            ),
            FilledButton(
              onPressed:
                  saving ||
                      title.trim().isEmpty ||
                      (previous == null && selected.isEmpty)
                  ? null
                  : () async {
                      update(() {
                        saving = true;
                        error = null;
                      });
                      try {
                        await store.saveSupplyAnalogGroup(
                          Role.development,
                          previousName: previous,
                          name: title,
                          productIds: {...selected},
                        );
                        if (dialogContext.mounted)
                          Navigator.pop(dialogContext, title.trim());
                      } on OptimaError catch (exception) {
                        if (context.mounted)
                          update(() {
                            saving = false;
                            error = t(exception.code);
                          });
                      } catch (_) {
                        if (context.mounted)
                          update(() {
                            saving = false;
                            error = t('deviceUnavailable');
                          });
                      }
                    },
              child: Text(
                t(
                  selected.isEmpty && previous != null
                      ? 'analogClearGroup'
                      : 'save',
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}
