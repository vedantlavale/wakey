import Foundation

struct WakeJournal: Codable {
    var owned = false
}

enum WakeSafety {
    // Same safety stops as Orchestrator's wake helper: never hold lid sleep
    // disabled on a critically hot Mac or on low/unknown battery.
    static func stopReason(thermalCritical: Bool, onBattery: Bool?, percent: Int?) -> String? {
        if thermalCritical { return "critical_heat" }
        guard let onBattery else { return "battery_unknown" }
        if onBattery {
            guard let percent else { return "battery_unknown" }
            if percent < 10 { return "low_battery" }
        }
        return nil
    }
}

enum WakeSupport {
    // Capability range from Orchestrator, not a claim of hardware coverage.
    static func supportsOS(majorVersion: Int) -> Bool {
        (13...27).contains(majorVersion)
    }
}

// Display sleep is a transition action: darken the built-in panel once when
// the lid closes undocked, not on every tick.
struct WakeDisplayPolicy {
    private var previouslyClosedUndocked = false

    mutating func needsSleep(closedUndocked: Bool) -> Bool {
        let needed = closedUndocked && !previouslyClosedUndocked
        previouslyClosedUndocked = closedUndocked
        return needed
    }

    mutating func reset() {
        previouslyClosedUndocked = false
    }
}
