import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:task_backend/tasks.dart';

final backendProvider = Provider<BoardBackend>((ref) => TaskBackend());

void main() => runApp(const ProviderScope(child: TaskBoard()));

class TaskBoard extends StatelessWidget {
  const TaskBoard({super.key, this.live = false});
  final bool live;

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'Task board',
    theme: ThemeData(
      colorSchemeSeed: const Color(0xff146957),
      scaffoldBackgroundColor: const Color(0xfff5f6f0),
    ),
    home: BoardPage(live: live),
  );
}

class BoardPage extends ConsumerStatefulWidget {
  const BoardPage({super.key, this.live = false});
  final bool live;
  @override
  ConsumerState<BoardPage> createState() => _BoardPageState();
}

class _BoardPageState extends ConsumerState<BoardPage> {
  final input = TextEditingController();
  BoardSession? session;
  String? error;
  bool busy = false;

  @override
  void dispose() {
    final guest = session;
    if (guest != null) {
      Future<void>.sync(guest.close).catchError((Object _) {
        debugPrint('Task board cleanup incomplete');
      });
    }
    input.dispose();
    super.dispose();
  }

  Future<void> perform(Future<void> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await action();
    } on FormatException catch (e) {
      error = e.message;
    } catch (_) {
      error = 'Could not finish. Please retry.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> start() => perform(() async {
    final guest = await ref.read(backendProvider).signIn();
    if (!mounted) return await guest.close();
    session = guest;
  });

  Future<void> add() => perform(() async {
    await session!.create(input.text);
    if (mounted) input.clear();
  });

  Future<void> finish(Task task) => perform(() => session!.complete(task.id));

  Future<void> reset() => perform(() async {
    await session!.close();
    session = null;
    if (mounted) input.clear();
  });

  @override
  Widget build(BuildContext context) {
    final guest = session;
    final tasks = guest?.list() ?? <Task>[];
    final done = tasks.where((task) => task.done).length;
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(
              padding: const EdgeInsets.all(24),
              shrinkWrap: true,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.science_outlined,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      widget.live ? 'APPWRITE GUEST' : 'OFFLINE DEMO',
                      style: theme.textTheme.labelMedium?.copyWith(
                        letterSpacing: 2,
                      ),
                    ),
                    const Spacer(),
                    if (guest != null)
                      TextButton(
                        key: const Key('reset'),
                        onPressed: busy ? null : reset,
                        child: const Text('End session'),
                      ),
                  ],
                ),
                const SizedBox(height: 20),
                Text(
                  'Task board',
                  style: theme.textTheme.displaySmall?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 12),
                if (guest == null && error != null) Text(error!),
                if (guest == null) ...[
                  Text(
                    widget.live
                        ? 'Use the dedicated Todo test project. Ending the session removes tasks and signs out. Server completion receipts are not connected.'
                        : 'Try a private board with a synthetic guest. Ending the session clears your tasks and completion receipts.',
                  ),
                  const SizedBox(height: 24),
                  FilledButton.icon(
                    key: const Key('start'),
                    onPressed: busy ? null : start,
                    icon: const Icon(Icons.arrow_forward),
                    label: const Text('Start a guest session'),
                  ),
                ] else ...[
                  Text(
                    '${guest.actor}  •  $done of ${tasks.length} complete',
                    key: const Key('progress'),
                  ),
                  const SizedBox(height: 12),
                  LinearProgressIndicator(
                    value: tasks.isEmpty ? 0 : done / tasks.length,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  const SizedBox(height: 24),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: TextField(
                          key: const Key('title'),
                          controller: input,
                          enabled: !busy,
                          onSubmitted: (_) => add(),
                          decoration: InputDecoration(
                            labelText: 'New task',
                            errorText: error,
                            errorMaxLines: 2,
                            border: const OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      FilledButton(
                        key: const Key('add'),
                        onPressed: busy ? null : add,
                        child: const Text('Add'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  if (tasks.isEmpty)
                    const Text('No tasks yet. Add one to get started.'),
                  for (final task in tasks.reversed)
                    Card(
                      elevation: 0,
                      color: Colors.white,
                      child: ListTile(
                        title: Text(
                          task.title,
                          style: TextStyle(
                            decoration: task.done
                                ? TextDecoration.lineThrough
                                : null,
                          ),
                        ),
                        leading: task.done
                            ? const Icon(
                                Icons.check_circle,
                                color: Color(0xff146957),
                              )
                            : IconButton(
                                key: Key('complete-${task.id}'),
                                tooltip: 'Complete ${task.title}',
                                onPressed: busy ? null : () => finish(task),
                                icon: const Icon(Icons.radio_button_unchecked),
                              ),
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
