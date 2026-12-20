"""Verify the bundled arm64 Unity binaries' load commands before signing the app."""

from pathlib import Path
import plistlib
import subprocess
import sys


DEPENDENCY_COMMANDS = {
    "LC_LOAD_DYLIB",
    "LC_LOAD_WEAK_DYLIB",
    "LC_REEXPORT_DYLIB",
    "LC_LOAD_UPWARD_DYLIB",
    "LC_LAZY_LOAD_DYLIB",
}


def load_commands(binary):
    result = subprocess.run(
        ["/usr/bin/otool", "-arch", "arm64", "-l", str(binary)],
        check=True, capture_output=True, text=True,
    )
    commands = result.stdout.split("\nLoad command ")[1:]
    if not commands:
        raise ValueError(f"No arm64 Mach-O load commands found in {binary}")

    dependencies, rpaths = [], []
    for command in commands:
        fields = {}
        for line in command.splitlines():
            key, _, value = line.strip().partition(" ")
            fields[key] = value.strip()
        kind = fields.get("cmd")
        if kind == "LC_RPATH":
            rpaths.append(fields["path"].rsplit(" (offset ", 1)[0])
        elif kind in DEPENDENCY_COMMANDS:
            dependencies.append(fields["name"].rsplit(" (offset ", 1)[0])
    return dependencies, rpaths


def verify(app):
    app = app.resolve()
    with (app / "Info.plist").open("rb") as stream:
        executable = app / plistlib.load(stream)["CFBundleExecutable"]
    unity = app / "Frameworks/UnityFramework.framework/UnityFramework"

    def expand(path, loader):
        prefix, _, remainder = path.partition("/")
        if prefix == "@executable_path":
            return executable.parent / remainder
        if prefix == "@loader_path":
            return loader.parent / remainder
        return Path(path)

    def bundled(path):
        return path.resolve().is_relative_to(app)

    visited = set()

    def walk(binary, inherited_rpaths):
        binary = binary.resolve()
        if binary in visited:
            return
        visited.add(binary)
        dependencies, paths = load_commands(binary)
        rpaths = [expand(path, binary) for path in paths] + inherited_rpaths
        for name in dependencies:
            if name.startswith(("/System/Library/", "/usr/lib/")):
                continue
            if name.startswith("@rpath/"):
                suffix = name.removeprefix("@rpath/")
                candidates = [base / suffix for base in rpaths]
            else:
                candidates = [expand(name, binary)]
            library = next((path for path in candidates if bundled(path) and path.is_file()), None)
            if library is None:
                raise ValueError(f"Missing bundled dependency {name} required by {binary.relative_to(app)}")
            walk(library, rpaths)

    _, host_rpaths = load_commands(executable)
    walk(unity, [expand(path, executable) for path in host_rpaths])
    print(f"Verified arm64 Unity dependency graph ({len(visited)} bundled binaries).")


if __name__ == "__main__":
    try:
        verify(Path(sys.argv[1]))
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as error:
        if isinstance(error, subprocess.CalledProcessError) and error.stderr:
            print(error.stderr.strip(), file=sys.stderr)
        sys.exit(f"error: Unity dependency verification failed: {error}")
