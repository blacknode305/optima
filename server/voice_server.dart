import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../lib/voice_server.dart';
export '../lib/voice_server.dart' show VoiceServer, voiceRoles;

Future<void> main(List<String> arguments) async {
  String option(String name, String fallback) {
    final prefix = '--' + name + '=';
    return arguments
            .where((value) => value.startsWith(prefix))
            .firstOrNull
            ?.substring(prefix.length) ??
        fallback;
  }

  final data = Directory(option('data', 'voice-data'));
  await data.create(recursive: true);
  final keysFile = File(data.path + '/role-keys.json');
  Map<String, String> keys;
  if (await keysFile.exists()) {
    keys = (jsonDecode(await keysFile.readAsString()) as Map)
        .cast<String, String>();
  } else {
    final random = Random.secure();
    keys = {
      for (final role in voiceRoles)
        role: base64Url.encode(List.generate(30, (_) => random.nextInt(256))),
    };
    await keysFile.writeAsString(
      const JsonEncoder.withIndent('  ').convert(keys),
      flush: true,
    );
  }
  if (arguments.contains('--keys')) {
    for (final entry in keys.entries) {
      stdout.writeln(entry.key + '  ' + entry.value);
    }
    return;
  }
  if (!voiceRoles.every(keys.containsKey) ||
      keys.values.toSet().length != voiceRoles.length) {
    stderr.writeln(
      'The data folder must contain a distinct key for each Optima role.',
    );
    exitCode = 1;
    return;
  }
  final host = option('host', '127.0.0.1');
  final port = int.parse(option('port', '8765'));
  final listener = await HttpServer.bind(host, port);
  VoiceServer(
    listener,
    keys,
    updateFile: File('${data.path}/optima-update.json'),
    catalog: File(data.path + '/channels.json'),
  );
  stdout.writeln(
    'Optima voice server on ' +
        host +
        ':' +
        listener.port.toString() +
        '/voice',
  );
}
