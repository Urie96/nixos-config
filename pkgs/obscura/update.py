#!/usr/bin/env python3
"""Update obscura from its GitHub release archives.

Each release ships one tarball per platform and variant, and the variants are
encoded in the file name, so a single `src` (what `nix-update` can handle) does
not describe the package: the hash differs per system. The release also
publishes a `SHA256SUMS` file, so no download / prefetch is needed - the
hashes are read from there and converted to SRI.
"""

import re
import subprocess
import sys
import urllib.request
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent.parent))
from updater import read_srcs, write_srcs  # noqa: E402

REPO = "h4ckf0r0day/obscura"

# Nix system -> release archive name. The `-stealth` variants are the ones with
# rendering *and* the stealth transport, matching nixpkgs' buildFeatures.
VARIANTS = {
    "x86_64-linux": "x86_64-linux-stealth",
    "aarch64-linux": "aarch64-linux-stealth",
    "aarch64-darwin": "aarch64-macos-stealth",
}


def latest_version() -> str:
    """Newest upstream tag, by semver order (tags are vX.Y.Z)."""
    # git ls-remote works without auth and without hitting the GitHub API rate
    # limit, which a scheduled job would run into.
    out = subprocess.run(
        ["git", "ls-remote", "--tags", "--refs", f"https://github.com/{REPO}"],
        capture_output=True,
        text=True,
        check=True,
    ).stdout

    versions = []
    for line in out.splitlines():
        tag = line.split("\t")[-1].removeprefix("refs/tags/")
        match = re.fullmatch(r"v(\d+(?:\.\d+)*)", tag)
        if match:
            versions.append(tuple(int(p) for p in match.group(1).split(".")))

    if not versions:
        raise RuntimeError(f"no version tags found in https://github.com/{REPO}")

    return ".".join(str(p) for p in max(versions))


def release_hashes(version: str) -> dict[str, str]:
    """SRI hash per Nix system, taken from the release's SHA256SUMS."""
    url = (
        f"https://github.com/{REPO}/releases/download/v{version}/SHA256SUMS"
    )
    with urllib.request.urlopen(url, timeout=60) as response:  # noqa: S310
        sums = response.read().decode()

    # <hex>  <filename>
    by_name = {
        name: hex_hash
        for hex_hash, name in (line.split() for line in sums.splitlines() if line)
    }

    hashes = {}
    for system, variant in VARIANTS.items():
        name = f"obscura-{variant}.tar.gz"
        if name not in by_name:
            raise RuntimeError(f"{name} is missing from {url}")
        hashes[system] = to_sri(by_name[name])
    return hashes


def to_sri(hex_hash: str) -> str:
    return subprocess.run(
        ["nix", "hash", "convert", "--to", "sri", "--hash-algo", "sha256", hex_hash],
        capture_output=True,
        text=True,
        check=True,
    ).stdout.strip()


def main() -> None:
    pkg_dir = Path(__file__).parent
    version = latest_version()
    print(f"Latest version: {version}")

    current = read_srcs(pkg_dir)
    if current.get("version") == version:
        print("Already up to date")
        return

    hashes = release_hashes(version)
    write_srcs(pkg_dir, {"version": version, "hashes": hashes})
    print(f"Updated to version {version}")
    for system, hash_value in hashes.items():
        print(f"  {system}: {hash_value}")


if __name__ == "__main__":
    main()
