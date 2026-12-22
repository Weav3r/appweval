// Compatibility pins for reviewed adapters, not an access allowlist.
// Supervised operations also require the private runtime policy.
const cliEndpoint = 'https://appw.appexpanse.space/v1';
const pilotAliases = {'school-report', 'rfg'};

typedef FunctionRequirements = ({
  String runtime,
  String deployment,
  Set<String> execute,
  Set<String> events,
  Set<String> scopes,
});

typedef DatabaseRequirements = ({
  String id,
  Map<String, Set<String>> tableGrants,
});

typedef StructuralCatalog = ({
  String path,
  String sha256,
  String database,
  String format,
  int tableCount,
});

class ReviewedTarget {
  final String project;
  final String organization;
  final String? defaultLink;
  final bool hasFixtureAdapter;
  final DatabaseRequirements? database;
  final Map<String, FunctionRequirements> functions;
  final StructuralCatalog? catalog;

  const ReviewedTarget(
    this.project,
    this.organization, {
    this.defaultLink,
    this.hasFixtureAdapter = false,
    this.database,
    this.functions = const {},
    this.catalog,
  });
}

const taskDatabase = 'todo';
const taskTable = 'tasks';
const receiptTable = 'completion_receipts';
const taskBoardTarget = ReviewedTarget(
  'appweval-todo',
  '6b1d10420007fd2720f0',
  defaultLink: 'examples/task_board/appwrite.config.json',
  hasFixtureAdapter: true,
  database: (
    id: taskDatabase,
    tableGrants: {
      taskTable: {'create("users")'},
      receiptTable: <String>{},
    },
  ),
  functions: {
    'todo-completion': (
      runtime: 'dart-3.5',
      deployment: '6b1eab29d591c2a43238',
      execute: <String>{},
      events: {
        'databases.$taskDatabase.collections.$taskTable.documents.*.update',
      },
      scopes: {'rows.read', 'rows.write'},
    ),
  },
);

const adapterTargets = [
  taskBoardTarget,
  ReviewedTarget(
    'appweval-rfg',
    '6b1d10420007fd2720f0',
    catalog: (
      path: 'api_config/dev_app_schema/legacy_app_tables.structural.json',
      sha256:
          '36363f278903acd8821e5e296b00c93f34b57a33fe3240e17184bbad35effa8c',
      database: '6468a7756a8261eb8f57',
      format: 'rfg-dev-app-schema-v1',
      tableCount: 20,
    ),
  ),
];
