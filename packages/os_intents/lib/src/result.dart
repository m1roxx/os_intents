import 'package:meta/meta.dart';

import 'wire.dart';

/// What a handler hands back to the system.
///
/// Every shape here is one the generated native code actually acts on. Two
/// were once modelled before they were wired — a confirmation prompt and a
/// request to open the app — and were removed, because a factory whose name
/// promises something the system never does is worse than its absence. Both
/// were compile-time properties then, living on the annotation as
/// `confirmBeforeRunning` and `execution`. iOS 26's `requestChoice` made a
/// *runtime* confirmation real, so that one shape returned as
/// [IntentResult.needsConfirmation] — wired, this time, on both platforms.
/// `docs/verified.md` has the history.
@immutable
sealed class IntentResult {
  const IntentResult();

  /// Succeeded, nothing to say or show.
  const factory IntentResult.done() = DoneResult;

  /// Succeeded, with something for Siri to speak.
  const factory IntentResult.dialog(String spoken, {String? displayed}) =
      DialogResult;

  /// Succeeded, with a card to render.
  ///
  /// Needs `showsSnippet: true` on the intent: Swift fixes `perform()`'s
  /// return type at compile time, so whether a card can be attached is decided
  /// when the code is generated, not when the handler runs.
  const factory IntentResult.snippet(SnippetSpec spec, {String? spoken}) =
      SnippetResult;

  /// Succeeded, returning a value the next step of a Shortcut can use.
  ///
  /// Needs `returns:` on the intent, for the same reason as a snippet — the
  /// type is part of `perform()`'s signature, so it has to be known when the
  /// code is generated. Without it the value is dropped, and the generator
  /// says so rather than letting it happen quietly.
  const factory IntentResult.value(Object value, {String? spoken}) =
      ValueResult;

  /// Not yet: ask the user first, then run the handler again with their
  /// answer.
  ///
  /// iOS 26 made this a real runtime conversation — `requestChoice` — where
  /// before it existed only as `confirmBeforeRunning`, a compile-time property
  /// asked before the handler ever ran. The two compose: the annotation gates
  /// entry, this gates whatever the handler discovered once it was running.
  ///
  /// The system speaks [dialog] and offers [options] (or Continue/Cancel when
  /// none are given). Choosing anything except a cancel-styled option runs the
  /// same handler again with [OsIntents.confirmationChoice] set to the chosen
  /// label; a cancel leaves the action unperformed. At most three rounds — a
  /// handler that keeps asking cannot trap the user.
  ///
  /// ```dart
  /// final choice = OsIntents.confirmationChoice;
  /// if (choice == null) {
  ///   return IntentResult.needsConfirmation(
  ///     'Delete 12 completed tasks?',
  ///     options: [ConfirmationOption.destructive('Delete')],
  ///     fallback: 'Open the app to delete completed tasks.',
  ///   );
  /// }
  /// await repo.clearCompleted();
  /// return IntentResult.dialog('Deleted.');
  /// ```
  ///
  /// Below iOS 26 — and on Android, which has no prompt to show — the action
  /// stays unperformed and [fallback] (or [dialog]) is what the user hears.
  const factory IntentResult.needsConfirmation(
    String dialog, {
    List<ConfirmationOption> options,
    String? fallback,
  }) = NeedsConfirmationResult;

  /// Did not succeed, and [message] is what the user is told.
  ///
  /// The one shape here that is not a success, and the reason it exists is
  /// that the alternative is worse: a handler that throws hands the system
  /// whatever `toString()` says, so `Bad state: no auth token for
  /// alice@example.com` is what Siri reads out. An unhandled exception is
  /// therefore reported as a fixed, uninformative sentence, and this is how a
  /// handler says something useful instead.
  ///
  /// ```dart
  /// if (!await repo.isSignedIn) {
  ///   return IntentResult.failure('Sign in to add tasks.');
  /// }
  /// ```
  ///
  /// Write it for the person hearing it: it reaches the user through Siri,
  /// Shortcuts or an assistant, and nothing else sees it. Both platforms
  /// surface it the same way — as a failed action carrying this text — so an
  /// action that cannot run reads as an explanation rather than as a crash.
  ///
  /// Localise it in Dart. Unlike a title or a prompt, this string is chosen
  /// while the handler runs, so `sync --l10n` cannot key it — nothing knows it
  /// exists until it is returned.
  const factory IntentResult.failure(String message) = FailureResult;

  Map<String, Object?> toWire();
}

final class DoneResult extends IntentResult {
  const DoneResult();
  @override
  Map<String, Object?> toWire() => const {'kind': 'done'};
}

final class DialogResult extends IntentResult {
  const DialogResult(this.spoken, {this.displayed});
  final String spoken;
  final String? displayed;
  @override
  Map<String, Object?> toWire() => {
    'kind': 'dialog',
    'spoken': spoken,
    'displayed': displayed,
  };
}

final class ValueResult extends IntentResult {
  const ValueResult(this.value, {this.spoken});
  final Object value;

  /// What Siri says while handing the value on. Optional: a Shortcut step that
  /// feeds another step usually has nothing worth saying.
  final String? spoken;

  @override
  Map<String, Object?> toWire() => {
    'kind': 'value',
    'value': value,
    'spoken': spoken,
  };
}

/// One button in a [IntentResult.needsConfirmation] prompt.
@immutable
class ConfirmationOption {
  const ConfirmationOption(this.label) : style = 'normal';

  /// Styled as the destructive choice — red, on platforms that mark one.
  const ConfirmationOption.destructive(this.label) : style = 'destructive';

  /// Declines the action: the handler is not run again, nothing is performed.
  ///
  /// One is added for you when the options carry none, so most handlers never
  /// name it — it exists for prompts whose "no" needs its own words.
  const ConfirmationOption.cancel(this.label) : style = 'cancel';

  /// What the button says, and what [OsIntents.confirmationChoice] carries
  /// when it is chosen — compare against the same constant, not a re-typed
  /// string.
  final String label;

  final String style;

  Map<String, Object?> toWire() => {'label': label, 'style': style};
}

final class NeedsConfirmationResult extends IntentResult {
  const NeedsConfirmationResult(
    this.dialog, {
    this.options = const [],
    this.fallback,
  });

  /// The question. Spoken and shown with the choices.
  final String dialog;

  final List<ConfirmationOption> options;

  /// What the user hears where no prompt can be shown — an OS before iOS 26,
  /// or Android. The action stays unperformed there, so write it as advice
  /// ("Open the app to…"), not as a result.
  final String? fallback;

  @override
  Map<String, Object?> toWire() => {
    'kind': 'needsConfirmation',
    'spoken': dialog,
    if (options.isNotEmpty) 'options': [for (final o in options) o.toWire()],
    if (fallback != null) 'fallback': fallback,
  };
}

final class FailureResult extends IntentResult {
  const FailureResult(this.message);

  /// What the user is told. Not a log line — this is the whole of what the
  /// system shows.
  final String message;

  @override
  Map<String, Object?> toWire() => {'kind': 'failure', 'message': message};
}

final class SnippetResult extends IntentResult {
  const SnippetResult(this.spec, {this.spoken});
  final SnippetSpec spec;
  final String? spoken;
  @override
  Map<String, Object?> toWire() => {
    'kind': 'snippet',
    'spoken': spoken,
    'spec': spec.toWire(),
  };
}

/// A declarative card.
///
/// Deliberately not a Flutter widget: Siri and Shortcuts render SwiftUI, and
/// there is no way to host a Flutter view there. This spec compiles to a real
/// SwiftUI view at build time. Small and predictable beats expressive and
/// broken.
@immutable
class SnippetSpec {
  const SnippetSpec({
    required this.title,
    this.subtitle,
    this.rows = const [],
    this.imageSystemName,
    this.actions = const [],
  });

  final String title;
  final String? subtitle;
  final List<SnippetRow> rows;
  final String? imageSystemName;

  /// Buttons on the card, each running another one of your intents.
  ///
  /// Needs iOS 17: below that the card renders without them rather than not at
  /// all. Only intents declared in this app can be named — the button has to be
  /// built from a real type when the code is generated, which is why an action
  /// carries an id and not a callback.
  final List<SnippetAction> actions;

  Map<String, Object?> toWire() => {
    'title': title,
    'subtitle': subtitle,
    'imageSystemName': imageSystemName,
    'rows': [
      for (final r in rows) {'label': r.label, 'value': r.value},
    ],
    if (actions.isNotEmpty) 'actions': [for (final a in actions) a.toWire()],
  };
}

/// A button on a snippet card, and the intent it runs.
///
/// The values are ordinary wire values — a `DateTime` or an enum constant as
/// itself, an entity as its identifier — so they can come from whatever the
/// handler just computed. The *action* cannot: `Button(intent:)` needs a
/// concrete type, so which intents a button may run is fixed when the code is
/// generated. Naming an id nothing declares leaves the button out.
@immutable
class SnippetAction {
  const SnippetAction({
    required this.label,
    required this.intentId,
    this.args = const {},
    this.systemImageName,
  });

  /// What the button says.
  final String label;

  /// Which of your intents it runs — the same id `IntentHarness` uses.
  final String intentId;

  final Map<String, Object?> args;

  /// SF Symbol shown beside the label.
  final String? systemImageName;

  Map<String, Object?> toWire() => {
    'label': label,
    'intentId': intentId,
    if (systemImageName != null) 'systemImageName': systemImageName,
    'args': {for (final e in args.entries) e.key: wireValue(e.value)},
  };
}

@immutable
class SnippetRow {
  const SnippetRow(this.label, this.value);
  final String label;
  final String value;
}
