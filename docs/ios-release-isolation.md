# iOS unsigned release isolation

The original release check (run 49549167730, job 152558413946) built arm64
successfully but found IntegrationTestPlugin in the generated registrant and
integration_test.framework in the linked release executable. Flutter 3.38.9
includes that dev plugin in the iOS release graph.

Do not sign or distribute a direct release build from the development manifest.
The unsigned CI gate builds a detached, disposable worktree from the checked-out
commit. It first resolves the committed lockfile, removes only integration_test
with the Flutter pub tool in offline mode, and checks the resulting manifest
and lockfile. Every retained package entry (including version, source and
hosted content hash), direct runtime dependency and SDK constraint must match
the original. A second locked offline resolution is required before building.

Both jobs use `bash tool/prepare_ios_release.sh` with Flutter 3.38.9.
The Linux job can finish independently of macOS capacity. It compares
the generated iOS plugin lists before and after isolation. The release
must retain all runtime plugins, including native secure storage and
preferences, with no integration_test plugin or references to it.
The Mac repeats preparation locally. No files are handed between jobs.
A Linux pass verifies dependency selection only. Require a successful
release-check on the same revision for the compiled app.

The existing arm64, registrant, linked-framework, binary and embedded-path
checks remain mandatory. The isolated manifest and lockfile must stay unchanged
during compilation, and the original checkout must remain unchanged. The
development manifest and normal simulator integration tests retain integration_test.

This is a no-sign, no-upload, no-deploy check, not approval to sign an IPA or
publish to App Store. Any future signed release procedure must use the isolated
dependency graph and repeat the artifact checks before distribution.
