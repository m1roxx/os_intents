import 'package:flutter_test/flutter_test.dart';
import 'package:os_intents/os_intents.dart';
import 'package:os_intents/testing.dart';

/// What the OS is handed matters more here than what the handler returned:
/// Siri reads the message out loud, Shortcuts prints it, an assistant repeats
/// it. So these tests assert on the wire map that leaves the dispatcher rather
/// than on the result that entered it.
void main() {
  late FakeOsIntentsPlatform platform;

  final registry = IntentRegistry({
    'signOut': IntentBinding(
      id: 'signOut',
      invoke: (_) async => const IntentResult.failure('Sign in first.'),
    ),
    'boom': IntentBinding(
      id: 'boom',
      invoke:
          (_) async => throw StateError('no auth token for alice@example.com'),
    ),
    'fine': IntentBinding(
      id: 'fine',
      invoke: (_) async => const IntentResult.dialog('Done'),
    ),
  });

  setUp(() async {
    platform = FakeOsIntentsPlatform.install();
    await OsIntents.install(registry);
  });

  tearDown(() {
    OsIntents.debugIncludeErrorDetail = true;
    OsIntents.unexpectedErrorMessage = 'The action could not be completed.';
  });

  test('failure carries the message the handler wrote', () {
    expect(const IntentResult.failure('Sign in first.').toWire(), {
      'kind': 'failure',
      'message': 'Sign in first.',
    });
  });

  test('a deliberate failure reaches the system unchanged', () async {
    // The one message here written for a person to hear, so it is the one
    // thing the dispatcher must not rewrite.
    expect(await platform.invokeIntent('signOut'), {
      'kind': 'failure',
      'message': 'Sign in first.',
    });
  });

  test('an unhandled exception does not reach the user', () async {
    OsIntents.debugIncludeErrorDetail = false;

    final wire = await platform.invokeIntent('boom');

    expect(wire['kind'], 'error');
    expect(wire['message'], 'The action could not be completed.');
    // The specific thing this guards: an exception's toString routinely
    // carries an identifier, a path or a row out of somebody's database, and
    // the system reads it out.
    expect('${wire['message']}', isNot(contains('alice@example.com')));
  });

  test('a debug build still says what broke', () async {
    // In development the only reader is whoever wrote the handler, and an
    // anonymous failure is a worse bug report than the exception.
    OsIntents.debugIncludeErrorDetail = true;

    final wire = await platform.invokeIntent('boom');

    expect(wire['kind'], 'error');
    expect('${wire['message']}', contains('alice@example.com'));
  });

  test('the message an app set is the one that is sent', () async {
    OsIntents.debugIncludeErrorDetail = false;
    OsIntents.unexpectedErrorMessage = 'Что-то пошло не так.';

    final wire = await platform.invokeIntent('boom');

    expect(wire['message'], 'Что-то пошло не так.');
  });

  test('an id nothing is registered for is an error, not a hang', () async {
    OsIntents.debugIncludeErrorDetail = false;
    final wire = await platform.invokeIntent('renamedLastWeek');

    expect(wire['kind'], 'error');
    // A missing handler means the generated native code is newer than the Dart
    // half — a developer's problem, which the user should not be reading.
    expect(wire['message'], 'The action could not be completed.');

    OsIntents.debugIncludeErrorDetail = true;
    expect(
      (await platform.invokeIntent('renamedLastWeek'))['message'],
      contains('build_runner'),
    );
  });

  test('a successful answer is untouched', () async {
    expect(await platform.invokeIntent('fine'), {
      'kind': 'dialog',
      'spoken': 'Done',
      'displayed': null,
    });
  });
}
