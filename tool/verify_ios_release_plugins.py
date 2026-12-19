"""Check Flutter's generated iOS plugin lists before invoking Xcode."""

import json
import sys
from pathlib import Path


def ios_plugins(filename):
    data = json.loads(Path(filename).read_text(encoding="utf-8"))
    plugins = data["plugins"]["ios"]
    result = {item["name"]: item for item in plugins}
    if len(result) != len(plugins):
        raise SystemExit("Duplicate iOS plugin")
    return result


def verify(source, release):
    if "integration_test" not in source:
        raise SystemExit("Expected integration_test in the development graph")
    if "integration_test" in release:
        raise SystemExit("integration_test is still in the release iOS graph")
    runtime = {name for name, item in source.items() if not item["dev_dependency"]}
    if set(release) != runtime:
        raise SystemExit(f"Unexpected change in iOS plugins: {sorted(set(release) ^ runtime)}")
    for name in ("flutter_secure_storage_darwin", "shared_preferences_foundation"):
        if name not in release or release[name].get("native_build") is not True:
            raise SystemExit(f"Missing native iOS runtime plugin: {name}")
    for name, item in release.items():
        if item["dev_dependency"] or "integration_test" in item["dependencies"]:
            raise SystemExit(f"Test dependency retained in iOS plugin: {name}")
    print("BT_IOS_PLUGIN_GRAPH_PASS: " + ", ".join(sorted(release)))


if __name__ == "__main__":
    if len(sys.argv) != 3:
        raise SystemExit("Expected development and release plugin manifests")
    verify(ios_plugins(sys.argv[1]), ios_plugins(sys.argv[2]))
