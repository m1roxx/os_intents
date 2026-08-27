import 'package:flutter_test/flutter_test.dart';
import 'package:os_intents/os_intents.dart';
import 'package:os_intents/testing.dart';

/// Everything `OsIntents` offers beyond running a handler goes through the
/// platform, and the default implementation answers `false` and an empty list
/// to keep a plugin-less build working — so without a fake in the way, a test
/// of code that donates or publishes passes whether or not it did anything.
void main() {
  late FakeOsIntentsPlatform platform;

  final tasks = [
    {'id': 't1', 'displayName': 'Buy milk'},
    {'id': 't2', 'displayName': 'Call the bank'},
  ];

  final registry = IntentRegistry(
    {
      'addTask': IntentBinding(
        id: 'addTask',
        invoke: (args) async => IntentResult.dialog('Added "${args['title']}"'),
      ),
      'dueToday': IntentBinding(
        id: 'dueToday',
        invoke: (_) async => const IntentResult.dialog('3 tasks due today'),
      ),
    },
    entities: {
      'Task': EntityBinding(
        typeName: 'Task',
        byIds: (ids) async =>
            tasks.where((t) => ids.contains(t['id'])).toList(),
        matching: (query) async => tasks
            .where(
              (t) =>
                  t['displayName']!.toLowerCase().contains(query.toLowerCase()),
            )
            .toList(),
        suggested: () async => tasks,
      ),
    },
  );

  setUp(() async {
    platform = FakeOsIntentsPlatform.install();
    await OsIntents.install(registry);
  });

  test('install reports the app ready, which unblocks a cold launch', () async {
    // The native side buffers an invocation that arrives before this: an
    // intent-triggered launch otherwise races app startup and drops the very
    // invocation that caused it.
    expect(platform.readyCalled, isTrue);
  });

  test('a second install does not dispatch through the first registry', () {
    // The failure this guards reads as a wrong answer rather than as stale
    // state, because the previous test's handlers do answer.
    final other = FakeOsIntentsPlatform.install();
    expect(() => other.invokeIntent('addTask'), throwsA(isA<StateError>()));
  });

  group('donation', () {
    test('records the values in the shape the native decoder reads', () async {
      await OsIntents.donate('addTask', {
        'title': 'Buy milk',
        'when': DateTime.utc(2026, 8, 1),
        'priority': _Priority.high,
      });

      final donation = platform.donations.single;
      expect(donation.id, 'addTask');
      // Converted, not raw: this is the assertion that catches a wire format
      // drifting away from what the generated Swift decodes.
      expect(donation.args, {
        'title': 'Buy milk',
        'when': DateTime.utc(2026, 8, 1).millisecondsSinceEpoch,
        'priority': 'high',
      });
    });

    test('answers false where the platform has nowhere to put it', () async {
      final android = FakeOsIntentsPlatform.install(donationsAccepted: false);
      await OsIntents.install(registry);

      expect(await OsIntents.donate('addTask'), isFalse);
      expect(android.donations, isEmpty);
    });
  });

  group('confirmation rounds', () {
    final asking = IntentRegistry({
      'clearDone': IntentBinding(
        id: 'clearDone',
        invoke: (_) async {
          final choice = OsIntents.confirmationChoice;
          if (choice == null) {
            return const IntentResult.needsConfirmation(
              'Delete 3 tasks?',
              options: [ConfirmationOption.destructive('Delete')],
            );
          }
          return IntentResult.dialog('Chose $choice');
        },
      ),
    });

    test('the first run asks, the second sees the choice', () async {
      await OsIntents.install(asking);

      final first = await platform.invokeIntent('clearDone');
      expect(first['kind'], 'needsConfirmation');

      // The native resolver re-invokes with the chosen label on a reserved
      // key; the handler reads it back through the zone, never through its
      // parameters.
      final second = await platform.invokeIntent(
        'clearDone',
        args: {'__osIntentsChoice': 'Delete'},
      );
      expect(second, {
        'kind': 'dialog',
        'spoken': 'Chose Delete',
        'displayed': null,
      });
    });

    test('outside a handler the choice reads null', () {
      expect(OsIntents.confirmationChoice, isNull);
    });

    test('a published needsConfirmation is refused, not stored', () async {
      // The static path has no handler to continue with, so the question
      // could never be answered — refusing beats a prompt that hangs.
      expect(
        () => OsIntents.publishStatic(const {
          'dueToday': IntentResult.needsConfirmation('Sure?'),
        }),
        throwsArgumentError,
      );
      expect(platform.staticValues, isEmpty);
    });
  });

  group('phrase vocabulary', () {
    test('a refresh reaches the platform, and is counted', () async {
      expect(await OsIntents.refreshShortcutPhrases(), isTrue);
      expect(await OsIntents.refreshShortcutPhrases(), isTrue);
      // A count rather than a flag: the assertion a caller usually wants is
      // "the code that changed ten rows refreshed once, not ten times".
      expect(platform.phraseRefreshes, 2);
    });
  });

  group('static answers', () {
    test('publishing and reading back agree', () async {
      await OsIntents.publishStatic({
        'dueToday': const IntentResult.dialog('3 tasks due today'),
      });

      expect(platform.staticValues.keys, ['dueToday']);
      expect(await OsIntents.debugStaticValue('dueToday'), '3 tasks due today');
    });

    test('a later publish replaces the store rather than merging', () async {
      // Both platforms keep one record, so publishing a subset drops what is
      // not in it — an app that publishes one id at a time silently loses the
      // others, and this is where that shows up.
      await OsIntents.publishStatic({
        'dueToday': const IntentResult.dialog('3'),
        'overdue': const IntentResult.dialog('1'),
      });
      await OsIntents.publishStatic({
        'dueToday': const IntentResult.dialog('4'),
      });

      expect(platform.staticValues.keys, ['dueToday']);
      expect(await OsIntents.debugStaticValue('overdue'), isNull);
    });
  });

  group('dynamic shortcuts', () {
    const shortcut = DynamicShortcut(
      id: 'task-7',
      intentId: 'completeTask',
      shortLabel: 'Buy milk',
    );

    test('push, list, replace on the same id, and remove', () async {
      expect(await OsIntents.pushShortcut(shortcut), isTrue);
      expect(await OsIntents.shortcuts(), ['task-7']);

      await OsIntents.pushShortcut(
        const DynamicShortcut(
          id: 'task-7',
          intentId: 'completeTask',
          shortLabel: 'Buy oat milk',
        ),
      );
      expect(await OsIntents.shortcuts(), ['task-7']);
      expect(platform.shortcuts.single['shortLabel'], 'Buy oat milk');

      await OsIntents.removeShortcuts();
      expect(await OsIntents.shortcuts(), isEmpty);
    });

    test('reports the cap rather than silently dropping', () async {
      final small = FakeOsIntentsPlatform.install(shortcutSlots: 1);
      await OsIntents.install(registry);

      expect(await OsIntents.maxShortcuts(), 1);
      expect(await OsIntents.pushShortcut(shortcut), isTrue);
      expect(
        await OsIntents.pushShortcut(
          const DynamicShortcut(
            id: 'task-8',
            intentId: 'completeTask',
            shortLabel: 'Call the bank',
          ),
        ),
        isFalse,
      );
      expect(small.shortcuts, hasLength(1));
    });

    test('a platform with no launcher takes none', () async {
      final ios = FakeOsIntentsPlatform.install(shortcutSlots: 0);
      await OsIntents.install(registry);

      expect(await OsIntents.pushShortcut(shortcut), isFalse);
      expect(ios.shortcuts, isEmpty);
    });
  });

  group('driving the dispatcher as the system does', () {
    test('an invocation comes back as the wire map', () async {
      expect(await platform.invokeIntent('addTask', args: {'title': 'x'}), {
        'kind': 'dialog',
        'spoken': 'Added "x"',
        'displayed': null,
      });
    });

    test('an entity query answers in wire form', () async {
      final found = await platform.queryEntities('entities.matching', {
        'type': 'Task',
        'query': 'milk',
      });
      expect(found, [
        {'id': 't1', 'displayName': 'Buy milk'},
      ]);
    });

    test('a query for a type nothing declared answers empty', () async {
      // Not an error: an entity nobody registered means "no matches" to the
      // user, and throwing would make Shortcuts report the app as broken.
      expect(
        await platform.queryEntities('entities.matching', {
          'type': 'Ghost',
          'query': 'x',
        }),
        isEmpty,
      );
    });
  });
}

enum _Priority { high }
