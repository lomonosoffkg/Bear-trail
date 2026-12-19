#!/usr/bin/env bash
# Identical disposable release preparation on Linux and macOS.
set -euo pipefail
: "${RUNNER_TEMP:?}" "${GITHUB_WORKSPACE:?}"
cd "$GITHUB_WORKSPACE"
git worktree add --detach "$RUNNER_TEMP/bt-ios-release-source" HEAD
cd "$RUNNER_TEMP/bt-ios-release-source"
flutter pub get --enforce-lockfile
git diff --exit-code HEAD -- pubspec.yaml pubspec.lock
cp pubspec.yaml "$RUNNER_TEMP/bt-source-pubspec.yaml"
cp pubspec.lock "$RUNNER_TEMP/bt-source-pubspec.lock"
cp .flutter-plugins-dependencies "$RUNNER_TEMP/bt-source-plugins.json"

flutter pub remove integration_test --offline
flutter pub get --offline --enforce-lockfile
ruby tool/verify_ios_release_dependencies.rb \
  "$RUNNER_TEMP/bt-source-pubspec.yaml" "$RUNNER_TEMP/bt-source-pubspec.lock" \
  pubspec.yaml pubspec.lock
python3 tool/verify_ios_release_plugins.py \
  "$RUNNER_TEMP/bt-source-plugins.json" .flutter-plugins-dependencies
cp pubspec.yaml "$RUNNER_TEMP/bt-release-pubspec.yaml"
cp pubspec.lock "$RUNNER_TEMP/bt-release-pubspec.lock"
git -C "$GITHUB_WORKSPACE" diff --exit-code HEAD -- pubspec.yaml pubspec.lock
