import 'dart:convert';
import 'dart:io';

import 'config.dart';
import 'evidence.dart';
import 'target_policy.dart';

// Reviewed input is data only. Never import a consumer migration module into
// the operator process or let the catalog select the endpoint or database.
const _catalogs = {
  'appweval-rfg': (
    path: 'api_config/dev_app_schema/legacy_app_tables.structural.json',
    sha256: '36363f278903acd8821e5e296b00c93f34b57a33fe3240e17184bbad35effa8c',
    database: '6468a7756a8261eb8f57',
  ),
};

// A fresh-database proposal, not a CLI executor. Keep the four phases separate:
// all collections must exist before links, and indexes require ready attributes.
Map<String, Object> schemaPlan(
  String source,
  String project,
  ProjectLink link,
) {
  final spec =
      _catalogs[project] ?? block('No reviewed schema for this project');
  final root = Directory(source).resolveSymbolicLinksSync();
  final text = readSmall(local(root, spec.path));
  if (digest(text) != spec.sha256)
    block('Schema catalog changed; review required');
  final catalog = jsonDecode(text) as Map;
  final tables = (catalog['tables'] as List).cast<Map>();
  final ids = tables.map((t) => t['id']).toSet();
  if (catalog['format'] != 'rfg-dev-app-schema-v1' ||
      catalog['unknownSchemaTypes'].isNotEmpty ||
      tables.length != 20 ||
      ids.length != tables.length ||
      (catalog['reservedCareAndHelperIds'] as List).any(ids.contains)) {
    block('Unexpected structural catalog');
  }

  final stages = schemaStages(tables, spec.database, link.arguments);
  return {
    'database': spec.database,
    'catalogSha256': spec.sha256,
    'cliVersion': '28.19.0',
    'requiresEmptyDatabase': true,
    'tables': tables,
    'databaseVerified': false,
    'applyEnabled': false,
    'counts': {
      for (final entry in stages.entries) entry.key: entry.value.length,
      'generatedInverses': generatedInverses(tables),
    },
    'stages': stages,
  };
}

int generatedInverses(List<Map> tables) => tables
    .expand((table) => table['relationshipExpectations'] as List)
    .where((row) => row['side'] == 'child')
    .length;

Map<String, List<List<String>>> schemaStages(
  List<Map> tables,
  String database,
  List<String> Function(List<String>) bind,
) {
  final ids = tables.map((t) => t['id']).toSet();
  final collections = <List<String>>[];
  final attributes = <List<String>>[];
  final relationships = <List<String>>[];
  final indexes = <List<String>>[];
  for (final table in tables) {
    if (table['enabled'] != true ||
        table['rowSecurity'] != true ||
        table['permissions'] is! List ||
        table['permissions'].isNotEmpty) {
      block('Expected private row-secured tables');
    }
    List<String> command(String action, List<String> flags) => bind([
      'databases',
      action,
      '--database-id',
      database,
      '--collection-id',
      table['id'] as String,
      ...flags,
      '--raw',
    ]);
    // CLI 28 defaults to no grants. --permissions=[] would pass a literal
    // permission string rather than an empty array.
    collections.add(
      command('create-collection', [
        '--name',
        table['name'] as String,
        '--document-security=true',
        '--enabled=true',
      ]),
    );
    for (final column in table['columns']) {
      final kind = column['kind'];
      if (!const {
        'string',
        'enum',
        'url',
        'boolean',
        'datetime',
        'integer',
      }.contains(kind)) {
        block('Unsupported attribute type');
      }
      attributes.add(
        command('create-$kind-attribute', [
          '--key', column['key'] as String,
          '--required=${column['required']}', '--array=${column['array']}',
          if (kind == 'string') ...[
            '--size=${column['size']}',
            '--encrypt=${column['encrypt']}',
          ],
          if (kind == 'enum')
            for (final element in column['elements']) '--elements=$element',
          if (kind == 'integer') ...[
            if (column['min'] != null && column['min'] != -9223372036854775808)
              '--min=${column['min']}',
            if (column['max'] != null && column['max'] != 9223372036854775807)
              '--max=${column['max']}',
          ],
          // Preserve false and the empty string. Only null means omit the flag.
          if (column['default'] != null) '--xdefault=${column['default']}',
        ]),
      );
    }
    for (final relation in table['relationships']) {
      if (relation['side'] != 'parent' ||
          !ids.contains(relation['relatedCollection'])) {
        block('Invalid relationship scope');
      }
      relationships.add(
        command('create-relationship-attribute', [
          '--key',
          relation['key'] as String,
          '--related-collection-id',
          relation['relatedCollection'] as String,
          '--type=${relation['relationType']}',
          '--two-way=${relation['twoWay']}',
          if (relation['twoWayKey'] != null)
            '--two-way-key=${relation['twoWayKey']}',
          '--on-delete=${relation['onDelete']}',
        ]),
      );
    }
    // The server creates inverse attributes. They belong in readback only.
    final expected = table['relationshipExpectations'] as List;
    final fields = {
      for (final field in [...table['columns'], ...expected]) field['key'],
      r'$id',
      r'$createdAt',
      r'$updatedAt',
    };
    for (final index in table['indexes']) {
      if (!(index['attributes'] as List).every(fields.contains))
        block('Unknown index attribute');
      indexes.add(
        command('create-index', [
          '--key',
          index['key'] as String,
          '--type=${index['type']}',
          for (final field in index['attributes']) '--attributes=$field',
          for (final order in index['orders']) '--orders=$order',
        ]),
      );
    }
  }
  return {
    'collections': collections,
    'attributes': attributes,
    'relationships': relationships,
    'indexes': indexes,
  };
}
