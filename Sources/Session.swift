import Foundation
import VideoToolbox

struct DisplayError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

enum Transport: Int { case direct, infrastructure }

enum MICE {
    static func message(name: String, port: UInt16, id: UUID, stop: Bool = false) -> Data {
        func word(_ x: UInt16) -> [UInt8] { [UInt8(x >> 8), UInt8(truncatingIfNeeded: x)] }
        func tlv(_ tag: UInt8, _ value: [UInt8]) -> [UInt8] { [tag] + word(UInt16(value.count)) + value }
        var body: [UInt8] = [1, stop ? 2 : 1]
        if !stop {
            var friendly: [UInt8] = [0xff, 0xfe]
            for scalar in name.unicodeScalars {
                let bytes = Array(String(scalar).data(using: .utf16LittleEndian)!)
                if friendly.count + bytes.count > 520 { break }
                friendly.append(contentsOf: bytes)
            }
            body += tlv(0, friendly)
            body += tlv(2, word(port))
        }
        body += tlv(3, withUnsafeBytes(of: id.uuid) { Array($0) })
        return Data(word(UInt16(body.count + 2)) + body)
    }
}

struct Format {
    let width, height, fps, index: Int
    let high: Bool
    let level: Int
    let aac: Bool
    let sinkPort: UInt16
    var profile: CFString {
        switch level {
        case 42: return high ? kVTProfileLevel_H264_High_4_2 : kVTProfileLevel_H264_Baseline_4_2
        case 40: return high ? kVTProfileLevel_H264_High_4_0 : kVTProfileLevel_H264_Baseline_4_0
        case 32: return high ? kVTProfileLevel_H264_High_3_2 : kVTProfileLevel_H264_Baseline_3_2
        default: return high ? kVTProfileLevel_H264_High_3_1 : kVTProfileLevel_H264_Baseline_3_1
        }
    }
    var levelBit: Int {
        switch level { case 42: return 16; case 40: return 4; case 32: return 2; default: return 1 }
    }
    var video: String {
        String(format: "%02X 00 %02X %02X %08X 00000000 00000000 00 0000 0000 00 none none",
               index << 3, high ? 2 : 1, levelBit, 1 << index)
    }
    static func negotiate(_ body: String) throws -> Format {
        let fields = body.components(separatedBy: "\r\n")
        func field(_ name: String) -> String {
            guard let line = fields.first(where: { $0.hasPrefix(name + ":") }) else { return "" }
            return String(line.dropFirst(name.count + 1)).trimmingCharacters(in: .whitespaces)
        }
        let ports = field("wfd_client_rtp_ports").split(separator: " ")
        guard ports.count >= 2, ports[0].lowercased() == "rtp/avp/udp;unicast",
              let port = UInt16(ports[1]), port >= 1024 else {
            throw DisplayError(String(localized: "接收端未提供可用的 RTP 单播端口。"))
        }
        func audio(_ name: String, _ bit: UInt32) -> Bool {
            field("wfd_audio_codecs").split(separator: ",").contains { item in
                let a = item.split(separator: " ")
                return a.count > 1 && a[0] == name && (UInt32(a[1], radix: 16) ?? 0) & bit != 0
            }
        }
        let aac = audio("AAC", 1)
        guard aac || audio("LPCM", 2) else { throw DisplayError(String(localized: "接收端不支持 48 kHz 双声道 AAC 或 LPCM。")) }
        let formats = field("wfd_video_formats").split(separator: ",").enumerated().compactMap { i, value -> (UInt8, UInt8, UInt32)? in
            let a = Array(value.split(separator: " ").dropFirst(i == 0 ? 2 : 0))
            guard a.count >= 3, let profile = UInt8(a[0], radix: 16),
                  let level = UInt8(a[1], radix: 16), let modes = UInt32(a[2], radix: 16) else { return nil }
            return (profile, level, modes)
        }
        // CEA order from AOSP VideoFormats.cpp. The source only encodes progressive video.
        let modes = [(7,1920,1080,30,40), (12,1920,1080,25,40), (16,1920,1080,24,40),
                     (8,1920,1080,60,42), (13,1920,1080,50,42),
                     (5,1280,720,30,31), (10,1280,720,25,31), (15,1280,720,24,31),
                     (6,1280,720,60,32), (11,1280,720,50,32),
                     (3,720,576,50,31), (1,720,480,60,31), (0,640,480,60,31)]
        for (index, width, height, fps, level) in modes {
            for (profiles, levels, mask) in formats where mask & (1 << index) != 0 {
                guard profiles & 3 != 0 else { continue }
                let f = Format(width: width, height: height, fps: fps, index: index,
                               high: profiles & 2 != 0, level: level, aac: aac, sinkPort: port)
                if Int(levels & 31) >= f.levelBit { return f }
            }
        }
        throw DisplayError(String(localized: "接收端没有可用的 H.264 显示模式。"))
    }
}

struct RTSP {
    let line: String
    let cseq: UInt32
    let headers: [String: String]
    let body: String

    static func next(_ buffer: inout Data) throws -> RTSP? {
        let malformed = DisplayError(String(localized: "接收端发来了无效的 RTSP 消息。"))
        guard buffer.count <= 65536 else { throw malformed }
        guard let end = buffer.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        guard let head = String(data: buffer[..<end.lowerBound], encoding: .utf8) else { throw malformed }
        let lines = head.components(separatedBy: "\r\n")
        guard let first = lines.first, !first.isEmpty else { throw malformed }
        var fields = [String: String]()
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { throw malformed }
            let key = line[..<colon].lowercased()
            guard fields[key] == nil else { throw malformed }
            fields[key] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        guard let seq = UInt32(fields["cseq"] ?? ""), let len = UInt16(fields["content-length"] ?? "0"),
              len <= 32768 else { throw malformed }
        let last = end.upperBound + Int(len)
        guard last <= buffer.endIndex else { return nil }
        guard let body = String(data: buffer[end.upperBound..<last], encoding: .utf8) else { throw malformed }
        buffer.removeSubrange(..<last)
        return RTSP(line: first, cseq: seq, headers: fields, body: body)
    }
}

final class WFDSession {
    enum Phase { case options, peerOptions, capabilities, selection, trigger, setup, play, streaming, paused, ended }
    private(set) var phase = Phase.options
    private(set) var format: Format?
    let localIP: String
    let rtpPort: UInt16
    private let sid = String(UInt32.random(in: 1...UInt32.max), radix: 16)
    private var seq: UInt32 = 0
    private var peerOptions = false
    private var pending = false
    var onPlay: ((Format) -> Void)?
    var onPause: (() -> Void)?
    var onIDR: (() -> Void)?
    var onStop: (() -> Void)?
    var send: (String) -> Void

    init(localIP: String, rtpPort: UInt16, send: @escaping (String) -> Void) {
        self.localIP = localIP
        self.rtpPort = rtpPort
        self.send = send
    }

    private func request(_ method: String, _ lines: [String] = []) {
        seq &+= 1
        pending = true
        let uri = method == "OPTIONS" ? "*" : "rtsp://localhost/wfd1.0"
        var out = "\(method) \(uri) RTSP/1.0\r\nCSeq: \(seq)\r\n"
        if method == "OPTIONS" { out += "Require: org.wfa.wfd1.0\r\n" }
        if phase == .streaming || phase == .paused { out += "Session: \(sid)\r\n" }
        if lines.isEmpty { send(out + "\r\n"); return }
        let body = lines.joined(separator: "\r\n") + "\r\n"
        send(out + "Content-Type: text/parameters\r\nContent-Length: \(body.utf8.count)\r\n\r\n" + body)
    }

    func start() { request("OPTIONS") }
    func keepAlive() throws {
        guard phase == .streaming || phase == .paused else { throw DisplayError(String(localized: "无线显示协商超时。")) }
        guard !pending else { throw DisplayError(String(localized: "接收端停止响应。")) }
        request("GET_PARAMETER")
    }
    private func getCapabilities() {
        phase = .capabilities
        request("GET_PARAMETER", ["wfd_video_formats", "wfd_audio_codecs", "wfd_client_rtp_ports", "wfd_content_protection"])
    }

    func receive(_ m: RTSP) throws {
        let parts = m.line.split(separator: " ")
        let error = DisplayError(String(localized: "接收端没有按顺序完成 Wi-Fi Display 协商。"))
        guard parts.count >= 3, phase != .ended else { throw error }
        if parts[0] == "RTSP/1.0" {
            guard pending, m.cseq == seq else { throw error }
            guard parts[1] == "200" else { throw DisplayError(String(localized: "接收端拒绝了请求（RTSP \(parts[1])）。")) }
            pending = false
            switch phase {
            case .options:
                phase = .peerOptions
                if peerOptions { getCapabilities() }
            case .capabilities:
                let f = try Format.negotiate(m.body)
                format = f
                phase = .selection
                request("SET_PARAMETER", ["wfd_video_formats: \(f.video)",
                    "wfd_audio_codecs: " + (f.aac ? "AAC 00000001 00" : "LPCM 00000002 00"),
                    "wfd_presentation_URL: rtsp://\(localIP)/wfd1.0/streamid=0 none",
                    "wfd_client_rtp_ports: RTP/AVP/UDP;unicast \(f.sinkPort) 0 mode=play"])
            case .selection:
                phase = .trigger
                request("SET_PARAMETER", ["wfd_trigger_method: SETUP"])
            case .trigger: phase = .setup
            case .streaming, .paused: break
            default: throw error
            }
            return
        }
        guard parts[2] == "RTSP/1.0" else { throw error }
        func reply(_ headers: String = "", _ status: String = "200 OK") {
            send("RTSP/1.0 \(status)\r\nCSeq: \(m.cseq)\r\n\(headers)\r\n")
        }
        if let id = m.headers["session"], id.split(separator: ";").first != Substring(sid) {
            throw DisplayError(String(localized: "接收端会话编号不匹配。"))
        }
        let session = "Session: \(sid)\r\n"
        switch parts[0] {
        case "OPTIONS":
            reply("Public: org.wfa.wfd1.0, SETUP, TEARDOWN, PLAY, PAUSE, GET_PARAMETER, SET_PARAMETER\r\n")
            peerOptions = true
            if phase == .peerOptions { getCapabilities() }
        case "SETUP":
            guard phase == .setup, let f = format,
                  let transport = m.headers["transport"]?.lowercased(),
                  transport.hasPrefix("rtp/avp/udp;unicast") else { throw error }
            if let value = transport.components(separatedBy: "client_port=").dropFirst().first,
               UInt16(value.prefix(while: { $0.isNumber })) != f.sinkPort { throw error }
            phase = .play
            reply("Session: \(sid);timeout=60\r\nTransport: RTP/AVP/UDP;unicast;client_port=\(f.sinkPort);server_port=\(rtpPort)\r\n")
        case "PLAY":
            guard phase == .play || phase == .paused, let f = format else { throw error }
            phase = .streaming
            reply(session)
            onPlay?(f)
        case "PAUSE":
            guard phase == .streaming else { throw error }
            phase = .paused
            onPause?()
            reply(session)
        case "TEARDOWN":
            phase = .ended
            reply(session)
            onStop?()
        case "GET_PARAMETER": reply()
        case "SET_PARAMETER":
            reply()
            if m.body.contains("wfd_idr_request") && phase == .streaming { onIDR?() }
        default: reply("", "405 Method Not Allowed")
        }
    }
}
