"""Adapt build metadata in temporary copies only. Never change device code or the minimum iOS version."""
from pathlib import Path
import sys

def adapt(path: Path) -> None:
    if ".build" not in path.resolve().parts:
        raise ValueError("This adapter only operates inside .build")
    if path.name == "Package.swift":
        replacements = [
            ("// swift-tools-version: 6.4", "// swift-tools-version: 6.3"),
            (".iOS(.v27),", '.iOS("27.0"),'),
        ]
    elif path.name == "build-protocol-xcframework.sh":
        replacements = [
            (r"'^Xcode 27(\.|$)'", r"'^Xcode 26[.]6([.]|$)'"),
            ("Device Hub requires Xcode 27", "This compatibility build requires Xcode 26.6"),
        ]
    else:
        raise ValueError("Unexpected build input")
    content = path.read_text()
    for before, after in replacements:
        if content.count(before) != 1:
            raise ValueError(f"{path.name}: pinned build metadata changed")
        content = content.replace(before, after)
    path.write_text(content)

if __name__ == "__main__":
    adapt(Path(sys.argv[1]))
