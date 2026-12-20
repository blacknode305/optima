import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:optima/model.dart';

void main() {
  test('development orders categories, assigns a role, and keeps the account and chats', () async {
    String? data;
    final store = OptimaStore((json) async => data = json);
    final oldTitle = store.customRoleTitle(Role.driver2);
    expect(oldTitle, isEmpty);
    await expectLater(
      () => store.saveRoleCategory(Role.driver2, name: 'Участок', parent: null),
      throwsA(isA<OptimaError>()),
    );
    await store.createRoom(Role.development, 'Рейсы', {Role.driver2});
    final room = store.roomsFor(Role.driver2).single;
    await store.send(Role.driver2, room.id, 'Погрузка');
    await store.saveRoleCategory(
      Role.development,
      name: 'Транспорт',
      parent: null,
    );
    final transport = store.roleDirectory.singleWhere(
      (entry) => entry.name == 'Транспорт',
    );
    await store.saveRoleCategory(
      Role.development,
      name: 'Перевозки',
      parent: transport.id,
    );
    final freight = store.roleDirectory.singleWhere(
      (entry) => entry.name == 'Перевозки',
    );
    await expectLater(
      store.saveRoleCategory(
        Role.development,
        id: transport.id,
        name: 'Транспорт',
        parent: freight.id,
      ),
      throwsA(isA<OptimaError>()),
    );
    await store.moveDirectoryEntry(Role.development, transport.id, -1);
    expect(
      store.roleDirectory
          .where((entry) => entry.parent == null)
          .map((entry) => entry.id),
      ['category-management', transport.id, 'category-personnel'],
    );
    await store.saveDirectoryRole(
      Role.development,
      Role.driver2,
      title: 'Водитель фургона',
      name: 'Ерлан',
      phone: '+7 700 123 4567',
      parent: freight.id,
      updatePhoto: true,
      photo: Uint8List.fromList([1, 2, 3]),
    );
    await expectLater(
      store.deleteRoleCategory(Role.development, freight.id),
      throwsA(isA<OptimaError>()),
    );
    final restarted = OptimaStore((_) async {})..load(data);
    final driver = restarted.roleDirectory.singleWhere(
      (entry) => entry.role == Role.driver2,
    );
    expect(driver.parent, freight.id);
    expect(driver.name, 'Водитель фургона');
    expect(restarted.profile(Role.driver2).name, 'Ерлан');
    expect(restarted.profile(Role.driver2).phone, '+7 700 123 4567');
    expect(restarted.profile(Role.driver2).photo, 'AQID');
    expect(authenticateDemo('driver2', demoPassword), Role.driver2);
    expect(restarted.messages(Role.driver2, room.id).single.body, 'Погрузка');
  });
}
