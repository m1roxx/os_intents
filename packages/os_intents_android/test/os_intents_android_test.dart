// The Dart half of the Android bridge. One channel carries both invocation
// paths — a shortcut tap routed to the UI isolate and an @AppFunction routed
// to the headless engine — so unlike iOS there is no per-isolate channel
// choice to test; what matters here is the shortcut surface and the debug
// hooks living on their own channel.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:os_intents_android/os_intents_android.dart';
import 'package:os_intents_platform_interface/os_intents_platform_interface.dart';

const _codec = StandardMethodCodec();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  const channel = MethodChannel('dev.osintents/background');
  const debug = MethodChannel('dev.osintents/debug');

  final outgoing = <MethodCall>[];
  Object? nextReply;

  setUp(() {
    outgoing.clear();
    nextReply = null;
    messenger.setMockMethodCallHandler(channel, (call) async {
      outgoing.add(call);
      return nextReply;
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockMethodCallHandler(debug, null);
  });

  /// Sends [call] the way the Kotlin side does and decodes the reply.
  Future<Object?> fromNative(String method, Object? arguments) async {
    Object? decoded;
    await messenger.handlePlatformMessage(
      'dev.osintents/background',
      _codec.encodeMethodCall(MethodCall(method, arguments)),
      (data) => decoded = data == null ? null : _codec.decodeEnvelope(data),
    );
    return decoded;
  }

  group('outgoing calls', () {
    test(
      'ready announces on the bridge channel from either isolate flag',
      () async {
        final platform = OsIntentsAndroid();
        await platform.ready();
        await platform.ready(background: true);
        expect(outgoing.map((c) => c.method), ['ready', 'ready']);
      },
    );

    test('publishStaticValues hands the map to publishStatic', () async {
      await OsIntentsAndroid().publishStaticValues({'dueToday': '3 tasks'});
      expect(outgoing.single.method, 'publishStatic');
      expect(outgoing.single.arguments, {'dueToday': '3 tasks'});
    });

    test(
      'pushDynamicShortcut sends the wire map and reads the answer',
      () async {
        nextReply = true;
        final pushed = await OsIntentsAndroid().pushDynamicShortcut({
          'id': 'task-1',
          'intentId': 'completeTask',
          'shortLabel': 'Buy milk',
          'args': {'taskId': 't-1'},
        });
        expect(pushed, isTrue);
        expect(outgoing.single.method, 'pushShortcut');
        expect(outgoing.single.arguments, {
          'id': 'task-1',
          'intentId': 'completeTask',
          'shortLabel': 'Buy milk',
          'args': {'taskId': 't-1'},
        });
      },
    );

    test(
      'a null pushShortcut reply is false — below the cap rule applies',
      () async {
        nextReply = null;
        expect(await OsIntentsAndroid().pushDynamicShortcut({}), isFalse);
      },
    );

    test('dynamicShortcuts recasts the id list', () async {
      nextReply = <Object?>['task-2', 'task-1'];
      expect(await OsIntentsAndroid().dynamicShortcuts(), ['task-2', 'task-1']);
      expect(outgoing.single.method, 'shortcuts');
    });

    test('removeDynamicShortcuts wraps ids, and null means all', () async {
      final platform = OsIntentsAndroid();
      await platform.removeDynamicShortcuts(['a', 'b']);
      await platform.removeDynamicShortcuts(null);
      expect(outgoing[0].arguments, {
        'ids': ['a', 'b'],
      });
      expect(outgoing[1].arguments, {'ids': null});
    });

    test(
      'maxDynamicShortcuts answers 0 when the platform stays silent',
      () async {
        nextReply = null;
        expect(await OsIntentsAndroid().maxDynamicShortcuts(), 0);
      },
    );

    test('the debug hooks live on their own channel', () async {
      final debugCalls = <MethodCall>[];
      messenger.setMockMethodCallHandler(debug, (call) async {
        debugCalls.add(call);
        return call.method == 'debugStaticValue'
            ? '3 tasks'
            : <Object?, Object?>{'kind': 'value', 'value': 2};
      });

      final platform = OsIntentsAndroid();
      final invoke = await platform.debugInvokeBackground('countOpenTasks', {});
      final static_ = await platform.debugStaticValue('dueToday');

      expect(invoke, {'kind': 'value', 'value': 2});
      expect(static_, '3 tasks');
      expect(debugCalls.map((c) => c.method), [
        'debugInvokeBackground',
        'debugStaticValue',
      ]);
      // Nothing leaked onto the bridge channel.
      expect(outgoing, isEmpty);
    });
  });

  group('what Android honestly does not have', () {
    test('donate answers false without touching the channel', () async {
      expect(await OsIntentsAndroid().donate('completeTask', {}), isFalse);
      expect(outgoing, isEmpty);
    });
  });

  group('incoming calls', () {
    test(
      'invoke reaches the installed handler and returns its wire map',
      () async {
        final platform = OsIntentsAndroid();
        late String seenId;
        platform.setInvocationHandler((id, args) async {
          seenId = id;
          return {'kind': 'dialog', 'message': 'done'};
        });

        final reply = await fromNative('invoke', {
          'id': 'completeTask',
          'args': {'taskId': 't-1'},
        });

        expect(seenId, 'completeTask');
        expect(reply, {'kind': 'dialog', 'message': 'done'});
      },
    );

    test('invoke with no handler answers a wire error, not silence', () async {
      final platform = OsIntentsAndroid();
      platform.setEntityHandler((method, args) async => const []);

      final reply = await fromNative('invoke', {
        'id': 'addTask',
        'args': <String, Object?>{},
      });
      expect(reply, {'kind': 'error', 'message': 'no handler installed'});
    });

    test('entity queries route by method prefix', () async {
      final platform = OsIntentsAndroid();
      late String seenMethod;
      platform.setEntityHandler((method, args) async {
        seenMethod = method;
        return [
          {'id': 'p-1'},
        ];
      });

      final reply = await fromNative('entities.byIds', {
        'ids': ['p-1'],
      });
      expect(seenMethod, 'entities.byIds');
      expect(reply, [
        {'id': 'p-1'},
      ]);
    });

    test('installing the entity handler after the invocation handler '
        'disconnects neither', () async {
      final platform = OsIntentsAndroid();
      platform.setInvocationHandler(
        (id, args) async => {'kind': 'value', 'value': id},
      );
      platform.setEntityHandler((method, args) async => const []);

      final invoke = await fromNative('invoke', {
        'id': 'dueToday',
        'args': <String, Object?>{},
      });
      final entities = await fromNative(
        'entities.suggested',
        <String, Object?>{},
      );

      expect(invoke, {'kind': 'value', 'value': 'dueToday'});
      expect(entities, isEmpty);
    });
  });

  test('registerWith installs this platform as the instance', () {
    final before = OsIntentsPlatform.instance;
    addTearDown(() => OsIntentsPlatform.instance = before);
    OsIntentsAndroid.registerWith();
    expect(OsIntentsPlatform.instance, isA<OsIntentsAndroid>());
  });
}
