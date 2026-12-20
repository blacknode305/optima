import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'model.dart';
import 'voice_channel.dart';
import 'voice_server.dart';

class ConferenceAddress {
  const ConferenceAddress(this.id, this.endpoint);

  static const prefix = 'optima-';
  static final _idPattern = RegExp(r'^[a-f0-9]{32}$');
  final String id;
  final Uri endpoint;

  static ConferenceAddress? parse(Object? event) {
    if (event is! Map) return null;
    final service = event['name'];
    final host = event['host'];
    final port = event['port'];
    if (service is! String ||
        !service.startsWith(prefix) ||
        host is! String ||
        port is! int ||
        port < 1 ||
        port > 65535)
      return null;
    final id = service.substring(prefix.length);
    final ip = InternetAddress.tryParse(host);
    if (!_idPattern.hasMatch(id) ||
        ip == null ||
        ip.type != InternetAddressType.IPv4 ||
        ip.isLoopback ||
        !VoiceConnection.isLocalAddress(host))
      return null;
    return ConferenceAddress(
      id,
      Uri(scheme: 'ws', host: host, port: port, path: '/voice'),
    );
  }

  VoiceConnection connection(Role role) =>
      VoiceConnection(endpoint, _demoKey(id, role));
}

// Prototype roles use the same shared demo login on every device.
String _demoKey(String id, Role role) => base64Url
    .encode(utf8.encode('$id:${role.login}:$demoPassword'))
    .replaceAll('=', '');

class ActiveConference {
  const ActiveConference(this.room, this.connection);

  final VoiceRoom room;
  final VoiceConnection connection;
}

class ConferenceHost {
  ConferenceHost._(this.conference, this.port, this._server);

  final ActiveConference conference;
  final int port;
  final VoiceServer _server;

  static Future<ConferenceHost> open(
    ChatRoom chat,
    Role role, {
    InternetAddress? bindAddress,
    String category = '',
  }) async {
    final id = chat.conferenceId;
    if (id == null ||
        (!chat.participants.contains(role) &&
            !OptimaStore.canEditRoom(role, chat))) {
      throw const OptimaError('noAccess');
    }
    final listener = await HttpServer.bind(
      bindAddress ?? InternetAddress.anyIPv4,
      0,
    );
    final server = VoiceServer(
      listener,
      {
        for (final member in chat.participants.where(activeRoles.contains))
          member.name: _demoKey(id, member),
      },
      localRoom: (id: id, name: chat.name),
      localCategory: category,
    );
    final address = ConferenceAddress(
      id,
      Uri(
        scheme: 'ws',
        host: InternetAddress.loopbackIPv4.address,
        port: listener.port,
        path: '/voice',
      ),
    );
    return ConferenceHost._(
      ActiveConference(
        VoiceRoom(id, chat.name, 0, category: category),
        address.connection(role),
      ),
      listener.port,
      server,
    );
  }

  Future<void> close() => _server.close();
}

class ConferenceDiscovery {
  static const channel = MethodChannel(
    'com.blacknode.optima/conference-discovery',
  );

  void listen({
    required void Function(ConferenceAddress) found,
    required void Function(String) lost,
    required void Function(bool) failed,
  }) {
    channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'found':
          final address = ConferenceAddress.parse(call.arguments);
          if (address != null) found(address);
        case 'lost':
          final service = call.arguments;
          if (service is String &&
              service.startsWith(ConferenceAddress.prefix)) {
            lost(service.substring(ConferenceAddress.prefix.length));
          }
        case 'discoveryFailed':
          failed(call.arguments == 'advertise');
      }
    });
  }

  Future<void> browse() => channel.invokeMethod<void>('browse');
  Future<void> stopBrowsing() => channel.invokeMethod<void>('stopBrowsing');
  Future<void> advertise(ConferenceHost host) =>
      channel.invokeMethod<void>('advertise', {
        'name': ConferenceAddress.prefix + host.conference.room.id,
        'port': host.port,
      });
  Future<void> stopAdvertising() =>
      channel.invokeMethod<void>('stopAdvertising');
  void detach() => channel.setMethodCallHandler(null);
}
