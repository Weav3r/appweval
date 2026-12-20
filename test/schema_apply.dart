import 'dart:convert';
import 'dart:io';
import 'package:appweval/src/fixtures.dart';
import 'package:appweval/src/appwlocal.dart' show RunnerFault;

void check(bool value, String message) {
  if (!value) throw StateError(message);
}

const tables = <Map>[
  {
    'id': 'one',
    'name': 'One',
    'enabled': true,
    'rowSecurity': true,
    'permissions': [],
    'columns': [
      {
        'kind': 'enum',
        'key': 'state',
        'required': true,
        'array': false,
        'elements': ['open', 'closed'],
      },
    ],
    'relationships': [
      {
        'side': 'parent',
        'key': 'two',
        'relatedCollection': 'two',
        'relationType': 'oneToOne',
        'twoWay': true,
        'twoWayKey': 'one',
        'onDelete': 'restrict',
      },
    ],
    'relationshipExpectations': [
      {
        'side': 'parent',
        'key': 'two',
        'relationType': 'oneToOne',
        'relatedCollection': 'two',
        'twoWay': true,
        'twoWayKey': 'one',
        'onDelete': 'restrict',
      },
    ],
    'indexes': [
      {
        'key': 'state_idx',
        'type': 'key',
        'attributes': ['state'],
        'orders': ['ASC'],
      },
    ],
  },
  {
    'id': 'two',
    'name': 'Two',
    'enabled': true,
    'rowSecurity': true,
    'permissions': [],
    'columns': [
      {'kind': 'url', 'key': 'link', 'required': false, 'array': false},
      {
        'kind': 'integer',
        'key': 'numericId',
        'required': true,
        'array': false,
        'min': 1,
        'max': 9223372036854775807,
      },
    ],
    'relationships': [],
    'relationshipExpectations': [
      {
        'side': 'child',
        'key': 'one',
        'relationType': 'oneToOne',
        'relatedCollection': 'one',
        'twoWay': true,
        'twoWayKey': 'two',
        'onDelete': 'restrict',
      },
    ],
    'indexes': [],
  },
];

class Fake {
  final String fault;
  int mutations = 0, calls = 0, relationshipCreates = 0;
  final List<String> actions = [];
  final List<List<String>> mutationsWire = [];
  Fake(this.fault);
  ({int exit, String output}) invoke(List<String> args) {
    calls++;
    if (args.where((arg) => arg == '--config-file').length != 1)
      throw StateError('expected exactly one pinned config-file argument');
    final i = args.indexOf('databases');
    final action = args[i + 1];
    actions.add(action);
    Map result;
    Map collection() {
      final id = args[args.indexOf('--collection-id') + 1];
      return {
        r'$id': id,
        'name': id == 'one' ? 'One' : 'Two',
        'databaseId': 'db',
        'enabled': true,
        'documentSecurity': true,
        r'$permissions': fault == 'grants' && action == 'get-collection'
            ? ['public']
            : [],
      };
    }

    if (action == 'get') {
      result = {
        r'$id': fault == 'wrong-db' ? 'wrong' : 'db',
        'enabled': fault != 'disabled',
      };
    } else if (action == 'list-collections' &&
        !args.contains('--collection-id')) {
      final rows = fault == 'nonempty'
          ? [
              {r'$id': 'foreign'},
            ]
          : <Map>[];
      result = {
        'collections': rows,
        'total': fault == 'inconsistent' ? 2 : rows.length,
      };
      if (mutations > 0)
        result = {
          'collections': tables.map((t) => {r'$id': t['id']}).toList(),
          'total': 2,
        };
    } else if (action == 'get-collection') {
      result = collection();
    } else if (action.startsWith('create-')) {
      mutations++;
      mutationsWire.add(List.of(args));
      if (action == 'create-relationship-attribute') relationshipCreates++;
      if (fault == 'lost' && mutations == 1)
        return (exit: 1, output: 'private raw error');
      if (fault == 'ambiguous') return (exit: 0, output: '{}');
      if (action == 'create-collection') {
        result = collection();
      } else {
        final key = args[args.indexOf('--key') + 1];
        final index = action == 'create-index';
        final relation = action == 'create-relationship-attribute';
        final spec = tables
            .expand(
              (t) =>
                  t[index
                          ? 'indexes'
                          : relation
                          ? 'relationships'
                          : 'columns']
                      as List,
            )
            .singleWhere((s) => s['key'] == key);
        result = {
          ...spec,
          'status': 'processing',
          if (relation) 'type': 'relationship',
          if (spec['kind'] == 'integer') ...{
            'type': 'integer',
            'max': fault == 'rounded'
                ? '9223372036854775808'
                : '9223372036854775807',
          } else if (!index && !relation) ...{
            'type': 'string',
            'format': spec['kind'],
          },
        };
      }
    } else if (action == 'list-attributes') {
      final table = tables.firstWhere(
        (t) => t['id'] == args[args.indexOf('--collection-id') + 1],
      );
      result = {
        'attributes': [
          ...(table['columns'] as List).map(
            (c) => {
              ...c,
              'key': c['key'],
              if (c['kind'] == 'integer')
                'max': fault == 'noncanonical'
                    ? '09223372036854775807'
                    : '9223372036854775807',
              'type': c['kind'] == 'enum' || c['kind'] == 'url'
                  ? 'string'
                  : c['kind'],
              if (c['kind'] == 'enum' || c['kind'] == 'url')
                'format': c['kind'],
              'status': 'available',
            },
          ),
          if (relationshipCreates > 0)
            ...(table['relationshipExpectations'] as List).map(
              (r) => {...r, 'type': 'relationship', 'status': 'available'},
            ),
        ],
      };
    } else if (action == 'list-indexes') {
      final table = tables.firstWhere(
        (t) => t['id'] == args[args.indexOf('--collection-id') + 1],
      );
      result = {
        'indexes': relationshipCreates == 0
            ? []
            : (table['indexes'] as List)
                  .map((x) => {...x, 'status': 'available'})
                  .toList(),
      };
    } else {
      throw StateError('Unexpected fake command $args');
    }
    if (result['attributes'] case final List rows) {
      result['total'] = rows.length;
      if (fault == 'default') rows.first['default'] = 'wrong';
      if (fault == 'side' && relationshipCreates > 0)
        rows.last['side'] = 'wrong';
    }
    if (result['indexes'] case final List rows) {
      result['total'] = rows.length;
      if (fault == 'prefix' && rows.isNotEmpty) rows.first['lengths'] = [2];
    }
    return (exit: 0, output: jsonEncode(result));
  }
}

void main() {
  final dir = Directory.systemTemp.createTempSync('schema-apply-test-');
  try {
    List<String> args(List<String> a) => [
      ...a,
      '--config-file',
      'fake.config.json',
    ];
    var identityCalls = 0;
    try {
      checkCliIdentity(
        (arguments) {
          identityCalls++;
          final command = arguments.first;
          final data = command == 'whoami'
              ? {'Endpoint': 'https://wrong.invalid'}
              : command == 'account'
              ? {r'$id': 'actor', 'status': true}
              : {r'$id': 'project', 'teamId': 'org'};
          return (exit: 0, output: jsonEncode(data));
        },
        endpoint: 'https://expected.invalid',
        actor: 'actor',
        project: 'project',
        organization: 'org',
      );
      throw StateError('expected wrong identity refusal');
    } on FormatException {}
    check(identityCalls == 1, 'wrong identity did not stop preflight');
    for (final fault in ['wrong-db', 'disabled', 'nonempty', 'inconsistent']) {
      final fake = Fake(fault);
      final journal = '${dir.path}/$fault.json';
      try {
        applyReviewedSchema(
          database: 'db',
          catalogSha256: 'abc',
          tables: tables,
          arguments: args,
          cli: fake.invoke,
          journalPath: journal,
        );
        throw StateError('expected $fault refusal');
      } on FormatException {}
      check(fake.mutations == 0, '$fault mutated');
      check(!File(journal).existsSync(), '$fault journaled before preflight');
    }
    final success = Fake('success');
    final result = applyReviewedSchema(
      database: 'db',
      catalogSha256: 'abc',
      tables: tables,
      arguments: args,
      cli: success.invoke,
      journalPath: '${dir.path}/success.json',
    );
    check(
      result['collections'] == 2 &&
          result['attributes'] == 3 &&
          result['generatedInverses'] == 1 &&
          result['relationships'] == 1 &&
          result['indexes'] == 1,
      'counts incorrect: $result',
    );
    final creates = success.mutationsWire;
    check(
      creates.take(2).every((a) => a[1] == 'create-collection'),
      'collections not first',
    );
    check(
      creates[0].where((arg) => arg == '--config-file').length == 1,
      'config-file selector was duplicated',
    );
    check(
      creates[0].toSet().containsAll([
        '--database-id',
        'db',
        '--collection-id',
        'one',
        '--document-security=true',
        '--enabled=true',
      ]),
      'collection wire args incorrect: ${creates[0]}',
    );
    final rel = creates.firstWhere(
      (a) => a[1] == 'create-relationship-attribute',
    );
    check(
      rel.toSet().containsAll([
        '--related-collection-id',
        'two',
        '--type=oneToOne',
        '--two-way=true',
        '--two-way-key=one',
        '--on-delete=restrict',
      ]),
      'relationship wire args incorrect: $rel',
    );
    final index = creates.firstWhere((a) => a[1] == 'create-index');
    check(
      index.toSet().containsAll(['--attributes=state', '--orders=ASC']),
      'index wire args incorrect: $index',
    );
    check(
      creates.any(
        (a) =>
            a[1] == 'create-enum-attribute' &&
            a.contains('--elements=open') &&
            a.contains('--elements=closed'),
      ),
      'enum wire args missing',
    );
    check(
      creates.any((a) => a[1] == 'create-url-attribute'),
      'URL wire command missing',
    );
    check(
      creates.indexWhere((a) => a[1] == 'create-relationship-attribute') >
              creates.indexWhere((a) => a[1] == 'create-enum-attribute') &&
          creates.indexWhere((a) => a[1] == 'create-index') >
              creates.indexWhere(
                (a) => a[1] == 'create-relationship-attribute',
              ),
      'DDL stage ordering incorrect',
    );
    for (final fault in {
      'ambiguous': 1,
      'grants': 2,
      'default': 5,
      'rounded': 5,
      'noncanonical': 5,
      'side': 6,
      'prefix': 7,
    }.entries) {
      final fake = Fake(fault.key);
      try {
        applyReviewedSchema(
          database: 'db',
          catalogSha256: 'abc',
          tables: tables,
          arguments: args,
          cli: fake.invoke,
          journalPath: '${dir.path}/${fault.key}.json',
        );
        throw StateError('accepted ${fault.key}');
      } on RunnerFault {
        check(fake.mutations == fault.value, 'wrong stop point ${fault.key}');
      }
    }
    // The rounded acknowledgement left numericId on the fake server.
    final interrupted = '${dir.path}/rounded.json';
    void resume(Fake server) => applyReviewedSchema(
      database: 'db',
      catalogSha256: 'abc',
      tables: tables,
      arguments: args,
      cli: server.invoke,
      journalPath: interrupted,
      reconciledScalars: 3,
    );
    final drift = Fake('noncanonical')..mutations = 5;
    try {
      resume(drift);
      throw StateError('accepted prefix drift');
    } on FormatException {}
    check(drift.mutationsWire.isEmpty, 'prefix drift caused write');
    final resumed = Fake('success')..mutations = 5;
    resume(resumed);
    check(
      resumed.mutationsWire.length == 2 &&
          resumed.mutationsWire.first[1] == 'create-relationship-attribute' &&
          resumed.mutationsWire.last[1] == 'create-index',
      'replayed prefix',
    );
    final callsBefore = resumed.calls;
    try {
      resume(resumed);
      throw StateError('accepted stale continuation');
    } on FormatException {}
    check(resumed.calls == callsBefore, 'completed continuation contacted CLI');
    final lost = Fake('lost');
    final path = '${dir.path}/lost.json';
    try {
      applyReviewedSchema(
        database: 'db',
        catalogSha256: 'abc',
        tables: tables,
        arguments: args,
        cli: lost.invoke,
        journalPath: path,
      );
      throw StateError('expected lost ack');
    } on RunnerFault {}
    final before = lost.mutations, calls = lost.calls;
    try {
      applyReviewedSchema(
        database: 'db',
        catalogSha256: 'abc',
        tables: tables,
        arguments: args,
        cli: lost.invoke,
        journalPath: path,
      );
      throw StateError('expected journal refusal');
    } on FormatException {}
    check(
      lost.mutations == before && lost.calls == calls,
      'lost mutation retried',
    );
    print(
      'schema apply fake: refusal, exact CLI wire args, order, counts/readback and unresolved no-retry passed',
    );
  } finally {
    dir.deleteSync(recursive: true);
  }
}
