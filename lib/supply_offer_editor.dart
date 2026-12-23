import 'package:material_ui/material_ui.dart';

import 'model.dart';
import 'strings.dart';

Future<SupplySupplierOffer?> editSupplyOffer(
  BuildContext context,
  OptimaStore store,
  SupplySupplierOffer? previous,
  Iterable<SupplyDeclaration> documents,
  Json defaults,
) {
  String t(String key) => translate(store.language, key);
  final form = GlobalKey<FormState>();
  var name = previous?.name ?? '';
  final draft = SupplyTermDraft({
    ...defaults,
    if (previous == null ||
        previous.terms == null && previous.approxWeightMilli != null)
      'unitsPerOrderMilli': null,
    ...?previous?.terms,
    'manufacturer': previous?.manufacturer ?? '',
  });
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
                      weight.trim().isNotEmpty && (estimate() ?? 0) <= 0
                      ? t('orderInvalidQuantity')
                      : null,
                ),
                SupplyTermFields(draft, store),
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
                                    doc.documentNumber.isNotEmpty
                                        ? doc.documentNumber
                                        : doc.internalNumber.isNotEmpty
                                        ? doc.internalNumber
                                        : doc.organization.isNotEmpty
                                        ? doc.organization
                                        : '#${doc.id}',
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
                  name: name.trim().isNotEmpty
                      ? name.trim()
                      : [
                          if (draft.different && draft.factor.trim().isNotEmpty)
                            '${draft.factor.trim()} ${draft.unit.trim()}',
                          if (weight.trim().isNotEmpty) '~${weight.trim()} кг',
                          draft.order.trim().isEmpty
                              ? draft.unit.trim()
                              : draft.order.trim(),
                        ].join(' · '),
                  manufacturer: draft.maker.trim(),
                  terms: draft.read(),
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

/// Form state is kept by supplier so switching suppliers never mixes input values.
class SupplyTermDraft {
  SupplyTermDraft(Json source)
    : unit = source['unit'] ?? 'шт',
      order = source['orderUnit'] ?? '',
      maker = source['manufacturer'] ?? '',
      extras = (source['additionalOrderUnits'] as List? ?? []).join('\n'),
      minimum = source['minimumStock']?.toString() ?? '',
      maximum = source['maximumStock']?.toString() ?? '',
      pieces = source['piecesPerPriceUnit']?.toString() ?? '',
      factor = source['unitsPerOrderMilli'] == null
          ? ''
          : (source['unitsPerOrderMilli'] / 1000).toString().replaceFirst(
              RegExp(r'\.0$'),
              '',
            );
  String unit, order, maker, extras, minimum, maximum, pieces, factor;
  bool get different =>
      order.trim().isNotEmpty && !sameSupplyOrderUnit(unit, order);
  List<String> get extraUnits => extras
      .split('\n')
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toSet()
      .toList();
  Json read() => {
    'unit': unit.trim(),
    'orderUnit': order.trim().isEmpty ? unit.trim() : order.trim(),
    'manufacturer': maker.trim(),
    'additionalOrderUnits': extraUnits,
    'minimumStock': parseSupplyStockLimit(minimum),
    'maximumStock': parseSupplyStockLimit(maximum),
    'unitsPerOrderMilli': different ? parseSupplyOrderQuantity(factor) : null,
    'piecesPerPriceUnit': int.tryParse(pieces.trim()),
  };
}

class SupplyTermFields extends StatefulWidget {
  const SupplyTermFields(this.draft, this.store, {super.key});
  final SupplyTermDraft draft;
  final OptimaStore store;
  @override
  State<SupplyTermFields> createState() => _SupplyTermFieldsState();
}

class _SupplyTermFieldsState extends State<SupplyTermFields> {
  @override
  Widget build(BuildContext context) {
    final d = widget.draft;
    String t(String key, [Map<String, Object> args = const {}]) =>
        translate(widget.store.language, key, args);
    Widget field(
      String label,
      String value,
      ValueChanged<String> change, {
      int? limit,
      bool number = false,
      String? hint,
      String? Function(String)? validate,
      bool multi = false,
    }) => Padding(
      padding: const EdgeInsets.only(top: 12),
      child: TextFormField(
        key: ValueKey(label),
        initialValue: value,
        maxLength: limit,
        keyboardType: multi
            ? TextInputType.multiline
            : number
            ? const TextInputType.numberWithOptions(decimal: true)
            : TextInputType.text,
        minLines: multi ? 2 : 1,
        maxLines: multi ? 5 : 1,
        decoration: InputDecoration(
          labelText: t(label),
          helperText: hint,
          helperMaxLines: 3,
          errorMaxLines: 3,
          counterText: '',
        ),
        onChanged: change,
        validator: (v) => validate?.call(v?.trim() ?? ''),
      ),
    );
    String? stock(String s) => s.isNotEmpty && parseSupplyStockLimit(s) == null
        ? t('stockLimitInvalid')
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        field('productManufacturer', d.maker, (v) => d.maker = v, limit: 100),
        field(
          'calculationUnit',
          d.unit,
          (v) => setState(() => d.unit = v),
          limit: 24,
          validate: (v) => v.isEmpty ? t('catalogRequired') : null,
        ),
        field(
          'productOrderUnit',
          d.order,
          (v) => setState(() => d.order = v),
          limit: 24,
        ),
        if (d.different)
          field(
            'productOrderUnitFactor',
            d.factor,
            (v) => d.factor = v,
            number: true,
            hint: t('productOrderUnitFactorHint', {
              'unit': d.unit.trim(),
              'orderUnit': d.order.trim(),
            }),
            validate: (v) =>
                v.isNotEmpty && (parseSupplyOrderQuantity(v) ?? 0) <= 0
                ? t('orderInvalidQuantity')
                : null,
          ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: field(
                'stockMinimum',
                d.minimum,
                (v) => d.minimum = v,
                number: true,
                validate: stock,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: field(
                'stockMaximum',
                d.maximum,
                (v) => d.maximum = v,
                number: true,
                validate: (v) {
                  final a = parseSupplyStockLimit(d.minimum),
                      b = parseSupplyStockLimit(v);
                  return a != null && b != null && a > b
                      ? t('stockLimitOrder')
                      : stock(v);
                },
              ),
            ),
          ],
        ),
        field(
          'productAdditionalOrderUnits',
          d.extras,
          (v) => d.extras = v,
          multi: true,
          hint: t('productAdditionalOrderUnitsHint'),
          validate: (_) => d.extraUnits.any((s) => s.length > 24)
              ? t('productAdditionalOrderUnitsInvalid')
              : null,
        ),
        field(
          'analogPieces',
          d.pieces,
          (v) => d.pieces = v,
          number: true,
          validate: (v) =>
              v.isEmpty ||
                  ((int.tryParse(v) ?? 0) > 0 &&
                      (int.tryParse(v) ?? 0) <= 1000000)
              ? null
              : t('analogPiecesInvalid'),
        ),
      ],
    );
  }
}
