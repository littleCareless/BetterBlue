"""Compare the Swift import allowlist with a local T3113C Inspector source checkout, offline."""
import argparse
import csv
import io
import json
from pathlib import Path
import re
import zipfile


def check(condition, message):
    if not condition:
        raise SystemExit("FAIL " + message)


def inspector_properties(sdk):
    source = sdk / "sdk-readonly/src/main/java/com/hkcar/readonly"
    catalog = (source / "Catalog.java").read_text(encoding="utf-8")
    properties = (source / "Property.java").read_text(encoding="utf-8")
    boot = re.search(r"\bBOOT_REASON\s*=\s*(0x[\da-fA-F]+)\s*;", properties)
    check(boot, "Missing Inspector boot reason definition")
    declarations = (catalog + "\n" + properties).replace("(BOOT_REASON,", "(" + boot[1] + ",")
    rows = re.findall(
        r'new Property\((0x[\da-fA-F]+),\s*"[^"]+",\s*"[^"]+",\s*"([^"]+)",\s*Mode\.([A-Z]+)\)',
        declarations,
    )
    keys = {int(address, 16) for address, _, _ in rows}
    check(len(rows) == len(keys) == 141, "Unexpected, missing or duplicated Inspector properties")
    check(sum(mode == "METADATA" for _, _, mode in rows) == 15, "Review metadata exclusions")
    return {
        int(address, 16): (kind, mode == "LIVE")
        for address, kind, mode in rows
        if mode != "METADATA" and int(address, 16) != 0x11600204  # redacted odometer
    }


def swift_properties():
    root = Path(__file__).resolve().parents[1]
    swift = root / "BetterBlueKit/Sources/BetterBlueKit/Models/K5InspectionCatalog.swift"
    rows = re.findall(
        r'(0x[\da-fA-F]+):\s*\.init\("[^"]+", \.\w+(?:, \.(int|flag|float))?(, live: true)?'
        r'(?:, evidence: \.(documented|derived|unverified))?\)',
        swift.read_text(encoding="utf-8"),
    )
    kinds = {"int": "INT32", "flag": "BOOLEAN", "float": "FLOAT"}
    table = {int(address, 16): (kinds[kind or "int"], bool(live)) for address, kind, live, _ in rows}
    check(len(table) == len(rows), "Duplicated Swift property ID")
    evidence = {int(address, 16): level or "documented" for address, _, _, level in rows}
    return table, evidence


def check_evidence(matrix, evidence):
    # The matrix can list a property on more than one channel. Conflicting
    # evidence needs manual review before the catalog adopts a label.
    grades = {"CONFIRMED": "documented", "DERIVED": "derived", "UNKNOWN": "unverified"}
    seen = {key: set() for key in evidence}
    with matrix.open(encoding="utf-8-sig", newline="") as file:
        for row in csv.DictReader(file):
            for address in re.findall(r"\b0x[\da-f]{8}\b", row["property_id/interface"].lower()):
                key = int(address, 16)
                if key not in evidence:
                    continue
                check(row["direction"] in {"rx", "READ", "none"}, f"Review direction of {address}")
                seen[key].add(grades.get(row["evidence_level"].partition("(")[0]))
    for key, value in evidence.items():
        check(seen[key] == {value}, f"Review matrix classification of 0x{key:08X} as {value}")
    print("PASS static matrix classifications:", ", ".join(
        f"{list(evidence.values()).count(value)} {value}" for value in grades.values()))


def check_battery_definitions(sdk):
    baseline = sdk.parent / "协议基线230717/protocol.json"
    semantics = sdk.parent / "盲区审计/深度补盲_七期/02信号语义/318条信号语义.csv"
    if not baseline.is_file() or not semantics.is_file():
        print("SKIP battery definition cross-check: both local reference tables are required.")
        return
    protocol = json.loads(baseline.read_text(encoding="utf-8-sig"))
    check((protocol["product"], protocol["branch"], protocol["release"], protocol["evidence"])
          == ("dl3n_t3113c", "DL3C", "230717", "static") and protocol["vehicleVerified"] is False,
          "Review the source, release and verification level of the signal table")
    table = protocol["signalTable"]
    with semantics.open(encoding="utf-8-sig", newline="") as file:
        meanings = list(csv.DictReader(file))
    check(len(table) == 781 and len(meanings) == 318, "Review changed signal table sizes")
    root = Path(__file__).resolve().parents[1]
    swift = (root / "BetterBlueKit/Sources/BetterBlueKit/Models/K5InspectionCatalog.swift").read_text(encoding="utf-8")
    entries = re.findall(r'\bsignal\("(\w+)",\s*(\d+),', swift)
    check(len(entries) == len(dict(entries)) == 20, "Review the battery definition list")
    for name, bits in entries:
        key = "CAN_RX_SIGNAL_" + name
        rows = [row for row in table if row["信号"] == key]
        definitions = [row for row in meanings if row["信号名"] == key]
        check(len(rows) == len(definitions) == 1, "Missing or ambiguous signal " + key)
        row, definition = rows[0], definitions[0]
        check(row["方向"] == "Rx" and row["类别"] == "信号" and row["属性"] == "" and row["属性名"] == "空映射",
              "Review property mapping of " + key)
        check(row["帧名"] == definition["帧名"] and row["文件偏移"] == definition["VHAL文件偏移"]
              and definition["位长"] == bits and definition["本车直接属性"] == "空",
              "Review frame or bit width of " + key)
    print("PASS 20 reference-only battery signals, bit widths and empty property mappings in 781/318 local rows.")


def check_temperature_history(sdk):
    inspector = sdk / "inspector/src/main/java/com/hkcar/inspector/TemperatureLog.java"
    swift = Path(__file__).resolve().parents[1] / "BetterBlueKit/Sources/BetterBlueKit/Models/K5Inspection.swift"
    java = inspector.read_text(encoding="utf-8")
    parser = swift.read_text(encoding="utf-8")
    source = java.partition("static String source(")[2].partition("static String reason(")[0]
    channels = parser.partition("static func temperatures(")[2].partition("guard let latest")[0]
    expected = re.findall(r'case\s+"([A-Z0-9_]+)"\s*:', source)
    actual = re.findall(r'\("([A-Z0-9_]+)",\s*"[^"]+"\)', channels)
    check(len(expected) == len(set(expected)) == 12 and sorted(expected) == sorted(actual),
          "Review Inspector temperature channels")
    limit = re.search(r"\bLIMIT\s*=\s*(\d+);", java)
    temperature_parser = parser.partition("static func temperatures(")[2].partition("static let desktop")[0]
    bound = re.search(r"\blet limit\s*=\s*(\d+)\b", temperature_parser)
    check(limit and bound and limit[1] == bound[1] == "240" and
          re.search(r"\bhistory\.count\s*<=\s*limit\b", temperature_parser),
          "Review temperature history size")
    print("PASS 12 Inspector temperature sources and 240-record history limit.")


def check_climate_history(sdk):
    probe = (sdk / "sdk-readonly/src/main/java/com/hkcar/readonly/Probe.java").read_text(encoding="utf-8")
    collector = (sdk / "inspector/src/main/java/com/hkcar/inspector/ClimateStages.java").read_text(encoding="utf-8")
    swift = Path(__file__).resolve().parents[1] / "BetterBlueKit/Sources/BetterBlueKit/Models/K5ClimateHistory.swift"
    parser = swift.read_text(encoding="utf-8")
    channels = probe.partition("int[][] CLIMATE = {")[2].partition("};")[0]
    expected = [(int(key, 16), int(area)) for key, area in re.findall(r"\{(0x[\dA-Fa-f]+),\s*(\d+)\}", channels)]
    rows = re.findall(r"(0x[\dA-Fa-f]+):\s*\[([\d, ]+)\]", parser.partition("let climateChannels:")[2].partition("private struct")[0])
    actual = [(int(key, 16), int(area)) for key, areas in rows for area in areas.split(",")]
    check(len(expected) == len(set(expected)) == 11 and sorted(expected) == sorted(actual),
          "Review Inspector climate property and area pairs")
    check("history.length() >= 24" in collector and "frames.count <= 24" in parser,
          "Review the climate history size")
    for stage in ("基线", "调整后", "恢复后"):
        check(f'"{stage}"' in collector and f'"{stage}"' in parser, "Review climate stage names")
    print("PASS 11 Inspector climate zones, three stages and 24-capture limit.")
    for version in ("0.4.0", "0.5.0", "0.6.0", "0.7.0"):
        export = sdk / f"dist/{version}/K5-Inspector-{version}.zip"
        if export.exists():
            with zipfile.ZipFile(export) as archive:
                with archive.open("判读/rules.csv") as data:
                    reader = csv.DictReader(io.TextIOWrapper(data, encoding="utf-8-sig"))
                    pairs = [(int(row["ID"], 16), int(row["区域"])) for row in reader]
            check(sorted(expected) == sorted(pairs), "Review climate rules for " + version)
            print("PASS packaged climate rules", version)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("sdk", type=Path, help="Local HKCarSDK source folder")
    sdk = parser.parse_args().sdk
    expected = inspector_properties(sdk)
    actual, evidence = swift_properties()
    for key in sorted(set(expected) | set(actual)):
        check(actual.get(key) == expected.get(key),
              f"0x{key:08X} expected {expected.get(key)}, found {actual.get(key)}")
    check(len(expected) == 125, "Unexpected Inspector allowlist size")
    print("PASS 125 Inspector property IDs, types and LIVE flags. Excluded 15 metadata IDs and odometer.")
    matrix = sdk.parent / "第二轮SDK20261227/capability_matrix.csv"
    if matrix.is_file():
        check_evidence(matrix, evidence)
    check_battery_definitions(sdk)
    check_temperature_history(sdk)
    check_climate_history(sdk)
