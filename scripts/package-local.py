#!/usr/bin/env python3
"""Build an ARM64 SimpleShot DMG with Xcode Command Line Tools."""

import argparse
import json
import os
import plistlib
import re
import shutil
import subprocess
import tempfile
from pathlib import Path


def build_app(project_root: Path, stage: Path, version: str, build_number: str) -> Path:
    app = stage / "SimpleShot.app"
    contents = app / "Contents"
    executable = contents / "MacOS" / "SimpleShot"
    resources = contents / "Resources"
    english = resources / "en.lproj"
    executable.parent.mkdir(parents=True)
    english.mkdir(parents=True)

    print(f"Building SimpleShot {version} ({build_number}) for macOS ARM64", flush=True)
    sdk = subprocess.check_output(["xcrun", "--sdk", "macosx", "--show-sdk-path"], text=True).strip()
    source_dirs = ("App", "Annotation", "Capture", "OCR", "Settings", "System")
    sources = sorted(
        source for directory in source_dirs for source in (project_root / directory).glob("*.swift")
    )
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "6", "-target", "arm64-apple-macos26.0",
        "-sdk", sdk, "-O", "-whole-module-optimization", "-o", executable, *sources,
    ], check=True)

    # Command Line Tools do not include Xcode's asset and string catalog compilers.
    iconset = stage / "AppIcon.iconset"
    iconset.mkdir()
    icon_assets = project_root / "Resources" / "Assets.xcassets" / "AppIcon.appiconset"
    for png in icon_assets.glob("*.png"):
        shutil.copyfile(png, iconset / png.name)
    subprocess.run(["iconutil", "-c", "icns", iconset, "-o", resources / "AppIcon.icns"], check=True)

    catalog = json.loads((project_root / "Resources" / "Localizable.xcstrings").read_text(encoding="utf-8"))
    translations = {}
    for key, entry in catalog["strings"].items():
        unit = entry.get("localizations", {}).get("en", {}).get("stringUnit", {})
        if "value" in unit:
            translations[key] = unit["value"]
    with (english / "Localizable.strings").open("wb") as file:
        plistlib.dump(translations, file, fmt=plistlib.FMT_BINARY)

    with (contents / "Info.plist").open("wb") as file:
        plistlib.dump({
            "CFBundleDevelopmentRegion": catalog["sourceLanguage"],
            "CFBundleExecutable": "SimpleShot",
            "CFBundleIconFile": "AppIcon",
            "CFBundleIdentifier": "local.personal.simpleshot",
            "CFBundleInfoDictionaryVersion": "6.0",
            "CFBundleName": "SimpleShot",
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": version,
            "CFBundleVersion": build_number,
            "LSMinimumSystemVersion": "26.0",
            "LSUIElement": True,
        }, file)

    subprocess.run(["codesign", "--force", "--sign", "-", app], check=True)
    return app


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("version", help="app version in MAJOR.MINOR.PATCH format")
    parser.add_argument("build_number", help="positive build number")
    args = parser.parse_args()
    if not re.fullmatch(r"(?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*)){2}", args.version):
        parser.error("version must be in MAJOR.MINOR.PATCH format")
    if not re.fullmatch(r"[1-9][0-9]*", args.build_number):
        parser.error("build number must be a positive integer")

    project_root = Path(__file__).resolve().parent.parent
    output = project_root / "dist" / f"v{args.version}-local-build{args.build_number}"
    if output.exists() or output.is_symlink():
        parser.error(f"output directory already exists: {output}. Choose another build number.")

    with tempfile.TemporaryDirectory(prefix="simpleshot-local-") as stage:
        app = build_app(project_root, Path(stage), args.version, args.build_number)
        env = dict(os.environ, SIMPLESHOT_VERSION=args.version, SIMPLESHOT_BUILD_NUMBER=args.build_number)
        subprocess.run([
            "bash", project_root / "scripts" / "package.sh", "--app", app, "--output", output,
        ], check=True, env=env)


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as error:
        raise SystemExit(error.returncode) from None
