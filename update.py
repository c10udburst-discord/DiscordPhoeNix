#!/usr/bin/env python3
"""Re-pin versions.json with the latest Discord Phoenix builds.

Queries Discord's Phoenix distribution manifests for every supported
platform/architecture pair and rewrites the pinned url/sha256/version entries.
Run from the repository root (or pass the target file as argv[1]):

    nix run .#update
"""
import base64
import json
import sys
import urllib.request

MANIFEST_URL = "https://updates.discord.com/distributions/phoenix/manifests/latest"
# The distributions API rejects requests without a Discord-Updater user agent.
HEADERS = {"User-Agent": "Discord-Updater/1"}
TARGETS = [
    ("linux", "x64"),
    ("linux", "arm64"),
    ("osx", "x64"),
    ("osx", "arm64"),
]


def fetch(platform: str, arch: str) -> dict:
    url = f"{MANIFEST_URL}?platform={platform}&arch={arch}&channel=development"
    request = urllib.request.Request(url, headers=HEADERS)
    with urllib.request.urlopen(request) as response:
        manifest = json.load(response)
    full = manifest["full"]
    version = ".".join(str(part) for part in full["host_version"])
    package_url = full["url"]
    # Same sanity check the upstream patcher performs on manifest URLs.
    expected_path = f"/distro/phoenix/development/{platform}/{arch}/{version}/full.distro"
    if not package_url.startswith("https://development.dl2.discordapp.net") or not package_url.endswith(
        expected_path
    ):
        raise SystemExit(f"unexpected package URL in manifest: {package_url}")
    sri = "sha256-" + base64.b64encode(bytes.fromhex(full["package_sha256"])).decode()
    return {
        "sha256": full["package_sha256"],
        "sri": sri,
        "size": full["package_size"],
        "url": package_url,
        "version": version,
    }


def main() -> None:
    destination = sys.argv[1] if len(sys.argv) > 1 else "versions.json"
    updated = {}
    for platform, arch in TARGETS:
        entry = fetch(platform, arch)
        key = f"{platform}-{arch}"
        updated[key] = entry
        print(f"{key}: {entry['version']} ({entry['sha256'][:12]}…)")
    with open(destination, "w", encoding="utf-8") as output:
        json.dump(updated, output, indent=2, sort_keys=True)
        output.write("\n")
    print(f"wrote {destination}")


if __name__ == "__main__":
    main()