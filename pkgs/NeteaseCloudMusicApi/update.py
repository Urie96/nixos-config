#!/usr/bin/env python3
"""Update NeteaseCloudMusicApi from npm registry."""

import json
import re
import subprocess
import sys
import urllib.request
from pathlib import Path


def latest_version() -> str:
    url = "https://registry.npmjs.org/NeteaseCloudMusicApi/latest"
    with urllib.request.urlopen(url, timeout=30) as response:  # noqa: S310
        return json.load(response)["version"]


def current_version(pkg_dir: Path) -> str | None:
    nix_file = pkg_dir / "default.nix"
    match = re.search(
        r'^\s*version\s*=\s*"([^"]+)"\s*;', nix_file.read_text(), re.MULTILINE
    )
    return match.group(1) if match else None


def main() -> None:
    pkg_dir = Path(__file__).parent
    flake_root = pkg_dir.parent.parent

    # Bail out before running nix-update / npm / rebuilding npmDeps when the
    # package is already at the version npm serves. Steps 2 and 3 are expensive
    # (lockfile resolution + nix-build of npmDeps) and only depend on the src.
    latest = latest_version()
    current = current_version(pkg_dir)
    if latest == current:
        print(f"Already up to date ({current})")
        return

    # Step 1: Update source (version + src hash) using nix-update
    print("Step 1: Updating source version and hash...")
    result = subprocess.run(
        [
            "nix-update",
            "--flake",
            "NeteaseCloudMusicApi",
            "--src-only",
        ],
        cwd=flake_root,
        capture_output=True,
        text=True,
    )
    if result.returncode != 0:
        print(f"Error: {result.stderr}")
        sys.exit(1)
    if result.stdout:
        print(result.stdout.strip())

    # Step 2: Get src path and copy package.json
    print("\nStep 2: Generating package-lock.json...")

    result = subprocess.run(
        [
            "nix",
            "build",
            "--no-link",
            "--print-out-paths",
            ".#NeteaseCloudMusicApi.src",
        ],
        cwd=flake_root,
        capture_output=True,
        text=True,
    )
    if result.returncode != 0:
        print(f"Error: {result.stderr.strip()}")
        sys.exit(1)
    src_path = Path(result.stdout.strip())

    # Copy and clean package.json (remove scripts to skip postinstall)
    pkg_json = json.loads((src_path / "package.json").read_text())
    del pkg_json["scripts"]
    (pkg_dir / "package.json").write_text(json.dumps(pkg_json, indent=2) + "\n")

    # Generate package-lock.json
    subprocess.run(
        ["npm", "install", "--package-lock-only", "--no-audit", "--no-fund"],
        cwd=pkg_dir,
        check=True,
    )

    # Cleanup package.json
    (pkg_dir / "package.json").unlink()

    # Step 3: Update npmDepsHash using nix-update
    print("\nStep 3: Updating npmDepsHash...")
    # --no-src: keep the src hash from step 1
    # --version=skip: force nix-update to recompute dependency hashes even
    #   though the version is already up to date (otherwise it skips them)
    # Attribute without a system prefix resolves to the current system.
    result = subprocess.run(
        [
            "nix-update",
            "--flake",
            "NeteaseCloudMusicApi",
            "--no-src",
            "--version=skip",
        ],
        cwd=flake_root,
        capture_output=True,
        text=True,
    )
    if result.returncode != 0:
        print(f"Error: {result.stderr}")
        sys.exit(1)
    if result.stdout:
        print(result.stdout.strip())

    print("\nDone!")


if __name__ == "__main__":
    main()
