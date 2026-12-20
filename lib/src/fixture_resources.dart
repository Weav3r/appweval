part of 'fixtures.dart';

/// Dependency order for the offline multi-resource contract. The team is
/// borrowed: there is deliberately no team allocation or deletion operation.
enum FixtureResource { actor, membership, primary, dependent }

/// Trusted adapter, not a manifest or a command supplied by a checkout.
/// Reads validate scope, relations, access and data, returning a stable
/// incarnation stamp. Only an authoritative empty inventory may return null.
abstract interface class FixtureResources {
  void checkContext();
  String? inspect(FixtureResource kind, String handle);
  String create(FixtureResource kind, String handle);
  void delete(FixtureResource kind, String handle);
}

class _ResourceFixture implements FixtureAdapter {
  static const store = 'offline-resource-fixtures';
  static const kinds = FixtureResource.values;
  static final blueprint = <String, Object>{
    'owned': [for (final kind in kinds) kind.name],
    'borrowed': ['team'],
    'cleanupOrder': [for (final kind in kinds.reversed) kind.name],
  };
  final String id;
  final File file;
  final FixtureResources resources;
  final stamps = <String>[];
  String phase = 'preparing';
  int? _previewCount;

  _ResourceFixture(this.id, this.file, this.resources, bool create) {
    if (!create) {
      final state = read(file, id);
      phase = state['phase'];
      stamps.addAll((state['stamps'] as List).cast<String>());
    }
  }

  static Map read(File file, String id) {
    final state = fields(jsonDecode(readSmall(file.path)), {
      'version',
      'id',
      'phase',
      'stamps',
    });
    final saved = state['stamps'];
    if (state['version'] != 1 ||
        state['id'] != id ||
        saved is! List ||
        saved.length > kinds.length ||
        saved.any(
          (s) => s is! String || !RegExp(r'^[a-f0-9]{64}$').hasMatch(s),
        )) {
      block('Invalid resource journal');
    }
    final valid = switch (state['phase']) {
      'preparing' => true,
      'allocating' => saved.length < kinds.length,
      'ready' => saved.length == kinds.length,
      'deleting' => saved.isNotEmpty,
      'cleaning' => true,
      'checking' || 'clean' => saved.isEmpty,
      _ => false,
    };
    if (!valid) block('Invalid resource phase');
    return state;
  }

  void _save(String next) {
    _commit(file, id, {
      'version': 1,
      'id': id,
      'phase': next,
      'stamps': stamps,
    });
    phase = next;
  }

  String _digest(FixtureResource kind, String stamp) {
    if (stamp.isEmpty) block('Missing resource identity');
    return sha256
        .convert(utf8.encode(jsonEncode([id, kind.name, stamp])))
        .toString();
  }

  // Validate the whole graph before any mutation. Only an interrupted delete
  // permits a missing tail. Never infer ownership from a matching ID alone.
  int _inventory() {
    resources.checkContext();
    var count = stamps.length;
    for (final kind in kinds) {
      final stamp = resources.inspect(kind, id);
      if (kind.index >= stamps.length) {
        if (stamp != null) block('Unexpected fixture resource');
      } else if (stamp == null &&
          phase == 'deleting' &&
          kind.index == count - 1) {
        count--;
      } else if (stamp == null || _digest(kind, stamp) != stamps[kind.index]) {
        block('Fixture resource missing or replaced');
      }
    }
    return count;
  }

  @override
  Map<String, Object> plan() => blueprint;

  @override
  void prepare() {
    if (phase == 'ready') return verify();
    if (phase != 'preparing') block('Cannot resume resource allocation');
    while (stamps.length < kinds.length) {
      _inventory();
      final kind = kinds[stamps.length];
      _save('allocating');
      final stamp = _digest(kind, resources.create(kind, id));
      final observed = resources.inspect(kind, id);
      if (observed == null || _digest(kind, observed) != stamp) {
        block('Resource allocation unconfirmed');
      }
      stamps.add(stamp);
      _save('preparing');
    }
    _save('ready');
    verify();
  }

  @override
  void verify() {
    if (phase != 'ready') block('Fixture not ready');
    _inventory();
  }

  @override
  void cleanup({required bool dryRun}) {
    _previewCount = null;
    if (phase == 'allocating') block('Unconfirmed resource allocation');
    if (phase == 'clean') return verifyClean();
    var count = _inventory();
    if (dryRun) {
      _previewCount = count;
      return;
    }
    while (stamps.isNotEmpty) {
      final kind = kinds[stamps.length - 1];
      if (count == stamps.length) {
        _save('deleting');
        resources.delete(kind, id);
        if (resources.inspect(kind, id) != null) block('Resource remains');
      }
      stamps.removeLast();
      _save('cleaning');
      count = _inventory();
    }
    _save('checking');
    _inventory();
    _save('clean');
  }

  @override
  void verifyClean() {
    if (phase != 'clean') block('Resource cleanup incomplete');
    _inventory();
  }

  @override
  Map<String, Object> describe() {
    final count = _previewCount ?? stamps.length;
    return {
      'phase': phase,
      if (phase != 'allocating' &&
          (phase != 'deleting' || _previewCount != null))
        'remaining': count,
      'cleanupOrder': [
        if (phase != 'allocating')
          for (final kind in kinds.sublist(0, count).reversed) kind.name,
      ],
    };
  }
}
