import Foundation
import IOKit

/// Minimal reader for the System Management Controller, where Apple Silicon
/// Macs keep their temperature sensors and fan speeds. No public API exposes
/// these; the AppleSMC user client is the same route Stats and iStat take.
/// Read-only — nothing here writes a key.
final class SMC {
    /// The kernel's SMCParamStruct, byte for byte (80 bytes). Swift places a
    /// field after the previous one's *size*, not its stride, so KeyInfo's
    /// tail padding is spelled out or `result` lands three bytes early.
    private struct KeyData {
        struct Vers {
            var major: UInt8 = 0, minor: UInt8 = 0, build: UInt8 = 0, reserved: UInt8 = 0
            var release: UInt16 = 0
        }
        struct PLimit {
            var version: UInt16 = 0, length: UInt16 = 0
            var cpu: UInt32 = 0, gpu: UInt32 = 0, mem: UInt32 = 0
        }
        struct KeyInfo {
            var dataSize: UInt32 = 0, dataType: UInt32 = 0
            var dataAttributes: UInt8 = 0
            var pad: (UInt8, UInt8, UInt8) = (0, 0, 0)
        }
        var key: UInt32 = 0
        var vers = Vers()
        var pLimit = PLimit()
        var keyInfo = KeyInfo()
        var result: UInt8 = 0, status: UInt8 = 0, data8: UInt8 = 0
        var data32: UInt32 = 0
        var bytes: (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                    UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                    UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                    UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8) =
            (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
             0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
    }

    // AppleSMC's struct-method selector and its sub-commands (in data8).
    private static let selector: UInt32 = 2
    private static let cmdRead: UInt8 = 5
    private static let cmdKeyAtIndex: UInt8 = 8
    private static let cmdKeyInfo: UInt8 = 9

    private var conn: io_connect_t = 0

    init?() {
        assert(MemoryLayout<KeyData>.stride == 80)
        let service = IOServiceGetMatchingService(kIOMainPortDefault,
                                                  IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, 0, &conn) == kIOReturnSuccess else {
            return nil
        }
    }

    deinit { IOServiceClose(conn) }

    /// Every key the SMC knows. Thousands of round trips — call once.
    func allKeys() -> [String] {
        guard let (_, b) = read("#KEY") else { return [] }
        let count = b.reduce(0) { $0 << 8 | Int($1) }
        var keys: [String] = []
        keys.reserveCapacity(count)
        for i in 0..<count {
            var d = KeyData()
            d.data8 = Self.cmdKeyAtIndex
            d.data32 = UInt32(i)
            guard call(&d) else { continue }
            keys.append(Self.string(d.key))
        }
        return keys
    }

    func float(_ key: String) -> Float? {
        guard let (type, b) = read(key), type == "flt ", b.count == 4 else { return nil }
        return b.withUnsafeBytes { $0.loadUnaligned(as: Float.self) }
    }

    func uint8(_ key: String) -> UInt8? {
        guard let (type, b) = read(key), type == "ui8 ", b.count == 1 else { return nil }
        return b[0]
    }

    // MARK: private

    private func read(_ key: String) -> (type: String, bytes: [UInt8])? {
        let code = Self.fourCC(key)
        var info = KeyData()
        info.key = code
        info.data8 = Self.cmdKeyInfo
        guard call(&info) else { return nil }
        let size = Int(info.keyInfo.dataSize)
        guard size > 0, size <= 32 else { return nil }

        var d = KeyData()
        d.key = code
        d.keyInfo.dataSize = info.keyInfo.dataSize
        d.data8 = Self.cmdRead
        guard call(&d) else { return nil }
        let bytes = withUnsafeBytes(of: d.bytes) { Array($0.prefix(size)) }
        return (Self.string(info.keyInfo.dataType), bytes)
    }

    private func call(_ d: inout KeyData) -> Bool {
        var out = KeyData()
        var outSize = MemoryLayout<KeyData>.stride
        let r = IOConnectCallStructMethod(conn, Self.selector,
                                          &d, MemoryLayout<KeyData>.stride,
                                          &out, &outSize)
        d = out
        return r == kIOReturnSuccess && out.result == 0
    }

    private static func fourCC(_ s: String) -> UInt32 {
        s.utf8.prefix(4).reduce(0) { $0 << 8 | UInt32($1) }
    }

    private static func string(_ v: UInt32) -> String {
        let b = [24, 16, 8, 0].map { UInt8((v >> UInt32($0)) & 0xff) }
        return String(decoding: b, as: UTF8.self)
    }
}
