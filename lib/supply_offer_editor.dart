import 'package:material_ui/material_ui.dart';

import 'model.dart';
import 'strings.dart';

Future<SupplySupplierOffer?> editSupplyOffer(
  BuildContext context,
  OptimaStore store,
  SupplySupplierOffer? previous,
  Iterable<SupplyDeclaration> documents,
) {
  String t(String key) => translate(store.language, key);
  final form = GlobalKey<FormState>();
  var name = previous?.name ?? '';
  var manufacturer = previous?.manufacturer ?? '';
  var batch = previous?.batch ?? '';
  var price = previous?.price?.format() ?? '';
  var weight = previous?.approxWeightMilli == null
      ? ''
      : (previous!.approxWeightMilli! / 1000).toString();
  final documentIds = {...?previous?.documentIds};
  final docs = documents.toList();
  var query = '';
  int? estimate() => parseSupplyOrderQuantity(
    weight.trim().replaceFirst(RegExp(r'^~\s*'), ''),
  );

  return showDialog<SupplySupplierOffer>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, update) => AlertDialog(
        title: Text(t('supplyOffer')),
        scrollable: true,
        content: SizedBox(
          width: 510,
          child: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  initialValue: name,
                  maxLength: 100,
                  onChanged: (text) => name = text,
                  decoration: InputDecoration(
                    labelText: t('supplyOfferName'),
                    counterText: '',
                  ),
                  validator: (text) => text == null || text.trim().isEmpty
                      ? t('invalidSupplyRecord')
                      : null,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  initialValue: manufacturer,
                  maxLength: 100,
                  onChanged: (text) => manufacturer = text,
                  decoration: InputDecoration(
                    labelText: t('productManufacturer'),
                    counterText: '',
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  initialValue: batch,
                  maxLength: 80,
                  onChanged: (text) => batch = text,
                  decoration: InputDecoration(
                    labelText: t('supplyOfferBatch'),
                    counterText: '',
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  initialValue: price,
                  onChanged: (text) => price = text,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(labelText: t('catalogUnitPrice')),
                  validator: (text) => SupplyUnitPrice.parse(text ?? '') == null
                      ? t('invalidSupplyRecord')
                      : null,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  initialValue: weight,
                  onChanged: (text) => weight = text,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: t('supplyOfferWeight'),
                    prefixText: '~ ',
                  ),
                  validator: (_) =>
                      weight.trim().isNotEmpty && estimate() == null
                      ? t('orderInvalidQuantity')
                      : null,
                ),
                if (docs.isNotEmpty)
                  ExpansionTile(
                    title: Text(
                      '${t('catalogDeclarations')} · ${documentIds.length}',
                    ),
                    children: [
                      TextField(
                        onChanged: (value) =>
                            update(() => query = value.trim().toLowerCase()),
                        decoration: InputDecoration(
                          labelText: t('documentSearch'),
                        ),
                      ),
                      SizedBox(
                        height: 160,
                        child: ListView(
                          children: [
                            for (final doc in docs)
                              if ('${doc.documentNumber} ${doc.internalNumber} ${doc.organization}'
                                  .toLowerCase()
                                  .contains(query))
                                CheckboxListTile(
                                  dense: true,
                                  title: Text(
                                    doc.documentNumber.isEmpty
                                        ? doc.internalNumber
                                        : doc.documentNumber,
                                  ),
                                  subtitle: doc.organization.isEmpty
                                      ? null
                                      : Text(doc.organization),
                                  value: documentIds.contains(doc.id),
                                  onChanged: (enabled) => update(() {
                                    if (enabled == true) {
                                      documentIds.add(doc.id);
                                    } else {
                                      documentIds.remove(doc.id);
                                    }
                                  }),
                                ),
                          ],
                        ),
                      ),
                    ],
                  ),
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
              Navigator.pop(
                dialogContext,
                SupplySupplierOffer(
                  id:
                      previous?.id ??
                      DateTime.now().microsecondsSinceEpoch.toString(),
                  name: name.trim(),
                  manufacturer: manufacturer.trim(),
                  batch: batch.trim(),
                  price: SupplyUnitPrice.parse(price),
                  approxWeightMilli: weight.trim().isEmpty ? null : estimate(),
                  documentIds: documentIds.toList(),
                ),
              );
            },
            child: Text(t('save')),
          ),
        ],
      ),
    ),
  );
}
