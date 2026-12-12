import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:task_backend/tasks.dart';

final backendProvider = Provider((ref) => TaskBackend());

void main() => runApp(const ProviderScope(child: TaskBoard()));

class TaskBoard extends StatelessWidget {
  const TaskBoard({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'Task board',
    theme: ThemeData(
      colorSchemeSeed: const Color(0xff146957),
      scaffoldBackgroundColor: const Color(0xfff5f6f0),
    ),
    home: const BoardPage(),
  );
}

class BoardPage extends ConsumerStatefulWidget {
  const BoardPage({super.key});
  @override
  ConsumerState<BoardPage> createState() => _BoardPageState();
}

class _BoardPageState extends ConsumerState<BoardPage> {
  final input = TextEditingController();
  TaskSession? session;
  String? error;
  bool busy = false;

  @override
  void dispose() {
    session?.close();
    input.dispose();
    super.dispose();
  }

  Future<void> start() async {
    if (busy) return;
    setState(() => busy = true);
    final guest = await ref.read(backendProvider).signIn();
    if (!mounted) {
      guest.close();
      return;
    }
    setState(() {
      session = guest;
      busy = false;
    });
  }

  void add() {
    try {
      session!.create(input.text);
      input.clear();
      setState(() => error = null);
    } on FormatException catch (e) {
      setState(() => error = e.message);
    }
  }

  Future<void> finish(Task task) async {
    if (busy) return;
    setState(() => busy = true);
    await session!.complete(task.id);
    if (mounted) setState(() => busy = false);
  }

  void reset() {
    session!.close();
    input.clear();
    setState(() {
      session = null;
      error = null;
    });
  }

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
                      'OFFLINE DEMO',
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
                if (guest == null) ...[
                  const Text(
                    'Try a private board with a synthetic guest. Ending the session clears your tasks and completion receipts.',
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
                        onPressed: add,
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
