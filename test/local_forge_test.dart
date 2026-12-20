import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:optima/local_forge.dart';
import 'package:optima/main.dart';
import 'package:optima/model.dart';
import 'package:optima/platform.dart';

class _LocalHttpOverrides extends HttpOverrides {}

void main() {
  test('normalizes LocalForge addresses and confines the API key to LAN', () {
    final connection = LocalForgeConnection.parse(
      '192.168.1.10:11434/v1/chat/completions',
      'Bearer local-test-key',
    );
    expect(connection.address.toString(), 'http://192.168.1.10:11434');
    expect(connection.apiKey, 'local-test-key');
    expect(LocalForgeConnection.parse('localhost', 'key').address.port, 11434);
    expect(
      LocalForgeConnection.parse('http://[::1]', 'key').address.host,
      '::1',
    );

    for (final invalid in [
      'https://203.0.113.10',
      'http://192.168.1.10@outside.example',
      'http://192.168.1.10:65536',
      'http://192.168.1.10:abc',
    ]) {
      expect(
        () => LocalForgeConnection.parse(invalid, 'key'),
        throwsA(
          isA<LocalForgeError>().having(
            (error) => error.code,
            'code',
            'aiAddressInvalid',
          ),
        ),
        reason: invalid,
      );
    }
  });

  test(
    'reads split Cyrillic SSE tokens and detects unfinished responses',
    () async {
      final body = utf8.encode(
        ': keepalive\n'
        'data: {"choices":[{"delta":{"role":"assistant"}}]}\n\n'
        'data: {"choices":[{"delta":{"content":"При"}}]}\n\n'
        'data: {"choices":[{"delta":{"content":"вет!"}}]}\n\n'
        'data: [DONE]\n\n',
      );
      expect(
        await decodeLocalForgeEvents(
          Stream.fromIterable(body.map((byte) => [byte])),
        ).toList(),
        ['При', 'вет!'],
      );
      await expectLater(
        decodeLocalForgeEvents(
          Stream.value(utf8.encode('data: {"choices":[]}\n\n')),
        ),
        emitsError(
          isA<LocalForgeError>().having(
            (error) => error.code,
            'code',
            'aiInterrupted',
          ),
        ),
      );
    },
  );

  test(
    'discovers a model and streams the chat through the authenticated API',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final connection = LocalForgeConnection.parse(
        '127.0.0.1:${server.port}',
        'local-test-key',
      );
      final client = HttpOverrides.runWithHttpOverrides(
        () => LocalForgeClient(connection),
        _LocalHttpOverrides(),
      );
      addTearDown(() {
        client.close();
        return server.close(force: true);
      });

      final requests = <(String, String, String?, int, String)>[];
      server.listen((request) async {
        requests.add((
          request.method,
          request.uri.path,
          request.headers.value(HttpHeaders.authorizationHeader),
          request.contentLength,
          await utf8.decoder.bind(request).join(),
        ));
        if (request.uri.path == '/v1/models') {
          request.response.headers.contentType = ContentType.json;
          request.response.write('{"data":[{"id":"qwen3:1.7b"}]}');
        } else {
          request.response.headers.contentType = ContentType(
            'text',
            'event-stream',
            charset: 'utf-8',
          );
          request.response.write(
            'data: {"choices":[{"delta":{"content":"Готово"}}]}\n\n',
          );
          await request.response.flush();
          request.response.write('data: [DONE]\n\n');
        }
        await request.response.close();
      });

      final models = await client.models();
      expect(models, ['qwen3:1.7b']);
      final chunks = await client.reply(models.single, [
        (role: 'user', content: 'Привет'),
      ]).toList();
      expect(chunks, ['Готово']);
      final (get, modelsPath, modelsAuth, _, modelsBody) = requests.first;
      expect(
        (get, modelsPath, modelsAuth, modelsBody),
        ('GET', '/v1/models', 'Bearer local-test-key', ''),
      );
      final (method, path, auth, length, body) = requests.last;
      expect(
        (method, path, auth),
        ('POST', '/v1/chat/completions', 'Bearer local-test-key'),
      );
      expect(length, utf8.encode(body).length);
      expect(
        jsonDecode(body),
        containsPair('messages', [
          {'role': 'user', 'content': 'Привет'},
        ]),
      );
      expect(jsonDecode(body), containsPair('stream', true));
    },
  );

  testWidgets('AI is directly before settings for development', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final store = OptimaStore((_) async {});
    await store.remember(Role.development);
    await tester.pumpWidget(
      OptimaApp(store: store, device: const OptimaPlatform()),
    );
    await tester.pumpAndSettle();

    final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
    expect(
      bar.destinations.cast<NavigationDestination>().map(
        (destination) => destination.label,
      ),
      ['Снабжение', 'Чаты', 'Роли', 'ИИ', 'Настройки'],
    );
    await tester.tap(find.text('ИИ'));
    await tester.pumpAndSettle();
    expect(find.text('LocalForge'), findsOneWidget);
    await tester.tap(find.text('Подключить'));
    await tester.pumpAndSettle();
    expect(find.text('Адрес LAN API'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('personnel cannot access the AI tab', (tester) async {
    final store = OptimaStore((_) async {});
    await store.remember(Role.loader);
    await tester.pumpWidget(
      OptimaApp(store: store, device: const OptimaPlatform()),
    );
    await tester.pumpAndSettle();
    expect(find.text('Настройки'), findsOneWidget);
    expect(find.text('ИИ'), findsNothing);
  });
}
