#!/usr/bin/env python3
# This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
#
# CatSystemKit 0.1.2 (MIT) has two expressions Xcode 26.6's Swift frontend gives up on:
# "the compiler is unable to type-check this expression in reasonable time"
#
#   EmoteRenderer.swift: static let identityPatch = (0..<16).flatMap { ... }
#   EmoteStage.swift:    stride(...).map { Float(bitPattern: UInt32(...) | ... << 24) }
#
# They are rewritten as plain loops (same values), which the type checker handles instantly.
# Run after `xcodebuild -resolvePackageDependencies`, before the build:
#
#   python3 tools/patch-catsystemkit.py build/SourcePackages/checkouts/CatSystemKit
#
# The script is idempotent: an already patched checkout passes.
import pathlib
import sys

IDENTITY_OLD = ("    static let identityPatch: [Double] = "
                "(0..<16).flatMap { i in [Double(i % 4) / 3, Double(i / 4) / 3] }")
IDENTITY_NEW = """    static let identityPatch: [Double] = {
        var patch: [Double] = []
        patch.reserveCapacity(32)
        for i in 0..<16 {
            let x: Double = Double(i % 4) / 3
            let y: Double = Double(i / 4) / 3
            patch.append(x)
            patch.append(y)
        }
        return patch
    }()"""

LEVELS_OLD = """        stride(from: 0, to: bytes.count - 3, by: 4).map { o in
            Float(bitPattern: UInt32(bytes[o]) | UInt32(bytes[o + 1]) << 8 | UInt32(bytes[o + 2]) << 16 | UInt32(bytes[o + 3]) << 24)
        }"""
LEVELS_NEW = """        var out: [Float] = []
        out.reserveCapacity(max(0, (bytes.count - 3 + 3) / 4))
        var o = 0
        while o + 3 < bytes.count {
            let bits: UInt32 = UInt32(bytes[o]) | UInt32(bytes[o + 1]) << 8
                | UInt32(bytes[o + 2]) << 16 | UInt32(bytes[o + 3]) << 24
            out.append(Float(bitPattern: bits))
            o += 4
        }
        return out"""


def patch(path: pathlib.Path, old: str, new: str, label: str) -> None:
    try:
        path.chmod(0o644)  # SwiftPM leaves its checkouts read-only.
    except OSError:
        pass
    text = path.read_text(encoding="utf-8")
    if new in text:
        print(f"{label}: already patched")
        return
    occurrences = text.count(old)
    if occurrences != 1:
        sys.exit(f"{label}: expected 1 occurrence in {path}, found {occurrences}")
    path.write_text(text.replace(old, new, 1), encoding="utf-8")
    print(f"{label}: patched")


def main() -> None:
    root = pathlib.Path(sys.argv[1] if len(sys.argv) > 1
                        else "build/SourcePackages/checkouts/CatSystemKit")
    sources = root / "Sources" / "CatSystemKit"
    if not sources.is_dir():
        sys.exit(f"{sources}: not found (run xcodebuild -resolvePackageDependencies first)")
    patch(sources / "EmoteRenderer.swift", IDENTITY_OLD, IDENTITY_NEW, "EmoteRenderer.identityPatch")
    patch(sources / "EmoteStage.swift", LEVELS_OLD, LEVELS_NEW, "EmoteStage.levels")


if __name__ == "__main__":
    main()
