#!/usr/bin/env bash
#
# Proves the runtime floor: a consumer on the OLDEST Flutter the runtime
# packages claim (Dart 3.8 / Flutter 3.32) can resolve them and compile the
# plugin into an APK.
#
# This is narrower than run_cold_start.sh on purpose. The full pipeline needs
# os_intents_gen and os_intents_cli, whose floor is Dart 3.9 — so at Dart 3.8
# there is nothing to generate with, and the claim the pubspecs make is only
# that the RUNTIME resolves and builds there. This script checks exactly that
# claim and nothing more: no codegen, no CLI, just the facade and the three
# packages under it, compiled by `flutter build apk`.
#
# Run it under the floor SDK to test the floor (CI does); under the pinned SDK
# it still catches a runtime package quietly growing a dependency on gen/cli.
#
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="${1:-${TMPDIR:-/tmp}/os_intents_floor_runtime}"

# Same resolution rule as run_cold_start.sh: the throwaway has no .fvmrc, so
# reach the pinned SDK by path unless the caller points elsewhere.
sdk() {
  local tool="$1" env_override="$2"
  if [ -n "$env_override" ]; then printf '%s' "$env_override"; return; fi
  if [ -x "$ROOT/.fvm/flutter_sdk/bin/$tool" ]; then
    printf '%s' "$ROOT/.fvm/flutter_sdk/bin/$tool"
  else
    command -v "$tool" || true
  fi
}
FLUTTER="$(sdk flutter "${FLUTTER_BIN:-}")"
if [ ! -x "$FLUTTER" ]; then
  echo "No Flutter SDK. Run 'fvm install' in $ROOT, or set FLUTTER_BIN." >&2
  exit 1
fi

step() { printf '\n=== %s\n' "$1"; }
fail() { printf '\nFAILED: %s\n' "$1" >&2; exit 1; }

rm -rf "$WORK"
mkdir -p "$(dirname "$WORK")"

step "flutter create (android)"
"$FLUTTER" create --platforms=android --org dev.osintents \
  "$WORK" >/dev/null || fail "flutter create"

step "depend on the runtime packages"
# Overrides rather than path dependencies, for the same reason as
# run_cold_start.sh: the packages carry `resolution: workspace` and this
# project is a member of nothing.
cat > "$WORK/pubspec.yaml" <<EOF
name: floor_runtime
description: "Runtime-floor check for os_intents."
publish_to: 'none'
version: 1.0.0+1

environment:
  # The floor the runtime packages advertise. If they raise it, raise this —
  # the point is that this constraint and theirs resolve together.
  sdk: ^3.8.0

dependencies:
  flutter:
    sdk: flutter
  os_intents: any

dependency_overrides:
  os_intents: {path: $ROOT/packages/os_intents}
  os_intents_ios: {path: $ROOT/packages/os_intents_ios}
  os_intents_android: {path: $ROOT/packages/os_intents_android}
  os_intents_platform_interface: {path: $ROOT/packages/os_intents_platform_interface}

flutter:
  uses-material-design: true
EOF

# No generated registry at this floor, so install an empty one by hand — the
# call is what drags the plugin's method channel, and with it the native
# halves, into the build.
cat > "$WORK/lib/main.dart" <<'EOF'
import 'package:flutter/material.dart';
import 'package:os_intents/os_intents.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await OsIntents.install(const IntentRegistry({}));
  runApp(const MaterialApp(home: Scaffold(body: Center(child: Text('floor')))));
}
EOF

cd "$WORK" || fail "cd $WORK"

# The plugin declares minSdk 24; Flutter 3.32's template defaults to 21 and
# the manifest merger refuses the pair. Raising it is the consumer's
# documented one-line step, not a workaround — newer templates already sit at
# 24 or above, which is why nothing else needs this.
sed -i.bak 's/minSdk = flutter.minSdkVersion/minSdk = 24/' \
  android/app/build.gradle.kts && rm -f android/app/build.gradle.kts.bak
grep -q 'minSdk = 24' android/app/build.gradle.kts \
  || fail "could not raise the app's minSdk to 24"

step "flutter pub get"
"$FLUTTER" pub get || fail "the runtime packages do not resolve at this floor"

step "flutter build apk --debug"
"$FLUTTER" build apk --debug || fail "the plugin does not compile at this floor"

step "OK"
