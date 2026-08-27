import 'package:os_intents_gen/os_intents_gen.dart';
import 'package:test/test.dart';

Manifest manifest({
  List<IntentSpec> intents = const [],
  List<EntitySpec> entities = const [],
  List<EnumSpec> enums = const [],
}) => Manifest(
  source: 'lib/intents.dart',
  intents: intents,
  entities: entities,
  enums: enums,
);

IntentSpec intent({
  String id = 'addTask',
  String title = 'Add task',
  List<String> phrases = const [],
  ExecutionMode execution = ExecutionMode.foreground,
  List<ParamSpec> params = const [],
  String? systemImageName,
  ParamType? returnType,
  bool showsSnippet = false,
  bool liveSnippet = false,
  bool providesDialog = true,
  String? confirmBeforeRunning,
}) => IntentSpec(
  id: id,
  functionName: id,
  title: title,
  execution: execution,
  phrases: phrases,
  params: params,
  systemImageName: systemImageName,
  returnType: returnType,
  showsSnippet: showsSnippet,
  liveSnippet: liveSnippet,
  providesDialog: providesDialog,
  confirmBeforeRunning: confirmBeforeRunning,
);

ParamSpec param(
  String name, {
  ParamType type = ParamType.string,
  bool required = true,
  String? entityTypeName,
  String? enumTypeName,
  MeasurementDimension? dimension,
}) => ParamSpec(
  name: name,
  title: name,
  type: type,
  isRequired: required,
  entityTypeName: entityTypeName,
  enumTypeName: enumTypeName,
  dimension: dimension,
);

void main() {
  group('Dart registry', () {
    test('binds each intent id to its function', () {
      final out = emitDartRegistry(manifest(intents: [intent()]));
      expect(out, contains("'addTask': IntentBinding("));
      expect(out, contains('invoke: (args) => addTask('));
    });

    test('required parameters go through the null check', () {
      final out = emitDartRegistry(
        manifest(
          intents: [
            intent(params: [param('title')]),
          ],
        ),
      );
      expect(out, contains("_require(args['title'] as String?, 'title')"));
    });

    test('optional parameters are passed straight through', () {
      final out = emitDartRegistry(
        manifest(
          intents: [
            intent(params: [param('note', required: false)]),
          ],
        ),
      );
      expect(out, contains("note: args['note'] as String?"));
      expect(out, isNot(contains('_require')));
    });

    test('an enum is decoded through its own Dart class', () {
      // Not through the @AppEnum typeName: the two are the same in every
      // example here and need not be, and Swift is the side that wants the
      // annotation's name. Naming the wrong one emits Dart for a type that
      // does not exist.
      final out = emitDartRegistry(
        manifest(
          enums: [
            EnumSpec(
              typeName: 'Urgency',
              dartClassName: 'TaskPriority',
              values: [EnumValueSpec(name: 'normal', title: 'Normal')],
            ),
          ],
          intents: [
            intent(
              params: [
                param(
                  'urgency',
                  type: ParamType.enum_,
                  required: false,
                  enumTypeName: 'Urgency',
                ),
              ],
            ),
          ],
        ),
      );
      expect(out, contains('TaskPriority.values.byName('));
      expect(out, isNot(contains('Urgency.values')));
      // The shape of the bug this test exists for.
      expect(out, isNot(contains('null.values')));
    });

    test('dates are decoded from epoch millis as UTC', () {
      // MethodChannel cannot carry a DateTime, and ISO strings lose the zone on
      // the Android side, so the wire format is millis.
      final out = emitDartRegistry(
        manifest(
          intents: [
            intent(
              params: [param('due', type: ParamType.dateTime, required: false)],
            ),
          ],
        ),
      );
      expect(out, contains('DateTime.fromMillisecondsSinceEpoch'));
      expect(out, contains('isUtc: true'));
    });

    test('the _require helper is only emitted when something needs it', () {
      final withRequired = manifest(
        intents: [
          intent(params: [param('a')]),
        ],
      );
      final without = manifest(
        intents: [
          intent(params: [param('a', required: false)]),
        ],
      );
      expect(emitDartHelpers(withRequired), contains('T _require<T>'));
      expect(emitDartHelpers(without), isEmpty);
    });

    test('an empty library still produces a usable registry', () {
      final out = emitDartRegistry(manifest());
      expect(out, contains(r'$osIntentsRegistry'));
      expect(out, contains('IntentRegistry(<String, IntentBinding>{})'));
    });
  });

  group('Swift intents', () {
    String intentsFor(Manifest m) =>
        SwiftEmitter(m).emit()['OsIntentsGenerated.swift']!;

    test('foreground intents open the app, others do not', () {
      expect(
        intentsFor(manifest(intents: [intent()])),
        contains('static let openAppWhenRun = true'),
      );
      expect(
        intentsFor(
          manifest(intents: [intent(execution: ExecutionMode.background)]),
        ),
        contains('static let openAppWhenRun = false'),
      );
    });

    test('a static intent answers from the store first', () {
      final out = intentsFor(
        manifest(intents: [intent(execution: ExecutionMode.static_)]),
      );
      expect(out, contains('staticOutcome(for: "addTask")'));
      // Never the plain foreground path: that would need the app on screen,
      // which defeats the point of a static answer.
      expect(out, isNot(contains('shared.invoke(')));
    });

    test(
      'a static intent falls back to the handler when nothing is stored',
      () {
        // Answering with silence before the app has ever published would look
        // like a broken action to the user.
        final out = intentsFor(
          manifest(intents: [intent(execution: ExecutionMode.static_)]),
        );
        expect(out, contains('invokeBackground('));
      },
    );

    test('required and optional parameters differ by Swift optionality', () {
      final out = intentsFor(
        manifest(
          intents: [
            intent(params: [param('title'), param('note', required: false)]),
          ],
        ),
      );
      expect(out, contains('var title: String\n'));
      expect(out, contains('var note: String?'));
    });

    test('dates are converted to epoch millis on the way out', () {
      final out = intentsFor(
        manifest(
          intents: [
            intent(params: [param('due', type: ParamType.dateTime)]),
          ],
        ),
      );
      expect(out, contains('Int(due.timeIntervalSince1970 * 1000)'));
    });

    test('a live snippet raises the floor and hands over a SnippetIntent', () {
      final out = intentsFor(
        manifest(
          intents: [
            intent(
              id: 'dueToday',
              execution: ExecutionMode.static_,
              showsSnippet: true,
              liveSnippet: true,
            ),
          ],
        ),
      );
      // The intent itself moves to 26 — it simply does not exist below.
      expect(
        out,
        contains(
          '@available(iOS 26.0, macOS 26.0, *)\n'
          'struct DueTodayOsIntent: AppIntent {',
        ),
      );
      expect(out, contains('ShowsSnippetIntent'));
      expect(out, contains('snippetIntent: osIntentsCard'));
      // The companion card, re-run by the system to redraw.
      expect(out, contains('struct DueTodayOsIntentSnippet: SnippetIntent {'));
      expect(out, contains('static let isDiscoverable = false'));
      // A static parent's card answers from the store first, like the parent.
      expect(out, contains('staticOutcome(for: "dueToday")'));
    });

    test('a plain snippet keeps the 16 floor and the view path', () {
      final out = intentsFor(manifest(intents: [intent(showsSnippet: true)]));
      expect(out, contains('@available(iOS 16.0, macOS 13.0, *)'));
      expect(out, contains('ShowsSnippetView'));
      expect(out, isNot(contains('SnippetIntent')));
    });

    test('a handler that asks resolves through the confirmation extension', () {
      final out = intentsFor(manifest(intents: [intent()]));
      expect(out, contains('osIntentsResolveConfirmation'));
      expect(out, contains('requestChoice'));
      // Re-invoked with the same args plus the chosen label.
      expect(out, contains('"__osIntentsChoice"'));
    });

    test('entities travel as their identifier', () {
      final out = intentsFor(
        manifest(
          intents: [
            intent(
              params: [
                param(
                  'project',
                  type: ParamType.entity,
                  entityTypeName: 'Project',
                ),
              ],
            ),
          ],
        ),
      );
      expect(out, contains('var project: ProjectEntity'));
      expect(out, contains('"project": project.id'));
    });
  });

  group('providesDialog', () {
    String intentsFor(Manifest m) =>
        SwiftEmitter(m).emit()['OsIntentsGenerated.swift']!;

    test('is declared and dialogued by default', () {
      final out = intentsFor(manifest(intents: [intent()]));
      expect(out, contains('some IntentResult & ProvidesDialog'));
      expect(out, contains('.result(dialog: IntentDialog(stringLiteral:'));
    });

    test('false drops ProvidesDialog and answers with a bare .result()', () {
      // IntentResult.done() means "nothing to say or show" — a handler
      // declaring providesDialog: false gets exactly that, not a dialog
      // carrying an empty string.
      final out = intentsFor(
        manifest(intents: [intent(providesDialog: false)]),
      );
      expect(
        out,
        contains('func perform() async throws -> some IntentResult {'),
      );
      expect(out, isNot(contains('ProvidesDialog')));
      expect(out, contains('return .result()'));
      // Scoped to what perform() returns: the confirmation resolver higher up
      // in the file legitimately says `dialog:` when it asks the user.
      expect(out, isNot(contains('.result(dialog:')));
    });

    test('combines with a declared return type but no dialog', () {
      final out = intentsFor(
        manifest(
          intents: [
            intent(
              providesDialog: false,
              returnType: ParamType.int_,
              execution: ExecutionMode.background,
            ),
          ],
        ),
      );
      expect(out, contains('some IntentResult & ReturnsValue<Int> {'));
      expect(out, contains('.result(value: outcome.intValue ?? 0)'));
    });

    test('survives the manifest round trip', () {
      final restored = Manifest.decode(
        manifest(intents: [intent(providesDialog: false)]).encode(),
      );
      expect(restored.intents.single.providesDialog, isFalse);
    });
  });

  group('confirmation', () {
    String intentsFor(Manifest m) =>
        SwiftEmitter(m).emit()['OsIntentsGenerated.swift']!;

    test('is asked for before anything else in perform()', () {
      // The ordering is the feature. A refusal throws out of perform(), so the
      // handler is never called — which is exactly what a return value could
      // not express, and why IntentResult.needsConfirmation was removed.
      final out = intentsFor(
        manifest(
          intents: [
            intent(
              execution: ExecutionMode.background,
              confirmBeforeRunning: 'Delete every completed task?',
            ),
          ],
        ),
      );
      final body = out.substring(out.indexOf('func perform()'));
      expect(
        body.indexOf('requestConfirmation'),
        lessThan(body.indexOf('invokeBackground')),
      );
      expect(out, contains('IntentDialog("Delete every completed task?")'));
    });

    test('falls back to the wordless call below iOS 18', () {
      // The prompt needs 18; the guarantee does not. On 16 and 17 the system
      // still asks, in its own words.
      final out = intentsFor(
        manifest(intents: [intent(confirmBeforeRunning: 'Sure?')]),
      );
      // Both platforms named. `#available(iOS 18.0, *)` alone reads as
      // "satisfied" on macOS at any version, which is how a macOS build once
      // compiled an iOS-17 branch against a 10.15 floor.
      expect(out, contains('if #available(iOS 18.0, macOS 15.0, *)'));
      expect(out, contains('try await requestConfirmation()'));
    });

    test('is absent when nothing asked for it', () {
      expect(
        intentsFor(manifest(intents: [intent()])),
        isNot(contains('requestConfirmation')),
      );
    });

    test('survives the manifest round trip', () {
      final m = manifest(intents: [intent(confirmBeforeRunning: 'Sure?')]);
      expect(
        Manifest.decode(m.encode()).intents.single.confirmBeforeRunning,
        'Sure?',
      );
    });
  });

  group('Swift donations', () {
    String donationsFor(Manifest m) =>
        SwiftEmitter(m).emit()['OsIntentsDonations.swift']!;

    test('registers under a fixed ObjC name the plugin can find', () {
      // A package cannot import the app target, so the lookup is by name and
      // the name is the contract. Changing it silently stops every donation.
      final out = donationsFor(manifest(intents: [intent()]));
      expect(out, contains('@objc(OsIntentsDonor)'));
      expect(out, contains('NSObject, OsIntentsDonating'));
    });

    test('rebuilds the intent and hands it to IntentDonationManager', () {
      final out = donationsFor(manifest(intents: [intent()]));
      expect(out, contains('case "addTask":'));
      expect(out, contains('let intent = AddTaskOsIntent()'));
      expect(out, contains('IntentDonationManager.shared.donate('));
    });

    test('an unknown id answers false rather than throwing', () {
      expect(donationsFor(manifest(intents: [intent()])), contains('default:'));
    });

    test('every value decodes the way perform() encoded it', () {
      // The wire format's only round trip. perform() writes these out; this
      // reads them back, and the two have to agree value for value.
      final out = donationsFor(
        manifest(
          enums: [
            EnumSpec(
              typeName: 'Priority',
              dartClassName: 'Priority',
              values: [EnumValueSpec(name: 'normal', title: 'Normal')],
            ),
          ],
          intents: [
            intent(
              params: [
                param('title'),
                param('due', type: ParamType.dateTime, required: false),
                param('count', type: ParamType.int_, required: false),
                param(
                  'project',
                  type: ParamType.entity,
                  required: false,
                  entityTypeName: 'Project',
                ),
                param(
                  'priority',
                  type: ParamType.enum_,
                  required: false,
                  enumTypeName: 'Priority',
                ),
              ],
            ),
          ],
        ),
      );

      expect(out, contains('wire["title"] as? String'));
      // Millis, UTC — the same shape the intent writes out.
      expect(
        out,
        contains('Date(timeIntervalSince1970: \$0.doubleValue / 1000)'),
      );
      // Through NSNumber: the channel decodes every number as one, so `as? Int`
      // on a value Dart sent as a double would truncate in silence.
      expect(out, contains('(wire["count"] as? NSNumber)?.intValue'));
      // An entity crosses as its identifier and nothing else.
      expect(out, contains('ProjectEntity(wire: ["id": \$0])'));
      expect(out, contains('PriorityEnum(rawValue: \$0)'));
    });

    test('assignments are conditional, including the required ones', () {
      // A donation says "this happened". A caller who knows some of the values
      // is better served by a partial donation than by none.
      final out = donationsFor(
        manifest(
          intents: [
            intent(params: [param('title')]),
          ],
        ),
      );
      expect(out, contains('if let value = wire["title"] as? String'));
    });

    test('is emitted even for an app with no intents at all', () {
      // The plugin looks the class up unconditionally, and "absent" and
      // "present but knows no ids" have to look the same from Dart.
      expect(donationsFor(manifest()), contains('@objc(OsIntentsDonor)'));
    });
  });

  group('Swift snippet buttons', () {
    String actionsFor(Manifest m) =>
        SwiftEmitter(m).emit()['OsIntentsSnippetActions.swift']!;

    test('builds a real Button from a concrete intent type', () {
      // Button is generic over the intent, so the button has to be made where
      // the type is known. AnyView erases the view, not the intent.
      final out = actionsFor(manifest(intents: [intent()]));
      expect(out, contains('case "addTask":'));
      expect(out, contains('let intent = AddTaskOsIntent()'));
      expect(out, contains('Button(intent: intent)'));
      expect(out, contains('-> AnyView?'));
    });

    test('is gated at iOS 17, where Button(intent:) starts', () {
      // The card is iOS 16. Below 17 the builder is nil and the card renders
      // without its buttons rather than not at all.
      final out = actionsFor(manifest(intents: [intent()]));
      expect(out, contains('@available(iOS 17.0, macOS 14.0, *)'));
      expect(out, contains('if #available(iOS 17.0, macOS 14.0, *)'));
      expect(out, contains('return nil'));
    });

    test('decodes values exactly as the donation path does', () {
      // One decoder, two callers. A disagreement here would show up as a
      // button that runs the intent with the wrong values.
      final params = [
        param('title'),
        param('due', type: ParamType.dateTime, required: false),
      ];
      final m = manifest(intents: [intent(params: params)]);
      final actions = actionsFor(m);
      final donations = SwiftEmitter(m).emit()['OsIntentsDonations.swift']!;
      for (final expr in [
        'as? String { intent.title = value }',
        'Date(timeIntervalSince1970: \$0.doubleValue / 1000)',
      ]) {
        expect(actions, contains(expr));
        expect(donations, contains(expr));
      }
    });

    test('an id nothing declares produces no button', () {
      expect(actionsFor(manifest(intents: [intent()])), contains('default:'));
    });

    test('the snippet view is handed the builder', () {
      final out = SwiftEmitter(
        manifest(intents: [intent(showsSnippet: true)]),
      ).emit()['OsIntentsGenerated.swift']!;
      expect(out, contains('button: OsIntentsSnippetActions.builder'));
    });
  });

  group('Swift shortcuts provider', () {
    String shortcutsFor(Manifest m) =>
        SwiftEmitter(m).emit()['OsIntentsShortcuts.swift']!;

    test(r'$app expands to the applicationName placeholder Apple requires', () {
      final out = shortcutsFor(
        manifest(
          intents: [
            intent(phrases: [r'Add a task to $app']),
          ],
        ),
      );
      expect(out, contains(r'"Add a task to \(.applicationName)"'));
    });

    test('intents without phrases produce no provider at all', () {
      // A provider with no shortcuts would still claim the app's single
      // provider slot — see Risk #1b.
      final out = shortcutsFor(manifest(intents: [intent()]));
      expect(out, isNot(contains('struct OsIntentsShortcuts')));
      expect(out, contains('No intent declares phrases'));
    });

    test('falls back to a default glyph', () {
      final out = shortcutsFor(
        manifest(
          intents: [
            intent(phrases: [r'Do it in $app']),
          ],
        ),
      );
      expect(out, contains('systemImageName: "app.badge"'));
    });

    test(r'a $parameter placeholder becomes a phrase interpolation', () {
      final out = shortcutsFor(
        manifest(
          intents: [
            intent(
              phrases: [r'Open $project in $app'],
              params: [
                param(
                  'project',
                  type: ParamType.entity,
                  entityTypeName: 'Project',
                  required: false,
                ),
              ],
            ),
          ],
        ),
      );
      expect(out, contains(r'"Open \(\.$project) in \(.applicationName)"'));
    });

    test('a provider brings the phrase refresher with it', () {
      final out = shortcutsFor(
        manifest(
          intents: [
            intent(phrases: [r'Do it in $app']),
          ],
        ),
      );
      expect(out, contains('@objc(OsIntentsPhraseRefresher)'));
      expect(out, contains('updateAppShortcutParameters()'));
    });

    test('no provider, no refresher: the plugin reports false instead', () {
      final out = shortcutsFor(manifest(intents: [intent()]));
      expect(out, isNot(contains('OsIntentsPhraseRefresher')));
    });

    test('quotes in a title cannot break out of the Swift literal', () {
      final out = shortcutsFor(
        manifest(
          intents: [
            intent(title: 'Say "hi"', phrases: [r'Greet in $app']),
          ],
        ),
      );
      expect(out, contains(r'shortTitle: "Say \"hi\""'));
    });
  });

  group('Swift entities', () {
    test('emits a query only when one was declared', () {
      final base = EntitySpec(
        typeName: 'Project',
        dartClassName: 'ProjectEntity',
        idProperty: 'id',
        properties: [
          EntityPropertySpec(
            name: 'name',
            type: ParamType.string,
            isTitle: true,
          ),
        ],
      );
      final without = SwiftEmitter(
        manifest(entities: [base]),
      ).emit()['OsIntentsEntities.swift']!;
      expect(without, isNot(contains('EntityStringQuery')));

      final with_ = SwiftEmitter(
        manifest(
          entities: [
            EntitySpec(
              typeName: base.typeName,
              dartClassName: base.dartClassName,
              idProperty: base.idProperty,
              properties: base.properties,
              hasQuery: true,
              queryClassName: 'ProjectResolver',
            ),
          ],
        ),
      ).emit()['OsIntentsEntities.swift']!;
      expect(with_, contains('struct ProjectQuery: EntityStringQuery'));
      expect(with_, contains('func entities(matching string: String)'));
    });

    test('no entities means no entities file', () {
      expect(
        SwiftEmitter(manifest(intents: [intent()])).emit(),
        isNot(contains('OsIntentsEntities.swift')),
      );
    });
  });

  group('entity parameters', () {
    EntitySpec project({bool hasQuery = true}) => EntitySpec(
      typeName: 'Project',
      dartClassName: 'ProjectEntity',
      idProperty: 'id',
      properties: [
        EntityPropertySpec(name: 'name', type: ParamType.string, isTitle: true),
      ],
      hasQuery: hasQuery,
      queryClassName: hasQuery ? 'ProjectResolver' : null,
    );

    Manifest withEntityParam({bool required = false, bool hasQuery = true}) =>
        manifest(
          intents: [
            intent(
              params: [
                param(
                  'project',
                  type: ParamType.entity,
                  entityTypeName: 'Project',
                  required: required,
                ),
              ],
            ),
          ],
          entities: [project(hasQuery: hasQuery)],
        );

    test('the binding becomes async, because resolving is a call', () {
      final out = emitDartRegistry(withEntityParam());
      expect(out, contains('invoke: (args) async => addTask('));
      expect(
        out,
        contains("project: await _resolveProject(args['project'] as String?)"),
      );
    });

    test('a resolver helper is emitted using the user\'s own EntityQuery', () {
      final out = emitDartHelpers(withEntityParam());
      expect(
        out,
        contains('Future<ProjectEntity?> _resolveProject(String? id)'),
      );
      expect(out, contains('await ProjectResolver().byIds([id])'));
    });

    test('required entity params are null-checked after resolution', () {
      // Resolution can legitimately come back empty — the object may have been
      // deleted since the shortcut was built.
      final out = emitDartRegistry(withEntityParam(required: true));
      expect(out, contains("_require(await _resolveProject("));
    });

    test('no helper is emitted for an entity nobody takes as a parameter', () {
      final out = emitDartHelpers(
        manifest(intents: [intent()], entities: [project()]),
      );
      expect(out, isNot(contains('_resolveProject')));
    });

    test('an entity parameter without an EntityQuery is a build error', () {
      final problems = withEntityParam(hasQuery: false).validateEntityUse();
      expect(problems.single, contains('no @EntityQuery(ProjectEntity)'));
    });

    test('an entity parameter naming an unknown entity is a build error', () {
      final problems = manifest(
        intents: [
          intent(
            params: [
              param('project', type: ParamType.entity, entityTypeName: 'Ghost'),
            ],
          ),
        ],
      ).validateEntityUse();
      expect(problems.single, contains('not declared anywhere'));
    });
  });

  group('background execution', () {
    test('an entrypoint is emitted only when something runs headless', () {
      expect(emitBackgroundEntrypoint(manifest(intents: [intent()])), isEmpty);
      final out = emitBackgroundEntrypoint(
        manifest(intents: [intent(execution: ExecutionMode.background)]),
      );
      expect(out, contains('osIntentsBackgroundEntrypoint'));
      expect(out, contains('OsIntents.installBackground'));
    });

    test("the entrypoint is pinned against tree shaking", () {
      // Nothing in Dart references it, so without the pragma a release build
      // drops it and the engine fails to start with a bare `false`.
      final out = emitBackgroundEntrypoint(
        manifest(intents: [intent(execution: ExecutionMode.background)]),
      );
      expect(out, contains("@pragma('vm:entry-point')"));
    });

    test('the library URI survives merging', () {
      // merge() throws individual sources away; losing this would leave the
      // engine looking in main.dart, where the entrypoint is not.
      final merged = Manifest.merge([
        Manifest(
          source: 'my_app|lib/other.dart',
          intents: [intent(id: 'x')],
        ),
        Manifest(
          source: 'my_app|lib/intents.dart',
          intents: [intent(id: 'y', execution: ExecutionMode.background)],
        ),
      ]);
      expect(merged.entrypointLibraryUri, 'package:my_app/intents.dart');
    });

    test('no URI is offered when nothing runs headless', () {
      final merged = Manifest.merge([
        Manifest(source: 'my_app|lib/intents.dart', intents: [intent()]),
      ]);
      expect(merged.entrypointLibraryUri, isNull);
    });

    test('background intents split across libraries are rejected', () {
      final merged = Manifest.merge([
        Manifest(
          source: 'my_app|lib/a.dart',
          intents: [intent(id: 'x', execution: ExecutionMode.background)],
        ),
        Manifest(
          source: 'my_app|lib/b.dart',
          intents: [intent(id: 'y', execution: ExecutionMode.background)],
        ),
      ]);
      final problems = merged.validateGlobal();
      expect(
        problems.singleWhere((p) => p.contains('more than one library')),
        contains('package:my_app/a.dart'),
      );
    });

    test('background intents route through the engine picker', () {
      final swift = SwiftEmitter(
        manifest(intents: [intent(execution: ExecutionMode.background)]),
      ).emit()['OsIntentsGenerated.swift']!;
      expect(swift, contains('OsIntentsBridge.shared.invokeBackground('));
    });

    test('foreground intents do not', () {
      final swift = SwiftEmitter(
        manifest(intents: [intent()]),
      ).emit()['OsIntentsGenerated.swift']!;
      expect(swift, contains('OsIntentsBridge.shared.invoke('));
      expect(swift, isNot(contains('invokeBackground')));
    });

    test('the setup file is emitted only when needed, and carries the URI', () {
      expect(
        SwiftEmitter(manifest(intents: [intent()])).emit(),
        isNot(contains('OsIntentsBackground.swift')),
      );
      final m = Manifest(
        source: 'my_app|lib/intents.dart',
        intents: [intent(execution: ExecutionMode.background)],
      );
      final out = SwiftEmitter(m).emit()['OsIntentsBackground.swift']!;
      expect(out, contains('@objc(OsIntentsBackgroundSetup)'));
      expect(
        out,
        contains('entrypointLibraryURI = "package:my_app/intents.dart"'),
      );
      expect(out, contains('GeneratedPluginRegistrant.register'));
    });
  });

  group('entity query registration', () {
    EntitySpec project({bool hasQuery = true}) => EntitySpec(
      typeName: 'Project',
      dartClassName: 'ProjectEntity',
      idProperty: 'id',
      properties: [
        EntityPropertySpec(name: 'name', type: ParamType.string, isTitle: true),
        EntityPropertySpec(
          name: 'teamName',
          type: ParamType.string,
          isSubtitle: true,
        ),
      ],
      hasQuery: hasQuery,
      queryClassName: hasQuery ? 'ProjectResolver' : null,
    );

    test('a queryable entity is registered in the registry', () {
      // Nothing in the app calls these — the OS does, before a handler runs —
      // so if they are not registered the feature silently returns nothing.
      final out = emitDartRegistry(
        manifest(intents: [intent()], entities: [project()]),
      );
      expect(out, contains("entities: {"));
      expect(out, contains("'Project': EntityBinding("));
      expect(out, contains('ProjectResolver().byIds(ids)'));
      expect(out, contains('ProjectResolver().matching(query)'));
      expect(out, contains('ProjectResolver().suggested()'));
    });

    test('an entity without a query is not registered', () {
      final out = emitDartRegistry(
        manifest(intents: [intent()], entities: [project(hasQuery: false)]),
      );
      expect(out, isNot(contains('entities: {')));
    });

    test('the encoder matches what the generated Swift reads', () {
      final out = emitDartHelpers(
        manifest(intents: [intent()], entities: [project()]),
      );
      expect(out, contains('Map<String, Object?> _encodeProject('));
      expect(out, contains("'id': e.id,"));
      expect(out, contains("'name': e.name,"));
      expect(out, contains("'teamName': e.teamName,"));

      // Both sides come from one spec; drift here is the bug this guards.
      final swift = SwiftEmitter(
        manifest(intents: [intent()], entities: [project()]),
      ).emit()['OsIntentsEntities.swift']!;
      expect(swift, contains('wire["id"] as? String'));
      expect(swift, contains('wire["name"] as? String'));
      expect(swift, contains('wire["teamName"] as? String'));
    });

    test('the id property is honoured even when it is not called id', () {
      final out = emitDartHelpers(
        manifest(
          intents: [intent()],
          entities: [
            EntitySpec(
              typeName: 'Project',
              dartClassName: 'ProjectEntity',
              idProperty: 'slug',
              properties: [
                EntityPropertySpec(
                  name: 'name',
                  type: ParamType.string,
                  isTitle: true,
                ),
              ],
              hasQuery: true,
              queryClassName: 'ProjectResolver',
            ),
          ],
        ),
      );
      expect(out, contains("'id': e.slug,"));
    });
  });

  group('snippets', () {
    String intentsFor(Manifest m) =>
        SwiftEmitter(m).emit()['OsIntentsGenerated.swift']!;

    IntentSpec snippetIntent({
      ExecutionMode execution = ExecutionMode.background,
    }) => IntentSpec(
      id: 'dueToday',
      functionName: 'dueToday',
      title: 'Tasks due today',
      execution: execution,
      showsSnippet: true,
    );

    test('the return type and the view argument agree', () {
      // Swift fixes perform()'s return type at compile time; declaring
      // ShowsSnippetView without passing a view, or the reverse, does not
      // compile.
      final with_ = intentsFor(manifest(intents: [snippetIntent()]));
      expect(with_, contains('& ShowsSnippetView'));
      expect(
        with_,
        allOf(
          contains('OsIntentsSnippetView('),
          contains('wire: outcome.snippet'),
        ),
      );

      final without = intentsFor(manifest(intents: [intent()]));
      expect(without, isNot(contains('ShowsSnippetView')));
      expect(without, isNot(contains('OsIntentsSnippetView')));
    });

    test('a static snippet reads its card from the stored result', () {
      // Storing only the spoken text would leave this path rendering an empty
      // card, which is what the first attempt did.
      final out = intentsFor(
        manifest(intents: [snippetIntent(execution: ExecutionMode.static_)]),
      );
      expect(out, contains('staticOutcome(for: "dueToday")'));
      expect(
        out,
        allOf(
          contains('OsIntentsSnippetView('),
          contains('wire: outcome.snippet'),
        ),
      );
      expect(out, isNot(contains('wire: nil')));
    });

    test('showsSnippet survives the manifest round trip', () {
      final restored = Manifest.decode(
        manifest(intents: [snippetIntent()]).encode(),
      );
      expect(restored.intents.single.showsSnippet, isTrue);
    });

    test('static intents still need the headless engine, for the fallback', () {
      final m = Manifest(
        source: 'my_app|lib/intents.dart',
        intents: [snippetIntent(execution: ExecutionMode.static_)],
      );
      expect(m.hasBackgroundIntents, isTrue);
      expect(SwiftEmitter(m).emit(), contains('OsIntentsBackground.swift'));
      expect(
        emitBackgroundEntrypoint(m),
        contains("@pragma('vm:entry-point')"),
      );
    });
  });

  group('returned values', () {
    String swiftFor(ParamType? returnType, {bool snippet = false}) =>
        SwiftEmitter(
          manifest(
            intents: [
              intent(
                execution: ExecutionMode.background,
                returnType: returnType,
                showsSnippet: snippet,
              ),
            ],
          ),
        ).emit()['OsIntentsGenerated.swift']!;

    test('no returns: means no ReturnsValue in the signature', () {
      final swift = swiftFor(null);
      expect(swift, isNot(contains('ReturnsValue')));
      expect(swift, isNot(contains('value:')));
    });

    test('a declared type reaches both the signature and the call', () {
      // These are one decision written twice, and Swift only complains about
      // the second half — so they are asserted together.
      final swift = swiftFor(ParamType.int_);
      expect(swift, contains('some IntentResult & ReturnsValue<Int>'));
      expect(swift, contains('.result(value: outcome.intValue ?? 0'));
    });

    test('each type coerces through its own accessor', () {
      expect(swiftFor(ParamType.string), contains('outcome.stringValue ?? ""'));
      expect(swiftFor(ParamType.double_), contains('outcome.doubleValue ?? 0'));
      expect(swiftFor(ParamType.bool_), contains('outcome.boolValue ?? false'));
      expect(
        swiftFor(ParamType.dateTime),
        contains('outcome.dateValue ?? Date(timeIntervalSince1970: 0)'),
      );
    });

    test('a value and a card can be returned together', () {
      final swift = swiftFor(ParamType.string, snippet: true);
      expect(
        swift,
        contains(
          'some IntentResult & ReturnsValue<String> & ProvidesDialog '
          '& ShowsSnippetView',
        ),
      );
      expect(swift, contains('value: outcome.stringValue ?? ""'));
      expect(swift, contains('view: OsIntentsSnippetView'));
    });

    test('a declared return type survives the manifest round trip', () {
      // It did not, at first: the field was on IntentSpec but not in toJson,
      // so build_runner wrote a manifest without it and the CLI generated
      // Swift with no ReturnsValue. Nothing failed — the value was simply
      // dropped, which is the failure mode this whole feature exists to end.
      final original = manifest(
        intents: [intent(returnType: ParamType.dateTime)],
      );
      final round = Manifest.decode(original.encode());
      expect(round.intents.single.returnType, ParamType.dateTime);
    });

    test('the Swift reads the key Dart writes', () {
      // Only half the agreement can be checked here: os_intents is a Flutter
      // package and these tests are plain Dart. That the encoder writes
      // `value` is asserted in os_intents' harness_test, under flutter_test.
      expect(swiftFor(ParamType.int_), contains('outcome.intValue'));
    });
  });

  // Every assertion in here is one half of a two-sided agreement: the Swift
  // that writes a value onto the wire, and the Dart that reads it back. They
  // are asserted next to each other on purpose — the way this breaks is not a
  // compile error on either side, it is a number that means something else.
  group('links, durations, measurements and files', () {
    String swiftParams(ParamSpec p) => SwiftEmitter(
      manifest(
        intents: [
          intent(execution: ExecutionMode.background, params: [p]),
        ],
      ),
    ).emit()['OsIntentsGenerated.swift']!;

    String dartFor(ParamSpec p) => emitDartRegistry(
      manifest(
        intents: [
          intent(params: [p]),
        ],
      ),
    );

    test('a link crosses as its text, both ways', () {
      final swift = swiftParams(param('link', type: ParamType.uri));
      expect(swift, contains('var link: URL'));
      expect(swift, contains('"link": link.absoluteString'));
      // tryParse, not parse: the value arrives from outside the app and a
      // handler that never runs is worse than one told the link was missing.
      expect(dartFor(param('link', type: ParamType.uri)), contains('tryParse'));
    });

    test('an optional link maps rather than force-unwrapping', () {
      expect(
        swiftParams(param('link', type: ParamType.uri, required: false)),
        contains('link?.absoluteString'),
      );
    });

    test('a duration crosses as microseconds, which is Dart\'s own unit', () {
      final swift = swiftParams(param('elapsed', type: ParamType.duration));
      expect(swift, contains('var elapsed: Measurement<UnitDuration>'));
      expect(swift, contains('defaultUnit: .seconds'));
      expect(
        swift,
        contains('Int(elapsed.converted(to: .seconds).value * 1_000_000)'),
      );
      expect(
        dartFor(param('elapsed', type: ParamType.duration)),
        contains('Duration(microseconds:'),
      );
    });

    test('a measurement crosses as its base unit, and only its magnitude', () {
      final p = param(
        'distance',
        type: ParamType.measurement,
        dimension: MeasurementDimension.length,
      );
      final swift = swiftParams(p);
      expect(swift, contains('var distance: Measurement<UnitLength>'));
      expect(swift, contains('defaultUnit: .meters'));
      expect(swift, contains('distance.converted(to: .meters).value'));
      // The dimension is not on the wire: the declaration already fixed it,
      // and a second copy is a second thing that can disagree.
      expect(
        dartFor(p),
        contains(
          'Measurement((args[\'distance\']! as num).toDouble(), '
          'Dimension.length)',
        ),
      );
    });

    test('every dimension names a unit that exists on its own Unit class', () {
      // The pairing is the whole content of the table, and getting one wrong
      // is a compile error in a file the user cannot edit. swift_compiles_test
      // proves the pairs; this proves none was quietly dropped.
      for (final d in MeasurementDimension.values) {
        final swift = swiftParams(
          param('q', type: ParamType.measurement, dimension: d),
        );
        expect(swift, contains('var q: Measurement<${d.swiftUnitType}>'));
        expect(swift, contains('q.converted(to: .${d.baseUnit}).value'));
      }
    });

    test('a file goes through the staging helper in both directions', () {
      final p = param('document', type: ParamType.file);
      final files = SwiftEmitter(
        manifest(
          intents: [
            intent(execution: ExecutionMode.background, params: [p]),
          ],
        ),
      ).emit();
      expect(files, contains('OsIntentsFiles.swift'));
      expect(
        files['OsIntentsGenerated.swift'],
        contains('OsIntentsFiles.wire(document)'),
      );
      expect(dartFor(p), contains('IntentFile.fromWire('));
    });

    test('nothing emits the file helper when no intent takes one', () {
      final files = SwiftEmitter(manifest(intents: [intent()])).emit();
      expect(files, isNot(contains('OsIntentsFiles.swift')));
    });

    test('a dimension survives the manifest round trip', () {
      // The same failure the declared return type had: a field on the spec but
      // not in toJson means build_runner writes a manifest without it and the
      // CLI generates `Measurement<null>`.
      final original = manifest(
        intents: [
          intent(
            params: [
              param(
                'distance',
                type: ParamType.measurement,
                dimension: MeasurementDimension.mass,
              ),
            ],
          ),
        ],
      );
      final round = Manifest.decode(original.encode());
      expect(
        round.intents.single.params.single.dimension,
        MeasurementDimension.mass,
      );
    });
  });
}
