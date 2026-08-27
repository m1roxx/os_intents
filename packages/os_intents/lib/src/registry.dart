import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:os_intents_platform_interface/os_intents_platform_interface.dart';

import 'result.dart';
import 'shortcuts.dart';
import 'wire.dart';

/// A single generated handler binding.
@immutable
class IntentBinding {
  const IntentBinding({required this.id, required this.invoke});

  final String id;
  final Future<IntentResult> Function(Map<String, Object?> args) invoke;
}

/// One generated entity type, wired to the user's `@EntityQuery` class.
///
/// Each callback returns entities already flattened to maps, because that is
/// what crosses the method channel — the generator emits the encoder.
@immutable
class EntityBinding {
  const EntityBinding({
    required this.typeName,
    required this.byIds,
    required this.matching,
    required this.suggested,
  });

  final String typeName;
  final Future<List<Map<String, Object?>>> Function(List<String> ids) byIds;
  final Future<List<Map<String, Object?>>> Function(String query) matching;
  final Future<List<Map<String, Object?>>> Function() suggested;
}

/// Lookup table produced by `os_intents_gen`.
///
/// You never build one by hand — `part 'intents.g.dart'` emits
/// `$osIntentsRegistry` and you pass it to [OsIntents.install].
@immutable
class IntentRegistry {
  const IntentRegistry(this.bindings, {this.entities = const {}});

  final Map<String, IntentBinding> bindings;
  final Map<String, EntityBinding> entities;

  IntentBinding? operator [](String id) => bindings[id];
}

/// Entry point wired up once from `main()`.
class OsIntents {
  OsIntents._(this._registry);

  static OsIntents? _instance;
  final IntentRegistry _registry;

  static OsIntents get instance {
    final i = _instance;
    if (i == null) {
      throw StateError(
        'OsIntents.install() has not been called. Add it to main() before '
        'runApp(), passing the generated \$osIntentsRegistry.',
      );
    }
    return i;
  }

  /// Forgets the installed registry.
  ///
  /// For tests: `install` keeps a static instance, so a second test would
  /// otherwise dispatch through the first one's handlers — which answer, so
  /// the failure reads as a wrong result rather than as stale state.
  /// `FakeOsIntentsPlatform.install()` calls this for you.
  static void debugReset() {
    _instance = null;
  }

  /// Registers the generated handlers and starts listening for invocations.
  ///
  /// Call from `main()` before `runApp`.
  static Future<OsIntents> install(IntentRegistry registry) async {
    final me = _instance = OsIntents._(registry);
    OsIntentsPlatform.instance
      ..setInvocationHandler(me._dispatch)
      ..setEntityHandler(me._dispatchEntities);
    await OsIntentsPlatform.instance.ready();
    return me;
  }

  /// Entry point of the headless isolate, called by generated code.
  ///
  /// You do not call this yourself: the generator emits
  /// `osIntentsBackgroundEntrypoint`, and the native side runs that when an
  /// `Execution.background` intent fires with no UI engine alive.
  ///
  /// This isolate is a different world from the UI one — separate memory,
  /// separate singletons, nothing shared. A handler that reads app state must
  /// read it from disk, not from a variable it set while the app was on screen.
  static Future<OsIntents> installBackground(IntentRegistry registry) async {
    // The binding is not set up for us here the way it is in main().
    WidgetsFlutterBinding.ensureInitialized();

    // Without this, plugins registered only on the Dart side (anything using
    // dartPluginClass) are missing, and their channels answer nothing.
    DartPluginRegistrant.ensureInitialized();

    final me = _instance = OsIntents._(registry);
    OsIntentsPlatform.instance
      ..setInvocationHandler(me._dispatch, background: true)
      ..setEntityHandler(me._dispatchEntities, background: true);
    await OsIntentsPlatform.instance.ready(background: true);
    return me;
  }

  /// Publishes answers that `Execution.static_` intents return without starting
  /// any Dart at all.
  ///
  /// Keys are intent ids. Call it whenever the underlying data changes — the
  /// app is the only thing that can, since the static path deliberately runs no
  /// code of yours:
  ///
  /// ```dart
  /// await OsIntents.publishStatic({
  ///   'dueToday': IntentResult.dialog('3 tasks due today'),
  /// });
  /// ```
  ///
  /// Whole results rather than plain strings, so an intent that shows a card
  /// can answer with one on this path too.
  ///
  /// An id with nothing published falls back to running the handler headlessly,
  /// so forgetting this costs speed, not correctness.
  static Future<void> publishStatic(Map<String, IntentResult> results) {
    for (final e in results.entries) {
      if (e.value is NeedsConfirmationResult) {
        // The static path exists to answer instantly with nothing running —
        // there is no handler to re-invoke with the user's choice, so a
        // published question could never be answered.
        throw ArgumentError.value(
          e.value,
          'results',
          'Intent "${e.key}": IntentResult.needsConfirmation cannot be '
              'published. A static answer has no handler to continue with.',
        );
      }
    }
    return OsIntentsPlatform.instance.publishStaticValues({
      for (final e in results.entries) e.key: e.value.toWire(),
    });
  }

  /// The label the user chose in a [IntentResult.needsConfirmation] round, or
  /// null on the first run of the handler.
  ///
  /// Only meaningful while a handler is executing — it reads from the zone the
  /// dispatcher ran it in, so calling it anywhere else answers null.
  static String? get confirmationChoice =>
      Zone.current[#osIntentsConfirmationChoice] as String?;

  /// Tells the system an intent just happened, so it can offer it back later.
  ///
  /// Declaring an intent makes it *available*: a user who goes looking will
  /// find it in Shortcuts and Spotlight. Donating one makes it *suggested* —
  /// iOS learns that this action, with these values, follows this moment, and
  /// starts putting it in front of the user unasked. Call it from the same
  /// place that did the work:
  ///
  /// ```dart
  /// await TaskRepo.instance.create(title: title);
  /// await OsIntents.donate('addTask', {'title': title});
  /// ```
  ///
  /// [args] takes the values your handler would have received: a `DateTime` or
  /// an enum constant as itself, an entity as its identifier. Every one is
  /// optional, and donating with no values at all is meaningful — it says the
  /// action happened. Anything the system cannot fill in keeps whatever the
  /// intent's own default is.
  ///
  /// Returns whether the platform did anything, and **false on Android**,
  /// where there is nothing to donate to. That is not a gap waiting to be
  /// filled: Android's nearest equivalent is a dynamic shortcut, which is a
  /// launcher entry the app manages by hand rather than a hint to a ranking
  /// model. Guarding on the result is unnecessary — a donation that goes
  /// nowhere costs nothing.
  static Future<bool> donate(
    String id, [
    Map<String, Object?> args = const {},
  ]) => OsIntentsPlatform.instance.donate(id, {
    for (final e in args.entries) e.key: wireValue(e.value),
  });

  /// Re-reads the value lists behind parameterized phrases.
  ///
  /// A phrase can name an entity or enum parameter — `'Open \$project in
  /// \$app'` — and Siri matches it against values it already holds: an enum's
  /// cases, or what the entity query's `suggested()` answered the last time it
  /// was asked. That snapshot does not follow your data on its own. Call this
  /// after the underlying data changes, from the same place that changed it:
  ///
  /// ```dart
  /// await repo.createProject(name);
  /// await OsIntents.refreshShortcutPhrases();
  /// ```
  ///
  /// Returns whether the platform did anything — **false on Android**, where
  /// spoken triggers go through Google's fixed capability catalogue rather
  /// than the app's own wording, and false on iOS when no intent declares a
  /// phrase.
  static Future<bool> refreshShortcutPhrases() =>
      OsIntentsPlatform.instance.refreshShortcutPhrases();

  /// Asks the system to redraw a `liveSnippet` intent's card right now.
  ///
  /// The card already redraws itself after any of its buttons run; this is
  /// for the third party — the app. Data changed under a card the user may be
  /// looking at, so the app that changed it asks for the redraw:
  ///
  /// ```dart
  /// await repo.complete(taskId);
  /// await OsIntents.reloadSnippet('dueToday');
  /// ```
  ///
  /// Returns whether the platform did anything — false on Android, below
  /// iOS 26, and for an id that is not a liveSnippet intent. Nothing showing
  /// the card is not an error, so calling it eagerly costs nothing.
  static Future<bool> reloadSnippet(String id) =>
      OsIntentsPlatform.instance.reloadSnippet(id);

  /// Puts a particular action on the Android launcher, while the app runs.
  ///
  /// The Android half of what [donate] does on iOS, under its own name because
  /// they are different mechanisms: a donation is a hint to a ranking model
  /// that iOS may act on, and this is an entry the app owns outright. Both
  /// answer the same question — "the user just did this, offer it back".
  ///
  /// ```dart
  /// await OsIntents.pushShortcut(
  ///   DynamicShortcut(
  ///     id: 'task-${task.id}',
  ///     intentId: 'completeTask',
  ///     shortLabel: task.title,
  ///     args: {'taskId': task.id},
  ///   ),
  /// );
  /// ```
  ///
  /// Returns whether anything was published — **false on iOS**, where there is
  /// no launcher to publish to, and false on Android when the app is already at
  /// [maxShortcuts] on a device too old for the system to make room itself.
  /// Which shortcut to lose is the app's decision, not this package's, so it is
  /// reported rather than guessed at.
  static Future<bool> pushShortcut(DynamicShortcut shortcut) =>
      OsIntentsPlatform.instance.pushDynamicShortcut(shortcut.toWire());

  /// Ids of the dynamic shortcuts currently published, lowest rank first.
  static Future<List<String>> shortcuts() =>
      OsIntentsPlatform.instance.dynamicShortcuts();

  /// Takes dynamic shortcuts back off the launcher.
  ///
  /// Passing nothing removes all of them, which is what a sign-out wants: a
  /// shortcut naming somebody's task should not outlive their session.
  static Future<void> removeShortcuts([List<String>? ids]) =>
      OsIntentsPlatform.instance.removeDynamicShortcuts(ids);

  /// How many dynamic shortcuts this launcher will hold. 0 on iOS.
  ///
  /// Worth asking rather than assuming — Android guarantees at least five and
  /// launchers commonly allow more.
  static Future<int> maxShortcuts() =>
      OsIntentsPlatform.instance.maxDynamicShortcuts();

  /// Reads back what a generated `Execution.static_` intent would answer with.
  ///
  /// For development: confirms [publishStatic] and the native read side agree,
  /// which is not otherwise observable from Dart.
  static Future<String?> debugStaticValue(String id) =>
      OsIntentsPlatform.instance.debugStaticValue(id);

  /// Runs an intent through the headless engine even though the app is open.
  ///
  /// For verifying the background path during development: the normal router
  /// reuses the UI isolate whenever it is alive, so nothing else exercises this
  /// short of getting Siri to background-launch the app. Not for production use
  /// — a real handler invoked this way sees the background isolate's empty
  /// world, not the state on screen.
  static Future<Map<String, Object?>?> debugInvokeBackground(
    String id, [
    Map<String, Object?> args = const {},
  ]) => OsIntentsPlatform.instance.debugInvokeBackground(id, args);

  /// Answers the OS while it is resolving an entity the user referred to.
  ///
  /// Runs before the handler does — this is what makes "mark **Buy milk** as
  /// done" turn a spoken phrase into one of your objects.
  Future<List<Map<String, Object?>>> _dispatchEntities(
    String method,
    Map<String, Object?> args,
  ) async {
    final type = args['type'] as String?;
    final binding = type == null ? null : _registry.entities[type];
    if (binding == null) {
      debugPrint(
        'os_intents: no @EntityQuery registered for entity "$type". '
        'Re-run build_runner if you just added one.',
      );
      return const [];
    }
    try {
      return switch (method) {
        'entities.byIds' => await binding.byIds(
          (args['ids'] as List? ?? const []).cast<String>(),
        ),
        'entities.matching' => await binding.matching(
          args['query'] as String? ?? '',
        ),
        'entities.suggested' => await binding.suggested(),
        _ => const <Map<String, Object?>>[],
      };
    } catch (e, st) {
      // Returning empty beats throwing: the user sees "no matches" instead of
      // Shortcuts reporting that the app failed.
      debugPrint(
        'os_intents: entity query "$method" on "$type" threw: $e\n$st',
      );
      return const [];
    }
  }

  Future<Map<String, Object?>> _dispatch(
    String id,
    Map<String, Object?> args,
  ) async {
    final binding = _registry[id];
    if (binding == null) {
      // The native side holds a compile-time list of intents; a miss here means
      // the generated Swift/Kotlin is newer than the Dart half.
      const advice =
          'Re-run build_runner so the Dart registry matches the generated '
          'native code.';
      debugPrint('os_intents: no handler registered for intent "$id". $advice');
      return _unexpected('No handler registered for intent "$id". $advice');
    }
    try {
      // The chosen confirmation label rides in on a reserved key, and reaches
      // the handler through the zone rather than through its parameters — the
      // generated binding decodes only what the function declares, and a
      // choice is not a parameter of the action, it is a property of this
      // particular run.
      final choice = args['__osIntentsChoice'];
      final result = choice is String
          ? await runZoned(
              () => binding.invoke(args),
              zoneValues: {#osIntentsConfirmationChoice: choice},
            )
          : await binding.invoke(args);
      return result.toWire();
    } catch (e, st) {
      debugPrint('os_intents: handler "$id" threw: $e\n$st');
      return _unexpected('$e');
    }
  }

  /// The wire form of "this went wrong in a way nobody planned for".
  ///
  /// [developerMessage] is written for whoever wrote the handler; what the OS
  /// gets is [unexpectedErrorMessage]. Siri reads the message out, Shortcuts
  /// puts it in a red box and an assistant repeats it, so an exception's
  /// `toString()` — which routinely carries an identifier, a path or a row
  /// from somebody's database — is not a thing to hand over. A handler that
  /// has something useful to say says it with `IntentResult.failure`, which is
  /// passed through untouched.
  ///
  /// The detail is not lost: the caller has already printed it, and in a debug
  /// build it is sent on as well, since during development the whole point of
  /// the message is to name what broke.
  static Map<String, Object?> _unexpected(String developerMessage) {
    return {
      'kind': 'error',
      'message': debugIncludeErrorDetail
          ? developerMessage
          : unexpectedErrorMessage,
    };
  }

  /// What the system is told when a handler throws.
  ///
  /// Deliberately says nothing: an unhandled exception is by definition a case
  /// nobody wrote a sentence for. Set it once from `main()` to localise it, or
  /// return `IntentResult.failure` from the handler to say something specific
  /// — that text is the handler's own and reaches the user unchanged.
  ///
  /// One limitation, stated rather than hidden: a headless invocation runs in
  /// an isolate that never calls `main()`, so a value set there does not reach
  /// it and a background handler that throws falls back to the English
  /// default. `IntentResult.failure` has no such gap — it is a value the
  /// handler returns, in whatever isolate it is running — which is the other
  /// reason to prefer it for anything a user was meant to read.
  static String unexpectedErrorMessage = 'The action could not be completed.';

  /// Whether the real exception text reaches the OS as well as the log.
  ///
  /// True in a debug build, where the only reader is the person who wrote the
  /// handler and an anonymous failure is a worse bug report than a stack
  /// trace. False in release, where the reader is a user.
  static bool debugIncludeErrorDetail = kDebugMode;
}
