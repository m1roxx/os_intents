## What this changes

<!-- One or two sentences. If it fixes an issue, link it. -->

## Checklist

- [ ] Tests pass in each touched package, run from that package's directory
      (`fvm flutter test` / `fvm dart test` — see CONTRIBUTING.md; running
      several package paths at once mis-resolves).
- [ ] If an emitter changed: the paired side is updated too (the wire format
      is shared — Dart encoder, Swift `init(wire:)`, Kotlin decoder), and the
      example's checked-in generated files are re-synced (`sync --check` is
      what CI runs).
- [ ] If a claim about device behaviour changed: `docs/verified.md` says what
      was actually observed, and how.
- [ ] `dart format` and `fvm flutter analyze` are clean.

## How this was verified

<!-- "unit tests" is fine for emitter/string changes. For anything the OS has
     to see (intents, shortcuts, phrases, headless execution), name the
     harness or device check that observed it — or say plainly that it is
     unverified. -->
