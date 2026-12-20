import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'model.dart';
import 'role_directory_page.dart';
import 'strings.dart';

class VoiceRoom {
  const VoiceRoom(this.id, this.name, this.count, {this.category = ''});
  final String id;
  final String name;
  final int count;
  final String category;

  static VoiceRoom? parse(Object? value) {
    if (value is! Map || value['id'] is! String || value['name'] is! String)
      return null;
    return VoiceRoom(
      value['id'] as String,
      value['name'] as String,
      value['count'] is int ? value['count'] as int : 0,
      category: value['category'] is String ? value['category'] as String : '',
    );
  }
}

class VoiceServerClient {
  const VoiceServerClient(this.connection);
  final VoiceConnection connection;

  Future<WebSocket> connect() async {
    try {
      final socket = await WebSocket.connect(
        connection.endpoint.toString(),
        headers: {HttpHeaders.authorizationHeader: 'Bearer ' + connection.key},
        compression: CompressionOptions.compressionOff,
      ).timeout(const Duration(seconds: 6));
      socket.pingInterval = const Duration(seconds: 15);
      return socket;
    } on Exception {
      throw const OptimaError('voiceServerUnavailable');
    }
  }

  Future<Json> _request(Json body, String expected) async {
    final socket = await connect();
    try {
      socket.add(jsonEncode(body));
      final reply = await socket.first.timeout(const Duration(seconds: 5));
      final data = reply is String ? jsonDecode(reply) : null;
      if (data is! Json || data['type'] != expected)
        throw const OptimaError('voiceServerUnavailable');
      return data;
    } on Exception {
      throw const OptimaError('voiceServerUnavailable');
    } finally {
      unawaited(socket.close());
    }
  }

  Future<List<VoiceRoom>> list() async {
    final result = await _request({'op': 'list'}, 'rooms');
    final rooms = result['rooms'];
    return rooms is List
        ? rooms.map(VoiceRoom.parse).whereType<VoiceRoom>().toList()
        : [];
  }
}

class ConferenceAudio extends StatefulWidget {
  const ConferenceAudio({
    required this.room,
    required this.connection,
    required this.store,
    required this.role,
    super.key,
  });

  final VoiceRoom room;
  final VoiceConnection connection;
  final OptimaStore store;
  final Role role;

  @override
  State<ConferenceAudio> createState() => _ConferenceAudioState();
}

class _ConferenceAudioState extends State<ConferenceAudio> {
  static const _audio = MethodChannel('com.blacknode.optima/live-voice');
  WebSocket? _socket;
  StreamSubscription<dynamic>? _events;
  Timer? _joinTimer;
  bool _active = false;
  bool _muted = true;
  bool _busyMic = false;
  bool _closed = false;
  bool _wantMic = false;
  String? _error;
  List<Json> _members = [];

  String _t(String key) => translate(widget.store.language, key);

  @override
  void initState() {
    super.initState();
    _audio.setMethodCallHandler((call) async {
      final data = call.arguments;
      final socket = _socket;
      if (call.method == 'pcm' &&
          data is Uint8List &&
          _active &&
          !_muted &&
          _wantMic &&
          socket != null &&
          socket.readyState == WebSocket.open) {
        _send(data);
      }
    });
    unawaited(_join());
  }

  @override
  void dispose() {
    _audio.setMethodCallHandler(null);
    _close();
    super.dispose();
  }

  Future<void> _join() async {
    try {
      final socket = await VoiceServerClient(widget.connection).connect();
      if (!mounted || _closed) {
        unawaited(socket.close());
        return;
      }
      _socket = socket;
      _events = socket.listen(
        _receive,
        onDone: () => _close('voiceDisconnected'),
        onError: (Object _) => _close(_connectionError),
      );
      socket.add(
        jsonEncode({
          'op': 'join',
          'id': widget.room.id,
          'name': widget.store.profile(widget.role).name,
        }),
      );
      _joinTimer = Timer(
        const Duration(seconds: 6),
        () => _close(_connectionError),
      );
    } on Exception {
      _close(_connectionError);
    }
  }

  void _receive(dynamic event) {
    if (_closed) return;
    if (event is List<int>) {
      if (_active && event.length == 640) {
        unawaited(
          _audio
              .invokeMethod<void>('play', Uint8List.fromList(event))
              .catchError((Object _) {}),
        );
      }
      return;
    }
    if (event is! String) return;
    try {
      final decoded = jsonDecode(event);
      if (decoded is! Json) return;
      switch (decoded['type']) {
        case 'joined':
          _joinTimer?.cancel();
          unawaited(_startAudio());
        case 'members':
          final members = decoded['members'];
          if (members is List && mounted)
            setState(() => _members = members.whereType<Json>().toList());
        case 'closed':
          _close('voiceDisconnected');
        case 'error':
          _close(_connectionError);
      }
    } on FormatException {
      _close(_connectionError);
    }
  }

  static const _connectionError = 'conferenceUnavailable';

  Future<void> _startAudio() async {
    try {
      await _audio.invokeMethod<void>('start');
      if (!mounted || _closed) {
        await _audio.invokeMethod<void>('stop');
      } else {
        setState(() => _active = true);
      }
    } on PlatformException {
      _close('voiceAudioUnavailable');
    } on MissingPluginException {
      _close('voiceAudioUnavailable');
    }
  }

  void _requestMic(bool enabled) {
    if (!_active || _closed) return;
    _wantMic = enabled;
    if (!_busyMic) unawaited(_syncMic());
  }

  Future<void> _syncMic() async {
    if (_wantMic == !_muted) return;
    setState(() => _busyMic = true);
    try {
      while (!_closed && _wantMic != !_muted) {
        final enabled = _wantMic;
        if (!enabled) _send(jsonEncode({'op': 'mute', 'muted': true}));
        await _audio.invokeMethod<void>('microphone', enabled);
        if (_closed || !mounted) return;
        _muted = !enabled;
        if (enabled && _wantMic)
          _send(jsonEncode({'op': 'mute', 'muted': false}));
      }
    } on PlatformException catch (error) {
      _wantMic = !_muted;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _t(
                error.code == 'microphoneDenied'
                    ? 'microphoneDenied'
                    : 'voiceAudioUnavailable',
              ),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busyMic = false);
    }
  }

  void _send(Object data) {
    final socket = _socket;
    if (socket == null || socket.readyState != WebSocket.open) return;
    try {
      socket.add(data);
    } on StateError {
      _close('voiceDisconnected');
    }
  }

  void _close([String? status]) {
    if (_closed) return;
    _closed = true;
    _wantMic = false;
    _joinTimer?.cancel();
    unawaited(_events?.cancel());
    unawaited(_socket?.close());
    _socket = null;
    unawaited(_audio.invokeMethod<void>('stop').catchError((Object _) {}));

    if (mounted && status != null) {
      setState(() {
        _active = false;
        _error = status;
        _members = [];
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_error case final String error) return Text(_t(error));
    if (!_active) {
      return const LinearProgressIndicator();
    }
    final theme = Theme.of(context);
    final members = _members.where(
      (member) => parseRole(member['role']) != null,
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.primaryContainer,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 5, 8, 11),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.graphic_eq_rounded, size: 21),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _t('conferenceConnected'),
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                IconButton(
                  tooltip: _t(_muted ? 'voiceUnmute' : 'voiceMute'),
                  onPressed: _busyMic ? null : () => _requestMic(_muted),
                  icon: Icon(
                    _muted ? Icons.mic_off_outlined : Icons.mic_rounded,
                  ),
                ),
              ],
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 118),
              child: ListView(
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                children: [
                  for (final member in members)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          Icon(
                            member['speaking'] == true
                                ? Icons.record_voice_over_outlined
                                : member['muted'] == true
                                ? Icons.mic_off_outlined
                                : Icons.mic_none_rounded,
                            size: 16,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _memberName(member),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall,
                            ),
                          ),
                          if (member['speaking'] == true)
                            Text(
                              _t('conferenceSpeaking'),
                              style: theme.textTheme.labelSmall,
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _memberName(Json member) {
    final role = roleTitle(widget.store, parseRole(member['role'])!);
    final name = member['name'];
    return name is String && name.isNotEmpty ? '$role · $name' : role;
  }
}
