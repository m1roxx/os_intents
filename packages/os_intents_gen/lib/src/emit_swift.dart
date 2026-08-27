import 'emit_strings.dart';
import 'model.dart';

/// Emits the Swift the OS reads at compile time.
///
/// Everything lands in the app target (`ios/Runner/OsIntents/`). Risk #1 showed
/// intents are also picked up from a plugin module, but Risk #1b showed the
/// `AppShortcutsProvider` is not — and since a package in `~/.pub-cache` is
/// shared between projects and wiped by `pub cache repair`, generated sources
/// could never have lived there anyway. See docs/risk1.md.
class SwiftEmitter {
  SwiftEmitter(this.manifest, {this.localised = false});

  final Manifest manifest;

  /// Whether user-visible text is looked up in a String Catalogue by key.
  ///
  /// Off by default, and that default is not timidity. A keyed
  /// `LocalizedStringResource` whose catalogue is missing renders as the key
  /// itself — an app shipping "addTask.title" to Siri, with nothing failing
  /// anywhere. So the Swift only starts naming keys once `sync --l10n` is
  /// writing the catalogue that answers them.
  final bool localised;

  /// A title, description or prompt: either the text itself, or a key into the
  /// catalogue.
  ///
  /// The two are interchangeable at the type level — `LocalizedStringResource`
  /// is `ExpressibleByStringLiteral`, and the literal form uses the text as its
  /// own key — so only one of the two ever has a catalogue to answer it.
  String _text(String key, String value) => localised
      ? 'LocalizedStringResource(${_str(key)}, '
            'table: ${_str(StringCatalogEmitter.tableName)})'
      : _str(value);

  /// File name → contents.
  Map<String, String> emit() => {
    'OsIntentsGenerated.swift': _intentsFile(),
    if (manifest.entities.isNotEmpty)
      'OsIntentsEntities.swift': _entitiesFile(),
    if (manifest.enums.isNotEmpty) 'OsIntentsEnums.swift': _enumsFile(),
    'OsIntentsShortcuts.swift': _shortcutsFile(),
    if (_needsBackground) 'OsIntentsBackground.swift': _backgroundFile(),
    if (_needsFiles) 'OsIntentsFiles.swift': _filesFile(),
    'OsIntentsDonations.swift': _donationsFile(),
    'OsIntentsSnippetActions.swift': _snippetActionsFile(),
  };

  bool get _needsBackground =>
      manifest.intents.any((i) => i.needsHeadlessEngine);

  bool get _needsFiles => manifest.intents.any(
    (i) =>
        i.returnType == ParamType.file ||
        i.params.any((p) => p.type == ParamType.file),
  );

  // ── files ──────────────────────────────────────────────────────────────────

  /// Moves an `IntentFile` between the system and a Dart isolate.
  ///
  /// Generated into the app target rather than added to the plugin, and that is
  /// the same division every other AppIntents-shaped thing here follows: the
  /// plugin's deployment floor is iOS 13 and it deals in Flutter types, while
  /// everything that names an App Intents type is emitted and carries
  /// `@available(iOS 16.0, *)`. Importing AppIntents into the plugin to hold
  /// two functions would put that floor at risk for every user of the package.
  ///
  /// Incoming, the bytes are copied into the app's temporary directory. The
  /// system's own `fileURL` is not handed on: it may be security-scoped and
  /// gone by the time an isolate gets to it, and a path that is sometimes
  /// readable is worse than one that always is.
  String _filesFile() =>
      '''
$_header
import AppIntents
import Foundation
import UniformTypeIdentifiers

@available${_at('16.0')}
enum OsIntentsFiles {
  /// Spills a file the system supplied to disk, so Dart can read it by path.
  static func wire(_ file: IntentFile?) -> [String: Any]? {
    guard let file else { return nil }
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("os_intents", isDirectory: true)
    let target = directory.appendingPathComponent(
      UUID().uuidString + "-" + file.filename
    )
    do {
      try FileManager.default.createDirectory(
        at: directory, withIntermediateDirectories: true
      )
      try file.data.write(to: target)
    } catch {
      // The action itself may still be able to answer, so this reports the
      // parameter as absent rather than failing the whole invocation.
      NSLog("OSINTENTS file %@ could not be staged: %@",
            file.filename, String(describing: error))
      return nil
    }
    var wire: [String: Any] = [
      "path": target.path,
      "filename": file.filename,
    ]
    if let mime = file.type?.preferredMIMEType {
      wire["mimeType"] = mime
    }
    return wire
  }

  /// Rebuilds a file a handler answered with, or one a snippet button carries.
  static func file(fromWire wire: Any?) -> IntentFile? {
    // Nested method-channel maps decode as [AnyHashable: Any], not
    // [String: Any] — the same trap the snippet decoder hit.
    guard let map = wire as? [AnyHashable: Any],
          let path = map["path"] as? String
    else { return nil }
    let url = URL(fileURLWithPath: path)
    let name = map["filename"] as? String ?? url.lastPathComponent
    let type = (map["mimeType"] as? String).flatMap({ UTType(mimeType: \$0) })
    return IntentFile(fileURL: url, filename: name, type: type)
  }
}
''';

  /// Supplies the background engine with the two things only the app target
  /// has: which Dart library holds the generated entrypoint, and
  /// `GeneratedPluginRegistrant`.
  ///
  /// Found by the plugin at launch through `NSClassFromString`, so the user
  /// never edits AppDelegate.
  String _backgroundFile() {
    final uri = manifest.entrypointLibraryUri;
    final b = StringBuffer()
      ..writeln(_header)
      // Flutter ships as two differently-named frameworks with the same API,
      // and this is the one generated file that names one directly — it hands
      // over `GeneratedPluginRegistrant`, which only the app target has.
      ..writeln('#if canImport(FlutterMacOS)')
      ..writeln('import FlutterMacOS')
      ..writeln('#else')
      ..writeln('import Flutter')
      ..writeln('#endif')
      ..writeln('import Foundation')
      ..writeln('import os_intents_ios')
      ..writeln()
      ..writeln('@objc(OsIntentsBackgroundSetup)')
      ..writeln('class OsIntentsBackgroundSetup: NSObject {')
      ..writeln('  @objc static func configure() {');
    if (uri != null) {
      b.writeln(
        '    OsIntentsBackgroundEngine.entrypointLibraryURI = ${_str(uri)}',
      );
    }
    b
      ..writeln('    OsIntentsBackgroundEngine.pluginRegistrantCallback = {')
      ..writeln('      registry in')
      // Flutter generates a different shape per platform, not just a different
      // name: iOS gets an Objective-C class with a `+registerWithRegistry:`,
      // macOS a free Swift function. Both live in the app target, which is why
      // this file exists at all.
      ..writeln('      #if os(macOS)')
      ..writeln('      RegisterGeneratedPlugins(registry: registry)')
      ..writeln('      #else')
      ..writeln('      GeneratedPluginRegistrant.register(with: registry)')
      ..writeln('      #endif')
      ..writeln('    }')
      ..writeln('  }')
      ..writeln('}');
    return b.toString();
  }

  // ── donations ──────────────────────────────────────────────────────────────

  /// Rebuilds an intent from wire values so it can be handed to
  /// `IntentDonationManager`.
  ///
  /// The wire format finally runs in both directions here. Everywhere else it
  /// goes intent → Dart: `perform()` encodes its parameters and a handler
  /// decodes them. A donation starts in Dart and has to arrive as a real
  /// `AppIntent` struct, so this is the decode half, and it has to agree with
  /// the encode in [_intentsFile] value for value.
  ///
  /// Found by the plugin through `NSClassFromString`, the same way as
  /// [_backgroundFile]: the structs live in the app target and a package cannot
  /// import them.
  String _donationsFile() {
    final b = StringBuffer()
      ..writeln(_header)
      ..writeln('import AppIntents')
      ..writeln('import Foundation')
      ..writeln('import os_intents_ios')
      ..writeln()
      ..writeln('@objc(OsIntentsDonor)')
      ..writeln('final class OsIntentsDonor: NSObject, OsIntentsDonating {')
      ..writeln('  func donate(')
      ..writeln('    id: String,')
      ..writeln('    wire: [String: Any],')
      ..writeln('    completion: @escaping (Bool) -> Void')
      ..writeln('  ) {')
      ..writeln('    guard #available${_at('16.0')} else {')
      ..writeln('      completion(false)')
      ..writeln('      return')
      ..writeln('    }')
      ..writeln('    Task {')
      ..writeln('      switch id {');

    for (final intent in manifest.intents) {
      // `let`, even though every line below assigns to it. `@Parameter`'s
      // setter is nonmutating — it writes into the wrapper's own storage, not
      // into the struct — so `var` earns "variable was never mutated", and the
      // compile test counts a warning as a failure.
      b.writeln('      case ${_str(intent.id)}:');
      if (intent.swiftFloor != '16.0') {
        // The struct itself is gated, so any file naming it must gate too —
        // a 16-floor context naming a 26-floor type is a compile error.
        b
          ..writeln('        guard #available${_at(intent.swiftFloor)} else {')
          ..writeln('          completion(false)')
          ..writeln('          return')
          ..writeln('        }');
      }
      b.writeln('        let intent = ${intent.swiftTypeName}()');
      for (final p in intent.params) {
        b.writeln('        ${_wireAssignment(p, from: 'wire')}');
      }
      // `donate` throws. Reporting the failure rather than swallowing it with
      // `try?` costs nothing here and is the difference between "the system
      // declined this" and "nothing was wired up".
      b
        ..writeln('        do {')
        ..writeln(
          '          _ = try await IntentDonationManager.shared.donate(',
        )
        ..writeln('            intent: intent')
        ..writeln('          )')
        ..writeln('          completion(true)')
        ..writeln('        } catch {')
        ..writeln('          completion(false)')
        ..writeln('        }');
    }

    b
      ..writeln('      default:')
      ..writeln('        completion(false)')
      ..writeln('      }')
      ..writeln('    }')
      ..writeln('  }')
      ..writeln('}');
    return b.toString();
  }

  /// One parameter, decoded out of a wire map and assigned if it is there.
  ///
  /// The decode half of the format, shared by the two things that build an
  /// intent from Dart-supplied values rather than from the system: a donation
  /// and a snippet button.
  ///
  /// Every assignment is conditional, including the required ones. A caller who
  /// knows some of the values is better served by a partial intent than by
  /// none — an unset parameter keeps whatever `init()` gave it, and for a
  /// button the system will ask for it.
  String _wireAssignment(ParamSpec p, {required String from}) {
    final raw = '$from[${_str(p.name)}]';
    final expr = switch (p.type) {
      // Numbers arrive as NSNumber whatever Dart sent, so `as? Int` on a value
      // Dart wrote as a double would succeed and silently truncate.
      ParamType.int_ => '($raw as? NSNumber)?.intValue',
      ParamType.double_ => '($raw as? NSNumber)?.doubleValue',
      ParamType.bool_ => '($raw as? NSNumber)?.boolValue',
      // Epoch milliseconds, UTC — the same shape perform() writes out.
      //
      // Parenthesised closures throughout rather than trailing ones: this whole
      // expression is the condition of an `if let`, where swiftc warns that a
      // trailing closure is confusable with the statement's body.
      ParamType.dateTime =>
        '($raw as? NSNumber).map({ Date(timeIntervalSince1970: '
            r'$0.doubleValue / 1000) })',
      ParamType.string => '$raw as? String',
      ParamType.uri => '($raw as? String).flatMap({ URL(string: \$0) })',
      // Microseconds in, seconds out: Measurement is what App Intents offers
      // for a length of time, and the wire carries Dart's own integer form.
      ParamType.duration =>
        '($raw as? NSNumber).map({ Measurement(value: '
            r'$0.doubleValue / 1_000_000, unit: UnitDuration.seconds) })',
      ParamType.measurement =>
        '($raw as? NSNumber).map({ Measurement(value: \$0.doubleValue, '
            'unit: ${p.dimension!.swiftUnitType}.${p.dimension!.baseUnit}) })',
      ParamType.file => 'OsIntentsFiles.file(fromWire: $raw)',
      // An entity crosses as its identifier, so this is the one value a
      // donation cannot fully rebuild: the other properties are display-only
      // and the system re-resolves them through the query.
      ParamType.entity =>
        '($raw as? String).map({ ${p.entityTypeName}Entity(wire: ["id": '
            r'$0]) })',
      ParamType.enum_ =>
        '($raw as? String).flatMap({ ${p.enumTypeName}Enum(rawValue: '
            r'$0) })',
    };
    return 'if let value = $expr { intent.${p.name} = value }';
  }

  // ── snippet buttons ────────────────────────────────────────────────────────

  /// Turns a `SnippetAction` off the wire into a real SwiftUI button.
  ///
  /// The same shape as [_donationsFile], and for the same reason: an intent has
  /// to be a concrete type before anything can be done with it. `Button` is
  /// generic over that type, so the button must be built where the type is
  /// known — here, in the app target — and handed to the plugin's view already
  /// made. `AnyView` erases the view, not the intent.
  ///
  /// **iOS 17.** `Button(intent:)` does not exist below it. The card itself is
  /// iOS 16, so on 16 it simply renders without its buttons rather than not at
  /// all — measured against the SDK, not assumed.
  String _snippetActionsFile() {
    final b = StringBuffer()
      ..writeln(_header)
      ..writeln('import AppIntents')
      ..writeln('import Foundation')
      ..writeln('import SwiftUI')
      ..writeln('import os_intents_ios')
      ..writeln()
      ..writeln('enum OsIntentsSnippetActions {')
      // The availability check lives here rather than at every call site: a
      // generated perform() is iOS 16, and handing it a builder it cannot name
      // would make the whole snippet path 17-only.
      ..writeln('  /// nil below iOS 17, where Button(intent:) does not exist.')
      ..writeln('  @available${_at('16.0')}')
      ..writeln('  static var builder: OsIntentsSnippetView.ButtonBuilder? {')
      ..writeln('    if #available${_at('17.0')} {')
      ..writeln('      return button(id:args:label:systemImageName:)')
      ..writeln('    }')
      ..writeln('    return nil')
      ..writeln('  }')
      ..writeln()
      ..writeln('  @available${_at('17.0')}')
      ..writeln('  static func button(')
      ..writeln('    id: String,')
      ..writeln('    args: [String: Any],')
      ..writeln('    label: String,')
      ..writeln('    systemImageName: String?')
      ..writeln('  ) -> AnyView? {')
      ..writeln('    switch id {');

    for (final intent in manifest.intents) {
      b.writeln('    case ${_str(intent.id)}:');
      if (intent.swiftFloor != '16.0') {
        // Same rule as the donor: the struct is gated, so the reference is.
        b
          ..writeln('      guard #available${_at(intent.swiftFloor)} else {')
          ..writeln('        return nil')
          ..writeln('      }');
      }
      b.writeln('      let intent = ${intent.swiftTypeName}()');
      for (final p in intent.params) {
        b.writeln('      ${_wireAssignment(p, from: 'args')}');
      }
      b
        ..writeln('      return AnyView(')
        ..writeln('        Button(intent: intent) {')
        ..writeln('          if let systemImageName {')
        ..writeln('            Label(label, systemImage: systemImageName)')
        ..writeln('          } else {')
        ..writeln('            Text(label)')
        ..writeln('          }')
        ..writeln('        }')
        ..writeln('      )');
    }

    b
      // An id nothing declares leaves the button out. A card missing a button
      // is a smaller failure than a card that will not render.
      ..writeln('    default:')
      ..writeln('      return nil')
      ..writeln('    }')
      ..writeln('  }')
      ..writeln('}');

    final live = manifest.intents.where((i) => i.liveSnippet).toList();
    if (live.isNotEmpty) {
      // Found by the plugin like the donor: `reload()` is a static on each
      // generated SnippetIntent type, so only this file can name them.
      b
        ..writeln()
        ..writeln('@objc(OsIntentsSnippetReloader)')
        ..writeln(
          'final class OsIntentsSnippetReloader: NSObject, '
          'OsIntentsSnippetReloading {',
        )
        ..writeln('  func reload(id: String) -> Bool {')
        ..writeln('    guard #available${_at('26.0')} else { return false }')
        ..writeln('    switch id {');
      for (final i in live) {
        b
          ..writeln('    case ${_str(i.id)}:')
          ..writeln('      ${i.swiftTypeName}Snippet.reload()')
          ..writeln('      return true');
      }
      b
        ..writeln('    default:')
        ..writeln('      return false')
        ..writeln('    }')
        ..writeln('  }')
        ..writeln('}');
    }
    return b.toString();
  }

  // ── intents ────────────────────────────────────────────────────────────────

  String _intentsFile() {
    final b = StringBuffer()
      ..writeln(_header)
      ..writeln('import AppIntents')
      ..writeln('import Foundation')
      ..writeln('import os_intents_ios')
      ..writeln()
      ..writeln(_confirmationResolver)
      ..writeln();

    for (final intent in manifest.intents) {
      b.writeln(_intentStruct(intent));
      b.writeln();
      if (intent.liveSnippet) {
        b.writeln(_snippetIntentStruct(intent));
        b.writeln();
      }
    }
    return b.toString();
  }

  /// The card of a liveSnippet intent, as its own `SnippetIntent`.
  ///
  /// The system runs this — not the parent — whenever the card needs drawing:
  /// right after `perform()`, again after any button on the card completes,
  /// and on `reload()`. Its body is the parent's pipeline with the answer
  /// narrowed to the view; it carries the parent's parameters so the handler
  /// can answer the same question again.
  ///
  /// No confirmation round here on purpose: a redraw is not a user action,
  /// and a handler that answers a redraw with a question gets an empty card
  /// rather than a prompt the user never tapped for.
  String _snippetIntentStruct(IntentSpec i) {
    final b = StringBuffer();
    b.writeln('@available${_at('26.0')}');
    b.writeln('struct ${i.swiftTypeName}Snippet: SnippetIntent {');
    b.writeln(
      '  static let title: LocalizedStringResource = '
      '${_text(i.titleKey, i.title)}',
    );
    // An implementation detail of the card, not an action of its own — keep
    // it out of Shortcuts and Spotlight.
    b.writeln('  static let isDiscoverable = false');
    b.writeln();
    for (final p in i.params) {
      b.writeln(_parameter(p, i.id));
    }
    b.writeln();
    b.writeln(
      '  func perform() async throws -> some IntentResult & ShowsSnippetView {',
    );
    final view =
        '.result(view: OsIntentsSnippetView(\n'
        '      wire: outcome.snippet,\n'
        '      button: OsIntentsSnippetActions.builder\n'
        '    ))';
    if (i.execution == ExecutionMode.static_) {
      b.writeln(
        '    if let outcome = try OsIntentsBridge.shared.staticOutcome(for: ${_str(i.id)}) {',
      );
      b.writeln('      return $view');
      b.writeln('    }');
    }
    final method = i.execution == ExecutionMode.foreground
        ? 'invoke'
        : 'invokeBackground';
    if (i.params.isEmpty) {
      b.writeln('    let osIntentsArgs: [String: Any?] = [:]');
    } else {
      b.writeln('    let osIntentsArgs: [String: Any?] = [');
      for (final p in i.params) {
        b.writeln('      ${_str(p.name)}: ${_argExpr(p)},');
      }
      b.writeln('    ]');
    }
    b.writeln('    let outcome = try await OsIntentsBridge.shared.$method(');
    b.writeln('      id: ${_str(i.id)},');
    b.writeln('      args: osIntentsArgs');
    b.writeln('    )');
    b.writeln('    return $view');
    b.writeln('  }');
    b.writeln('}');
    return b.toString();
  }

  /// Resolves `IntentResult.needsConfirmation` rounds, once per file rather
  /// than once per struct: `requestChoice` is a method on `AppIntent`, so an
  /// extension is the one place a single copy can live and still have a
  /// `self` to ask on.
  ///
  /// `requestChoice` is iOS 26. Below it the fallback is spoken and the
  /// handler is not run again — an unperformed action that says so, rather
  /// than a prompt that never appears. Three rounds at most, so a handler
  /// that keeps asking cannot trap the user.
  String get _confirmationResolver =>
      '''
@available${_at('16.0')}
extension AppIntent {
  func osIntentsResolveConfirmation(
    _ first: IntentOutcome,
    reinvoke: ([String: Any?]) async throws -> IntentOutcome
  ) async throws -> IntentOutcome {
    var outcome = first
    guard outcome.kind == "needsConfirmation" else { return outcome }
    guard #available${_at('26.0')} else {
      return IntentOutcome(wire: [
        "kind": "dialog",
        "spoken": outcome.confirmationFallback ?? outcome.spoken ?? "",
      ])
    }
    var rounds = 0
    while outcome.kind == "needsConfirmation", rounds < 3 {
      var options: [IntentChoiceOption] = []
      var labels: [String] = []
      var cancels: [Bool] = []
      for raw in outcome.confirmationOptions {
        guard let label = raw["label"] as? String else { continue }
        let style = raw["style"] as? String
        options.append(IntentChoiceOption(
          title: LocalizedStringResource(stringLiteral: label),
          style: style == "destructive" ? .destructive
            : style == "cancel" ? .cancel : .default
        ))
        labels.append(label)
        cancels.append(style == "cancel")
      }
      // No options means a plain yes/no; and a prompt with no way out is not
      // offered, so a cancel is appended where the handler named none.
      if options.isEmpty {
        options = [IntentChoiceOption(title: "Continue"), .cancel]
        labels = ["Continue", ""]
        cancels = [false, true]
      } else if !cancels.contains(true) {
        options.append(.cancel)
        labels.append("")
        cancels.append(true)
      }
      let chosen = try await requestChoice(
        between: options,
        dialog: IntentDialog(stringLiteral: outcome.spoken ?? "")
      )
      guard let index = options.firstIndex(of: chosen), !cancels[index] else {
        // Declined: unperformed, and quiet unless the handler wrote advice.
        return IntentOutcome(wire: [
          "kind": "dialog",
          "spoken": outcome.confirmationFallback ?? "",
        ])
      }
      outcome = try await reinvoke(["__osIntentsChoice": labels[index]])
      rounds += 1
    }
    if outcome.kind == "needsConfirmation" {
      return IntentOutcome(wire: [
        "kind": "dialog",
        "spoken": outcome.confirmationFallback ?? outcome.spoken ?? "",
      ])
    }
    return outcome
  }
}''';

  String _intentStruct(IntentSpec i) {
    final b = StringBuffer();
    // Swift fixes this at compile time, so an intent that only sometimes
    // returns a card still has to declare that it might.
    // Every conformance here has to match what `_dialogReturn` passes: the
    // return type and the `.result(…)` call are one decision made twice, and
    // Swift only complains at the second half.
    final resultType = [
      'some IntentResult',
      if (i.returnType case final r?) 'ReturnsValue<${r.swift}>',
      if (i.providesDialog) 'ProvidesDialog',
      // A live card is a different container at the type level, not a flag on
      // the same one: `.result(view:)` and `.result(snippetIntent:)` produce
      // different generic parameters, which is why liveSnippet is a
      // compile-time property of the intent.
      if (i.showsSnippet)
        i.liveSnippet ? 'ShowsSnippetIntent' : 'ShowsSnippetView',
    ].join(' & ');

    // Nothing below reads the outcome when the intent neither speaks, nor
    // returns a value, nor draws a card — and Swift warns about an unused
    // binding, which `swift_compiles_test` treats as a failure.
    final readsOutcome =
        i.providesDialog || i.returnType != null || i.showsSnippet;
    final outcome = readsOutcome ? 'outcome' : '_';

    b.writeln('@available${_at(i.swiftFloor)}');
    b.writeln('struct ${i.swiftTypeName}: AppIntent {');
    b.writeln(
      '  static let title: LocalizedStringResource = '
      '${_text(i.titleKey, i.title)}',
    );
    if (i.description != null) {
      b.writeln(
        '  static let description = IntentDescription('
        '${_text(i.descriptionKey, i.description!)})',
      );
    }
    // Only `foreground` needs the app on screen. This is the whole point of the
    // package, so it is not left to the user to remember.
    b.writeln(
      '  static let openAppWhenRun = ${i.execution == ExecutionMode.foreground}',
    );
    if (!i.showsInSpotlight) {
      b.writeln('  static let isDiscoverable = false');
    }
    b.writeln();

    for (final p in i.params) {
      b.writeln(_parameter(p, i.id));
    }
    if (i.params.isNotEmpty) {
      b.writeln();
      b.writeln(_parameterSummary(i));
      b.writeln();
    }

    if (i.liveSnippet) {
      // The card, populated with this run's own parameter values: the system
      // re-runs it to refresh the snippet, so it has to carry everything the
      // handler needs to answer again.
      b.writeln('  private var osIntentsCard: ${i.swiftTypeName}Snippet {');
      b.writeln('    let card = ${i.swiftTypeName}Snippet()');
      for (final p in i.params) {
        b.writeln('    card.${p.name} = ${p.name}');
      }
      b.writeln('    return card');
      b.writeln('  }');
      b.writeln();
    }
    b.writeln('  func perform() async throws -> $resultType {');
    if (i.confirmBeforeRunning case final prompt?) {
      // Before anything else in the body, which is the whole point: a refusal
      // throws out of perform() and the handler is never called. Expressing
      // this as a return value could not work — by then the work is done.
      //
      // The overload carrying a prompt is iOS 18. On 16 and 17 the system still
      // asks, in its own words, so the guarantee holds either way and only the
      // wording is lost.
      b
        ..writeln('    if #available${_at('18.0')} {')
        ..writeln('      try await requestConfirmation(')
        ..writeln(
          '        dialog: IntentDialog(${_text(i.confirmKey, prompt)})',
        )
        ..writeln('      )')
        ..writeln('    } else {')
        ..writeln('      try await requestConfirmation()')
        ..writeln('    }');
    }
    if (i.execution == ExecutionMode.static_) {
      b.writeln(
        '    // Execution.static_: answered from stored state, with no',
      );
      b.writeln('    // Dart engine started.');
      // `staticOutcome` rather than the raw stored map: a published
      // IntentResult.failure has to be reported here exactly as it would be on
      // the invoking path, and reading `spoken` alone turned one into an empty
      // dialog that claimed success.
      // `if let _ =` is itself a warning; with nothing to bind, the question
      // is only whether anything was published at all.
      b.writeln(
        readsOutcome
            ? '    if let outcome = try OsIntentsBridge.shared.staticOutcome(for: ${_str(i.id)}) {'
            : '    if try OsIntentsBridge.shared.staticOutcome(for: ${_str(i.id)}) != nil {',
      );
      b.writeln('      return ${_dialogReturn(i, 'outcome.spoken ?? ""')}');
      b.writeln('    }');
      b.writeln(
        '    // Nothing published yet — usually a first run, before the',
      );
      b.writeln(
        '    // app has had a chance to call publishStatic. Fall back to',
      );
      b.writeln(
        '    // running the handler rather than answering with silence.',
      );
      b.write(_invokeAndResolve(i, 'invokeBackground', outcome));
      b.writeln('    return ${_dialogReturn(i, 'outcome.spoken ?? ""')}');
    } else {
      // Background intents go through the router, which reuses the UI isolate
      // when the app happens to be running and starts the headless engine only
      // when it is not.
      final method = i.execution == ExecutionMode.background
          ? 'invokeBackground'
          : 'invoke';
      b.write(_invokeAndResolve(i, method, outcome));
      b.writeln('    return ${_dialogReturn(i, 'outcome.spoken ?? ""')}');
    }
    b.writeln('  }');
    b.writeln('}');
    return b.toString();
  }

  /// The invocation, wrapped in the confirmation resolver.
  ///
  /// The args are bound once and reused: a `needsConfirmation` answer re-runs
  /// the same handler with the same values plus the chosen label, so the
  /// closure has to see exactly what the first call sent.
  String _invokeAndResolve(IntentSpec i, String method, String outcome) {
    final b = StringBuffer();
    if (i.params.isEmpty) {
      b.writeln('    let osIntentsArgs: [String: Any?] = [:]');
    } else {
      b.writeln('    let osIntentsArgs: [String: Any?] = [');
      for (final p in i.params) {
        b.writeln('      ${_str(p.name)}: ${_argExpr(p)},');
      }
      b.writeln('    ]');
    }
    b
      ..writeln(
        '    let osIntentsFirst = try await OsIntentsBridge.shared.$method(',
      )
      ..writeln('      id: ${_str(i.id)},')
      ..writeln('      args: osIntentsArgs')
      ..writeln('    )')
      ..writeln('    let $outcome = try await osIntentsResolveConfirmation(')
      ..writeln('      osIntentsFirst')
      ..writeln('    ) { choice in')
      ..writeln('      try await OsIntentsBridge.shared.$method(')
      ..writeln('        id: ${_str(i.id)},')
      ..writeln(
        '        args: osIntentsArgs.merging(choice) { _, chosen in chosen }',
      )
      ..writeln('      )')
      ..writeln('    }');
    return b.toString();
  }

  /// How the action reads as a sentence in the Shortcuts editor.
  ///
  /// Without one, Shortcuts logs "has a parameter without a DOP" and shows the
  /// action with bare parameter slots. Required parameters go in the summary
  /// line; optional ones become the expandable section underneath, which is
  /// what `\.$name` in `whenTaken` would otherwise be needed for.
  String _parameterSummary(IntentSpec i) {
    final required = i.params.where((p) => p.isRequired).toList();
    final optional = i.params.where((p) => !p.isRequired).toList();

    // Built by hand rather than through _str: the summary contains Swift
    // interpolation, `\(\.$name)`, which escaping would turn into literal
    // backslashes and Shortcuts would then show the raw text.
    final title = _escapeInner(i.title);
    final head = required.isEmpty
        ? '"$title"'
        : '"$title \\(\\.\$${required.first.name})"';

    final b = StringBuffer(
      '  static var parameterSummary: some ParameterSummary {\n',
    );
    if (optional.isEmpty) {
      b.writeln('    Summary($head)');
    } else {
      b.writeln('    Summary($head) {');
      for (final p in optional) {
        b.writeln('      \\.\$${p.name}');
      }
      b.writeln('    }');
    }
    b.write('  }');
    return b.toString();
  }

  /// Builds the `return .result(...)` line.
  ///
  /// The `dialog:` argument only appears for intents that declared
  /// `providesDialog` (the default), because the presence of `ProvidesDialog`
  /// in the return type and the presence of `dialog:` here have to agree. The
  /// view argument only appears for intents that declared showsSnippet, for
  /// the same reason with `ShowsSnippetView`.
  String _dialogReturn(IntentSpec i, String spoken, {String? snippet}) {
    final args = <String>[
      if (i.returnType case final r?) 'value: ${_valueExpr(r)}',
      if (i.providesDialog) 'dialog: IntentDialog(stringLiteral: $spoken)',
      if (i.showsSnippet)
        // The button builder is handed in rather than looked up, because it is
        // generated code and this is generated code: the plugin's view cannot
        // name an app-target intent, but the call site already can. A live
        // card hands over the snippet *intent* instead — the system runs it
        // whenever the card needs drawing again.
        i.liveSnippet
            ? 'snippetIntent: osIntentsCard'
            : 'view: OsIntentsSnippetView(\n'
                  '        wire: ${snippet ?? 'outcome.snippet'},\n'
                  '        button: OsIntentsSnippetActions.builder\n'
                  '      )',
    ];
    return '.result(${args.join(', ')})';
  }

  /// Pulls the returned value out of the outcome at the declared type.
  ///
  /// A handler that declared `returns:` and then answered with something else
  /// — a plain dialog, say — leaves nothing to hand on, and `perform()` still
  /// has to produce a value of that type. The fallback is the type's empty
  /// value rather than a crash: the action did run, and taking down the
  /// Shortcut over a missing return would be the wrong trade.
  static String _valueExpr(ParamType t) => switch (t) {
    ParamType.string => 'outcome.stringValue ?? ""',
    ParamType.int_ => 'outcome.intValue ?? 0',
    ParamType.double_ => 'outcome.doubleValue ?? 0',
    ParamType.bool_ => 'outcome.boolValue ?? false',
    ParamType.dateTime => 'outcome.dateValue ?? Date(timeIntervalSince1970: 0)',
    // A URL has no empty value, so the fallback is a path that exists and
    // means nothing rather than a force-unwrapped literal in a file the user
    // cannot edit.
    ParamType.uri => 'outcome.urlValue ?? URL(fileURLWithPath: "/")',
    ParamType.duration =>
      'outcome.durationValue ?? Measurement(value: 0, unit: UnitDuration.seconds)',
    ParamType.file =>
      'OsIntentsFiles.file(fromWire: outcome.value) '
          '?? IntentFile(data: Data(), filename: "")',
    ParamType.measurement => throw StateError(
      'measurement returns are refused by the parser: the Swift type needs a '
      'dimension and `returns:` has nowhere to put one',
    ),
    ParamType.entity => throw StateError('entity returns are not supported'),
    ParamType.enum_ => throw StateError('enum returns are not supported'),
  };

  String _parameter(ParamSpec p, String intentId) {
    final args = <String>['title: ${_text(p.titleKey(intentId), p.title)}'];
    if (p.description != null) {
      args.add(
        'description: '
        '${_text(p.descriptionKey(intentId), p.description!)}',
      );
    }
    // Which unit the picker opens on, and the one the value is converted to
    // before it crosses. Only the measurement overloads of `@Parameter` accept
    // it, which is why it is not written for anything else.
    if (p.type == ParamType.duration) {
      args.add('defaultUnit: .seconds');
    } else if (p.type == ParamType.measurement) {
      args.add('defaultUnit: .${p.dimension!.baseUnit}');
    }
    if (p.requestValueDialog case final dialog?) {
      // A bare literal is an IntentDialog by conversion; a
      // LocalizedStringResource has to be wrapped in one explicitly.
      final key = p.requestValueDialogKey(intentId);
      args.add(
        'requestValueDialog: '
        '${localised ? 'IntentDialog(${_text(key, dialog)})' : _str(dialog)}',
      );
    }
    final optional = p.isRequired ? '' : '?';
    return '  @Parameter(${args.join(', ')})\n'
        '  var ${p.name}: ${p.swiftType}$optional';
  }

  /// Converts a Swift parameter into something the method channel can carry.
  String _argExpr(ParamSpec p) => switch (p.type) {
    // Epoch milliseconds — MethodChannel has no Date, and ISO strings lose the
    // timezone on the Android side.
    ParamType.dateTime =>
      p.isRequired
          ? 'Int(${p.name}.timeIntervalSince1970 * 1000)'
          : '${p.name}.map { Int(\$0.timeIntervalSince1970 * 1000) }',
    ParamType.uri =>
      p.isRequired ? '${p.name}.absoluteString' : '${p.name}?.absoluteString',
    // Microseconds, which is what Dart's Duration counts in.
    ParamType.duration =>
      p.isRequired
          ? 'Int(${p.name}.converted(to: .seconds).value * 1_000_000)'
          : '${p.name}.map { Int(\$0.converted(to: .seconds).value * 1_000_000) }',
    // The magnitude in the dimension's base unit, whatever unit the user
    // picked — the conversion belongs here rather than in every handler.
    ParamType.measurement =>
      p.isRequired
          ? '${p.name}.converted(to: .${p.dimension!.baseUnit}).value'
          : '${p.name}.map { \$0.converted(to: .${p.dimension!.baseUnit}).value }',
    // Optional either way: the helper takes an optional and answers nil, so a
    // file that could not be staged reads as an absent parameter.
    ParamType.file => 'OsIntentsFiles.wire(${p.name})',
    // Entities travel as their identifier; the app resolves them itself.
    ParamType.entity => p.isRequired ? '${p.name}.id' : '${p.name}?.id',
    // An enum travels as its Dart constant's name, which is exactly the raw
    // value the generated AppEnum is backed by.
    ParamType.enum_ =>
      p.isRequired ? '${p.name}.rawValue' : '${p.name}?.rawValue',
    _ => p.name,
  };

  // ── enums ──────────────────────────────────────────────────────────────────

  /// One `AppEnum` per `@AppEnum`, backed by the Dart constant names.
  ///
  /// `String` raw values rather than the default `Int`, so the wire carries the
  /// name: reordering the Dart enum would otherwise silently repoint every
  /// shortcut a user had already built.
  String _enumsFile() {
    final b = StringBuffer()
      ..writeln(_header)
      ..writeln('import AppIntents')
      ..writeln('import Foundation')
      ..writeln();

    for (final e in manifest.enums) {
      b
        ..writeln('@available${_at('16.0')}')
        ..writeln('enum ${e.swiftTypeName}: String, AppEnum, CaseIterable {');
      for (final v in e.values) {
        b.writeln('  case ${v.name}');
      }
      b
        ..writeln()
        ..writeln(
          '  static var typeDisplayRepresentation: TypeDisplayRepresentation {',
        )
        // A literal is a TypeDisplayRepresentation by conversion; a keyed
        // resource needs the `name:` initialiser to become one.
        ..writeln(
          localised
              ? '    TypeDisplayRepresentation(name: '
                    '${_text(e.displayNameKey, e.displayName ?? e.typeName)})'
              : '    ${_str(e.displayName ?? e.typeName)}',
        )
        ..writeln('  }')
        ..writeln()
        ..writeln(
          '  static var caseDisplayRepresentations: '
          '[${e.swiftTypeName}: DisplayRepresentation] {',
        )
        ..writeln('    [');
      for (final v in e.values) {
        b.writeln(
          localised
              ? '      .${v.name}: DisplayRepresentation(title: '
                    '${_text(e.valueKey(v), v.title)}),'
              : '      .${v.name}: ${_str(v.title)},',
        );
      }
      b
        ..writeln('    ]')
        ..writeln('  }')
        ..writeln('}')
        ..writeln();
    }
    return b.toString();
  }

  // ── entities ───────────────────────────────────────────────────────────────

  String _entitiesFile() {
    final b = StringBuffer()
      ..writeln(_header)
      ..writeln('import AppIntents')
      ..writeln('import Foundation')
      ..writeln('import os_intents_ios')
      ..writeln();

    for (final e in manifest.entities) {
      b.writeln(_entityStruct(e));
      b.writeln();
      if (e.hasQuery) {
        b.writeln(_entityQuery(e));
        b.writeln();
      }
    }
    return b.toString();
  }

  String _entityStruct(EntitySpec e) {
    final title = e.properties.firstWhere(
      (p) => p.isTitle,
      orElse: () => EntityPropertySpec(name: 'id', type: ParamType.string),
    );
    final subtitle = e.properties.where((p) => p.isSubtitle).firstOrNull;

    final b = StringBuffer();
    b.writeln('@available${_at('16.0')}');
    b.writeln('struct ${e.swiftTypeName}: AppEntity, Identifiable {');
    b.writeln('  var id: String');
    for (final p in e.properties) {
      b.writeln('  var ${p.name}: ${p.type.swift}?');
    }
    b.writeln();
    b.writeln(
      '  static let typeDisplayRepresentation: TypeDisplayRepresentation = '
      '${localised ? 'TypeDisplayRepresentation(name: '
                '${_text(e.displayNameKey, e.displayName ?? e.typeName)})' : _str(e.displayName ?? e.typeName)}',
    );
    b.writeln();
    b.writeln('  var displayRepresentation: DisplayRepresentation {');
    final titleExpr =
        'LocalizedStringResource(stringLiteral: ${title.name} ?? id)';
    if (subtitle != null) {
      b.writeln('    DisplayRepresentation(');
      b.writeln('      title: $titleExpr,');
      b.writeln(
        '      subtitle: ${subtitle.name}.map { LocalizedStringResource(stringLiteral: \$0) }',
      );
      b.writeln('    )');
    } else {
      b.writeln('    DisplayRepresentation(title: $titleExpr)');
    }
    b.writeln('  }');
    b.writeln();
    b.writeln('  static var defaultQuery = ${e.typeName}Query()');
    b.writeln('}');
    return b.toString();
  }

  String _entityQuery(EntitySpec e) {
    final b = StringBuffer();
    b.writeln('@available${_at('16.0')}');
    b.writeln('struct ${e.typeName}Query: EntityStringQuery {');
    b.writeln(
      '  func entities(for identifiers: [String]) async throws -> [${e.swiftTypeName}] {',
    );
    b.writeln('    try await OsIntentsBridge.shared.resolveEntities(');
    b.writeln('      type: ${_str(e.typeName)}, ids: identifiers');
    b.writeln('    ).map(${e.swiftTypeName}.init(wire:))');
    b.writeln('  }');
    b.writeln();
    b.writeln(
      '  func entities(matching string: String) async throws -> [${e.swiftTypeName}] {',
    );
    b.writeln('    try await OsIntentsBridge.shared.searchEntities(');
    b.writeln('      type: ${_str(e.typeName)}, query: string');
    b.writeln('    ).map(${e.swiftTypeName}.init(wire:))');
    b.writeln('  }');
    b.writeln();
    b.writeln(
      '  func suggestedEntities() async throws -> [${e.swiftTypeName}] {',
    );
    b.writeln('    try await OsIntentsBridge.shared.suggestedEntities(');
    b.writeln('      type: ${_str(e.typeName)}');
    b.writeln('    ).map(${e.swiftTypeName}.init(wire:))');
    b.writeln('  }');
    b.writeln('}');
    b.writeln();
    b.writeln('@available${_at('16.0')}');
    b.writeln('extension ${e.swiftTypeName} {');
    b.writeln('  init(wire: [String: Any]) {');
    b.writeln('    self.id = wire["id"] as? String ?? ""');
    for (final p in e.properties) {
      b.writeln(
        '    self.${p.name} = wire[${_str(p.name)}] as? ${p.type.swift}',
      );
    }
    b.writeln('  }');
    b.writeln('}');
    return b.toString();
  }

  // ── shortcuts ──────────────────────────────────────────────────────────────

  /// The one file that genuinely has to be in the app target.
  ///
  /// Apple selects a single `AppShortcutsProvider`, and only from the app's own
  /// module — measured, not assumed (Risk #1b). If the host app already has a
  /// provider of its own, adding this one is not an error, it is a silent loss;
  /// the CLI checks for that before writing.
  String _shortcutsFile() {
    final withPhrases = manifest.intents
        .where((i) => i.phrases.isNotEmpty)
        .toList();

    final b = StringBuffer()
      ..writeln(_header)
      ..writeln('import AppIntents')
      ..writeln('import Foundation')
      ..writeln();

    if (withPhrases.isEmpty) {
      b.writeln('// No intent declares phrases, so no provider is needed.');
      b.writeln('// Intents remain reachable from Shortcuts and Spotlight.');
      return b.toString();
    }

    // Found by the plugin through NSClassFromString, like OsIntentsDonor:
    // `updateAppShortcutParameters()` is a static on the provider type, which
    // only this file can name. It re-reads every parameterized phrase's value
    // list — the entity queries' suggested() — so an app whose data changed
    // calls OsIntents.refreshShortcutPhrases() and Siri's vocabulary follows.
    b
      ..writeln('@objc(OsIntentsPhraseRefresher)')
      ..writeln('final class OsIntentsPhraseRefresher: NSObject {')
      ..writeln('  @objc static func refresh() {')
      ..writeln('    if #available${_at('16.0')} {')
      ..writeln('      OsIntentsShortcuts.updateAppShortcutParameters()')
      ..writeln('    }')
      ..writeln('  }')
      ..writeln('}')
      ..writeln();

    b.writeln('@available${_at('16.0')}');
    b.writeln('struct OsIntentsShortcuts: AppShortcutsProvider {');
    b.writeln('  static var appShortcuts: [AppShortcut] {');
    for (final i in withPhrases) {
      b.writeln('    AppShortcut(');
      b.writeln('      intent: ${i.swiftTypeName}(),');
      b.writeln('      phrases: [');
      for (final p in i.phrases) {
        b.writeln('        ${_phrase(p)},');
      }
      b.writeln('      ],');
      b.writeln('      shortTitle: ${_text(i.titleKey, i.title)},');
      b.writeln(
        '      systemImageName: ${_str(i.systemImageName ?? 'app.badge')}',
      );
      b.writeln('    )');
    }
    b.writeln('  }');
    b.writeln('}');
    return b.toString();
  }

  /// `$app` becomes `\(.applicationName)`, which Apple requires in every
  /// phrase; `$name` becomes `\(\.$name)`, interpolating a parameter whose
  /// values Siri already knows — an enum's cases, or what the entity query's
  /// `suggested()` answered the last time the vocabulary was refreshed.
  ///
  /// The order matters: escaping first would turn the backslashes this method
  /// itself writes into literal text.
  static String _phrase(String raw) {
    final escaped = raw
        .replaceAll(r'\', r'\\')
        .replaceAll('"', r'\"')
        .replaceAllMapped(
          phrasePlaceholder,
          (m) => m.group(1) == 'app'
              ? r'\(.applicationName)'
              : '\\(\\.\$${m.group(1)})',
        );
    return '"$escaped"';
  }

  /// One feature floor, spelled for every platform the generated code deploys
  /// to.
  ///
  /// A table rather than arithmetic. iOS 16/macOS 13, 17/14 and 18/15 are all
  /// three apart, and that is a coincidence of Apple's numbering rather than a
  /// rule — the two lines met at 26. A formula that is right today and silently
  /// wrong at the next floor is worse than a list.
  static const _floors = <String, String>{
    '16.0': 'iOS 16.0, macOS 13.0',
    '17.0': 'iOS 17.0, macOS 14.0',
    '18.0': 'iOS 18.0, macOS 15.0',
    '26.0': 'iOS 26.0, macOS 26.0',
  };

  /// `(iOS 16.0, macOS 13.0, *)`, for either `@available` or `#available`.
  static String _at(String iosVersion) => '(${_floors[iosVersion]!}, *)';

  static String _str(String raw) => '"${_escapeInner(raw)}"';

  /// Escapes for a Swift string literal, without adding the quotes.
  static String _escapeInner(String raw) =>
      raw.replaceAll(r'\', r'\\').replaceAll('"', r'\"');

  static const String _header = '''
// GENERATED BY os_intents — do not edit.
//
// Regenerate with:
//   dart run build_runner build && dart run os_intents_cli:os_intents sync
''';
}
