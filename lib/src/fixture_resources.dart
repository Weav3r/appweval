part of 'fixtures.dart';

/// Dependency order for the offline multi-resource contract. The team is
/// borrowed: there is deliberately no team allocation or deletion operation.
enum FixtureResource {
  actor,
  membership,
  primary,
  dependent(3);

  const FixtureResource([this.count = 1]);
  final int count;
}

typedef FixtureSlot = ({FixtureResource kind, int index});

/// Read a bounded inventory in ascending ID order before acting on any item.
/// Never reuse a cursor after deletion. A changing total or stalled cursor is
/// not evidence of absence. Require an empty terminal page for nonempty scans.
List<Map> fixtureInventory({
  required Map Function(String? after) fetch,
  required String key,
  required int pageSize,
  required int maximum,
}) {
  final items = <Map>[];
  String? after;
  int? total;
  while (true) {
    final page = fetch(after);
    final batch = page[key];
    final size = page['total'];
    if (size is! int ||
        size < 0 ||
        size > maximum ||
        total != null && total != size ||
        batch is! List ||
        batch.length > pageSize ||
        items.length + batch.length > size) {
      block('Inconsistent fixture inventory');
    }
    total = size;
    if (batch.isEmpty) {
      if (items.length != total) block('Incomplete fixture inventory');
      return items;
    }
    for (final item in batch) {
      if (item is! Map) block('Invalid fixture inventory item');
      final id = item[r'$id'];
      if (id is! String ||
          !RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9._-]{0,35}$').hasMatch(id) ||
          after != null && id.compareTo(after) <= 0) {
        block('Invalid fixture cursor');
      }
      after = id;
      items.add(item);
    }
  }
}

/// Trusted adapter, not a manifest or a command supplied by a checkout.
/// Reads validate scope, relations, access and data, returning a stable
/// incarnation stamp per slot, or null only for verified absence.
abstract interface class FixtureResources {
  void checkContext();
  void checkWorkerIdle();
  List<String?> inspect(FixtureResource kind, String handle);
  String create(FixtureSlot slot, String handle);
  void delete(FixtureSlot slot, String handle);
}

class _ResourceFixture implements FixtureAdapter {
  static const store = 'offline-resource-fixtures';
  static final slots = [
    for (final kind in FixtureResource.values)
      for (var i = 0; i < kind.count; i++) (kind: kind, index: i),
  ];
  static final blueprint = <String, Object>{
    'owned': [for (final slot in slots) slot.kind.name],
    'borrowed': ['team', 'worker'],
    'cleanupOrder': [for (final slot in slots.reversed) slot.kind.name],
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
    if (state['version'] != 2 ||
        state['id'] != id ||
        saved is! List ||
        saved.length > slots.length ||
        saved.any(
          (s) => s is! String || !RegExp(r'^[a-f0-9]{64}$').hasMatch(s),
        )) {
      block('Invalid resource journal');
    }
    final valid = switch (state['phase']) {
      'preparing' => true,
      'allocating' => saved.length < slots.length,
      'ready' => saved.length == slots.length,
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
      'version': 2,
      'id': id,
      'phase': next,
      'stamps': stamps,
    });
    phase = next;
  }

  String _digest(FixtureSlot slot, String stamp) {
    if (stamp.isEmpty) block('Missing resource identity');
    return sha256
        .convert(
          utf8.encode(jsonEncode([id, slot.kind.name, slot.index, stamp])),
        )
        .toString();
  }

  // Validate the whole graph before any mutation. Only an interrupted delete
  // permits a missing tail. Never infer ownership from a matching ID alone.
  int _inventory() {
    resources.checkContext();
    var count = stamps.length;
    final inventory = {
      for (final kind in FixtureResource.values) kind: _inspect(kind),
    };
    for (var i = 0; i < slots.length; i++) {
      final slot = slots[i];
      final stamp = inventory[slot.kind]![slot.index];
      if (i >= stamps.length) {
        if (stamp != null) block('Unexpected fixture resource');
      } else if (stamp == null && phase == 'deleting' && i == count - 1) {
        count--;
      } else if (stamp == null || _digest(slot, stamp) != stamps[i]) {
        block('Fixture resource missing or replaced');
      }
    }
    resources.checkWorkerIdle();
    return count;
  }

  List<String?> _inspect(FixtureResource kind) {
    final result = resources.inspect(kind, id);
    if (result.length != kind.count) block('Incomplete resource inspection');
    return result;
  }

  @override
  Map<String, Object> plan() => blueprint;

  @override
  void prepare() {
    if (phase == 'ready') return verify();
    if (phase != 'preparing') block('Cannot resume resource allocation');
    while (stamps.length < slots.length) {
      _inventory();
      final slot = slots[stamps.length];
      _save('allocating');
      final stamp = _digest(slot, resources.create(slot, id));
      final observed = _inspect(slot.kind)[slot.index];
      if (observed == null || _digest(slot, observed) != stamp) {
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
      final slot = slots[stamps.length - 1];
      if (count == stamps.length) {
        _save('deleting');
        resources.delete(slot, id);
        if (_inspect(slot.kind)[slot.index] != null) block('Resource remains');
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
          for (final slot in slots.take(count).toList().reversed)
            slot.kind.name,
      ],
    };
  }
}
