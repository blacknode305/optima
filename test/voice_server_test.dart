import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:optima/conference.dart';
import 'package:optima/model.dart';
import 'package:optima/voice_channel.dart';

import '../server/voice_server.dart';

class _Connection {
  _Connection(this.socket) : input = StreamIterator<dynamic>(socket);
  final WebSocket socket;
  final StreamIterator<dynamic> input;

  void send(Map<String, Object> data) => socket.add(jsonEncode(data));

  Future<dynamic> nextWhere(bool Function(dynamic) check) async {
    while (await input.moveNext().timeout(const Duration(seconds: 4))) {
      final value = input.current;
      final decoded = value is String ? jsonDecode(value) : value;
      if (check(decoded)) return decoded;
    }
    throw StateError('Connection closed before the expected event');
  }

  Future<Map<dynamic, dynamic>> response(String type) async =>
      (await nextWhere((value) => value is Map && value['type'] == type))
          as Map;

  Future<void> close() async {
    await input.cancel();
    await socket.close();
  }
}

void main() {
  test('nearby conference loads for assigned roles and plays live audio while listening', () async {
    final store = OptimaStore((_) async {});
    await store.createRoom(Role.development, 'Рейсы', {
      Role.driver,
      Role.loader,
    }, conference: true);
    final chat = store.roomsFor(Role.driver).single;
    final host = await ConferenceHost.open(
      chat,
      Role.development,
      bindAddress: InternetAddress.loopbackIPv4,
    );
    addTearDown(host.close);
    final name = ConferenceAddress.prefix + chat.conferenceId!;
    Map<String, Object> announcement(String address) => {
      'name': name,
      'host': address,
      'port': host.port,
    };
    final discovered = ConferenceAddress.parse(announcement('192.168.43.1'))!;
    expect(discovered.id, chat.conferenceId);
    expect(ConferenceAddress.parse(announcement('8.8.8.8')), isNull);
    final local = ConferenceAddress(
      discovered.id,
      host.conference.connection.endpoint,
    );
    final driverClient = VoiceServerClient(local.connection(Role.driver));
    final loaderClient = VoiceServerClient(local.connection(Role.loader));
    expect((await loaderClient.list()).single.name, 'Рейсы');
    await expectLater(
      VoiceServerClient(local.connection(Role.supply)).list(),
      throwsA(isA<OptimaError>()),
    );
    await expectLater(
      VoiceServerClient(host.conference.connection).list(),
      throwsA(isA<OptimaError>()),
    );
    Future<_Connection> join(VoiceServerClient client, String name) async {
      final connection = _Connection(await client.connect());
      addTearDown(connection.close);
      connection.send({'op': 'join', 'id': local.id, 'name': name});
      await connection.response('joined');
      return connection;
    }

    final driver = await join(driverClient, 'Алексей');
    final loader = await join(loaderClient, 'Глеб');
    ByteData frame(int sample) {
      final data = ByteData(640);
      for (var index = 0; index < data.lengthInBytes; index += 2) {
        data.setInt16(index, sample, Endian.little);
      }
      return data;
    }

    driver.socket.add(frame(3).buffer.asUint8List());
    driver.send({'op': 'mute', 'muted': false});
    driver.socket.add(frame(510).buffer.asUint8List());
    await loader.nextWhere(
      (value) =>
          value is Map &&
          value['type'] == 'members' &&
          (value['members'] as List).any(
            (member) =>
                member['name'] == 'Алексей' && member['speaking'] == true,
          ),
    );
    final audio =
        await loader.nextWhere((value) => value is List<int>) as List<int>;
    expect(
      ByteData.sublistView(Uint8List.fromList(audio))
          .getInt16(0, Endian.little),
      510,
    );

    driver.send({'op': 'mute', 'muted': true});
    driver.socket.add(frame(5).buffer.asUint8List());
    driver.send({'op': 'mute', 'muted': false});
    driver.socket.add(frame(610).buffer.asUint8List());
    final next =
        await loader.nextWhere((value) => value is List<int>) as List<int>;
    expect(
      ByteData.sublistView(Uint8List.fromList(next)).getInt16(0, Endian.little),
      610,
    );
    await host.close();
    await loader.response('closed');
  });

  test('WebSocket voice authorizes roles, relays PCM, and closes a removed channel', () async {
    final listener = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final keys = {
      for (final role in voiceRoles) role: 'optima-loopback-test-role-' + role,
    };
    final server = VoiceServer(listener, keys);
    addTearDown(server.close);
    final url = 'ws://127.0.0.1:' + listener.port.toString() + '/voice';
    Future<_Connection> connect(String role) async {
      final socket = await WebSocket.connect(
        url,
        headers: {HttpHeaders.authorizationHeader: 'Bearer ' + keys[role]!},
      );
      final connection = _Connection(socket);
      addTearDown(connection.close);
      return connection;
    }

    final developer = await connect('development');
    final driver = await connect('driver');
    final loader = await connect('loader');
    final supply = await connect('supply');
    const id = 'voice_test_channel_123456789';
    final config = {
      'op': 'put',
      'id': id,
      'name': 'Рейсы',
      'roles': ['driver', 'loader'],
    };
    supply.send(config);
    await supply.response('error');
    developer.send(config);
    await developer.response('saved');
    supply.send({'op': 'list'});
    expect((await supply.response('rooms'))['rooms'], isEmpty);
    supply.send({'op': 'join', 'id': id});
    await supply.response('error');
    driver.send({'op': 'list'});
    expect((await driver.response('rooms'))['rooms'], hasLength(1));
    driver.send({'op': 'join', 'id': id, 'name': 'Тест'});
    await driver.response('joined');
    loader.send({'op': 'join', 'id': id});
    await loader.response('joined');
    driver.send({'op': 'mute', 'muted': false});
    await driver.nextWhere(
      (value) =>
          value is Map &&
          value['type'] == 'members' &&
          (value['members'] as List).any(
            (member) => member['role'] == 'driver' && member['muted'] == false,
          ),
    );
    final audio = ByteData(640);
    audio.setInt16(0, 593, Endian.little);
    driver.socket.add(audio.buffer.asUint8List());
    final received =
        await loader.nextWhere((value) => value is List<int>) as List<int>;
    expect(
      ByteData.sublistView(Uint8List.fromList(received))
          .getInt16(0, Endian.little),
      593,
    );
    developer.send({'op': 'remove', 'id': id});
    await developer.response('saved');
    await loader.response('closed');
    await driver.response('closed');
    loader.send({'op': 'list'});
    expect((await loader.response('rooms'))['rooms'], isEmpty);
  });
}
