import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:optima/model.dart';

void main() {
  test('changing sign-in ID and setting a password preserves the role and private chats', () async {
    String? saved;
    final store = OptimaStore((data) async => saved = data);
    await store.remember(Role.driver2);
    await store.createRoom(Role.development, 'Рейсы', {Role.driver2});
    Future<void> edit({
      required String login,
      String? password,
      String? link,
    }) => store.saveDirectoryRole(
      Role.development,
      Role.driver2,
      title: 'Водитель',
      name: 'Ерлан',
      phone: '+7 700 123 4567',
      parent: 'category-drivers',
      updatePhoto: false,
      photo: null,
      login: login,
      password: password,
      whatsapp: link,
    );

    await expectLater(edit(login: 'DRIVER1'), throwsA(isA<OptimaError>()));
    await expectLater(
      edit(login: '203', link: 'https://wa.me.evil.example/123'),
      throwsA(isA<OptimaError>()),
    );
    await edit(
      login: '203',
      password: 'local-test-pass',
      link: 'wa.me/77001234567',
    );
    expect(saved, isNot(contains('local-test-pass')));
    expect(store.remembered, isNull);
    expect(store.loginFor(Role.driver2), '203');
    expect(store.profile(Role.driver2).whatsapp, 'https://wa.me/77001234567');
    expect(store.roomsFor(Role.driver2).single.name, 'Рейсы');
    expect(await store.authenticate('driver2', 'local-test-pass'), isNull);
    expect(await store.authenticate('203', '', selected: Role.driver2), isNull);

    final restarted = OptimaStore((_) async {})..load(saved);
    expect(
      await restarted.authenticate('203', 'local-test-pass'),
      Role.driver2,
    );
    expect(await restarted.authenticate('203', 'incorrect'), isNull);
  });

  test('standard PBKDF2 passwords survive backup export and restore', () async {
    final source = OptimaStore((_) async {})
      ..load(
        jsonEncode({
          'schema': 3,
          'accounts': {
            'supply': {
              'login': 'filial-1',
              'password': {
                'algorithm': 'pbkdf2-hmac-sha256',
                'iterations': 600000,
                'salt': 'AAECAwQFBgcICQoLDA0ODw==',
                'hash': 'aOqKcFJInwDDlw6MP7oLuY6Ur2R2HrAn3K4/OYri6XE=',
              },
            },
          },
        }),
      );
    final files = await Directory.systemTemp.createTemp('optima_credentials_');
    addTearDown(() => files.delete(recursive: true));
    final path = await source.exportDatabase(Role.development, files, files);
    final restored = OptimaStore((_) async {});
    await restored.remember(Role.supply);
    final data = await restored.inspectDatabase(Role.development, path);
    await restored.importDatabase(Role.development, data, files);
    expect(restored.remembered, isNull);
    expect(restored.loginFor(Role.supply), 'filial-1');
    expect(restored.hasIndividualPassword(Role.supply), isTrue);
    expect(await restored.authenticate('filial-1', demoPassword), isNull);
    await restored.clearDatabase(Role.development, files);
    expect(
      await restored.authenticate('filial-1', 'correct-horse-2026'),
      Role.supply,
    );
  });
}
