import XCTest
@testable import PlayerCore

/// Все случаи из docs/gesture-cases.json. Файл не менять: это главный источник поведения жестов.
final class GestureCasesTests: XCTestCase {
    static let expectedHash = "0cd76dc7a2e58bdf5ea908b6eeb3132fbbf10991107bb0cfc618417d6881b2ae"

    enum Value: Decodable, Equatable, CustomStringConvertible {
        case bool(Bool), number(Double), string(String), array([Value]), object([String: Value])

        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let v = try? c.decode(Bool.self) { self = .bool(v) }
            else if let v = try? c.decode(Double.self) { self = .number(v) }
            else if let v = try? c.decode(String.self) { self = .string(v) }
            else if let v = try? c.decode([Value].self) { self = .array(v) }
            else { self = .object(try c.decode([String: Value].self)) }
        }

        var number: Double? { if case .number(let v) = self { return v } else { return nil } }
        var string: String? { if case .string(let v) = self { return v } else { return nil } }
        var bool: Bool? { if case .bool(let v) = self { return v } else { return nil } }

        var description: String {
            switch self {
            case .bool(let v): return "\(v)"
            case .number(let v): return "\(v)"
            case .string(let v): return v
            case .array(let v): return "\(v)"
            case .object(let v):
                return "{" + v.keys.sorted().map { "\($0): \(v[$0]!)" }.joined(separator: ", ") + "}"
            }
        }
    }

    struct Size: Decodable { var w: Double; var h: Double }

    struct Case: Decodable {
        var name: String
        var size: Size
        var events: [[Value]]
        var expect: [Value]
        var config: [String: Value]?
        var duration: Double?
        var canHold: Bool?
        var locked: Bool?
    }

    struct File: Decodable {
        var defaults: [String: Value]
        var cases: [Case]
    }

    private func rawFile() throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "gesture-cases", withExtension: "json", subdirectory: "Resources"))
        return try Data(contentsOf: url)
    }

    private func loadFile() throws -> File {
        try JSONDecoder().decode(File.self, from: rawFile())
    }

    private func apply(_ values: [String: Value], to config: inout GestureConfig) {
        for (key, value) in values {
            let n = value.number ?? .nan
            switch key {
            case "step": config.step = Int(n)
            case "slop": config.slop = n
            case "axisRatio": config.axisRatio = n
            case "axisGiveUp": config.axisGiveUp = n
            case "doubleTapMs": config.doubleTapMs = n
            case "tapMaxMs": config.tapMaxMs = n
            case "seriesMs": config.seriesMs = n
            case "holdMs": config.holdMs = n
            case "holdSpeed": config.holdSpeed = n
            case "speeds":
                if case .array(let list) = value { config.speeds = list.compactMap(\.number) }
            case "holdStepDp": config.holdStepDp = n
            case "scrubSec": config.scrubSec = n
            case "levelSpan": config.levelSpan = n
            case "pinchSlop": config.pinchSlop = n
            case "twoTapMs": config.twoTapMs = n
            case "edge":
                if case .object(let e) = value {
                    config.edge = EdgeInsetsValue(left: e["left"]?.number ?? 0, right: e["right"]?.number ?? 0,
                                                  top: e["top"]?.number ?? 0, bottom: e["bottom"]?.number ?? 0)
                }
            case "cancelTop": config.cancelTop = n
            default: XCTFail("Неизвестный параметр \(key)")
            }
        }
    }

    private func encode(_ command: GestureCommand) -> Value {
        func object(_ type: String, _ rest: [String: Value] = [:]) -> Value {
            var out = rest
            out["type"] = .string(type)
            return .object(out)
        }
        switch command {
        case .toggleControls: return object("toggleControls")
        case .lockedTap: return object("lockedTap")
        case .seekBy(let side, let step, let total):
            return object("seekBy", ["side": .string(side.rawValue), "step": .number(Double(step)), "total": .number(Double(total))])
        case .seekSeriesEnd(let total): return object("seekSeriesEnd", ["total": .number(Double(total))])
        case .scrubStart: return object("scrubStart")
        case .scrubMove(let delta, let cancel): return object("scrubMove", ["delta": .number(delta), "cancel": .bool(cancel)])
        case .scrubEnd(let delta): return object("scrubEnd", ["delta": .number(delta)])
        case .scrubCancel: return object("scrubCancel")
        case .levelStart(let k): return object("levelStart", ["which": .string(k.rawValue)])
        case .levelMove(let k, let delta): return object("levelMove", ["which": .string(k.rawValue), "delta": .number(delta)])
        case .levelEnd(let k): return object("levelEnd", ["which": .string(k.rawValue)])
        case .levelCancel(let k): return object("levelCancel", ["which": .string(k.rawValue)])
        case .holdStart(let s): return object("holdStart", ["speed": .number(s)])
        case .holdSpeed(let s): return object("holdSpeed", ["speed": .number(s)])
        case .holdEnd: return object("holdEnd")
        case .pinchStart: return object("pinchStart")
        case .pinchMove(let scale, let dx, let dy):
            return object("pinchMove", ["scale": .number(scale), "dx": .number(dx), "dy": .number(dy)])
        case .pinchEnd: return object("pinchEnd")
        case .twoFingerTap: return object("twoFingerTap")
        }
    }

    private func run(_ testCase: Case, defaults: [String: Value]) throws -> [Value] {
        var config = GestureConfig()
        apply(defaults, to: &config)
        apply(testCase.config ?? [:], to: &config)
        var engine = GestureEngine(width: testCase.size.w, height: testCase.size.h, config: config)
        if let d = testCase.duration { engine.duration = d }
        if let h = testCase.canHold { engine.canHold = h }
        if let l = testCase.locked { engine.locked = l }

        var out: [GestureCommand] = []
        for event in testCase.events {
            let type = try XCTUnwrap(event.first?.string)
            let time = try XCTUnwrap(event[1].number)
            switch type {
            case "tick": out += engine.tick(time)
            case "cancel": out += engine.feed(TouchInput(phase: .cancel, time: time))
            default:
                let phase: TouchPhase = type == "down" ? .down : type == "move" ? .move : .up
                XCTAssertTrue(["down", "move", "up"].contains(type), "Неизвестное событие \(type)")
                out += engine.feed(TouchInput(phase: phase, time: time, id: Int(try XCTUnwrap(event[4].number)),
                                              x: try XCTUnwrap(event[2].number), y: try XCTUnwrap(event[3].number)))
            }
        }
        return out.map(encode)
    }

    func testFileIsUnmodified() throws {
        XCTAssertEqual(SHA256.hex(try rawFile()), Self.expectedHash)
    }

    func testBuiltInDefaultsMatchFile() throws {
        var fromFile = GestureConfig()
        apply(try loadFile().defaults, to: &fromFile)
        XCTAssertEqual(fromFile, GestureConfig())
    }

    func testAllCases() throws {
        let file = try loadFile()
        var ran = 0
        for testCase in file.cases {
            let got = try run(testCase, defaults: file.defaults)
            XCTAssertEqual(got, testCase.expect, testCase.name)
            ran += 1
        }
        XCTAssertEqual(ran, 42)
    }
}

/// Маленькая SHA-256, чтобы не тянуть зависимости: CryptoKit нет на Linux.
enum SHA256 {
    static func hex(_ data: Data) -> String {
        let k: [UInt32] = [
            0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
            0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
            0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
            0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
            0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
            0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
            0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
            0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
        ]
        var h: [UInt32] = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19]
        var bytes = [UInt8](data)
        let bits = UInt64(bytes.count) * 8
        bytes.append(0x80)
        while bytes.count % 64 != 56 { bytes.append(0) }
        for i in stride(from: 56, through: 0, by: -8) { bytes.append(UInt8((bits >> UInt64(i)) & 0xff)) }

        func rot(_ x: UInt32, _ n: UInt32) -> UInt32 { (x >> n) | (x << (32 - n)) }
        for chunk in stride(from: 0, to: bytes.count, by: 64) {
            var w = [UInt32](repeating: 0, count: 64)
            for i in 0..<16 {
                let j = chunk + i * 4
                w[i] = UInt32(bytes[j]) << 24 | UInt32(bytes[j + 1]) << 16 | UInt32(bytes[j + 2]) << 8 | UInt32(bytes[j + 3])
            }
            for i in 16..<64 {
                let s0 = rot(w[i - 15], 7) ^ rot(w[i - 15], 18) ^ (w[i - 15] >> 3)
                let s1 = rot(w[i - 2], 17) ^ rot(w[i - 2], 19) ^ (w[i - 2] >> 10)
                w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
            }
            var v = h
            for i in 0..<64 {
                let s1 = rot(v[4], 6) ^ rot(v[4], 11) ^ rot(v[4], 25)
                let ch = (v[4] & v[5]) ^ (~v[4] & v[6])
                let t1 = v[7] &+ s1 &+ ch &+ k[i] &+ w[i]
                let s0 = rot(v[0], 2) ^ rot(v[0], 13) ^ rot(v[0], 22)
                let maj = (v[0] & v[1]) ^ (v[0] & v[2]) ^ (v[1] & v[2])
                let t2 = s0 &+ maj
                v = [t1 &+ t2, v[0], v[1], v[2], v[3] &+ t1, v[4], v[5], v[6]]
            }
            for i in 0..<8 { h[i] = h[i] &+ v[i] }
        }
        return h.map { String(format: "%08x", $0) }.joined()
    }
}
