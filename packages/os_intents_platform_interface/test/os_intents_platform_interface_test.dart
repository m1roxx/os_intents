// The default instance is the contract "a plugin-less build keeps working":
// every answer is the no-op one, and none of them throws. That contract is
// what makes `flutter test` pass on a host with no platform at all — and it
// is also why tests that want to prove something happened must install
// FakeOsIntentsPlatform instead of relying on these defaults.
import 'package:flutter_test/flutter_test.dart';
import 'package:os_intents_platform_interface/os_intents_platform_interface.dart';

class _Extending extends OsIntentsPlatform {
  @override
  void setInvocationHandler(
    IntentInvocationHandler handler, {
    bool background = false,
  }) {}

  @override
  void setEntityHandler(
    EntityQueryHandler handler, {
    bool background = false,
  }) {}

  @override
  Future<void> ready({bool background = false}) async {}

  @override
  Future<void> publishStaticValues(Map<String, Object?> values) async {}

  @override
  Future<bool> donate(String id, Map<String, Object?> args) async => true;

  @override
  Future<bool> refreshShortcutPhrases() async => true;

  @override
  Future<bool> reloadSnippet(String id) async => true;

  @override
  Future<bool> pushDynamicShortcut(Map<String, Object?> shortcut) async => true;

  @override
  Future<List<String>> dynamicShortcuts() async => const ['a'];

  @override
  Future<void> removeDynamicShortcuts(List<String>? ids) async {}

  @override
  Future<int> maxDynamicShortcuts() async => 5;

  @override
  Future<Map<String, Object?>?> debugInvokeBackground(
    String id,
    Map<String, Object?> args,
  ) async => null;

  @override
  Future<String?> debugStaticValue(String id) async => null;
}

// `implements` instead of `extends`: the platform-interface token must reject
// it, so a mock cannot silently masquerade as a real implementation.
class _Implementing implements OsIntentsPlatform {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final defaultInstance = OsIntentsPlatform.instance;

  group('the default instance', () {
    test('is installed before anyone registers', () {
      expect(defaultInstance, isNotNull);
    });

    test('answers false to donate', () async {
      expect(await defaultInstance.donate('id', {}), isFalse);
    });

    test('answers false to pushDynamicShortcut', () async {
      expect(await defaultInstance.pushDynamicShortcut({}), isFalse);
    });

    test('has no dynamic shortcuts and no room for any', () async {
      expect(await defaultInstance.dynamicShortcuts(), isEmpty);
      expect(await defaultInstance.maxDynamicShortcuts(), 0);
    });

    test('answers null to the debug hooks', () async {
      expect(await defaultInstance.debugInvokeBackground('id', {}), isNull);
      expect(await defaultInstance.debugStaticValue('id'), isNull);
    });

    test('completes the void calls without a platform', () async {
      defaultInstance.setInvocationHandler((id, args) async => {});
      defaultInstance.setEntityHandler((method, args) async => const []);
      await defaultInstance.ready();
      await defaultInstance.ready(background: true);
      await defaultInstance.publishStaticValues({'k': 'v'});
      await defaultInstance.removeDynamicShortcuts(null);
    });
  });

  group('instance registration', () {
    tearDown(() => OsIntentsPlatform.instance = defaultInstance);

    test('accepts a class that extends the interface', () async {
      OsIntentsPlatform.instance = _Extending();
      expect(await OsIntentsPlatform.instance.donate('id', {}), isTrue);
    });

    test('rejects a class that merely implements it', () {
      expect(
        () => OsIntentsPlatform.instance = _Implementing(),
        throwsAssertionError,
      );
    });
  });
}
