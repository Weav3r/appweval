import 'package:dart_appwrite/dart_appwrite.dart';
import 'package:task_backend/guest_board.dart';
import 'package:task_backend/tasks.dart';
import 'package:task_backend/testing/fake_tables.dart';
import 'package:test/test.dart';

class _Guest extends GuestTransport {
  final db = FakeTables();
  final auth = SyntheticGuests();
  int signedOut = 0;
  String actor = '';
  @override
  Future<Response> call(
    Enum method, {
    String path = '',
    Map<String, String> headers = const {},
    Map<String, dynamic> params = const {},
    Object? responseType,
  }) async {
    if (path == '/account/sessions/anonymous') {
      final session = await auth.call(method, path: path);
      actor = session.data['userId'] as String;
      return session;
    }
    if (path == '/account')
      return Response(
        data: <String, dynamic>{
          r'$id': actor,
          'status': true,
          'emailVerification': false,
          'phoneVerification': false,
          'mfa': false,
          'prefs': <String, dynamic>{},
          'targets': [],
        },
      );
    if (path == '/account/sessions/current' && method.name == 'delete') {
      signedOut++;
      return Response(data: <String, dynamic>{});
    }
    return db.call(method, path: path, params: params);
  }
}

void main() {
  late _Guest transport;
  late GuestSession guest;
  setUp(() async {
    transport = _Guest();
    guest = await GuestBoard(
      runId: 'fx-0123456789abcdef0123456789abcdef',
      transportFactory: () => transport,
    ).signIn();
  });
  test(
    'reload pages, repeat completion, fence close and sign out once',
    () async {
      for (var i = 0; i < 26; i++) {
        await guest.create('Task $i');
      }
      await guest.refresh();
      expect(guest.list(), hasLength(26));
      final id = guest.list().first.id;
      await Future.wait([guest.complete(id), guest.complete(id)]);
      await guest.refresh();
      expect(guest.list().where((task) => task.done).single.id, id);
      await Future.wait([guest.close(), guest.close()]);
      expect(transport.db.rows, isEmpty);
      expect(transport.signedOut, 1);
      expect(() => guest.create('late'), throwsStateError);
    },
  );
  test(
    'never adopt matching labels or delete a row with changed ACL',
    () async {
      final task = await guest.create('Test');
      final row = transport.db.rows['tasks/${task.id}']!;
      transport.db.rows['tasks/other'] = {...row, r'$id': 'other'};
      await expectLater(guest.refresh(), throwsStateError);
      row[r'$permissions'] = ['read("any")'];
      await expectLater(guest.close(), throwsStateError);
      expect(transport.db.rows, hasLength(2));
      transport.close();
    },
  );
}
