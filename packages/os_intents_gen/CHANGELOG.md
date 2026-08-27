## Unreleased

### Parameterized phrases, confirmation rounds, live cards

The Swift emitter grew three shapes, each measured against the real SDK by
`swift_compiles_test` before it was written down:

- `$name` in a phrase becomes `\(\.$name)` — and the validator enforces the
  rule Apple only reveals at app-build time: **one parameter per phrase**
  ("Multiple parameters detected in phrase"), which `swiftc -typecheck`
  happily accepts. A provider now brings an `OsIntentsPhraseRefresher` with
  it, so the vocabulary can be re-read from Dart.
- Every generated `perform()` resolves `needsConfirmation` rounds through one
  `AppIntent` extension: `requestChoice` on iOS 26 (options, cancel styles, a
  three-round cap), the spoken fallback below.
- `liveSnippet: true` emits the intent at an iOS 26 floor with a companion
  `SnippetIntent` struct carrying the same parameters, and gates every
  cross-file reference to the 26-floor type — the donor and the button
  builder now version-gate per intent.

## 0.3.1

### Lower SDK floor

The floor drops to Dart 3.9 — the real minimum, set by `analyzer >=8.4.1`,
not by anything in this package. Projects one or two stables behind can now
resolve the generator.

## 0.3.0

`build_runner: ^2.7.0`, up from `^2.4.13`. 2.7 removed
`--delete-conflicting-outputs` and the prompt it suppressed, so the flag is
gone from every invocation here — which only holds if no older build_runner
can resolve.

The `Execution.static_` path reads the store through `staticOutcome` on both
platforms instead of pulling `spoken` out of the raw stored map, so a published
`IntentResult.failure` is reported as a failure rather than rendered as an
empty dialog. Needs `os_intents_ios` / `os_intents_android` from this release.

### `providesDialog` on `@AppIntent`

The Swift emitter always declared `ProvidesDialog` on `perform()`'s return
type and always called `.result(dialog: IntentDialog(stringLiteral:
outcome.spoken ?? ""))`, even for a handler that only ever returns
`IntentResult.done()` — so "nothing to say" still generated an empty dialog
rather than the bare `.result()` its own doc comment promised.

`IntentSpec.providesDialog` (from `@AppIntent(providesDialog: false)`) now
gates both: `ProvidesDialog` is dropped from `resultType`, and
`_dialogReturn` drops the `dialog:` argument, matching the return type it
declares. Defaults to `true`, so the emitted Swift for every existing intent
is unchanged.

iOS-only by nature — Android's generated reply always speaks via `spoken`,
with no equivalent to opt out of — so the Kotlin emitter is untouched.

## 0.2.1

Documentation only. The install snippet on the package page still named
0.1.0 a release after 0.2.0 shipped; it now tracks the current version.

## 0.2.0

### macOS

Every `@available` and `#available` the emitter writes names macOS alongside
iOS: 16/13, 17/14, 18/15. From a table rather than arithmetic — the two version
lines met at 26, so a formula that is right today is silently wrong at the next
floor.

The generated background file picks its plugin registrant per platform. Not a
different name for the same thing: iOS gets an Objective-C class with
`+registerWithRegistry:`, macOS a free Swift function
`RegisterGeneratedPlugins(registry:)`.

`swift_compiles_test` runs the whole suite twice, once per platform, against the
plugin module built for each. It also learned that the plugin and the generated
code have *different* floors — the plugin deploys at 10.15 and the generated
code at 13 — and checks each at its own. Checking the plugin at 13 is exactly
what said nothing was wrong while a real macOS build failed.

### Localisation

`SwiftEmitter` takes `localised:`. With it on, every title, description, prompt
and choice is a keyed `LocalizedStringResource` against an `OsIntents` table
rather than a literal standing as its own key.

That is a different program, not the same one with the strings swapped, and
`swift_compiles_test` now type-checks both: `TypeDisplayRepresentation` and
`IntentDialog` take a bare string by conversion but a keyed resource only
through an initialiser, and an `AppEnum`'s case display representation stops
being a string at all.

New `StringCatalogEmitter`, and it is the one emitter here that does not own its
output. A catalogue holds translations that came from a person, so it merges:
keys are added, translations kept, orphans reported rather than deleted, and a
changed source string marks the other languages `needs_review` — what Xcode does
in the same situation, and what makes the staleness visible in the editor the
file will be opened in. The merge is a fixed point, which is what makes
`--check` mean anything.

Phrases are a separate table because they cannot be keyed at all:
`AppShortcutPhrase` is `ExpressibleByStringInterpolation` over a plain `String`,
with no `LocalizedStringResource` initialiser in the SDK, so the English phrase
is its own key.

### More kinds of parameter

`ParamType` gains `uri`, `duration`, `measurement` and `file`, and `ParamSpec`
gains a `dimension`. All three emitters carry them.

The Swift mappings were type-checked against the real SDK before they were
written down, which is what `swift_compiles_test` is for — and it earned its
place immediately. `Measurement`'s `defaultUnit:` argument exists for 22
dimensions, and **fifteen of them are iOS 17**; only `duration`, `energy`,
`length`, `mass`, `speed`, `temperature` and `volume` are iOS 16. So
`MeasurementDimension` is those seven, and the package's floor did not move.

The test now puts every dimension, every new parameter type in both its required
and optional form, and every new return type through `swiftc -typecheck`.

`KotlinEmitter` filters an intent with a file parameter out of the AppFunctions
surface and reports it through `unsupported`, the same shape as leaving a
foreground intent out — an `@AppFunction` cannot describe a file, and a `String`
that looked like one would be worse than its absence.

## 0.1.1

Dependency constraints only — the generated Dart, Swift and Kotlin are byte for
byte what 0.1.0 emitted.

`analyzer` is now `>=8.4.1 <15.0.0` and `build` is `>=3.0.2 <5.0.0`, so the
builder resolves against the majors those packages are on today instead of
holding an app back to `analyzer` 8. The one API in the parser that did not
survive that range was `FieldElement.isSynthetic`; it is gone, and nothing
replaced it, because a synthetic field carries no metadata of its own and the
`@EntityId` and `@EntityDisplay` lookups already skipped it.

The `xml` dev dependency, which only `emit_shortcuts_test.dart` uses, moves to 7.

## 0.1.0

First released version. The `build_runner` builder behind
[os_intents](https://pub.dev/packages/os_intents) — you add it as a dev
dependency and never call it directly.

Reads `@AppIntent`, `@Param`, `@AppEntity`, `@EntityQuery` and `@AppEnum`, and
emits:

- the Dart dispatcher that routes an invocation back to your function, plus the
  headless entrypoint when some intent needs one;
- `*.os_intents.json`, the manifest `os_intents_cli` carries into `ios/` and
  `android/` — which exists because `build_runner` derives output paths from
  input paths and cannot reach either;
- Swift `AppIntent` structs, entities, queries, enums, the `AppShortcutsProvider`
  and the donation decoder;
- Kotlin `@AppFunction` methods, and the Android shortcuts and strings XML.

Problems in your own annotations are build errors naming the offending
element — a phrase missing `$app`, a `returns:` type the system cannot carry, a
parameter on a static intent, an unannotated enum — rather than native code that
will not compile.

The emitters are pure functions from manifest to file contents, so they are
tested without an analyzer or a device. The Swift they produce is additionally
type-checked against the real `os_intents_ios` module by `swiftc -typecheck`,
where a warning counts as a failure.
