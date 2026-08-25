// The Dart half of the iOS bridge: what goes out on which channel, and how an
// incoming call from the Swift side is routed. The wire format is the
// contract — these tests pin the Dart side of it, the same way
// `emit_test.dart` pins the encoder against the Swift `init(wire:)`.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:os_intents_ios/os_intents_ios.dart';
import 'package:os_intents_platform_interface/os_intents_platform_interface.dart';

const _codec = StandardMethodCodec();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  const bridge = MethodChannel('dev.osintents/bridge');
  const background = MethodChannel('dev.osintents/background');

  final outgoing = <MethodCall>[];
  Object? nextReply;

  setUp(() {
    outgoing.clear();
    nextReply = null;
    messenger.setMockMethodCallHandler(bridge, (call) async {
      outgoing.add(call);
      return nextReply;
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(bridge, null);
    messenger.setMockMethodCallHandler(background, null);
    messenger.setMockMessageHandler('dev.osintents/bridge', null);
    messenger.setMockMessageHandler('dev.osintents/background', null);
  });

  /// Sends [call] the way the Swift side does and decodes the reply envelope.
  Future<Object?> fromNative(
    String channel,
    String method,
    Object? arguments,
  ) async {
    Object? decoded;
    await messenger.handlePlatformMessage(
      channel,
      _codec.encodeMethodCall(MethodCall(method, arguments)),
      (data) => decoded = data == null ? null : _codec.decodeEnvelope(data),
    );
    return decoded;
  }

  group('outgoing calls', () {
    test('ready announces on the channel it was asked about', () async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(bridge, (call) async {
        calls.add('fg:${call.method}');
        return null;
      });
      messenger.setMockMethodCallHandler(background, (call) async {
        calls.add('bg:${call.method}');
        return null;
      });

      final platform = OsIntentsIos();
      await platform.ready();
      await platform.ready(background: true);
      expect(calls, ['fg:ready', 'bg:ready']);
    });

    test('publishStaticValues hands the map to publishStatic', () async {
      await OsIntentsIos().publishStaticValues({'dueToday': '3 tasks'});
      expect(outgoing.single.method, 'publishStatic');
      expect(outgoing.single.arguments, {'dueToday': '3 tasks'});
    });

    test('donate sends id and args, and reads the answer', () async {
      nextReply = true;
      final donated = await OsIntentsIos().donate('completeTask', {
        'taskId': 't-1',
      });
      expect(donated, isTrue);
      expect(outgoing.single.method, 'donate');
      expect(outgoing.single.arguments, {
        'id': 'completeTask',
        'args': {'taskId': 't-1'},
      });
    });

    test('donate treats a null reply as false, not as an error', () async {
      nextReply = null;
      expect(await OsIntentsIos().donate('id', {}), isFalse);
    });

    test('debugInvokeBackground recasts the reply map', () async {
      nextReply = <Object?, Object?>{'kind': 'dialog', 'message': 'done'};
      final out = await OsIntentsIos().debugInvokeBackground('addTask', {
        'title': 'Buy milk',
      });
      expect(out, isA<Map<String, Object?>>());
      expect(out, {'kind': 'dialog', 'message': 'done'});
    });

    test('debugStaticValue passes the id through', () async {
      nextReply = '3 tasks';
      expect(await OsIntentsIos().debugStaticValue('dueToday'), '3 tasks');
      expect(outgoing.single.arguments, {'id': 'dueToday'});
    });
  });

  group('what iOS honestly does not have', () {
    test('dynamic shortcuts answer no without touching the channel', () async {
      final platform = OsIntentsIos();
      expect(await platform.pushDynamicShortcut({'id': 's'}), isFalse);
      expect(await platform.dynamicShortcuts(), isEmpty);
      expect(await platform.maxDynamicShortcuts(), 0);
      await platform.removeDynamicShortcuts(null);
      expect(outgoing, isEmpty);
    });
  });

  group('incoming calls', () {
    test(
      'invoke reaches the installed handler and returns its wire map',
      () async {
        final platform = OsIntentsIos();
        late String seenId;
        late Map<String, Object?> seenArgs;
        platform.setInvocationHandler((id, args) async {
          seenId = id;
          seenArgs = args;
          return {'kind': 'dialog', 'message': 'Added "Buy milk"'};
        });

        final reply = await fromNative('dev.osintents/bridge', 'invoke', {
          'id': 'addTask',
          'args': {'title': 'Buy milk'},
        });

        expect(seenId, 'addTask');
        expect(seenArgs, {'title': 'Buy milk'});
        expect(reply, {'kind': 'dialog', 'message': 'Added "Buy milk"'});
      },
    );

    test('invoke with no handler answers a wire error, not silence', () async {
      final platform = OsIntentsIos();
      // Wiring happens on the first installation; an entity handler is enough
      // to open the channel without installing an invocation handler.
      platform.setEntityHandler((method, args) async => const []);

      final reply = await fromNative('dev.osintents/bridge', 'invoke', {
        'id': 'addTask',
        'args': <String, Object?>{},
      });
      expect(reply, {'kind': 'error', 'message': 'no handler installed'});
    });

    test('entity queries route by method prefix', () async {
      final platform = OsIntentsIos();
      late String seenMethod;
      platform.setEntityHandler((method, args) async {
        seenMethod = method;
        return [
          {'id': 'p-1', 'title': 'Groceries'},
        ];
      });

      final reply = await fromNative(
        'dev.osintents/bridge',
        'entities.matching',
        {'entity': 'Project', 'query': 'groc'},
      );

      expect(seenMethod, 'entities.matching');
      expect(reply, [
        {'id': 'p-1', 'title': 'Groceries'},
      ]);
    });

    test(
      'no entities declared answers an empty list, the normal case',
      () async {
        final platform = OsIntentsIos();
        platform.setInvocationHandler((id, args) async => {});

        final reply = await fromNative(
          'dev.osintents/bridge',
          'entities.byIds',
          {'ids': <String>[]},
        );
        expect(reply, isEmpty);
      },
    );

    test('installing the entity handler after the invocation handler '
        'disconnects neither', () async {
      // One handler per channel, dispatching by method: a second
      // setMethodCallHandler would silently replace the first, which is the
      // bug the _wire guard exists to prevent.
      final platform = OsIntentsIos();
      platform.setInvocationHandler(
        (id, args) async => {'kind': 'value', 'value': id},
      );
      platform.setEntityHandler((method, args) async => const []);

      final invoke = await fromNative('dev.osintents/bridge', 'invoke', {
        'id': 'countOpenTasks',
        'args': <String, Object?>{},
      });
      final entities = await fromNative(
        'dev.osintents/bridge',
        'entities.suggested',
        <String, Object?>{},
      );

      expect(invoke, {'kind': 'value', 'value': 'countOpenTasks'});
      expect(entities, isEmpty);
    });

    test('background handlers listen on their own channel', () async {
      final platform = OsIntentsIos();
      final calls = <String>[];
      platform.setInvocationHandler((id, args) async {
        calls.add('fg:$id');
        return {};
      });
      platform.setInvocationHandler((id, args) async {
        calls.add('bg:$id');
        return {};
      }, background: true);

      await fromNative('dev.osintents/bridge', 'invoke', {
        'id': 'a',
        'args': <String, Object?>{},
      });
      await fromNative('dev.osintents/background', 'invoke', {
        'id': 'b',
        'args': <String, Object?>{},
      });

      expect(calls, ['fg:a', 'bg:b']);
    });
  });

  test('registerWith installs this platform as the instance', () {
    final before = OsIntentsPlatform.instance;
    addTearDown(() => OsIntentsPlatform.instance = before);
    OsIntentsIos.registerWith();
    expect(OsIntentsPlatform.instance, isA<OsIntentsIos>());
  });
}
