import 'dart:io';
import 'package:crypto/crypto.dart';
import 'config.dart';
import 'target_policy.dart';

const _bin = '/usr/local/libexec';
const _unit = '/etc/systemd/system/appweval-todo-egress';
// Reviewed source pins, never computed from the invoking checkout at runtime.
const _sources = {
  '$_unit.service':
      '945198c4e1a4b9297e6544d923743fa687e3a4bd9bf47e9ec4ae3dc2a4b5eac3',
  '$_unit.socket':
      '86db42883d6baecbcc37325b683f4dbe98195d5aa45b447277a2a35f83cfa333',
  '$_bin/todo_relay.py':
      '949f60396fdd6028433b691710283a426ccdbc5cd206d755c386f81fb632536b',
  '$_bin/todo_transport.py':
      'b3259c78b73f9835fd57d8a6bbe1b5519433c7edf5e6cfdd7e3bb6391b940e4a',
  '$_bin/seal-todo-key':
      '63f6c7b6e2e9c529efa4d9767e4d46d84146c247e28464b59aed87f577b67fd4',
};

String _text(String path) {
  requireProtectedFile(path);
  return readSmall(path);
}

// No NSS, DNS, system manager, credential store or installed helper execution.
// Return only named checks, never the policy, addresses or parser diagnostics.
void checkTodoHost(Map<String, Object> report) {
  final checks = <String, String>{};
  report['hostChecks'] = checks;
  void check(String name, bool Function() test) {
    try {
      if (test()) {
        checks[name] = 'ok';
        return;
      }
    } on Exception {
      // A missing file or malformed certificate is a blocked prerequisite.
    }
    checks[name] = 'blocked';
  }

  String? host;
  check('policy', () {
    host = checkMachineTodo().host;
    return true;
  });
  String? pin;
  check('addressPin', () {
    final parts = _text(
      '/etc/appweval-todo.hosts',
    ).trim().split(RegExp(r'\s+'));
    if (parts.length != 2 || parts.last != host) return false;
    final ip = InternetAddress.tryParse(parts.first);
    if (ip == null ||
        ip.address != parts.first ||
        parts.first.contains('%') ||
        ip.isMulticast ||
        ip.isLoopback ||
        ip.isLinkLocal ||
        ip.rawAddress.every((b) => b == 0) ||
        (ip.type == InternetAddressType.IPv6 && parts.first.contains('.')))
      return false;
    pin = ip.address;
    return true;
  });
  check('relayAllowRule', () {
    const folder = '$_unit.service.d';
    final rule = _text('$folder/10-address.conf');
    return pin != null &&
        rule.trim() == '[Service]\nIPAddressAllow=$pin' &&
        Directory(folder)
                .listSync(followLinks: false)
                .where((e) => e.path.endsWith('.conf'))
                .length ==
            1;
  });
  check('trustFile', () {
    const path = '/etc/appweval/todo-ca.pem';
    final text = _text(path);
    if (!RegExp(
      r'^(?:-----BEGIN CERTIFICATE-----[A-Za-z0-9+/=\r\n]+-----END CERTIFICATE-----\s*)+$',
    ).hasMatch(text))
      return false;
    SecurityContext(
      withTrustedRoots: false,
    ).setTrustedCertificatesBytes(text.codeUnits);
    return true;
  });
  check('localReader', () {
    final users = _text('/etc/passwd')
        .split('\n')
        .map((line) => line.split(':'))
        .where((f) => f.length == 7)
        .toList();
    final candidates = users.where((f) => f.first == 'appweval-reader');
    if (candidates.length != 1) return false;
    final reader = candidates.single;
    final uid = int.parse(reader[2], radix: 10);
    return uid > 0 &&
        uid < 4294967295 &&
        int.parse(reader[3], radix: 10) > 0 &&
        users.where((f) => int.tryParse(f[2], radix: 10) == uid).length == 1 &&
        const {
          '/usr/bin/nologin',
          '/sbin/nologin',
          '/usr/sbin/nologin',
          '/bin/false',
        }.contains(reader.last);
  });
  for (final name in ['appweval', 'todo-destination', 'seal-todo-key']) {
    check('$name:executable', () {
      final path = '$_bin/$name';
      requireProtectedFile(path);
      final info = FileStat.statSync(path);
      return info.size > 0 &&
          (info.mode & 0xc00) == 0 &&
          (info.mode & 0x40) != 0;
    });
  }
  for (final entry in _sources.entries) {
    check('${entry.key.split('/').last}:reviewed', () {
      requireProtectedFile(entry.key);
      final file = File(entry.key);
      return file.lengthSync() <= 65536 &&
          sha256.convert(file.readAsBytesSync()).toString() == entry.value;
    });
  }
  if (checks.containsValue('blocked'))
    block('Incomplete Todo host configuration');
}
