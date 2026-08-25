// `sync --check` is CI's drift guard, and an exit code is the only part of it
// CI can see. The Apple loop has always fed its drift count into the code;
// the Android layers printed theirs to stderr and returned 0 — so a project
// with no Apple half (probe/android_appfunctions is exactly that) had a check
// that could never fail. These tests pin the exit code for the Android side.
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:os_intents_cli/src/sync.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

const _manifest = '''
{
  "formatVersion": 1,
  "source": "sync_check_fixture|lib/intents.dart",
  "libraryUri": "package:sync_check_fixture/intents.dart",
  "intents": [
    {
      "id": "dueToday",
      "functionName": "dueToday",
      "title": "Tasks due today",
      "phrases": ["What's due today in \$app"],
      "execution": "static",
      "systemImageName": "calendar",
      "showsInSpotlight": true,
      "showsSnippet": false,
      "providesDialog": true,
      "androidShortcut": true,
      "params": []
    }
  ],
  "entities": [],
  "enums": []
}
''';

const _androidManifest = '''
<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    <application android:label="fixture" android:name="\${applicationName}">
        <activity android:name=".MainActivity" android:exported="true">
            <meta-data
                android:name="android.app.shortcuts"
                android:resource="@xml/os_intents_shortcuts" />
            <intent-filter>
                <action android:name="android.intent.action.MAIN"/>
                <category android:name="android.intent.category.LAUNCHER"/>
            </intent-filter>
        </activity>
    </application>
</manifest>
''';

const _gradle = '''
android {
    namespace = "dev.osintents.sync_check_fixture"
    defaultConfig {
        applicationId = "dev.osintents.sync_check_fixture"
    }
}
''';

void main() {
  late Directory root;

  Future<int> sync(List<String> args) async {
    final runner = CommandRunner<int>('os_intents', 'test')
      ..addCommand(SyncCommand());
    return await runner.run(['sync', '--project', root.path, ...args]) ?? 0;
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('os_intents_sync_check');
    File(p.join(root.path, 'lib', 'app.os_intents.json'))
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(_manifest);
    File(
        p.join(
          root.path,
          'android',
          'app',
          'src',
          'main',
          'AndroidManifest.xml',
        ),
      )
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(_androidManifest);
    File(
      p.join(root.path, 'android', 'app', 'build.gradle.kts'),
    ).writeAsStringSync(_gradle);
    // No ios/ on purpose: this is the shape of probe/android_appfunctions,
    // where the Apple loop runs over zero destinations and its drift count
    // is always 0 — the Android count has to carry the check by itself.
  });

  tearDown(() => root.deleteSync(recursive: true));

  test('a freshly synced project passes --check', () async {
    expect(await sync([]), 0);
    expect(await sync(['--check']), 0);
  });

  test('shortcuts drift fails --check, not just stderr', () async {
    expect(await sync([]), 0);
    final xml = File(
      p.join(
        root.path,
        'android',
        'app',
        'src',
        'main',
        'res',
        'xml',
        'os_intents_shortcuts.xml',
      ),
    );
    expect(xml.existsSync(), isTrue);
    xml.writeAsStringSync('<shortcuts/>\n');

    expect(await sync(['--check']), 1);
  });

  test('a never-synced project fails --check outright', () async {
    expect(await sync(['--check']), 1);
  });

  test('AppFunctions drift fails --check too', () async {
    expect(await sync(['--android']), 0);
    final kotlinDir = Directory(
      p.join(
        root.path,
        'android',
        'app',
        'src',
        'main',
        'kotlin',
        'dev',
        'osintents',
        'sync_check_fixture',
      ),
    );
    final generated = kotlinDir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.kt'))
        .toList();
    expect(
      generated,
      isNotEmpty,
      reason: 'sync --android should have written Kotlin here',
    );
    generated.first.writeAsStringSync('// tampered\n');

    expect(await sync(['--android', '--check']), 1);
  });
}
