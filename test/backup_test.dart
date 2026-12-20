import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:optima/model.dart';

void main() {
  test(
    'upgrade clears old chats once and keeps newly created chats after restart',
    () async {
      final media = await Directory.systemTemp.createTemp(
        'optima_legacy_test_',
      );
      addTearDown(() => media.delete(recursive: true));
      await File.fromUri(media.uri.resolve('old-attachment.txt'))
          .writeAsString('old data');
      String? output;
      final store = OptimaStore((value) async => output = value);
      store.load(
        jsonEncode({
          'schema': 2,
          'seq': 1,
          'remembered': 'development',
          'theme': 'dark',
          'profiles': {
            'development': {'name': 'Администратор'},
          },
          'rooms': [
            {
              'id': 1,
              'name': 'Старый чат',
              'createdBy': 'development',
              'participants': ['development'],
            },
          ],
          'messages': <String, Object>{},
        }),
      );
      expect(store.remembered, isNull);
      expect(store.chatListFor(Role.development), isEmpty);
      expect(store.profile(Role.development).name, 'Администратор');
      expect(await store.finishLegacyChatReset(() async => media.path), isTrue);
      expect(await media.list().toList(), isEmpty);
      expect(jsonDecode(output!)['schema'], 3);
      await store.createRoom(Role.development, 'Новый чат', {Role.development});
      final restarted = OptimaStore((_) async {})..load(output);
      expect(
        await restarted.finishLegacyChatReset(() async => media.path),
        isFalse,
      );
      expect(restarted.chatListFor(Role.development).single.name, 'Новый чат');
    },
  );

  test('Optima backup moves chat files, rejects broken input and safely clears data', () async {
    final root = await Directory.systemTemp.createTemp('optima_backup_test_');
    addTearDown(() => root.delete(recursive: true));
    final oldFiles = await Directory.fromUri(root.uri.resolve('old/')).create();
    final newFiles = await Directory.fromUri(root.uri.resolve('new/')).create();
    final staging = Directory.fromUri(root.uri.resolve('backup/'));
    final source = OptimaStore((_) async {});
    await source.createRoom(Role.development, 'Нуркена', {
      Role.supplyNurkena,
      Role.loader6,
    });
    final room = source.roomsFor(Role.loader6).single;
    await source.rename(Role.loader6, 'Ерлан');
    await source.saveDirectoryRole(
      Role.development,
      Role.loader6,
      title: 'Старший грузчик',
      name: 'Ерлан',
      phone: '+7 700 123 4567',
      parent: 'category-loaders',
      updatePhoto: false,
      photo: null,
    );
    await source.saveSupplyBranch(
      Role.development,
      name: 'Филиал',
      address: 'Нуркена 12',
      city: 'Караганда',
      contact: 'Ерлан',
      phone: '+7 700 123-45-67',
      supplier: Role.supplyNurkena,
      chatTitle: 'Снабжение · Филиал',
    );
    const original = ChatAttachment(
      '886802d1-228c-407f-9e4f-2adf22c88610.txt',
      'report.txt',
      AttachmentKind.file,
      'text/plain',
      4,
    );
    await File.fromUri(oldFiles.uri.resolve(original.storageKey))
        .writeAsString('test');
    await source.send(Role.loader6, room.id, 'Готово', attachments: [original]);
    await expectLater(
      source.exportDatabase(Role.loader6, staging, oldFiles),
      throwsA(isA<OptimaError>()),
    );
    final file = await source.exportDatabase(
      Role.development,
      staging,
      oldFiles,
    );

    var failWrite = false;
    final target = OptimaStore((_) async {
      if (failWrite) throw StateError('Storage failure');
    });
    await target.preference('theme', 'dark');
    await target.createRoom(Role.development, 'Текущий', {Role.driver2});
    await File.fromUri(newFiles.uri.resolve(original.storageKey))
        .writeAsString('keep');
    await target.send(
      Role.driver2,
      target.roomsFor(Role.driver2).single.id,
      '',
      attachments: [original],
    );
    final invalid = await File.fromUri(root.uri.resolve('invalid.json'))
        .writeAsString('{"version":1}');
    await expectLater(
      target.inspectDatabase(Role.development, invalid),
      throwsA(isA<OptimaError>()),
    );
    final backup = await target.inspectDatabase(Role.development, file);
    expect((backup.rooms, backup.messages), (2, 1));
    expect(target.roomsFor(Role.driver2).single.name, 'Текущий');

    failWrite = true;
    await expectLater(
      target.importDatabase(Role.development, backup, newFiles),
      throwsStateError,
    );
    expect(target.roomsFor(Role.driver2).single.name, 'Текущий');
    expect(await newFiles.list().toList(), hasLength(1));
    expect(
      await File.fromUri(newFiles.uri.resolve(original.storageKey))
          .readAsString(),
      'keep',
    );
    failWrite = false;
    expect(
      await target.importDatabase(Role.development, backup, newFiles),
      isTrue,
    );
    final current = target.messages(Role.supplyNurkena, room.id).single;
    expect(current.body, 'Готово');
    expect(target.profile(Role.loader6).name, 'Ерлан');
    expect(target.profile(Role.loader6).phone, '+7 700 123 4567');
    expect(target.customRoleTitle(Role.loader6), 'Старший грузчик');
    final branch = target.supplyBranches(Role.development).single;
    expect(branch.name, 'Филиал');
    expect(
      target.roomFor(Role.supplyNurkena, branch.chatId!).name,
      'Снабжение · Филиал',
    );
    final restored = current.attachments.single;
    expect(restored.storageKey, isNot(original.storageKey));
    expect(
      await File.fromUri(newFiles.uri.resolve(restored.storageKey))
          .readAsString(),
      'test',
    );
    expect(await newFiles.list().toList(), hasLength(1));

    await expectLater(
      target.clearDatabase(Role.loader6, newFiles),
      throwsA(isA<OptimaError>()),
    );
    expect(await target.clearDatabase(Role.development, newFiles), isTrue);
    expect(await newFiles.list().toList(), isEmpty);
    expect(target.chatListFor(Role.development), isEmpty);
    expect(target.supplyBranches(Role.development), isEmpty);
    expect(target.profile(Role.loader6).name, isEmpty);
    expect(target.theme, 'dark');
  });
}
