import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';

import 'model.dart';
import 'lobody_rows.dart';

class ReportSession {
  String connection = '';
  final slots = List.generate(labels.length, (i) {
    final ids = initialIds[i];
    if (!labels[i].contains('|')) return [ids.whereType<int>().toSet()];
    return [
      for (final id in ids) <int>{if (id != null) id},
    ];
  });
}

String reportValue(Iterable<SupplyStorageGroup> groups, Set<int> ids) {
  final values = <String>[];
  for (final id in ids) {
    for (final g in groups) {
      if (!g.productIds.contains(id)) continue;
      final stock = g.stock[id];
      final n = stock?.quantity;
      if (n != null) values.add('$n ${stock!.unit}');
    }
  }
  return values.join(' / ');
}

String formatReportRow(
  Iterable<SupplyStorageGroup> groups,
  List<Set<int>> slots,
  Map<int, String> names,
) {
  final parts = [
    for (final ids in slots)
      reportValue(
        groups,
        ids
            .where(
              (id) =>
                  names.containsKey(id) &&
                  (expectedProducts[id] == null ||
                      expectedProducts[id] == names[id]),
            )
            .toSet(),
      ),
  ];
  if (parts.every((v) => v.isEmpty)) return '';
  return parts.map((v) => v.isEmpty ? '—' : v).join(' | ');
}

Future<void> sendReport(String config, Map<String, String> rows) async {
  final parts = config.trim().split('#');
  if (parts.length != 2 ||
      !RegExp(r'^https://script\.google\.com/macros/s/[\w-]+/exec$')
          .hasMatch(parts.first) ||
      !RegExp(r'^[a-f0-9]{64}$').hasMatch(parts.last))
    throw const FormatException('Проверьте строку подключения');
  final payload = jsonEncode({
    'time': DateTime.now().millisecondsSinceEpoch,
    'rows': rows,
  });
  final sig = Hmac(
    sha256,
    utf8.encode(parts.last),
  ).convert(utf8.encode(payload)).toString();
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
  try {
    final request = await client.postUrl(Uri.parse(parts.first));
    request.followRedirects = false;
    request.headers.contentType = ContentType.json;
    request.add(utf8.encode(jsonEncode({'payload': payload, 'sig': sig})));
    var response = await request.close();
    if ([302, 303].contains(response.statusCode)) {
      final uri = Uri.parse(response.headers.value('location') ?? '');
      if (uri.scheme != 'https' || uri.host != 'script.googleusercontent.com')
        throw const FormatException('Проверьте доступ к веб-приложению');
      await response.drain<void>();
      final get = await client.getUrl(uri);
      get.followRedirects = false;
      response = await get.close();
    }
    final result = jsonDecode(await utf8.decoder.bind(response).join());
    if (response.statusCode != 200 ||
        result['ok'] != true ||
        result['count'] != rows.length)
      throw const FormatException(
        'Проверьте ключ, время телефона и строки таблицы',
      );
  } finally {
    client.close(force: true);
  }
}

class LobodyReport extends StatefulWidget {
  const LobodyReport({
    super.key,
    required this.store,
    required this.actor,
    required this.session,
  });
  final OptimaStore store;
  final Role actor;
  final ReportSession session;
  @override
  State<LobodyReport> createState() => _ReportState();
}

class _ReportState extends State<LobodyReport> {
  late final config = TextEditingController(text: widget.session.connection);
  final skipped = <int>{};
  bool busy = false, reviewed = false;
  String message = '';
  @override
  void dispose() {
    config.dispose();
    super.dispose();
  }

  Future<void> choose(int i, Map<int, String> names) async {
    final slots = widget.session.slots[i];
    final titles = labels[i].split('|').map((v) => v.trim()).toList();
    final index = slots.length == 1
        ? 0
        : await showDialog<int>(
            context: context,
            builder: (ctx) => SimpleDialog(
              title: const Text('Выберите аналог'),
              children: [
                for (int j = 0; j < slots.length; j++)
                  SimpleDialogOption(
                    onPressed: () => Navigator.pop(ctx, j),
                    child: Text('${j + 1}. ${titles[j]}'),
                  ),
              ],
            ),
          );
    if (index == null || !mounted) return;
    final ids = {...slots[index]};
    final reserved = {
      for (int k = 0; k < slots.length; k++)
        if (k != index) ...slots[k],
    };
    var q = '';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, refresh) {
          final keys =
              names.keys
                  .where(
                    (id) =>
                        !reserved.contains(id) &&
                        names[id]!.toLowerCase().contains(q),
                  )
                  .toList()
                ..sort((a, b) => names[a]!.compareTo(names[b]!));
          return AlertDialog(
            title: Text(titles[index]),
            content: SizedBox(
              width: 440,
              height: 400,
              child: Column(
                children: [
                  TextField(
                    decoration: const InputDecoration(hintText: 'Поиск товара'),
                    onChanged: (s) => refresh(() => q = s.trim().toLowerCase()),
                  ),
                  Expanded(
                    child: ListView.builder(
                      itemCount: keys.length,
                      itemBuilder: (_, j) {
                        final id = keys[j];
                        return CheckboxListTile(
                          value: ids.contains(id),
                          title: Text(names[id]!),
                          onChanged: (v) => refresh(() {
                            if (v == true) {
                              if (slots.length > 1) ids.clear();
                              ids.add(id);
                            } else {
                              ids.remove(id);
                            }
                          }),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Отмена'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Применить'),
              ),
            ],
          );
        },
      ),
    );
    if (ok == true && mounted)
      setState(() {
        slots[index] = ids;
        reviewed = false;
        message = '';
      });
  }

  Future<void> submit(Map<String, String> rows) async {
    if (busy || widget.actor != Role.development || rows.isEmpty) return;
    setState(() {
      busy = true;
      message = 'Обновление…';
    });
    try {
      final connection = config.text.trim();
      await sendReport(connection, rows).timeout(const Duration(seconds: 35));
      if (!mounted) return;
      widget.session.connection = connection;
      message = 'Обновлено строк: ${rows.length}';
    } catch (_) {
      message =
          'Нет подтверждения. Проверьте файл, интернет, ключ и время телефона.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store, actor = widget.actor;
    if (actor != Role.development ||
        !store
            .supplyBranches(actor)
            .any((b) => b.id == 3 && b.name.toLowerCase().contains('лободы')))
      return const AlertDialog(
        title: Text('Филиал Лободы не найден или нет доступа'),
      );
    final catalog = store.supplyCatalog(actor);
    final groups = catalog.storageGroups
        .where(
          (g) =>
              g.branchId == 3 &&
              g.name.trim().toLowerCase() != 'не использовать!',
        )
        .toList();
    final available = groups.expand((g) => g.productIds).toSet();
    final names = {
      for (final p in catalog.products)
        if (available.contains(p.id)) p.id: p.name,
    };
    final session = widget.session;
    final values = [
      for (final slots in session.slots) formatReportRow(groups, slots, names),
    ];
    final rows = {
      for (int i = 0; i < values.length; i++)
        if (values[i].isNotEmpty && !skipped.contains(i)) '${i + 1}': values[i],
    };
    return Dialog(
      insetPadding: const EdgeInsets.all(12),
      child: SafeArea(
        child: Container(
          width: 620,
          padding: const EdgeInsets.all(12),
          child: ListView(
            children: [
              Row(
                children: [
                  const Expanded(child: Text('Лободы · Тара одноразовая')),
                  IconButton(
                    onPressed: busy ? null : () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              const Text(
                'Только «Остаток». Пустые пропускаются. Аналоги идут по порядку через |. Прочерк означает, что данных нет. Склады разделены знаком /. Нажмите строку для выбора товаров на этот сеанс.',
              ),
              TextField(
                controller: config,
                enabled: !busy,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: const InputDecoration(
                  labelText: 'Строка подключения из Apps Script',
                ),
              ),
              ListView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: labels.length,
                itemBuilder: (_, i) {
                  final slots = session.slots[i];
                  final titles = labels[i].split("|");
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Checkbox(
                      value: rows.containsKey('${i + 1}'),
                      onChanged: busy || values[i].isEmpty
                          ? null
                          : (v) => setState(() {
                              if (v == true) {
                                skipped.remove(i);
                              } else {
                                skipped.add(i);
                              }
                            }),
                    ),
                    title: Text('${i + 1}. ${labels[i]}'),
                    subtitle: Text(
                      [
                        if (values[i].isNotEmpty) 'Остаток: ${values[i]}',
                        for (int j = 0; j < slots.length; j++) ...[
                          if (slots.length > 1) '${j + 1}. ${titles[j].trim()}',
                          if (slots[j].isEmpty) 'Выберите товар',
                          for (final id in slots[j])
                            if (!names.containsKey(id) ||
                                expectedProducts[id] != null &&
                                    names[id] != expectedProducts[id])
                              'Артикул $id изменился — пропущен'
                            else ...[
                              names[id]!,
                              for (final g in groups)
                                if (g.productIds.contains(id) &&
                                    g.stock[id]?.quantity != null)
                                  '${g.name}: ${g.stock[id]!.quantity} ${g.stock[id]!.unit}',
                            ],
                        ],
                        if (values[i].isEmpty) 'Нет данных для отправки',
                      ].join('\n'),
                    ),
                    onTap: busy ? null : () => choose(i, names),
                  );
                },
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: reviewed,
                title: const Text('Сверил товары и остатки'),
                onChanged: busy
                    ? null
                    : (v) => setState(() => reviewed = v == true),
              ),
              if (message.isNotEmpty) Text(message),
              FilledButton(
                onPressed: busy || !reviewed || rows.isEmpty
                    ? null
                    : () => submit(rows),
                child: Text('Обновить файл (${rows.length})'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
