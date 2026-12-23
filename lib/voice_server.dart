import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'model.dart';

final voiceRoles = activeRoles.map((role) => role.name).toList(growable: false);
const _samples = 320;
const _frameBytes = _samples * 2;
final _channelId = RegExp(r'^[a-zA-Z0-9_-]{24,64}$');

class _Channel {
  const _Channel(this.id, this.name, this.roles, {this.category = ''});
  final String id;
  final String name;
  final Set<String> roles;
  final String category;

  static _Channel? parse(Object? input) {
    if (input is! Map) return null;
    final id = input['id'];
    final name = input['name'];
    final roles = input['roles'];
    if (id is! String ||
        !_channelId.hasMatch(id) ||
        name is! String ||
        name.trim().isEmpty ||
        name.length > 70 ||
        roles is! List ||
        roles.isEmpty ||
        roles.length > voiceRoles.length ||
        !roles.every(voiceRoles.contains))
      return null;
    return _Channel(id, name.trim(), roles.cast<String>().toSet());
  }

  Map<String, Object> toJson() => {
    'id': id,
    'name': name,
    'roles': roles.toList(),
    if (category.isNotEmpty) 'category': category,
  };
}

class _Peer {
  _Peer(this.id, this.role, this.socket);

  final int id;
  final String role;
  final WebSocket socket;
  final frames = Queue<ByteData>();
  String? channel;
  String name = '';
  bool muted = true;
  bool speaking = false;
  int speakingUntil = 0;

  void send(Map<String, Object> data) => sendFrame(jsonEncode(data));

  void sendFrame(Object data) {
    if (socket.readyState != WebSocket.open) return;
    try {
      socket.add(data);
    } on StateError {
      // The socket can finish closing before the stream reports it.
    }
  }

  void append(List<int> bytes) {
    if (channel == null || muted || bytes.length != _frameBytes) return;
    if (frames.length == 6) frames.removeFirst();
    frames.add(ByteData.sublistView(Uint8List.fromList(bytes)));
  }
}

class VoiceServer {
  VoiceServer(
    this._server,
    Map<String, String> keys, {
    File? catalog,
    this.updateFile,
    ({String id, String name})? localRoom,
    String localCategory = '',
  }) : _rolesByKey = {for (final entry in keys.entries) entry.value: entry.key},
       _catalog = catalog,
       _local = localRoom != null {
    if (localRoom != null) {
      _channels[localRoom.id] = _Channel(
        localRoom.id,
        localRoom.name,
        keys.keys.toSet(),
        category: localCategory,
      );
    }
    if (catalog != null && catalog.existsSync()) {
      final records = jsonDecode(catalog.readAsStringSync()) as List;
      for (final record in records) {
        final channel = _Channel.parse(record);
        if (channel != null) _channels[channel.id] = channel;
      }
    }
    _server.listen(_upgrade);
    _clock = Timer.periodic(const Duration(milliseconds: 20), (_) => _mix());
  }

  final HttpServer _server;
  final Map<String, String> _rolesByKey;
  final File? _catalog;
  final File? updateFile;
  final bool _local;
  late final Timer _clock;
  var _channels = <String, _Channel>{};
  final _peers = <_Peer>{};
  Future<void> _writes = Future.value();
  Future<void>? _closing;
  final _age = Stopwatch()..start();
  int _sequence = 0;

  Future<void> _upgrade(HttpRequest request) async {
    if (request.method == 'GET' &&
        request.uri.path == '/optima-update.json' &&
        updateFile != null) {
      final response = request.response;
      try {
        if (await updateFile!.length() > 16384) throw const FormatException();
        final release = jsonDecode(await updateFile!.readAsString()) as Map;
        response.headers.contentType = ContentType.json;
        response.headers.set('Cache-Control', 'no-store');
        response.write(
          jsonEncode({
            for (final k in ['versionCode', 'url', 'sha256']) k: release[k],
          }),
        );
      } catch (_) {
        response.statusCode = 404;
      }
      await response.close();
      return;
    }
    if (request.uri.path != '/voice' ||
        !WebSocketTransformer.isUpgradeRequest(request)) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }
    final access =
        request.headers[HttpHeaders.authorizationHeader]?.singleOrNull;
    final role = access != null && access.startsWith('Bearer ')
        ? _rolesByKey[access.substring(7)]
        : null;
    if (role == null) {
      request.response.statusCode = HttpStatus.unauthorized;
      await request.response.close();
      return;
    }
    final socket = await WebSocketTransformer.upgrade(
      request,
      compression: CompressionOptions.compressionOff,
      maxPayloadLength: 16384,
    );
    socket.pingInterval = const Duration(seconds: 15);
    final peer = _Peer(++_sequence, role, socket);
    _peers.add(peer);
    socket.listen(
      (event) {
        if (event is List<int>) {
          peer.append(event);
        } else if (event is String) {
          unawaited(_control(peer, event));
        }
      },
      onDone: () => _drop(peer),
      onError: (Object _) => _drop(peer),
    );
  }

  Future<void> _control(_Peer peer, String event) async {
    try {
      final input = jsonDecode(event);
      if (input is! Map) {
        peer.send({'type': 'error'});
        return;
      }
      switch (input['op']) {
        case 'list':
          peer.send({
            'type': 'rooms',
            'rooms': [
              for (final room in _channels.values)
                if (room.roles.contains(peer.role))
                  {...room.toJson(), 'count': _connected(room.id).length},
            ],
          });
        case 'put' when !_local && peer.role == 'development':
          final room = _Channel.parse(input);
          if (room == null) {
            peer.send({'type': 'error'});
            return;
          }
          await _change(room.id, room);
          peer.send({'type': 'saved'});
        case 'remove' when !_local && peer.role == 'development':
          final id = input['id'];
          if (id is! String || !_channelId.hasMatch(id)) {
            peer.send({'type': 'error'});
            return;
          }
          await _change(id, null);
          peer.send({'type': 'saved'});
        case 'join':
          final room = _channels[input['id']];
          if (room == null || !room.roles.contains(peer.role)) {
            peer.send({'type': 'error'});
            return;
          }
          final previous = peer.channel;
          final name = input['name'];
          peer.name = name is String && name.length <= 70 ? name.trim() : '';
          peer.channel = room.id;
          peer.muted = true;
          peer.speaking = false;
          peer.speakingUntil = 0;
          peer.frames.clear();
          if (previous != null && previous != room.id) _roster(previous);
          peer.send({'type': 'joined', 'room': room.toJson()});
          _roster(room.id);
        case 'mute':
          if (peer.channel != null && input['muted'] is bool) {
            peer.muted = input['muted'] as bool;
            if (peer.muted) {
              peer.speaking = false;
              peer.speakingUntil = 0;
            }
            _roster(peer.channel!);
          }
        default:
          peer.send({'type': 'error'});
      }
    } on Exception {
      peer.send({'type': 'error'});
    }
  }

  Future<void> _change(String id, _Channel? channel) {
    final action = _writes.then((_) async {
      final draft = Map<String, _Channel>.of(_channels);
      if (channel == null) {
        draft.remove(id);
      } else {
        draft[id] = channel;
      }
      final destination = _catalog;
      if (destination != null) {
        final pending = File(destination.path + '.next');
        await pending.writeAsString(
          jsonEncode(draft.values.map((room) => room.toJson()).toList()),
          flush: true,
        );
        await pending.rename(destination.path);
      }
      _channels = draft;
      for (final peer in _connected(id)) {
        if (channel == null || !channel.roles.contains(peer.role)) {
          peer.channel = null;
          peer.frames.clear();
          peer.send({'type': 'closed'});
        } else {
          peer.send({'type': 'room', 'room': channel.toJson()});
        }
      }
      _roster(id);
    });
    _writes = action.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return action;
  }

  List<_Peer> _connected(String id) => _peers
      .where(
        (peer) =>
            peer.channel == id && peer.socket.readyState == WebSocket.open,
      )
      .toList();

  void _roster(String id) {
    final connected = _connected(id);
    final roster = {
      'type': 'members',
      'members': [
        for (final peer in connected)
          {
            'id': peer.id,
            'name': peer.name,
            'role': peer.role,
            'muted': peer.muted,
            'speaking': peer.speaking,
          },
      ],
    };
    for (final peer in connected) {
      peer.send(roster);
    }
  }

  void _drop(_Peer peer) {
    if (!_peers.remove(peer)) return;
    if (peer.channel case final String id) _roster(id);
  }

  void _mix() {
    final rooms = <String, List<_Peer>>{};
    for (final peer in _peers) {
      final id = peer.channel;
      if (id != null && peer.socket.readyState == WebSocket.open) {
        rooms.putIfAbsent(id, () => []).add(peer);
      }
    }
    for (final members in rooms.values) {
      final inputs = {
        for (final peer in members)
          if (peer.frames.isNotEmpty) peer: peer.frames.removeFirst(),
      };
      final now = _age.elapsedMilliseconds;
      var changed = false;
      for (final peer in members) {
        final frame = inputs[peer];
        if (!peer.muted && frame != null && _hasVoice(frame)) {
          peer.speakingUntil = now + 350;
        }
        final speaking = !peer.muted && now < peer.speakingUntil;
        if (speaking != peer.speaking) {
          peer.speaking = speaking;
          changed = true;
        }
      }
      if (changed) _roster(members.first.channel!);
      if (inputs.isEmpty || members.length < 2) continue;
      final total = Int32List(_samples);
      for (final source in inputs.values) {
        for (var i = 0; i < _samples; i++) {
          total[i] += source.getInt16(i * 2, Endian.little);
        }
      }
      for (final peer in members) {
        final self = inputs[peer];
        final others = inputs.length - (self == null ? 0 : 1);
        if (others == 0) continue;
        final frame = ByteData(_frameBytes);
        for (var i = 0; i < _samples; i++) {
          final own = self?.getInt16(i * 2, Endian.little) ?? 0;
          frame.setInt16(
            i * 2,
            (total[i] - own).clamp(-32768, 32767),
            Endian.little,
          );
        }
        peer.sendFrame(frame.buffer.asUint8List());
      }
    }
  }

  bool _hasVoice(ByteData frame) {
    var total = 0;
    for (var i = 0; i < _samples; i += 4) {
      total += frame.getInt16(i * 2, Endian.little).abs();
    }
    return total > 220 * (_samples ~/ 4);
  }

  Future<void> close() => _closing ??= _stop();

  Future<void> _stop() async {
    _clock.cancel();
    final peers = _peers.toList();
    _peers.clear();
    for (final peer in peers) {
      peer.send({'type': 'closed'});
      unawaited(peer.socket.close(WebSocketStatus.goingAway));
    }
    await _server.close(force: true);
  }
}
