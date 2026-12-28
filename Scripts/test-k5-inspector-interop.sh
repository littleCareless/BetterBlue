#!/bin/bash
# Read-only, local comparison against the supplied HKCar SDK. No Android
# activity, service, vehicle reader, account, emulator or network is started.
set -euo pipefail
cd "$(dirname "$0")/.."
sdk="$1"
android="$2"
java="$JAVA_HOME/bin"
sourceDir="$sdk/inspector/src/main/java/com/hkcar/inspector"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
deny='(version 1) (allow default) (deny network-outbound (remote ip "*:*"))'
test -x /usr/bin/sandbox-exec
test -x "$java/javac"
test -f "$android"
unzip -p "$sdk/dist/0.7.0/HKCar-Readonly-0.7.0.aar" classes.jar > "$work/readonly.jar"
classpath="$work:$work/readonly.jar:$android"

# Use package access for synthetic samples, identical to Reader's output type.
cat > "$work/Samples.java" <<'JAVA'
package com.hkcar.readonly;
public final class Samples {
    public static Reading sample(int id, int area, long time, Object value) {
        return read(id, area, time, value, "snapshot");
    }
    public static Reading event(int id, int area, long time, Object value) {
        return read(id, area, time, value, "event");
    }
    private static Reading read(int id, int area, long time, Object value, String source) {
        Property p = Property.all().stream().filter(item -> item.id == id).findFirst().orElseThrow();
        return new Reading(p, area, time, value == null ? Reading.State.DENIED : Reading.State.OK,
                           value, source, "");
    }
}
JAVA
cat > "$work/Export.java" <<'JAVA'
package com.hkcar.inspector;
import static com.hkcar.readonly.Samples.sample;
import static com.hkcar.readonly.Samples.event;
import com.hkcar.readonly.EngineTemperature;
import java.util.List;
import org.json.*;

public final class Export {
    public static void main(String[] args) throws Exception {
        ClimateStages climate = new ClimateStages();
        int temp = 0x25402001, ac = 0x15200505;
        climate.save(0, List.of(sample(temp, 1, 100, 16), sample(temp, 4, 100, 18), sample(ac, 117, 7, false)), 100);
        climate.save(1, List.of(sample(temp, 1, 101, 1), sample(temp, 4, 100, 16), sample(ac, 117, 8, true)), 1200);
        climate.save(2, List.of(sample(temp, 1, 102, 16), sample(temp, 4, 99, 18), sample(ac, 117, 0, null)), 1400);
        climate.disconnected();
        climate.save(1, List.of(sample(temp, 1, 1, 254)), 2400);
        SignalStats stats = new SignalStats();
        stats.record(event(temp, 1, 20, 16), 30);
        stats.record(event(temp, 1, 20, 16), 40);
        stats.record(event(temp, 1, 15, 14), 50, false);
        stats.record(event(temp, 1, 0, 16), 60);
        stats.record(event(temp, 4, 0, null), 70);
        stats.disconnected();
        stats.record(event(temp, 1, 1, 16), 80);
        JSONObject field = new JSONObject().put("targets", 1).put("returnedIds", 1)
            .put("returnedAreas", 1).put("deniedIds", 1).put("climateIds", 1)
            .put("callbackIdsIncludingErrors", 1).put("callbackAppliedIds", 1)
            .put("callbackRejectedOlderIds", 1).put("callbackArrivals", 6)
            .put("callbacksApplied", 5).put("callbacksRejectedOlder", 1);
        TemperatureLog temperatures = new TemperatureLog(0);
        for (int i = 1; i <= 245; i++) {
            long t = i * 1_000_000_000L;
            temperatures.received(new EngineTemperature("COOLANT_PROPERTY", "OK", 15.0 + i / 4.0, t), t);
        }
        temperatures.received(new EngineTemperature("COOLANT_PROPERTY", "OK", 90.0, 246_000_000_000L),
                              255_000_000_000L);
        System.out.println(new JSONObject().put("schema", 2).put("profile", "inspection-070")
            .put("app", "HKCar Inspector 0.7.0").put("catalog", "T3113C-230717").put("stopped", true)
            .put("permissions", new JSONObject()).put("propertyConfigs", new JSONArray()).put("results", new JSONArray())
            .put("signalStats", stats.json()).put("fieldReport", field)
            .put("climateStages", climate.history).put("powertrainTemperatures", temperatures.json()));
    }
}
JAVA
/usr/bin/sandbox-exec -p "$deny" "$java/javac" -J-XX:ActiveProcessorCount=2 -proc:none -encoding UTF-8 \
    -cp "$classpath" -d "$work" "$sourceDir/"{ClimateStages,TemperatureLog,ObdTemperatures,SignalStats}.java \
    "$work/Samples.java" "$work/Export.java"
/usr/bin/sandbox-exec -p "$deny" "$java/java" -XX:ActiveProcessorCount=2 -cp "$classpath" \
    com.hkcar.inspector.Export > "$work/sample.json"

cat > "$work/main.swift" <<'SWIFT'
import Foundation
let report = try K5Inspection(data: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
let stages = report.climateStages
precondition(stages.map(\.compared) == [0, 2, 1, 0])
precondition(stages.map(\.changed) == [0, 2, 0, 0])
precondition(stages[1].observations[0].value == "最低温")
precondition(stages[1].observations[1].value == "时间戳重复")
precondition(stages[1].observations[1].interpretationNote == "原值 16")
precondition(stages[2].observations.map(\.comparison) == [.unchanged, .unavailable, .unavailable])
precondition(stages[2].observations[0].adjustedValueBeforeReturn == "最低温")
precondition(stages[3].baselineID == nil && stages[3].observations[0].comparison == .noReference)
let quality = report.captureQuality
precondition(quality?.timestampAnomalies == 3 && quality?.disconnects == 1 && quality?.droppedEvents == 0)
precondition(quality?.callbackArrivals == 6 && quality?.callbacksApplied == 5 && quality?.callbacksRejectedOlder == 1)
precondition(quality?.targets == 1 && quality?.deniedIDs == 1 && quality?.returnedIDs == 1)
print("PASS Java SignalStats to Swift. Separate areas, dropped, error, invalid time, duplicate and rejected samples.")
let row = report.readings[0]
precondition(row.temperatureSamples.count == 239 && row.temperatureSamples.first?.elapsedMilliseconds == 7000)
precondition(row.temperatureSamples.last?.celsius == 76.25 && row.note.contains("245") && row.note.contains("过期"))
print("PASS Java ClimateStages and TemperatureLog to Swift. Reconnect, duplicate, regressed, denied, stale and evicted samples.")
SWIFT
models=BetterBlueKit/Sources/BetterBlueKit/Models
xcrun swiftc -j 2 -swift-version 6 "$models/"{K5Inspection,K5InspectionCatalog,K5ClimateHistory,K5InspectionQuality}.swift \
    "$work/main.swift" -o "$work/verify"
/usr/bin/sandbox-exec -p "$deny" "$work/verify" "$work/sample.json"
