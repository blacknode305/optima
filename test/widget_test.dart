import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:optima/main.dart';
import 'package:optima/model.dart';
import 'package:optima/platform.dart';

void main() {
  test('demo authentication requires a matching password or explicitly chosen role', () {
    expect(authenticateDemo('director.demo', ''), isNull);
    expect(authenticateDemo('director.demo', demoPassword), isNull);
    expect(authenticateDemo('production.demo', demoPassword), isNull);
    expect(authenticateDemo('driver.demo2', demoPassword), isNull);
    expect(authenticateDemo('driver2', demoPassword), Role.driver2);
    expect(authenticateDemo('supply5', demoPassword), Role.supplySaran);
    expect(authenticateDemo('loader6', demoPassword), Role.loader6);
    expect(
      authenticateDemo('director.demo', 'incorrect', selected: Role.director),
      isNull,
    );
    expect(
      authenticateDemo('director.demo', '', selected: Role.loader),
      isNull,
    );
    expect(authenticateDemo('driver1', '', selected: Role.driver), Role.driver);
  });

  test(
    'only development creates rooms, and selected roles can read and write',
    () async {
      String? saved;
      final store = OptimaStore((value) async => saved = value);
      store.load(
        jsonEncode({
          'language': 'kk',
          'theme': 'dark',
          'messages': ['an old message'],
        }),
      );
      expect(store.language, 'kk');
      expect(store.theme, 'dark');
      expect(Role.values.every((role) => store.roomsFor(role).isEmpty), isTrue);
      expect(
        () => store.createRoom(Role.director, 'Рейс', {Role.driver}),
        throwsA(isA<OptimaError>()),
      );
      await store.createRoom(Role.development, '  Первый   рейс ', {
        Role.driver,
        Role.loader,
      });
      final room = store.roomsFor(Role.driver).single;
      expect(room.name, 'Первый рейс');
      expect(store.roomsFor(Role.development), isEmpty);
      expect(
        () => store.messages(Role.director, room.id),
        throwsA(isA<OptimaError>()),
      );
      expect(
        () => store.send(Role.supply, room.id, 'Скрыто'),
        throwsA(isA<OptimaError>()),
      );
      await store.rename(Role.driver, ' Олег ');
      await store.send(Role.driver, room.id, 'Машина готова.');
      expect(store.unread(Role.loader, room.id), 1);
      await store.open(Role.loader, room.id);
      expect(store.unread(Role.loader, room.id), 0);
      await store.remember(Role.loader);
      final reopened = OptimaStore((_) async {})..load(saved);
      expect(reopened.remembered, Role.loader);
      expect(reopened.profile(Role.driver).name, 'Олег');
      expect(
        reopened.messages(Role.loader, room.id).single.body,
        'Машина готова.',
      );
      expect(reopened.incoming(Role.loader).count, 0);
      expect(saved, isNot(contains(demoPassword)));
    },
  );

  test('only the author can edit a message without changing its identity or read status', () async {
    String? saved;
    final store = OptimaStore((value) async => saved = value);
    await store.createRoom(Role.development, 'Рейс', {
      Role.driver,
      Role.loader,
    });
    final room = store.roomsFor(Role.driver).single;
    await store.send(Role.driver, room.id, 'Выезд в 7:00');
    final original = store.messages(Role.loader, room.id).single;
    expect(original.editedAt, isNull);
    await store.open(Role.loader, room.id);
    await expectLater(
      store.editMessage(
        Role.loader,
        room.id,
        original.id,
        'Подменённое сообщение',
      ),
      throwsA(isA<OptimaError>()),
    );
    await expectLater(
      store.editMessage(
        Role.development,
        room.id,
        original.id,
        'Правка администратора',
      ),
      throwsA(isA<OptimaError>()),
    );
    expect(
      () => store.editMessage(Role.driver, room.id, original.id, '   '),
      throwsA(isA<OptimaError>()),
    );
    await store.editMessage(
      Role.driver,
      room.id,
      original.id,
      ' Выезд в 7:30 ',
    );
    final reloaded = OptimaStore((_) async {})..load(saved);
    final edited = reloaded.messages(Role.loader, room.id).single;
    expect(edited.id, original.id);
    expect(edited.author, original.author);
    expect(edited.sentAt, original.sentAt);
    expect(edited.editedAt, isNotNull);
    expect(edited.body, 'Выезд в 7:30');
    expect(reloaded.unread(Role.loader, room.id), 0);
  });

  test('the developer can manage a chat without joining it and changing roles preserves history', () async {
    final store = OptimaStore((_) async {});
    await store.createRoom(Role.development, 'Рейс', {Role.driver});
    final room = store.roomsFor(Role.driver).single;
    final sent = 'Машина готова';
    await store.send(Role.driver, room.id, sent);
    expect(store.roomsFor(Role.development), isEmpty);
    expect(store.chatListFor(Role.development).single.id, room.id);
    expect(
      () => store.editRoom(Role.driver, room.id, 'Другое название', {
        Role.driver,
      }),
      throwsA(isA<OptimaError>()),
    );
    expect(
      () => store.editRoom(Role.development, room.id, 'Другое название', {}),
      throwsA(isA<OptimaError>()),
    );
    final changed = store.editRoom(
      Role.development,
      room.id,
      '  Второй   рейс ',
      {Role.loader},
    );
    final rejectedSend = expectLater(
      store.send(Role.driver, room.id, 'Доступ уже отозван'),
      throwsA(isA<OptimaError>()),
    );
    await changed;
    await rejectedSend;
    expect(store.roomsFor(Role.driver), isEmpty);
    expect(store.chatListFor(Role.development).single.name, 'Второй рейс');
    expect(store.roomsFor(Role.loader).single.id, room.id);
    expect(store.messages(Role.loader, room.id).single.body, sent);
    expect(
      () => store.messages(Role.development, room.id),
      throwsA(isA<OptimaError>()),
    );
  });

  test(
    'attachment-only messages survive a reload and can get an edited caption',
    () async {
      String? saved;
      final store = OptimaStore((value) async => saved = value);
      await store.createRoom(Role.development, 'Рейсы', {
        Role.driver,
        Role.loader,
      });
      final room = store.roomsFor(Role.driver).single;
      const file = ChatAttachment(
        'a068baba-3fd3-44d5-b863-b6ae680ff800.txt',
        'Маршрут.txt',
        AttachmentKind.file,
        'text/plain',
        104,
      );
      await store.send(Role.driver, room.id, '', attachments: [file]);
      final sent = store.messages(Role.loader, room.id).single;
      expect(sent.body, isEmpty);
      expect(sent.attachments.single.name, 'Маршрут.txt');
      await store.editMessage(
        Role.driver,
        room.id,
        sent.id,
        'Маршрут на сегодня',
      );
      final reopened = OptimaStore((_) async {})..load(saved);
      final message = reopened.messages(Role.loader, room.id).single;
      expect(message.body, 'Маршрут на сегодня');
      expect(message.attachments.single.storageKey, file.storageKey);
      expect(message.attachments.single.bytes, 104);
      await reopened.editMessage(Role.driver, room.id, sent.id, '');
      expect(
        reopened.messages(Role.loader, room.id).single.attachments,
        hasLength(1),
      );
    },
  );

  test('replacing and removing an attachment preserves other copies and releases unused files', () async {
    final store = OptimaStore((_) async {});
    await store.createRoom(Role.development, 'Чат', {Role.driver});
    final room = store.roomsFor(Role.driver).single;
    const one = ChatAttachment(
      'a068baba-3fd3-44d5-b863-b6ae680ff800.txt',
      '1.txt',
      AttachmentKind.file,
      'text/plain',
      10,
    );
    const two = ChatAttachment(
      'a068baba-3fd3-44d5-b863-b6ae680ff801.txt',
      '2.txt',
      AttachmentKind.file,
      'text/plain',
      20,
    );
    await store.send(Role.driver, room.id, '', attachments: [one]);
    await store.send(Role.driver, room.id, '', attachments: [one]);
    final first = store.messages(Role.driver, room.id).first;
    expect(
      await store.editMessage(
        Role.driver,
        room.id,
        first.id,
        '',
        attachments: [two],
      ),
      isEmpty,
    );
    expect(
      (await store.editMessage(
        Role.driver,
        room.id,
        first.id,
        '',
        attachments: [],
      )).single.storageKey,
      two.storageKey,
    );
    expect(store.messages(Role.driver, room.id).first.attachments, isEmpty);
    await expectLater(
      store.deleteRoom(Role.driver, room.id),
      throwsA(isA<OptimaError>()),
    );
    expect(
      (await store.deleteRoom(Role.development, room.id)).single.storageKey,
      one.storageKey,
    );
    expect(store.roomsFor(Role.driver), isEmpty);
    expect(store.incoming(Role.driver).count, 0);
  });

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          OptimaPlatform.channel,
          (call) async => switch (call.method) {
            'notificationsEnabled' || 'locationEnabled' => false,
            _ => null,
          },
        );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(OptimaPlatform.channel, null);
  });

  testWidgets(
    'opens remembered driver directly and shows the location permission',
    (tester) async {
      final store = OptimaStore((_) async {});
      await store.remember(Role.driver2);
      await tester.pumpWidget(
        OptimaApp(store: store, device: const OptimaPlatform()),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('login')), findsNothing);
      expect(find.text('Новый чат'), findsNothing);
      await tester.tap(find.text('Настройки'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Разрешения'),
        160,
        scrollable: find
            .descendant(
              of: find.byKey(const Key('settings')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await Scrollable.ensureVisible(
        tester.element(find.text('Разрешения')),
        alignment: 0.45,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Разрешения'));
      await tester.pumpAndSettle();
      expect(find.text('Геолокация'), findsOneWidget);
      expect(find.text('Уведомления'), findsOneWidget);
    },
  );

  testWidgets(
    'development creates and edits a chat; the author can edit their message',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(500, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final store = OptimaStore((_) async {});
      await tester.pumpWidget(
        OptimaApp(store: store, device: const OptimaPlatform()),
      );
      await tester.pumpAndSettle();
      expect(find.text('Оптима\nПроизводство'), findsOneWidget);

      Future<void> enter(String role) async {
        await tester.tap(find.byTooltip('Выбор роли'));
        await tester.pumpAndSettle();
        final option = find.byKey(ValueKey('demo-$role'));
        if (option.evaluate().isEmpty) {
          await tester.tap(find.text('Управление'));
          await tester.pumpAndSettle();
        }
        await tester.tap(option);
        await tester.pumpAndSettle();
        final login = tester.widget<TextField>(find.byKey(const Key('login')));
        final password = tester.widget<TextField>(
          find.byKey(const Key('password')),
        );
        expect(login.controller?.text, parseRole(role)?.login);
        expect(password.controller?.text, isEmpty);
        await tester.tap(find.text('Войти'));
        await tester.pumpAndSettle();
      }

      await enter('development');
      await tester.tap(find.text('Чаты'));
      await tester.pumpAndSettle();
      expect(find.text('Чатов пока нет.'), findsOneWidget);
      await tester.tap(find.text('Новый чат'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('chat-title')), 'План смены');
      final logistics = find.byKey(const ValueKey('participant-logistics'));
      await Scrollable.ensureVisible(
        tester.element(logistics),
        alignment: 0.45,
      );
      await tester.pumpAndSettle();
      await tester.tap(logistics);
      await tester.tap(find.text('Создать'));
      await tester.pumpAndSettle();
      expect(find.text('План смены'), findsOneWidget);

      await store.rename(Role.development, 'Алексей');
      await tester.tap(find.text('План смены'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('message')),
        'Проверка связи',
      );
      await tester.tap(find.byTooltip('Отправить'));
      await tester.pumpAndSettle();
      expect(find.text('Алексей'), findsOneWidget);
      await tester.tap(find.byTooltip('Изменить сообщение'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('edit-message')),
        'Проверка связи завершена',
      );
      await tester.tap(find.text('Сохранить'));
      await tester.pumpAndSettle();
      expect(find.text('Проверка связи'), findsNothing);
      expect(find.text('Изменено'), findsOneWidget);

      await tester.tap(find.byTooltip('Редактировать чат'));
      await tester.pumpAndSettle();
      expect(find.text('Голосовой чат'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('chat-title')),
        'План второй смены',
      );
      final developer = find.byKey(const ValueKey('participant-development'));
      await tester.ensureVisible(developer);
      await tester.pumpAndSettle();
      await tester.tap(developer);
      final driver = find.byKey(const ValueKey('participant-driver'));
      await Scrollable.ensureVisible(tester.element(driver), alignment: 0.6);
      await tester.pumpAndSettle();
      await tester.tap(driver);
      await tester.tap(find.text('Сохранить'));
      await tester.pumpAndSettle();
      expect(find.text('План второй смены'), findsOneWidget);
      expect(find.byKey(const Key('message')), findsNothing);
      expect(find.byTooltip('Редактировать чат'), findsOneWidget);
      await tester.tap(find.text('Настройки'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Выйти'),
        170,
        scrollable: find
            .descendant(
              of: find.byKey(const Key('settings')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await Scrollable.ensureVisible(
        tester.element(find.text('Выйти')),
        alignment: 0.45,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Выйти'));
      await tester.pumpAndSettle();

      await enter('logistics');
      expect(find.text('Новый чат'), findsNothing);
      expect(find.text('План второй смены'), findsOneWidget);
      expect(find.byTooltip('Редактировать чат'), findsNothing);
      await tester.tap(find.text('План второй смены'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Изменить сообщение'), findsNothing);
      expect(find.text('Разработка'), findsOneWidget);
      expect(find.text('Алексей'), findsOneWidget);
      expect(find.text('Проверка связи завершена'), findsOneWidget);
      expect(find.text('Изменено'), findsOneWidget);
    },
  );

  testWidgets('only deletes a chat when the developer confirms', (
    tester,
  ) async {
    final store = OptimaStore((_) async {});
    await store.createRoom(Role.development, 'План', {Role.driver});
    await store.remember(Role.development);
    await tester.pumpWidget(
      OptimaApp(store: store, device: const OptimaPlatform()),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Чаты'));
    await tester.pumpAndSettle();

    Future<void> openConfirmation() async {
      await tester.tap(find.byTooltip('Редактировать чат'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Удалить чат'));
      await tester.pumpAndSettle();
    }

    await openConfirmation();
    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();
    expect(find.text('План'), findsOneWidget);
    await openConfirmation();
    await tester.tap(find.text('Удалить'));
    await tester.pumpAndSettle();
    expect(find.text('План'), findsNothing);
    expect(store.roomsFor(Role.driver), isEmpty);
  });

  testWidgets('development creates a voice chat using the conference switch', (
    tester,
  ) async {
    final store = OptimaStore((_) async {});
    await store.createRoom(Role.development, 'Текст', {Role.development});
    await store.remember(Role.development);
    await tester.pumpWidget(
      OptimaApp(store: store, device: const OptimaPlatform()),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Чаты'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Новый чат'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('chat-title')), 'Планёрка');
    await tester.tap(find.byKey(const Key('conference-switch')));
    await tester.tap(find.text('Создать'));
    await tester.pumpAndSettle();
    expect(find.text('Планёрка'), findsOneWidget);
    expect(find.text('Голосовой чат'), findsOneWidget);
    final saved = store.chatListFor(Role.development);
    expect(
      saved.singleWhere((room) => room.name == 'Текст').conferenceId,
      isNull,
    );
    final voice = saved.singleWhere((room) => room.name == 'Планёрка');
    expect(voice.conferenceId, matches(RegExp(r'^[a-f0-9]{32}$')));
    await store.editRoom(Role.development, voice.id, 'Новое название', {
      Role.development,
    }, conference: true);
    expect(
      store.roomFor(Role.development, voice.id).conferenceId,
      voice.conferenceId,
    );
  });

  testWidgets('development edits a branch and opens its assigned supply chat', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(500, 900);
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
      (bar.destinations.first as NavigationDestination).label,
      'Снабжение',
    );
    await tester.tap(find.text('Новый филиал'));
    await tester.pumpAndSettle();
    expect(find.textContaining(store.loginFor(Role.supply)), findsNothing);
    Finder field(String label) => find.widgetWithText(TextFormField, label);
    expect(tester.getSize(field('Название филиала')).width, greaterThan(400));
    for (final (label, value) in [
      ('Название филиала', 'Центральный'),
      ('Адрес', 'Лободы 1'),
      ('Город', 'Караганда'),
      ('Контактное лицо', 'Ирина'),
      ('Телефон', '+7 7212 123456'),
    ]) {
      await tester.enterText(field(label), value);
    }
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    final branch = store.supplyBranches(Role.development).single;
    expect(
      store.roomFor(Role.supply, branch.chatId!).name,
      'Снабжение · Центральный',
    );
    await tester.tap(find.text('Центральный'));
    await tester.pumpAndSettle();
    expect(find.textContaining(store.loginFor(Role.supply)), findsNothing);
    expect(find.textContaining('Пароль:'), findsNothing);
    await tester.tap(find.byTooltip('Редактировать филиал'));
    await tester.pumpAndSettle();
    await tester.enterText(field('Контактное лицо'), 'Дана');
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(find.text('Контактное лицо: Дана'), findsOneWidget);
    expect(store.supplyBranches(Role.development).single.chatId, branch.chatId);
    await tester.tap(find.byTooltip('Открыть чат'));
    await tester.pumpAndSettle();
    expect(find.text('Снабжение · Центральный'), findsOneWidget);
    expect(find.byKey(const Key('message')), findsOneWidget);
  });

  testWidgets(
    'roles can be managed and the chat directory shows users with no chats',
    (tester) async {
      String? openedLink;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(OptimaPlatform.channel, (call) async {
            if (call.method == 'openWhatsApp') {
              openedLink = call.arguments as String;
              return true;
            }
            return null;
          });
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(500, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final store = OptimaStore((_) async {});
      await store.remember(Role.development);
      await tester.pumpWidget(
        OptimaApp(store: store, device: const OptimaPlatform()),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Роли'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Новая категория'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('directory-title')),
        'Транспорт',
      );
      await tester.tap(find.text('Создать'));
      await tester.pumpAndSettle();
      final logistics = find.byKey(const ValueKey('directory-role-logistics'));
      await tester.ensureVisible(logistics);
      await tester.tap(logistics);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('directory-login')), 'KT-54');
      await tester.enterText(
        find.byKey(const Key('directory-title')),
        'Диспетчер',
      );
      await tester.enterText(find.byKey(const Key('directory-person')), 'Алия');
      await tester.enterText(
        find.byKey(const Key('directory-phone')),
        '+7 700 123 4567',
      );
      expect(find.byKey(const Key('directory-whatsapp')), findsNothing);
      expect(find.byKey(const Key('directory-password')), findsOneWidget);
      await tester.tap(find.byKey(const Key('directory-parent')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Транспорт').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Сохранить'));
      await tester.pumpAndSettle();
      final category = store.roleDirectory.singleWhere(
        (entry) => entry.name == 'Транспорт',
      );
      expect(
        store.roleDirectory
            .singleWhere((entry) => entry.role == Role.logistics)
            .parent,
        category.id,
      );
      expect(store.chatListFor(Role.development), isEmpty);
      expect(store.loginFor(Role.logistics), 'kt-54');
      final roleActions = find.byKey(
        const ValueKey('directory-actions-logistics'),
      );
      await tester.ensureVisible(roleActions);
      await tester.tap(roleActions);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Открыть WhatsApp'));
      await tester.pumpAndSettle();
      expect(openedLink, 'https://wa.me/77001234567');
      openedLink = null;
      await tester.tap(find.text('Чаты'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Пользователи'));
      await tester.pumpAndSettle();
      final search = find.byKey(const ValueKey('chat-user-search'));
      await tester.enterText(search, 'лИя');
      await tester.pumpAndSettle();
      final contact = find.byKey(const ValueKey('contact-logistics'));
      expect(find.byKey(const ValueKey('contact-development')), findsNothing);
      expect(find.textContaining('kt-54'), findsNothing);
      expect(
        find.descendant(of: contact, matching: find.text('Диспетчер')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: contact,
          matching: find.textContaining('Алия\n+7 700 123 4567'),
        ),
        findsOneWidget,
      );
      await tester.ensureVisible(contact);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('whatsapp-logistics')));
      await tester.pumpAndSettle();
      expect(openedLink, 'https://wa.me/77001234567');
      await tester.enterText(search, 'СпЕт');
      await tester.pumpAndSettle();
      expect(contact, findsOneWidget);
      await tester.tap(contact);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('message')), findsOneWidget);
      expect(store.roomsFor(Role.logistics).single.name, 'Диспетчер');
    },
  );

  testWidgets(
    'an entire nested category can be added, named and shown in the chat',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(500, 950);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final store = OptimaStore((_) async {});
      await store.remember(Role.development);
      await tester.pumpWidget(
        OptimaApp(store: store, device: const OptimaPlatform()),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Чаты'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Новый чат'));
      await tester.pumpAndSettle();
      final group = find.byKey(
        const ValueKey('participant-category-category-personnel'),
      );
      await tester.ensureVisible(group);
      await tester.pumpAndSettle();
      await tester.tap(group);
      await tester.pumpAndSettle();
      final title = find.byKey(const Key('chat-title'));
      expect(tester.widget<TextField>(title).controller?.text, 'Персонал');
      await tester.ensureVisible(title);
      await tester.enterText(title, 'Группа рейсов');
      await tester.tap(find.text('Создать'));
      await tester.pumpAndSettle();
      final room = store.chatListFor(Role.development).single;
      expect(room.categories, {'category-personnel'});
      expect(room.participants, {
        Role.development,
        ...driverRoles,
        ...loaderRoles,
      });
      expect(find.textContaining('Персонал\nУчастников: 9'), findsOneWidget);
      await tester.tap(find.text('Группа рейсов'));
      await tester.pumpAndSettle();
      expect(find.text('Персонал'), findsOneWidget);
      expect(find.byKey(const Key('message')), findsOneWidget);
    },
  );

  testWidgets('notifications show the latest unread message and its sender', (
    tester,
  ) async {
    Map<Object?, Object?>? posted;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(OptimaPlatform.channel, (call) async {
          if (call.method == 'notificationsEnabled') return true;
          if (call.method == 'notifyMessages') {
            posted = call.arguments as Map<Object?, Object?>;
            return true;
          }
          return null;
        });
    final store = OptimaStore((_) async {});
    await store.createRoom(Role.development, 'Склад', {
      Role.supplySaran,
      Role.loader6,
    });
    final room = store.roomsFor(Role.loader6).single;
    await store.rename(Role.loader6, 'Сергей');
    await store.send(Role.loader6, room.id, 'Отгрузка завершена');
    await store.remember(Role.supplySaran);
    await tester.pumpWidget(
      OptimaApp(store: store, device: const OptimaPlatform()),
    );
    await tester.pumpAndSettle();
    expect(posted?['title'], 'Optima · Склад');
    expect(posted?['message'], 'Сергей: Отгрузка завершена');
  });

  testWidgets('groups chat history by date and shows the room participants', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(430, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final now = DateTime.now();
    final older = DateTime(now.year, now.month, now.day - 2, 7);
    final yesterday = DateTime(now.year, now.month, now.day - 1, 7);
    final today = DateTime(now.year, now.month, now.day, 7);
    final dates = [older, yesterday, today, today];
    final timeline = [
      for (var index = 0; index < dates.length; index++)
        {
          'id': index + 2,
          'by': 'loader',
          'body': 'Рейс $index',
          'sentAt': dates[index].millisecondsSinceEpoch,
        },
    ];
    final store = OptimaStore((_) async {})
      ..load(
        jsonEncode({
          'schema': 3,
          'remembered': 'driver',
          'profiles': {
            'loader': {'name': 'Глеб'},
          },
          'seq': 5,
          'rooms': [
            {
              'id': 1,
              'name': 'Рейсы',
              'createdBy': 'development',
              'participants': ['driver', 'loader'],
            },
          ],
          'messages': {'1': timeline},
        }),
      );
    await tester.pumpWidget(
      OptimaApp(store: store, device: const OptimaPlatform()),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Рейсы'));
    await tester.pumpAndSettle();
    final earlierLabel = [
      older.day.toString().padLeft(2, '0'),
      older.month.toString().padLeft(2, '0'),
      older.year.toString(),
    ].join('.');
    expect(find.text(earlierLabel), findsOneWidget);
    expect(find.text('Вчера'), findsOneWidget);
    expect(find.text('Сегодня'), findsOneWidget);
    await tester.tap(find.text('Участников: 2'));
    await tester.pumpAndSettle();
    final dialog = find.byType(AlertDialog);
    expect(
      find.descendant(of: dialog, matching: find.text('Участники')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: dialog, matching: find.text('Водитель 1')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: dialog, matching: find.text('Грузчик 1')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: dialog, matching: find.text('Глеб')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: dialog, matching: find.text('Разработка')),
      findsNothing,
    );
    await tester.tap(find.text('Закрыть'));
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);
  });

  testWidgets(
    'attaches a file, records a voice note and plays it in the chat',
    (tester) async {
      final calls = <String>[];
      var filesPicked = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(OptimaPlatform.channel, (call) async {
            calls.add(call.method);
            return switch (call.method) {
              'notificationsEnabled' => false,
              'pickAttachment' => {
                'storageKey':
                    'a068baba-3fd3-44d5-b863-b6ae680ff80${filesPicked++}.txt',
                'name': filesPicked == 1 ? 'Список.txt' : 'Замена.txt',
                'kind': 'file',
                'mimeType': 'text/plain',
                'bytes': 92,
              },
              'finishVoice' when call.arguments == true => {
                'storageKey': '6efc3fb2-f766-4b6b-9bdf-02ae89c414e9.m4a',
                'name': 'voice.m4a',
                'kind': 'voice',
                'mimeType': 'audio/mp4',
                'bytes': 4048,
              },
              _ => null,
            };
          });
      final store = OptimaStore((_) async {});
      await store.createRoom(Role.development, 'Рейсы', {Role.driver});
      await store.remember(Role.driver);
      await tester.pumpWidget(
        OptimaApp(store: store, device: const OptimaPlatform()),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Рейсы'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Прикрепить'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Файл'));
      await tester.pumpAndSettle();
      expect(find.text('Список.txt'), findsOneWidget);
      await tester.tap(find.byTooltip('Отправить'));
      await tester.pumpAndSettle();
      final room = store.roomsFor(Role.driver).single;
      expect(
        store.messages(Role.driver, room.id).single.attachments.single.kind,
        AttachmentKind.file,
      );

      await tester.tap(find.byTooltip('Изменить сообщение'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Заменить вложение'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Файл'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Сохранить'));
      await tester.pumpAndSettle();
      expect(find.text('Замена.txt'), findsOneWidget);
      expect(find.text('Список.txt'), findsNothing);
      await tester.tap(find.byTooltip('Изменить сообщение'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Убрать вложение'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Сохранить'));
      await tester.pumpAndSettle();
      expect(find.text('Замена.txt'), findsNothing);
      expect(find.text('Вложение удалено'), findsOneWidget);

      await tester.tap(find.byTooltip('Прикрепить'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Записать голос'));
      await tester.pumpAndSettle();
      expect(find.text('Запись голоса'), findsOneWidget);
      await tester.tap(find.text('Остановить запись'));
      await tester.pumpAndSettle();
      expect(find.text('Голосовое сообщение'), findsOneWidget);
      await tester.tap(find.byTooltip('Отправить'));
      await tester.pumpAndSettle();
      expect(
        store.messages(Role.driver, room.id).last.attachments.single.kind,
        AttachmentKind.voice,
      );
      await tester.tap(find.byTooltip('Воспроизвести'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Остановить'));
      await tester.pumpAndSettle();
      expect(
        calls,
        containsAllInOrder([
          'pickAttachment',
          'beginVoice',
          'finishVoice',
          'playAttachment',
          'stopAudio',
        ]),
      );
    },
  );

  testWidgets('a driver can adjust and persist the interface scale', (
    tester,
  ) async {
    String? persisted;
    final store = OptimaStore((value) async {
      persisted = value;
    });
    await store.remember(Role.driver);
    await tester.pumpWidget(
      OptimaApp(store: store, device: const OptimaPlatform()),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Настройки'));
    await tester.pumpAndSettle();
    final slider = find.byKey(const ValueKey('interface-scale'));
    await tester.ensureVisible(slider);
    await tester.pumpAndSettle();
    double navHeight() => tester.getSize(find.byType(NavigationBar)).height;
    final normalHeight = navHeight();
    double textSize() =>
        MediaQuery.textScalerOf(tester.element(slider)).scale(16);
    final normalTextSize = textSize();
    var bounds = tester.getRect(slider);
    await tester.tapAt(Offset(bounds.right - 26, bounds.center.dy));
    await tester.pumpAndSettle();
    expect(store.interfaceScale, 'large');
    expect(navHeight(), greaterThan(normalHeight));
    expect(textSize(), greaterThan(normalTextSize));
    bounds = tester.getRect(slider);
    await tester.tapAt(
      Offset(bounds.left + 26 + (bounds.width - 52) / 3, bounds.center.dy),
    );
    await tester.pumpAndSettle();
    expect(store.interfaceScale, 'small');
    final smallHeight = navHeight();
    final smallTextSize = textSize();
    expect(smallHeight, lessThan(normalHeight));
    expect(smallTextSize, lessThan(normalTextSize));
    bounds = tester.getRect(slider);
    await tester.tapAt(Offset(bounds.left + 26, bounds.center.dy));
    await tester.pumpAndSettle();
    expect(store.interfaceScale, 'compact');
    expect(navHeight(), lessThan(smallHeight));
    expect(textSize(), lessThan(smallTextSize));
    final reloaded = OptimaStore((_) async {})..load(persisted);
    expect(reloaded.interfaceScale, 'compact');
  });

  testWidgets('shows the localized login using the saved language and theme', (
    tester,
  ) async {
    final store = OptimaStore((_) async {})
      ..load('{"theme":"dark","language":"kk"}');
    await tester.pumpWidget(
      OptimaApp(store: store, device: const OptimaPlatform()),
    );
    await tester.pumpAndSettle();
    final brand = find.text('Оптима\nӨндіріс');
    expect(brand, findsOneWidget);
    final theme = Theme.of(tester.element(brand));
    expect(theme.brightness, Brightness.dark);
    expect(theme.drawerTheme.backgroundColor, const Color(0xff102c2e));
    expect(theme.navigationBarTheme.backgroundColor, const Color(0xff102c2e));
    expect(theme.dialogTheme.backgroundColor, const Color(0xff192535));
    expect(theme.dialogTheme.insetPadding?.horizontal, 16);
    expect(find.text('Кіру'), findsOneWidget);
  });
}
