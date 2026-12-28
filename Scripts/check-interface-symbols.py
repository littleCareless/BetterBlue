"""Check literal SwiftUI symbol arguments against the local SF Symbols index."""
from pathlib import Path
import plistlib
import re


def version(text):
    return tuple(map(int, text.split(".")))


def inspect():
    root = Path(__file__).resolve().parents[1]
    index = Path("/System/Library/CoreServices/CoreGlyphs.bundle/Contents/Resources")
    availability = plistlib.loads((index / "name_availability.plist").read_bytes())
    aliases = plistlib.loads((index / "name_aliases.strings").read_bytes())
    releases = availability["year_to_release"]
    if not any(version(row.get("iOS", "0")) >= (26, 0) for row in releases.values()):
        raise SystemExit("Requires a macOS 26 or newer SF Symbols index.")
    # Only check literals in icon arguments, including both sides of simple
    # conditionals. User-saved icons and arbitrary expressions are not evaluated.
    argument = re.compile(r"\b(?:\w*[Ii]con(?:Name)?|\w*[Ss]ymbol|systemImage|systemName)\s*[:=]\s*([^,\n]+)")
    folders = {
        "BetterBlue": ("iOS", (26, 0)),
        "Widget": ("iOS", (26, 0)),
        "BetterBlueWatch Watch App": ("watchOS", (26, 0)),
        "WatchWidget": ("watchOS", (26, 1)),
        "BetterBlueKit/Sources/BetterBlueKit/Models": ("iOS", (26, 0)),
    }
    issues = []
    names = set()
    hits = 0
    for folder, (platform, deployment) in folders.items():
        for file in sorted((root / folder).rglob("*.swift")):
            for line, code in enumerate(file.read_text().splitlines(), 1):
                if code.lstrip().startswith("//"):
                    continue
                for match in argument.finditer(code):
                    for name in re.findall(r'"([a-z][a-z0-9.]+)"', match[1]):
                        names.add(name)
                        hits += 1
                        introduced = availability["symbols"].get(aliases.get(name, name))
                        minimum = releases.get(introduced, {}).get(platform)
                        if not minimum or version(minimum) > deployment:
                            issues.append(f"{file.relative_to(root)}:{line} {name} ({platform} {minimum or 'unknown'})")
    if issues:
        raise SystemExit("\n".join(issues))
    if not names:
        raise SystemExit("No SF Symbol literals found.")
    print(f"PASS {len(names)} literal system symbols across {hits} occurrences in app, widgets, Watch and models.")


if __name__ == "__main__":
    inspect()
