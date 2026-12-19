#!/usr/bin/env python3
"""Compose the registered features into a disposable upstream checkout."""
import argparse
import json
from pathlib import Path
import shutil
import subprocess

HERE = Path(__file__).resolve().parent
DEST = Path("Sources/Coda/Core/Player/AudioSources/CustomSource")

def compose(root, check):
    modules = json.loads((HERE / "modules.json").read_text())
    patches, copies, names = [], {}, set()
    for item in modules:
        name = item["name"]
        if name in names:
            raise ValueError(f"Duplicate module {name}")
        names.add(name)
        patch = (HERE / item["patch"]).resolve(strict=True)
        patch.relative_to(HERE)
        patches.append(str(patch))
        for path in item.get("swift", []):
            src = (HERE / path).resolve(strict=True)
            src.relative_to(HERE)
            target = root / item.get("destination", DEST) / src.name
            target.resolve().relative_to(root)
            if target.exists() or target.is_symlink() or target in copies:
                raise FileExistsError(target)
            copies[target] = src
    if set(copies.values()) != set((HERE / "swift").rglob("*.swift")):
        raise ValueError("Register all Swift files exactly once in modules.json")
    # Validate every patch before changing any source. Never modify the index.
    command = ["git", "apply", "--whitespace=error"]
    subprocess.run(command + ["--check"] + patches, cwd=root, check=True)
    if not check:
        subprocess.run(command + patches, cwd=root, check=True)
        for target, src in copies.items():
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(src, target)
    print("Checked" if check else "Applied", ", ".join(sorted(names)))

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("checkout", type=Path)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    compose(args.checkout.resolve(strict=True), args.check)
