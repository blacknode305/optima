import 'dart:convert';
import 'dart:io';

class LocalForgeError implements Exception {
  const LocalForgeError(this.code);
  final String code;
}

class LocalForgeConnection {
  const LocalForgeConnection._(this.address, this.apiKey);

  final Uri address;
  final String apiKey;

  static LocalForgeConnection parse(String address, String key) {
    final input = address.trim();
    final uri = Uri.tryParse(input.contains('://') ? input : 'http://$input');
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        !_isLocalHost(uri.host) ||
        !const {
          '',
          '/',
          '/v1',
          '/v1/',
          '/v1/chat/completions',
          '/v1/models',
        }.contains(uri.path) ||
        (uri.hasPort && (uri.port <= 0 || uri.port > 65535))) {
      throw const LocalForgeError('aiAddressInvalid');
    }
    final token = key.trim().replaceFirst(
      RegExp('^Bearer ', caseSensitive: false),
      '',
    );
    if (!RegExp(r'^[\x21-\x7e]{1,512}$').hasMatch(token)) {
      throw const LocalForgeError('aiKeyInvalid');
    }
    return LocalForgeConnection._(
      Uri(
        scheme: uri.scheme,
        host: uri.host,
        port: uri.hasPort ? uri.port : 11434,
      ),
      token,
    );
  }

  static bool _isLocalHost(String host) {
    if (host == 'localhost') return true;
    final ip = InternetAddress.tryParse(host);
    if (ip == null) return false;
    if (ip.isLoopback) return true;
    if (ip.type != InternetAddressType.IPv4) return false;
    final bytes = ip.rawAddress;
    return bytes[0] == 10 ||
        (bytes[0] == 192 && bytes[1] == 168) ||
        (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31);
  }
}

typedef LocalForgeMessage = ({String role, String content});

class LocalForgeClient {
  LocalForgeClient(this.connection);
  final LocalForgeConnection connection;
  final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8)
    ..findProxy = ((_) => 'DIRECT');

  void close() => _client.close(force: true);

  Future<List<String>> models() async {
    final response = await _request('/v1/models');
    final json = _decode(await _readJson(response));
    final data = json['data'];
    if (data is! List) throw const LocalForgeError('aiBadResponse');
    final models = {
      for (final item in data.whereType<Map<String, dynamic>>())
        if (item['id'] case final String id when id.trim().isNotEmpty) id,
    }.toList();
    if (models.isEmpty) throw const LocalForgeError('aiNoModels');
    return models;
  }

  Stream<String> reply(String model, List<LocalForgeMessage> messages) async* {
    final response = await _request(
      '/v1/chat/completions',
      body: {
        'model': model,
        'stream': true,
        'max_tokens': 512,
        'messages': [
          for (final item in messages)
            {'role': item.role, 'content': item.content},
        ],
      },
    );
    if (response.headers.contentType?.mimeType == 'text/event-stream') {
      yield* decodeLocalForgeEvents(
        response.timeout(const Duration(minutes: 3)),
      );
      return;
    }
    final text = _completionText(_decode(await _readJson(response)), 'message');
    if (text == null || text.isEmpty) {
      throw const LocalForgeError('aiBadResponse');
    }
    yield text;
  }

  Future<HttpClientResponse> _request(
    String path, {
    Map<String, dynamic>? body,
  }) async {
    final uri = connection.address.replace(path: path);
    final request = await _client.openUrl(body == null ? 'GET' : 'POST', uri);
    request.followRedirects = false;
    request.headers.set(
      HttpHeaders.authorizationHeader,
      'Bearer ${connection.apiKey}',
    );
    request.headers.set(
      HttpHeaders.acceptHeader,
      body == null ? 'application/json' : 'text/event-stream, application/json',
    );
    if (body != null) {
      final bytes = utf8.encode(jsonEncode(body));
      request.headers.contentType = ContentType.json;
      request.contentLength = bytes.length;
      request.add(bytes);
    }
    final response = await request.close().timeout(
      Duration(seconds: body == null ? 12 : 90),
    );
    switch (response.statusCode) {
      case 200:
        return response;
      case 401 || 403:
        throw const LocalForgeError('aiAuthError');
      case 400 || 413 || 422:
        throw const LocalForgeError('aiRequestRejected');
      case 429:
        throw const LocalForgeError('aiBusy');
      default:
        throw const LocalForgeError('aiUnavailable');
    }
  }

  Future<String> _readJson(HttpClientResponse response) async {
    final output = StringBuffer();
    await for (final text
        in utf8.decoder.bind(response).timeout(const Duration(seconds: 12))) {
      output.write(text);
      if (output.length > 262144) throw const LocalForgeError('aiBadResponse');
    }
    return output.toString();
  }
}

Stream<String> decodeLocalForgeEvents(Stream<List<int>> body) async* {
  await for (final line in const LineSplitter().bind(utf8.decoder.bind(body))) {
    if (!line.startsWith('data:')) continue;
    final data = line.substring(5).trim();
    if (data == '[DONE]') return;
    if (data.isEmpty) continue;
    final text = _completionText(_decode(data), 'delta');
    if (text != null && text.isNotEmpty) yield text;
  }
  throw const LocalForgeError('aiInterrupted');
}

Map<String, dynamic> _decode(String input) {
  final value = jsonDecode(input);
  if (value is! Map<String, dynamic>)
    throw const LocalForgeError('aiBadResponse');
  return value;
}

String? _completionText(Map<String, dynamic> value, String field) {
  if (value.containsKey('error')) throw const LocalForgeError('aiInterrupted');
  final choices = value['choices'];
  if (choices is! List ||
      choices.isEmpty ||
      choices.first is! Map<String, dynamic>) {
    return null;
  }
  final content = choices.first[field];
  return content is Map<String, dynamic> && content['content'] is String
      ? content['content'] as String
      : null;
}
