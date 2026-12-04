import Foundation
import IOKit

/// Reads the system-wide `pmset disablesleep` setting.
public enum SleepSetting {
    /// Whether sleep is disabled right now, or `nil` if it can't be read.
    ///
    /// Reads the live value from the IOPMrootDomain registry entry: what the kernel
    /// enforces, with no privileges and no subprocess. `pmset -g` reports the saved
    /// setting instead, which powerd applies a moment later, so it's never used to
    /// decide what to show or whether it's safe to quit.
    public static func liveValue() -> Bool? {
        registryValue()
    }

    /// Parses the `SleepDisabled` line out of `pmset -g` output.
    static func parsePmsetOutput(_ output: String) -> Bool? {
        for line in output.split(whereSeparator: \.isNewline) {
            let fields = line.split(whereSeparator: \.isWhitespace)

            guard fields.count >= 2, fields[0] == "SleepDisabled" else {
                continue
            }

            return fields[1] == "1"
        }

        return nil
    }

    static func registryValue() -> Bool? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))

        guard service != IO_OBJECT_NULL else {
            return nil
        }

        defer { IOObjectRelease(service) }

        let property = IORegistryEntryCreateCFProperty(service, "SleepDisabled" as CFString, kCFAllocatorDefault, 0)

        guard let value = property?.takeRetainedValue() else {
            return nil
        }

        return (value as? NSNumber)?.boolValue
    }

    /// The saved setting from `pmset -g`. Only used by tests to cross-check IORegistry.
    static func pmsetValue() -> Bool? {
        let process = Process()
        let pipe = Pipe()

        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["-g"]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return nil
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        return parsePmsetOutput(String(decoding: data, as: UTF8.self))
    }
}
