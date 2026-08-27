import 'package:flutter/foundation.dart';
import 'package:os_intents_platform_interface/os_intents_platform_interface.dart';

import 'registry.dart';

/// One call to [OsIntents.donate], as the platform received it.
@immutable
class RecordedDonation {
  const RecordedDonation(this.id, this.args);

  final String id;

  /// Already in wire form — a `DateTime` as epoch milliseconds, an enum as its
  /// constant name — which is what the generated native decoder reads. Assert
  /// on this rather than on what you passed, since the conversion is the part
  /// that can be wrong.
  final Map<String, Object?> args;

  @override
  String toString() => 'RecordedDonation($id, $args)';
}

/// The platform, replaced by something a test can look inside.
///
/// Without one, everything `OsIntents` offers beyond running a handler is
/// invisible in tests: the default implementation of the platform interface
/// answers `false` and an empty list to keep a plugin-less desktop build
/// working, so a test of code that donates, publishes static answers or pushes
/// a launcher shortcut passes whether or not that code did anything at all.
///
/// ```dart
/// late FakeOsIntentsPlatform platform;
///
/// setUp(() async {
///   platform = FakeOsIntentsPlatform.install();
///   await OsIntents.install($osIntentsRegistry);
/// });
///
/// test('completing a task donates it', () async {
///   await completeTask('t-1');
///   expect(platform.donations.single.id, 'completeTask');
/// });
/// ```
///
/// It is also the only way to exercise the path the OS actually takes.
/// [IntentHarness] calls a handler directly; [invokeIntent] goes through the
/// dispatcher `OsIntents.install` registered, so what it returns is the wire
/// map the system would have been handed — including how a thrown exception is
/// turned into an error the user can be shown.
class FakeOsIntentsPlatform extends OsIntentsPlatform {
  FakeOsIntentsPlatform({
    this.donationsAccepted = true,
    this.shortcutSlots = 15,
  });

  /// Installs a fresh fake and forgets whatever a previous test installed.
  ///
  /// [OsIntents.install] keeps a static instance, so without the reset a
  /// second test would dispatch through the first test's registry — and the
  /// handlers there answer, so the failure looks like a wrong result rather
  /// than like stale state.
  static FakeOsIntentsPlatform install({
    bool donationsAccepted = true,
    int shortcutSlots = 15,
  }) {
    OsIntents.debugReset();
    final fake = FakeOsIntentsPlatform(
      donationsAccepted: donationsAccepted,
      shortcutSlots: shortcutSlots,
    );
    OsIntentsPlatform.instance = fake;
    return fake;
  }

  /// Whether [OsIntents.donate] reports that the platform took the donation.
  ///
  /// True is iOS. Set it false to stand where an app on Android stands, since
  /// the documented contract there is `false` rather than an error.
  final bool donationsAccepted;

  /// How many dynamic shortcuts this launcher holds. 0 stands in for iOS.
  final int shortcutSlots;

  /// Every donation, in order.
  final List<RecordedDonation> donations = [];

  /// What was last published for `Execution.static_` intents, keyed by id.
  ///
  /// Replaced wholesale by each call, exactly as both platforms do: the store
  /// is one record, so publishing a subset drops what is not in it.
  Map<String, Object?> staticValues = const {};

  /// Dynamic shortcuts currently on the fake launcher, lowest rank first.
  final List<Map<String, Object?>> shortcuts = [];

  /// Whether the app reported its handlers registered, per isolate.
  bool readyCalled = false;
  bool backgroundReadyCalled = false;

  IntentInvocationHandler? _invocations;
  IntentInvocationHandler? _backgroundInvocations;
  EntityQueryHandler? _entities;
  EntityQueryHandler? _backgroundEntities;

  // ── driving, as the OS would ────────────────────────────────────────────────

  /// Invokes an intent the way the system does, through the installed
  /// dispatcher.
  ///
  /// Returns the wire map the native side would receive: `{'kind': 'dialog',
  /// 'spoken': …}` for a spoken answer, `{'kind': 'failure', 'message': …}`
  /// for an [IntentResult.failure], `{'kind': 'error', …}` for a handler that
  /// threw.
  Future<Map<String, Object?>> invokeIntent(
    String id, {
    Map<String, Object?> args = const {},
    bool background = false,
  }) {
    final handler = background ? _backgroundInvocations : _invocations;
    if (handler == null) {
      throw StateError(
        'No invocation handler installed. Call OsIntents.install() '
        '${background ? '(or installBackground) ' : ''}first.',
      );
    }
    return handler(id, args);
  }

  /// Answers an entity query the way the system does.
  ///
  /// [method] is one of `entities.byIds`, `entities.matching`,
  /// `entities.suggested`, and [args] carries `type` plus whatever that method
  /// needs — the same shape the native side sends.
  Future<List<Map<String, Object?>>> queryEntities(
    String method,
    Map<String, Object?> args, {
    bool background = false,
  }) {
    final handler = background ? _backgroundEntities : _entities;
    if (handler == null) {
      throw StateError(
        'No entity handler installed. Call OsIntents.install().',
      );
    }
    return handler(method, args);
  }

  // ── the platform interface ─────────────────────────────────────────────────

  @override
  void setInvocationHandler(
    IntentInvocationHandler handler, {
    bool background = false,
  }) {
    if (background) {
      _backgroundInvocations = handler;
    } else {
      _invocations = handler;
    }
  }

  @override
  void setEntityHandler(EntityQueryHandler handler, {bool background = false}) {
    if (background) {
      _backgroundEntities = handler;
    } else {
      _entities = handler;
    }
  }

  @override
  Future<void> ready({bool background = false}) async {
    if (background) {
      backgroundReadyCalled = true;
    } else {
      readyCalled = true;
    }
  }

  @override
  Future<void> publishStaticValues(Map<String, Object?> values) async {
    staticValues = Map.unmodifiable(values);
  }

  @override
  Future<bool> donate(String id, Map<String, Object?> args) async {
    if (!donationsAccepted) return false;
    donations.add(RecordedDonation(id, Map.unmodifiable(args)));
    return true;
  }

  /// Ids passed to [OsIntents.reloadSnippet], in order.
  final List<String> snippetReloads = [];

  @override
  Future<bool> reloadSnippet(String id) async {
    snippetReloads.add(id);
    return true;
  }

  /// How many times [OsIntents.refreshShortcutPhrases] was called.
  ///
  /// A count rather than a boolean, because the interesting assertion is
  /// usually "the code that changed the data also refreshed the vocabulary,
  /// once" — a flag cannot catch the loop that refreshes per row.
  int phraseRefreshes = 0;

  @override
  Future<bool> refreshShortcutPhrases() async {
    phraseRefreshes++;
    return true;
  }

  @override
  Future<bool> pushDynamicShortcut(Map<String, Object?> shortcut) async {
    if (shortcutSlots == 0) return false;
    final id = shortcut['id'];
    // Same id replaces in place rather than appending, which is what
    // ShortcutManager does and what a test asserting on a list needs to see.
    final existing = shortcuts.indexWhere((s) => s['id'] == id);
    if (existing >= 0) {
      shortcuts[existing] = Map.unmodifiable(shortcut);
      return true;
    }
    if (shortcuts.length >= shortcutSlots) return false;
    shortcuts.add(Map.unmodifiable(shortcut));
    return true;
  }

  @override
  Future<List<String>> dynamicShortcuts() async => [
    for (final s in shortcuts) s['id'] as String,
  ];

  @override
  Future<void> removeDynamicShortcuts(List<String>? ids) async {
    if (ids == null) {
      shortcuts.clear();
      return;
    }
    shortcuts.removeWhere((s) => ids.contains(s['id']));
  }

  @override
  Future<int> maxDynamicShortcuts() async => shortcutSlots;

  @override
  Future<Map<String, Object?>?> debugInvokeBackground(
    String id,
    Map<String, Object?> args,
  ) => invokeIntent(id, args: args, background: _backgroundInvocations != null);

  /// What a static intent would answer with, read out of what was published.
  ///
  /// The same read the native side does — the spoken text of the stored
  /// result — so a test can assert that publishing and reading back agree
  /// without a device.
  @override
  Future<String?> debugStaticValue(String id) async {
    final wire = staticValues[id];
    if (wire is! Map) return null;
    return (wire['spoken'] ?? wire['displayed']) as String?;
  }
}
