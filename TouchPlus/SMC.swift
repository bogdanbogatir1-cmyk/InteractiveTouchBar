import Foundation
import IOKit

/// Minimal read-only access to the Intel Mac System Management Controller (temperatures, fans).
final class SMC {
    private struct Version { var major: UInt8 = 0, minor: UInt8 = 0, build: UInt8 = 0, reserved: UInt8 = 0, release: UInt16 = 0 }
    private struct PLimit { var version: UInt16 = 0, length: UInt16 = 0, cpu: UInt32 = 0, gpu: UInt32 = 0, mem: UInt32 = 0 }
    private struct KeyInfo { var dataSize: UInt32 = 0, dataType: UInt32 = 0, dataAttributes: UInt8 = 0 }
    private struct Param {
        var key: UInt32 = 0
        var vers = Version()
        var pLimit = PLimit()
        var keyInfo = KeyInfo()
        var padding: UInt16 = 0
        var result: UInt8 = 0
        var status: UInt8 = 0
        var data8: UInt8 = 0
        var data32: UInt32 = 0
        var bytes: (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                    UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                    UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                    UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8) =
            (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
    }

    static let shared = SMC()
    private var conn: io_connect_t = 0

    private init?() {
        guard MemoryLayout<Param>.stride == 80 else { return nil }   // must match the kernel's struct
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, 0, &conn) == kIOReturnSuccess else { return nil }
    }

    private static func fourCC(_ s: String) -> UInt32 { s.utf8.reduce(0) { $0 << 8 | UInt32($1) } }

    private func call(_ input: inout Param) -> Param? {
        var output = Param()
        var size = MemoryLayout<Param>.stride
        let kr = IOConnectCallStructMethod(conn, 2, &input, MemoryLayout<Param>.stride, &output, &size)
        return kr == kIOReturnSuccess && output.result == 0 ? output : nil
    }

    /// Returns the key's value as a Double, or nil if the key doesn't exist / has an unknown type.
    func read(_ key: String) -> Double? {
        var input = Param()
        input.key = Self.fourCC(key)
        input.data8 = 9                                   // kSMCGetKeyInfo
        guard let info = call(&input)?.keyInfo, info.dataSize > 0 else { return nil }
        input.keyInfo.dataSize = info.dataSize
        input.data8 = 5                                   // kSMCReadKey
        guard let out = call(&input) else { return nil }
        let b = withUnsafeBytes(of: out.bytes) { Array($0.prefix(Int(info.dataSize))) }
        switch info.dataType {
        case Self.fourCC("sp78"):
            return Double(Int16(bitPattern: UInt16(b[0]) << 8 | UInt16(b[1]))) / 256
        case Self.fourCC("fpe2"):
            return Double(UInt16(b[0]) << 8 | UInt16(b[1])) / 4
        case Self.fourCC("flt "):
            return Double(b.withUnsafeBytes { $0.load(as: Float.self) })
        case Self.fourCC("ui8 "):
            return Double(b[0])
        case Self.fourCC("ui16"):
            return Double(UInt16(b[0]) << 8 | UInt16(b[1]))
        default:
            return nil
        }
    }

    /// CPU temperature in °C (first sensor that answers with a sane value).
    func cpuTemp() -> Double? {
        for k in ["TCXC", "TC0F", "TC0E", "TC0D", "TC0P"] {   // die (PECI) first, proximity last
            if let v = read(k), v > 5, v < 125 { return v }
        }
        return nil
    }

    /// Speed of the fastest fan in RPM (this MacBook has two).
    func fanRPM() -> Double? {
        let speeds = ["F0Ac", "F1Ac"].compactMap { read($0) }.filter { $0 >= 0 && $0 < 10_000 }
        return speeds.max()
    }
}
