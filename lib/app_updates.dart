import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';

import 'platform.dart';

const optimaBuild = 77;
const defaultUpdateUrl = String.fromEnvironment('OPTIMA_UPDATE_URL');

bool validUpdateEndpoint(String value) {
  final uri = Uri.tryParse(value);
  return uri != null &&
      uri.scheme == 'https' &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty &&
      !uri.hasFragment;
}

class UpdateRelease {
  const UpdateRelease(this.code, this.url, this.digest);
  final int code;
  final Uri url;
  final String digest;
  static UpdateRelease? parse(Object? value) {
    if (value is! Map || value['versionCode'] is! int)
      throw const FormatException();
    final code = value['versionCode'] as int;
    if (code <= optimaBuild) return null;
    final url = Uri.parse(value['url'] as String);
    final hash = value['sha256'] as String;
    if (!validUpdateEndpoint(url.toString()) ||
        url.port != 443 ||
        url.hasQuery ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(hash) ||
        !(url.host == 'github.com' &&
                RegExp(
                  r'^/blacknode305/optima/releases/download/[a-zA-Z0-9_.-]+/[a-zA-Z0-9_.-]+\.apk$',
                ).hasMatch(url.path) ||
            url.host == 'raw.githubusercontent.com' &&
                RegExp(
                  r'^/blacknode305/optima/[a-zA-Z0-9_.-]+/apk/[a-zA-Z0-9_.-]+\.apk$',
                ).hasMatch(url.path)))
      throw const FormatException();
    return UpdateRelease(code, url, hash);
  }
}

class AppUpdates {
  AppUpdates(this.device);
  final OptimaPlatform device;
  String endpoint = defaultUpdateUrl;
  bool enabled = true, busy = false;
  Future<Directory> _directory() async {
    final path = await device.attachmentDirectory();
    if (path == null || path.isEmpty) throw const FileSystemException();
    return Directory(path).create(recursive: true);
  }

  Future<File> _file() async =>
      File('${(await _directory()).parent.path}/optima-update.json');
  Future<void> load() async {
    final file = await _file();
    if (await file.exists()) {
      final prefs = jsonDecode(await file.readAsString()) as Map;
      enabled = prefs['auto'] == true;
      endpoint = prefs['url'] as String;
    }
  }

  Future<void> save(bool auto, String url) async {
    final file = await _file();
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(
      jsonEncode({'auto': auto, 'url': url}),
      flush: true,
    );
    await tmp.rename(file.path);
    endpoint = url;
    enabled = auto;
  }

  Future<HttpClientResponse> _get(
    HttpClient client,
    Uri url, {
    bool apk = false,
  }) async {
    for (var i = 0; i < 4; i++) {
      final req = await client.getUrl(url).timeout(const Duration(seconds: 15));
      req.followRedirects = false;
      final res = await req.close().timeout(const Duration(seconds: 20));
      if (res.statusCode == 200) return res;
      final location = res.headers.value(HttpHeaders.locationHeader);
      if (!apk || !res.isRedirect || location == null)
        throw const HttpException('HTTP');
      url = url.resolve(location);
      if (url.scheme != 'https' ||
          url.userInfo.isNotEmpty ||
          url.port != 443 ||
          !{
            'release-assets.githubusercontent.com',
            'objects.githubusercontent.com',
          }.contains(url.host))
        throw const FormatException();
      await res.drain<void>().timeout(const Duration(seconds: 10));
    }
    throw const HttpException('redirects');
  }

  Future<String> check({
    bool manual = false,
    required bool Function() active,
  }) async {
    if (!Platform.isAndroid || busy || (!manual && !enabled)) return '';
    if (!validUpdateEndpoint(endpoint)) return 'Укажите HTTPS-адрес сервера';
    final source = endpoint;
    busy = true;
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    File? part;
    try {
      final res = await _get(client, Uri.parse(source));
      final bytes = <int>[];
      await for (final data in res.timeout(const Duration(seconds: 12))) {
        if (bytes.length + data.length > 16384) throw const FormatException();
        bytes.addAll(data);
      }
      final release = UpdateRelease.parse(jsonDecode(utf8.decode(bytes)));
      if (release == null) return 'Установлена актуальная версия';
      final dir = await _directory();
      final hash = release.digest;
      final key =
          '${hash.substring(0, 8)}-${hash.substring(8, 12)}-${hash.substring(12, 16)}-${hash.substring(16, 20)}-${hash.substring(20, 32)}.apk';
      final file = File('${dir.path}/$key');
      Future<bool> valid(File f) async =>
          await f.exists() &&
          (await sha256.bind(f.openRead()).first).toString() == hash;
      if (!await valid(file)) {
        final download = await _get(client, release.url, apk: true);
        final tmp = part = File('${file.path}.part');
        var count = 0;
        final sink = tmp.openWrite();
        try {
          await sink.addStream(
            download.timeout(const Duration(seconds: 30)).map((chunk) {
              count += chunk.length;
              if (count > 250 * 1024 * 1024 ||
                  source != endpoint ||
                  !manual && !enabled)
                throw const FormatException();
              return chunk;
            }),
          );
        } finally {
          await sink.close();
        }
        if (!await valid(tmp)) return 'Контрольная сумма APK не совпала';
        await tmp.rename(file.path);
      }
      if (!active() || source != endpoint || !manual && !enabled) return '';
      await OptimaPlatform.channel.invokeMethod<void>('openAttachment', {
        'storageKey': key,
        'name': 'Обновить Optima',
        'mimeType': 'application/vnd.android.package-archive',
      });
      return 'Подтвердите обновление в Android';
    } on FormatException {
      return 'Проверьте адрес APK и данные версии на сервере';
    } catch (_) {
      return 'Не удалось получить или открыть обновление';
    } finally {
      client.close(force: true);
      busy = false;
      try {
        if (part != null && await part.exists()) await part.delete();
      } on FileSystemException {}
    }
  }
}

class UpdateSettings extends StatefulWidget {
  const UpdateSettings(this.updates, {super.key});
  final AppUpdates updates;
  @override
  State<UpdateSettings> createState() => _UpdateSettingsState();
}

class _UpdateSettingsState extends State<UpdateSettings> {
  late final url = TextEditingController(text: widget.updates.endpoint);
  late bool auto = widget.updates.enabled;
  String message = '';
  bool saving = false;
  @override
  void dispose() {
    url.dispose();
    super.dispose();
  }

  Future<void> apply(bool check) async {
    final endpoint = url.text.trim();
    if ((check || endpoint.isNotEmpty) && !validUpdateEndpoint(endpoint)) {
      setState(() => message = 'Укажите полный HTTPS-адрес файла версии');
      return;
    }
    setState(() {
      saving = true;
      message = check ? 'Проверка версии…' : '';
    });
    try {
      await widget.updates.save(auto, endpoint);
      final result = check
          ? await widget.updates.check(manual: true, active: () => mounted)
          : 'Настройки сохранены';
      if (mounted)
        setState(
          () => message = result.isEmpty ? 'Проверка уже выполняется' : result,
        );
    } catch (_) {
      if (mounted) setState(() => message = 'Не удалось сохранить настройки');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Обновления Optima'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Автообновление'),
          value: auto,
          onChanged: saving ? null : (v) => setState(() => auto = v),
        ),
        const Text(
          'При входе приложение проверит версию и скачает APK с GitHub. Подтвердите установку в Android.',
        ),
        const SizedBox(height: 16),
        TextField(
          controller: url,
          enabled: !saving,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(
            labelText: 'Адрес файла версии',
            hintText: 'https://…/optima-update.json',
          ),
        ),
        if (message.isNotEmpty) Text(message),
      ],
    ),
    actions: [
      TextButton(
        onPressed: saving ? null : () => Navigator.pop(context),
        child: const Text('Закрыть'),
      ),
      TextButton(
        onPressed: saving ? null : () => apply(true),
        child: const Text('Проверить сейчас'),
      ),
      FilledButton(
        onPressed: saving ? null : () => apply(false),
        child: const Text('Сохранить'),
      ),
    ],
  );
}
