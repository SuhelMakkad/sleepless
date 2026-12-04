import Foundation
import IOKit

/// Reads the system-wide `pmset disablesleep` setting.
public enum SleepSetting {
    /// Whether sleep is currently disabled, or `nil` if it can't be read.
    ///
    /// Reads the live value from the IOPMrootDomain registry entry, which needs no
    /// privileges and no subprocess. Falls back to the saved setting from `pmset -g`
    /// only if the registry key is missing.
    public static func isSleepDisabled() -> Bool? {
        liveValue() ?? pmsetValue()
    }

    /// The live value only, from IORegistry: what the kernel is enforcing right now.
    /// Use this to confirm a change, since `pmset -g` reports the saved setting,
    /// which can lead the live one.
    public static func liveValue() -> Bool? {
        registryValue()
    }

    /// Parses the `SleepDisabled` line out of `pmset -g` output.
    public static func parsePmsetOutput(_ output: String) -> Bool? {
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
