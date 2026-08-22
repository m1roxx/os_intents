import 'dart:async';

import 'registry.dart';
import 'result.dart';

/// Invokes intents in a plain Dart test, with no device and no Siri.
///
/// ```dart
/// final harness = IntentHarness($osIntentsRegistry);
/// final result = await harness.invoke('addTask', {'title': 'Buy milk'});
/// expect(result, isA<DialogResult>());
/// ```
class IntentHarness {
  IntentHarness(this._registry);

  final IntentRegistry _registry;

  /// Ids the generator produced. Useful as a regression test in itself: assert
  /// on this list and a renamed handler fails CI instead of silently orphaning
  /// the shortcuts your users already built.
  List<String> get registeredIds => _registry.bindings.keys.toList()..sort();

  Future<IntentResult> invoke(
    String id, [
    Map<String, Object?> args = const {},
  ]) {
    final binding = _registry[id];
    if (binding == null) {
      throw ArgumentError.value(
        id,
        'id',
        'not registered. Known ids: ${registeredIds.join(', ')}',
      );
    }
    return binding.invoke(args);
  }

  /// Entity types this library declared an `@EntityQuery` for, sorted.
  List<String> get entityTypes => _registry.entities.keys.toList()..sort();

  /// Runs an `@EntityQuery`'s `byIds`, as the system does when it turns an
  /// identifier a shortcut stored back into one of your objects.
  ///
  /// The three query methods answer in wire form — a list of flattened maps —
  /// rather than as your entity class, because that is what crosses to the
  /// generated native code. Asserting on these keys is the point: they are the
  /// ones the generated Swift reads, and nothing else in a `flutter test` can
  /// see them.
  Future<List<Map<String, Object?>>> entitiesByIds(
    String type,
    List<String> ids,
  ) => _entities(type).byIds(ids);

  /// Runs an `@EntityQuery`'s `matching` — what turns "mark **Buy milk** as
  /// done" into one of your objects.
  Future<List<Map<String, Object?>>> entitiesMatching(
    String type,
    String query,
  ) => _entities(type).matching(query);

  /// Runs an `@EntityQuery`'s `suggested`, which is what fills the picker in
  /// the Shortcuts editor.
  Future<List<Map<String, Object?>>> suggestedEntities(String type) =>
      _entities(type).suggested();

  EntityBinding _entities(String type) {
    final binding = _registry.entities[type];
    if (binding == null) {
      throw ArgumentError.value(
        type,
        'type',
        entityTypes.isEmpty
            ? 'no entity has an @EntityQuery in this registry'
            : 'has no @EntityQuery. Known types: ${entityTypes.join(', ')}',
      );
    }
    return binding;
  }
}
