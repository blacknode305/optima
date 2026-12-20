part of 'model.dart';

const _passwordFormat = 'pbkdf2-hmac-sha256';
const _passwordIterations = 600000;
const _passwordMaxLength = 128;

String? normalizeLoginId(String value) {
  final login = value.trim().toLowerCase();
  return RegExp(r'^[a-z0-9][a-z0-9._-]{0,63}$').hasMatch(login) ? login : null;
}

Uri? whatsappContactUri(String value) {
  const hosts = [
    'wa.me',
    'api.whatsapp.com',
    'chat.whatsapp.com',
    'www.whatsapp.com',
    'whatsapp.com',
    'web.whatsapp.com',
  ];
  final text = value.trim();
  if (text.isEmpty || text.length > 512) return null;
  final candidate = Uri.tryParse(text.contains('://') ? text : 'https://$text');
  if (candidate == null ||
      candidate.scheme != 'https' ||
      !hosts.contains(candidate.host) ||
      candidate.userInfo.isNotEmpty ||
      candidate.port != 443 ||
      candidate.path.isEmpty ||
      candidate.path == '/')
    return null;
  return candidate;
}

Uri? whatsappPhoneUri(String phone) {
  final text = phone.trim();
  if (!RegExp(r'^\+?[0-9(). -]+$').hasMatch(text)) return null;

  var digits = text.replaceAll(RegExp(r'[^0-9]'), '');
  if (!text.startsWith('+')) {
    if (digits.startsWith('00')) {
      digits = digits.substring(2);
    } else if (RegExp(r'^8[0679][0-9]{9}$').hasMatch(digits)) {
      digits = '7${digits.substring(1)}';
    } else if (RegExp(r'^[67][0-9]{9}$').hasMatch(digits)) {
      digits = '7$digits';
    } else if (!RegExp(r'^7[0-9]{10}$').hasMatch(digits)) {
      return null;
    }
  }
  if (!RegExp(r'^[1-9][0-9]{7,14}$').hasMatch(digits)) return null;
  return Uri.https('wa.me', '/$digits');
}

extension OptimaAccounts on OptimaStore {
  String loginFor(Role role) => _accountLogin(_state, role);

  bool hasIndividualPassword(Role role) =>
      _account(_state, role)?['password'] != null;

  Future<Role?> authenticate(
    String login,
    String password, {
    Role? selected,
  }) async {
    final id = normalizeLoginId(login);
    if (id == null || password.length > _passwordMaxLength) return null;
    final role = activeRoles.where((role) => loginFor(role) == id).firstOrNull;
    if (role == null) return null;
    final credential = _account(_state, role)?['password'];
    if (credential == null)
      return _allowsDemoLogin(role, password, selected) ? role : null;
    if (password.isEmpty) return null;
    final verifier = _PasswordVerifier.parse(credential);
    if (verifier == null || !await verifier.matches(password)) return null;
    final current = _account(_state, role)?['password'];
    return loginFor(role) == id && jsonEncode(current) == jsonEncode(credential)
        ? role
        : null;
  }
}

bool _allowsDemoLogin(Role role, String password, Role? selected) =>
    password == demoPassword || (selected == role && password.isEmpty);

Json? _account(Json state, Role role) {
  final records = state['accounts'];
  if (records is! Json) return null;
  final record = records[role.name];
  return record is Json ? record : null;
}

String _accountLogin(Json state, Role role) {
  final login = _account(state, role)?['login'];
  return login is String ? normalizeLoginId(login) ?? role.login : role.login;
}

void _updateAccount(
  Json draft,
  Role role,
  String? login,
  _PasswordVerifier? password,
) {
  final oldLogin = _accountLogin(draft, role);
  if ((login == null || login == oldLogin) && password == null) return;
  if (login != null &&
      activeRoles.any(
        (other) => other != role && _accountLogin(draft, other) == login,
      )) {
    throw const OptimaError('accountLoginInUse');
  }
  final accounts = draft['accounts'] as Json;
  final record = (accounts[role.name] ??= <String, dynamic>{}) as Json;
  if (login != null) record['login'] = login;
  if (password != null) record['password'] = password.toJson();
  if (draft['remembered'] == role.name &&
      (password != null || oldLogin != _accountLogin(draft, role))) {
    draft['remembered'] = null;
  }
}

bool _validAccounts(Object? value) {
  if (value is! Json) return false;
  for (final entry in value.entries) {
    final record = entry.value;
    if (!activeRoles.contains(parseRole(entry.key)) || record is! Json)
      return false;
    final login = record['login'];
    if (login != null && (login is! String || normalizeLoginId(login) != login))
      return false;
    final credential = record['password'];
    if (credential != null && _PasswordVerifier.parse(credential) == null)
      return false;
  }
  final state = {'accounts': value};
  return activeRoles.map((role) => _accountLogin(state, role)).toSet().length ==
      activeRoles.length;
}

class _PasswordVerifier {
  const _PasswordVerifier(this.salt, this.hash);
  final Uint8List salt;
  final Uint8List hash;

  static Future<_PasswordVerifier> create(String password) async {
    if (password.trim().isEmpty || password.length > _passwordMaxLength) {
      throw const OptimaError('invalidAccountPassword');
    }
    final random = Random.secure();
    final salt = Uint8List.fromList(
      List.generate(16, (_) => random.nextInt(256)),
    );
    return _PasswordVerifier(salt, await _deriveInBackground(password, salt));
  }

  static _PasswordVerifier? parse(Object? value) {
    if (value is! Json ||
        value['algorithm'] != _passwordFormat ||
        value['iterations'] != _passwordIterations)
      return null;
    final encodedSalt = value['salt'];
    final encodedHash = value['hash'];
    if (encodedSalt is! String ||
        encodedHash is! String ||
        encodedSalt.length != 24 ||
        encodedHash.length != 44)
      return null;
    try {
      final salt = base64Decode(encodedSalt);
      final hash = base64Decode(encodedHash);
      return salt.length == 16 && hash.length == 32
          ? _PasswordVerifier(salt, hash)
          : null;
    } on FormatException {
      return null;
    }
  }

  Json toJson() => {
    'algorithm': _passwordFormat,
    'iterations': _passwordIterations,
    'salt': base64Encode(salt),
    'hash': base64Encode(hash),
  };

  Future<bool> matches(String password) async {
    final calculated = await _deriveInBackground(password, salt);
    var difference = 0;
    for (var i = 0; i < hash.length; i++) {
      difference |= hash[i] ^ calculated[i];
    }
    return difference == 0;
  }
}

Future<Uint8List> _deriveInBackground(String password, Uint8List salt) =>
    Isolate.run(() => _derivePassword(password, salt));

Uint8List _derivePassword(String password, Uint8List salt) {
  final hmac = Hmac(sha256, utf8.encode(password));
  // A 32-byte key uses only the first PBKDF2 block.
  final block = Uint8List(salt.length + 4)..setAll(0, salt);
  block[block.length - 1] = 1;
  var intermediate = hmac.convert(block).bytes;
  final result = Uint8List.fromList(intermediate);
  for (var iteration = 1; iteration < _passwordIterations; iteration++) {
    intermediate = hmac.convert(intermediate).bytes;
    for (var i = 0; i < result.length; i++) {
      result[i] ^= intermediate[i];
    }
  }
  return result;
}
