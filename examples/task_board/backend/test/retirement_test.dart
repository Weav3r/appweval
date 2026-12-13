import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dart_appwrite/dart_appwrite.dart';
import 'package:task_backend/tables_board.dart';
import 'package:task_backend/testing/fake_tables.dart';
import 'package:test/test.dart';

class _Faults extends FakeTables {
  final deleted = <String>[];
  int? interruptAt;
  bool loseCreate = false;
  Completer<void>? created, resume;
  bool repeatPage = false;
  void Function()? afterDelete;

  @override
  Future<Response> call(
    Enum method, {
    String path = '',
    Map<String, String> headers = const {},
    Map<String, dynamic> params = const {},
    Object? responseType,
  }) async {
    if (repeatPage && path.endsWith('/rows') && method.name == 'get') {
      params = {
        ...params,
        'queries': (params['queries'] as List<String>).take(4).toList(),
      };
    }
    final response = await super.call(
      method,
      path: path,
      params: params,
      headers: headers,
      responseType: responseType,
    );
    if (method.name == 'post') {
      created?.complete();
      await resume?.future;
      if (loseCreate) throw StateError('Lost allocation acknowledgement');
    }
    if (method.name == 'delete') {
      deleted.add(path.split('/')[4]);
      afterDelete?.call();
      if (deleted.length == interruptAt)
        throw StateError('Lost delete acknowledgement');
    }
    return response;
  }
}

Future<void> populate(TablesSession guest, int count) async {
  for (var i = 0; i < count; i++) {
    final task = await guest.create('Private title $i');
    await guest.complete(task.id);
  }
}

void main() {
  late Directory directory;
  late _Faults transport;
  late TablesBoard board;
  setUp(() {
    final temp = Directory.systemTemp.createTempSync('todo-recovery-');
    directory = Directory(temp.resolveSymbolicLinksSync());
    expect(
      Process.runSync('/usr/bin/chmod', ['700', '--', directory.path]).exitCode,
      0,
    );
    transport = _Faults();
    board = TablesBoard(transport, journalDirectory: directory);
  });
  tearDown(() => directory.deleteSync(recursive: true));

  test(
    'preview traverses all pages, checks the last receipt and never writes',
    () async {
      final guest = await board.signIn();
      await populate(guest, 53);
      final before = jsonEncode(transport.rows);
      String inventory() => jsonEncode({
        for (final file in directory.listSync().whereType<File>())
          file.path: file.readAsStringSync(),
      });
      final initial = inventory();
      expect(await guest.previewCleanup(), (tasks: 53, receipts: 53));
      expect(transport.listCalls, 6);
      expect(jsonEncode(transport.rows), before);
      expect(inventory(), initial);
      final last =
          (transport.rows.keys
                  .where((key) => key.startsWith('completion_receipts/'))
                  .toList()
                ..sort())
              .last;
      final row = transport.rows[last]!;
      final sequence = row[r'$sequence'];
      row[r'$sequence'] = 100000;
      await expectLater(guest.close(), throwsStateError);
      expect(transport.deleted, isEmpty);
      expect(inventory(), initial);
      row[r'$sequence'] = sequence;
      await guest.close();
      expect(transport.deleted, [
        ...List.filled(53, 'completion_receipts'),
        ...List.filled(53, 'tasks'),
      ]);
      expect(transport.rows, isEmpty);
      await guest.close();
    },
  );

  test(
    'recover confirmed rows before close and fence the original session',
    () async {
      final guest = await board.signIn();
      final foreign = await board.signIn();
      await populate(foreign, 1);
      final sentinel = jsonEncode(transport.rows);
      await populate(guest, 2);
      final task = await guest.create('unfinished');
      await TablesBoard.recover(transport, directory, guest.cleanupHandle);
      await expectLater(guest.create('late'), throwsStateError);
      await expectLater(guest.complete(task.id), throwsStateError);
      await TablesBoard.recover(transport, directory, guest.cleanupHandle);
      expect(jsonEncode(transport.rows), sentinel);
      expect(transport.deleted, hasLength(5));
    },
  );

  for (final receipt in [false, true]) {
    test(
      'lost ${receipt ? 'receipt' : 'task'} create response quarantines the whole run',
      () async {
        final guest = await board.signIn();
        final task = await guest.create('known');
        transport.loseCreate = true;
        if (receipt) {
          await expectLater(guest.complete(task.id), throwsStateError);
        } else {
          await expectLater(guest.create('uncertain'), throwsStateError);
        }
        final active = File(
          '${directory.path}/${guest.cleanupHandle}.active',
        ).readAsStringSync();
        expect(active, isNot(contains('uncertain')));
        final pending = jsonDecode(active)['pending'];
        expect(
          transport.rows.containsKey("${pending['table']}/${pending['id']}"),
          isTrue,
        );
        await expectLater(guest.close(), throwsStateError);
        await expectLater(
          TablesBoard.recover(transport, directory, guest.cleanupHandle),
          throwsStateError,
        );
        expect(transport.rows, hasLength(2));
        expect(transport.deleted, isEmpty);
      },
    );
  }

  test('recovery cannot race an allocation acknowledgement', () async {
    final guest = await board.signIn();
    transport.created = Completer<void>();
    transport.resume = Completer<void>();
    final creating = guest.create('in flight');
    await transport.created!.future;
    await expectLater(
      TablesBoard.recover(transport, directory, guest.cleanupHandle),
      throwsStateError,
    );
    expect(transport.deleted, isEmpty);
    transport.resume!.complete();
    await creating;
    await guest.close();
    expect(transport.rows, isEmpty);
  });

  test('an extra row with the right labels cannot be adopted', () async {
    final guest = await board.signIn();
    await populate(guest, 1);
    transport.rows['tasks/untracked'] = {
      ...transport.rows.values.first,
      r'$id': 'untracked',
    };
    await expectLater(guest.previewCleanup(), throwsStateError);
    await expectLater(guest.close(), throwsStateError);
    expect(transport.rows, hasLength(3));
    expect(transport.deleted, isEmpty);
  });

  test(
    'a stalled cursor blocks deletion even when the page size is valid',
    () async {
      final guest = await board.signIn();
      await populate(guest, 50);
      transport.repeatPage = true;
      await expectLater(guest.close(), throwsStateError);
      expect(transport.listCalls, 2);
      expect(transport.deleted, isEmpty);
    },
  );

  for (final cut in [2, 29]) {
    test(
      'recover after losing delete response $cut; never touch another run or guest',
      () async {
        final guest = await board.signIn();
        final other = await board.signIn();
        final separate = await TablesBoard(transport).signIn();
        await populate(other, 1);
        await populate(separate, 1);
        final sentinels = jsonEncode(transport.rows);
        await populate(guest, 27);
        transport.interruptAt = cut;
        await expectLater(guest.close(), throwsStateError);
        expect(transport.deleted, hasLength(cut));
        await expectLater(guest.create('late'), throwsStateError);
        final handle = guest.cleanupHandle;
        final file = File('${directory.path}/$handle.json');
        expect(file.readAsStringSync(), isNot(contains('Private title')));
        // A fresh adapter sees only retained server state and the journal.
        final restarted = _Faults()..rows.addAll(transport.rows);
        await TablesBoard.recover(restarted, directory, handle);
        expect(jsonEncode(restarted.rows), sentinels);
        expect(restarted.deleted, hasLength(54 - cut));
        await TablesBoard.recover(restarted, directory, handle);
        expect(restarted.deleted, hasLength(54 - cut));
        expect(jsonEncode(restarted.rows), sentinels);
      },
    );
  }

  test(
    'recovery checks exact IDs for missing rows and rejects replaced allocations',
    () async {
      final guest = await board.signIn();
      await populate(guest, 2);
      transport.interruptAt = 1;
      await expectLater(guest.close(), throwsStateError);
      final row = transport.rows.values.first;
      final sequence = row[r'$sequence'];
      row['ownerId'] = 'foreign';
      Future<void> retry() =>
          TablesBoard.recover(transport, directory, guest.cleanupHandle);
      await expectLater(retry(), throwsStateError);
      row['ownerId'] = guest.actor;
      row[r'$sequence'] = 5000;
      await expectLater(retry(), throwsStateError);
      expect(transport.deleted, hasLength(1));
      row[r'$sequence'] = sequence;
      await retry();
      expect(transport.rows, isEmpty);
    },
  );

  test('late receipt is reported as residue, never swept by label', () async {
    final guest = await board.signIn();
    await populate(guest, 1);
    final key = transport.rows.keys.last;
    final receipt = transport.rows[key]!;
    transport.afterDelete = () {
      if (transport.deleted.last == 'tasks')
        transport.rows[key] = {...receipt, r'$sequence': 100};
    };
    await expectLater(guest.close(), throwsStateError);
    await expectLater(guest.close(), throwsStateError);
    expect(transport.rows.keys, [key]);
  });

  test('linked or invalid journals do not authorize a delete', () async {
    final guest = await board.signIn();
    await populate(guest, 1);
    final link = Link('${directory.path}/${guest.cleanupHandle}.json')
      ..createSync('${directory.path}/unexpected');
    await expectLater(guest.close(), throwsStateError);
    await expectLater(
      TablesBoard.recover(transport, directory, guest.cleanupHandle),
      throwsStateError,
    );
    await expectLater(
      TablesBoard.recover(transport, directory, '../other'),
      throwsStateError,
    );
    expect(transport.deleted, isEmpty);
    link.deleteSync();
    await guest.close();
    expect(transport.rows, isEmpty);
  });
}
