# Prior art

Six pub.dev packages occupy some part of this space. Read 2026-08-26 — pub.dev
metadata via the API, each README and usage doc in full. What follows is what
they do, not what their taglines say; where a claim could not be verified it is
attributed as the package's claim. The README's
[Why another one](../README.md#why-another-one) is the short form of this file.

Numbers (versions, dates, points, downloads) are as of 2026-08-26 and will
drift; the mechanisms drift much slower.

## The field at a glance

| package | native code | iOS floor | headless | entities | Android |
|---|---|---|---|---|---|
| `app_intents` (touyou) | generated from Dart | 17 | no — warns its default mode fails in the isolated process | yes, with queries | AppFunctions (API 36, hand-edited Gradle) |
| `flutter_assistant_intents` | generated from YAML | 16 | yes — opt-in headless engine | no | dynamic shortcuts; AppFunctions stubbed "planned" |
| `flutter_app_intents` | hand-written Swift | 16 | no | enum value only, no queries | none |
| `intelligence` | hand-written Swift | 16 | no (`openAppWhenRun: true`) | id + display string, no typed fields | none |
| `sirikit_media_intents` | hand-written Swift (SiriKit, not App Intents) | 14 | yes, by framework courtesy | no | none |
| `app_intents_annotations` | — annotations half of `app_intents`, not a separate product | | | | |

Activity concentrates in two: `app_intents` and `flutter_assistant_intents`
both published within a week of this reading. `flutter_app_intents`,
`intelligence` and `sirikit_media_intents` have been quiet since 2025.

## app_intents (touyou/flutter_intents)

The closest architectural relative: `@IntentSpec` annotations, build_runner,
and CLI commands that generate Swift and Kotlin. Wider type surface than this
project — AppEnum unions, `PersonName`, `Duration`, files via `IntentFile`, a
typed App Schema catalog so Apple Intelligence domains are compile-checked
constants rather than strings. iOS 17+, Android via AppFunctions on API 36.

Where it differs in kind rather than degree is execution. Three modes per
intent, honestly documented: a URL-scheme mode (opens the app; files cannot
pass), a cache mode (Swift writes the invocation into App-Group UserDefaults,
Dart drains it on resume), and the default FlutterBridge mode — a direct
method-channel call carrying this warning: it "requires the Flutter engine to
already be running. App Intents may execute in an isolated process
(`WFIsolatedShortcutRunner`) where the Flutter engine is not available. For
most use cases, prefer URL Scheme or Cache mode." That is the isolated-process
question this project answered by measurement (the OS launches the app process
headless and `perform()` runs there — [verified.md](verified.md)) and by
spawning a second engine when none exists, being routed around instead.

Wiring is more manual than here: the shared Swift bridge is added by hand via
one of three documented routes, App Groups by hand, Gradle by hand; no pbxproj
automation, no doctor, no `--check`.

Worth learning from: the cache mode is the only story anyone has for **file
parameters** crossing into a possibly-dead app; the bridge ships as a second
product of the plugin's own Swift package so extension targets can link it
version-locked; and the experimental WWDC26 surface is fenced behind
`#if APP_INTENTS_WWDC26` so generated Swift compiles either way.

## flutter_assistant_intents

The only other package that boots a **headless Flutter engine** — opt-in, one
AppDelegate line, with documented timeouts ("it never hangs Siri") and the
same never-let-a-throw-reach-Siri rule this project learned the hard way.
Source of truth is YAML, not Dart: `assistant_intents.yaml` → generated Swift
and Dart, and it is the only other package that **edits `project.pbxproj`**,
idempotently, with a rule worth copying verbatim: generated files carry a
marker header, and cleanup deletes and de-registers "only files still carrying
the GENERATED marker. A hand-written file sitting at an old output path is
never touched."

On Android it publishes **dynamic** shortcuts from Dart
(`pushDynamicShortcut`); AppFunctions is a stub marked planned, for the same
alpha-toolchain reason this project gates it behind `--android`.

No entities, no queries. It was first to **confirmation round-trips** on
iOS 26 — `needsConfirmation(dialog:, options:)` re-invoking the same handler
with the user's choice, capped at three rounds, with a spoken fallback where
prompts do not exist. This project borrowed the idea the day after this
reading: `IntentResult.needsConfirmation` now does the same on
`requestChoice`, composing with the iOS 16 `confirmBeforeRunning` single-shot
rather than replacing it.

Its README also carries the cleanest public statement of the constraint this
whole space is built on: "App Intents metadata is compiled statically — Siri
discovers intent *types* and phrases at build time, so no plugin can create
new intent types at runtime from Dart. This is an Apple platform constraint,
not a library choice."

## flutter_app_intents

Hand-written Swift per intent, dispatching into Dart handlers registered at
runtime — so every intent is declared twice, once in Swift and once in Dart,
and its own troubleshooting section tells users to check the two sets of
identifiers still match. Nothing checks them; that drift is exactly what
`sync --check` exists to make impossible here. No headless story, no Android.
Its README's phrase-count guidance (3–5 phrases per shortcut, 50–100 per app)
is the package's practical claim, not a published Apple limit — it says so
itself, which is to its credit.

## intelligence (Monterail)

The narrowest mechanism and the widest adoption of the six (most likes of the
set): a hand-written `AppIntent` pushes a string through the plugin, Dart
listens on a stream. Intents open the app; nothing returns to Siri — no
dialogs, no parameters beyond an entity id, no donations. Its one distinctive
piece is the entity store: Dart `populate()`s id+label pairs into a
plugin-managed native store that hand-written `EntityQuery` structs read, and
a storage listener calls `updateAppShortcutParameters()` so **parameterized
phrases re-resolve when the entity list changes**. That refresh trigger was
the thing to take, and it was taken the day after this reading:
`OsIntents.refreshShortcutPhrases()` is that hook, landed alongside
parameterized phrases.

Also a marketing lesson rather than a technical one: a 15-minute recipe and a
good name out-adopted every deeper package in the niche for a year.

## sirikit_media_intents

The odd one out: **SiriKit**, not App Intents — `INPlayMediaIntent`, iOS 14,
media playback only. Kept in this list because it demonstrates the in-app
intent-handling route (no extension target, background launch by framework
courtesy) and because media is a domain App Intents still covers poorly, which
is why a SiriKit package can stay relevant while deprecated. Wiring replaces
`AppDelegate.swift` wholesale. Dormant since 2025-04.

## What nobody else has

Confirmed by reading, not assumed: no other package reads the **built
artifact** back (`doctor` on `Metadata.appintents` / the APK), none has a
`--check` CI mode, none automates and verifies the pbxproj edit and the
manifest edit with a parsed round-trip, and none splits Android into a
free shortcuts layer plus a gated AppFunctions layer. Headless-by-default
with a generated `@pragma('vm:entry-point')` entrypoint exists only here;
the one package with a comparable engine makes it opt-in.

## The borrow list

Recorded so the ideas are not re-derived — and two of them were borrowed the
next day (2026-08-27): **confirmation round-trips with a round cap**
(flutter_assistant_intents' idea, landed here as
`IntentResult.needsConfirmation` on iOS 26's `requestChoice`, three-round cap
and spoken fallback included) and **the phrase-vocabulary refresh**
(intelligence's `updateAppShortcutParameters()` listener, landed as
`OsIntents.refreshShortcutPhrases()` alongside parameterized phrases).

Still on the list: the App-Group cache lane for file parameters
(app_intents) — though this architecture may never need it: files are staged
by generated Swift running in the app's own process, headless launches
included, so the cross-process problem the cache solves does not arise here;
the GENERATED-marker cleanup rule (flutter_assistant_intents); a
dependency-free annotations split so domain packages can annotate without
depending on Flutter (app_intents_annotations).
