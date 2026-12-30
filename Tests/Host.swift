import Foundation
import AVFoundation
import VideoToolbox

func wire(_ text: String) throws -> RTSP {
    var data = Data(text.utf8)
    guard let m = try RTSP.next(&data), data.isEmpty else { throw DisplayError("incomplete message") }
    return m
}

let capabilities = "wfd_video_formats: 00 00 02 10 000000A8 00000000 00000000 00 0000 0000 00 none none\r\nwfd_audio_codecs: LPCM 00000002 00, AAC 00000001 00\r\nwfd_client_rtp_ports: RTP/AVP/UDP;unicast 15000 0 mode=play\r\n"

func expectError(_ run: () throws -> Void) {
    do { try run(); fatalError("invalid input accepted") } catch {}
}

func tests() throws {
    let id = UUID()
    let m = MICE.message(name: "Mac", port: 7236, id: id)
    precondition(m.count == 39 && Array(m.prefix(9)) == [0,39,1,1,0,0,8,255,254])
    precondition(Array(m[15..<20]) == [2,0,2,0x1c,0x44])
    precondition(m.suffix(16) == MICE.message(name: "", port: 7236, id: id, stop:true).suffix(16))
    let sink = Data([221,9,80,111,154,9,2,2,0,1,1,221,13,80,111,154,10,0,0,6,0,17,28,68,0,50])
    let peer = DisplayAdvertisement(sink)
    precondition(peer?.available == true && peer?.groupOwner == true)
    for i in 0..<sink.count { precondition(DisplayAdvertisement(sink.prefix(i)) == nil) }
    var source = sink
    source[21] = 16
    precondition(DisplayAdvertisement(source) == nil)
    let short = capabilities.replacingOccurrences(of: "02 10 000000A8", with: "01 01 00000020")
        .replacingOccurrences(of: ", AAC 00000001 00", with: "")
    let f = try Format.negotiate(short)
    precondition(!f.aac && f.width == 1280 && f.fps == 30 && !f.high)
    for (hex,width,height,rate) in [("00000008",720,576,50), ("00000020",1280,720,30),
                                      ("00000080",1920,1080,30), ("00001000",1920,1080,25),
                                      ("00010000",1920,1080,24)] {
        let mode = try Format.negotiate(capabilities.replacingOccurrences(of: "000000A8", with: hex))
        precondition((mode.width,mode.height,mode.fps) == (width,height,rate))
        precondition(mode.video.split(separator: " ")[4] == hex)
    }
    expectError { _ = try Format.negotiate(capabilities.replacingOccurrences(of: "000000A8", with: "00000200")) }
    let fast = try Format.negotiate(capabilities.replacingOccurrences(of: "000000A8", with: "00000100"))
    precondition(fast.level == 42 && fast.fps == 60 && fast.width == 1920)
    expectError { _ = try Format.negotiate(capabilities.replacingOccurrences(of:"02 10 000000A8", with:"01 01 00000100")) }
    expectError { _ = try Format.negotiate(capabilities.replacingOccurrences(of:"15000",with:"22")) }
    expectError { _ = try wire("OPTIONS * RTSP/1.0\r\nCSeq: 99\r\nContent-Length: -1\r\n\r\n") }
    expectError { _ = try wire("OPTIONS * RTSP/1.0\r\nCSeq: 99\r\nCSeq: 2\r\n\r\n") }
    let response = "RTSP/1.0 200 OK\r\nCSeq: 2\r\nContent-Length: \(capabilities.utf8.count)\r\n\r\n\(capabilities)"
    var bytes = Data(response.utf8.dropLast())
    let partial = try RTSP.next(&bytes)
    precondition(partial == nil)
    bytes.append(10)
    bytes.append(Data("OPTIONS * RTSP/1.0\r\nCSeq: 3\r\n\r\n".utf8))
    let first = try RTSP.next(&bytes), second = try RTSP.next(&bytes)
    precondition(first?.body == capabilities && second?.cseq == 3 && bytes.isEmpty)
    var sent = [String](), plays = 0, pauses = 0, idrs = 0, stops = 0
    let s = WFDSession(localIP: "127.0.0.1", rtpPort: 49152) { sent.append($0) }
    s.onPlay = { f in precondition(f.width == 1920 && f.aac); plays += 1 }
    s.onPause = { pauses += 1 }
    s.onIDR = { idrs += 1 }
    s.onStop = { stops += 1 }
    s.start()
    func incoming(_ method: String, _ headers: String = "", body: String = "") throws {
        try s.receive(wire("\(method) * RTSP/1.0\r\nCSeq: 155\r\n\(headers)Content-Length: \(body.utf8.count)\r\n\r\n\(body)"))
    }
    func ok(_ n: Int) throws { try s.receive(wire("RTSP/1.0 200 OK\r\nCSeq: \(n)\r\n\r\n")) }
    expectError { try incoming("PLAY") }
    try incoming("OPTIONS")
    try ok(1)
    try s.receive(wire(response))
    try ok(3)
    try ok(4)
    expectError { try incoming("SETUP", "Transport: RTP/AVP/UDP;unicast;client_port=23456\r\n") }
    try incoming("SETUP", "Transport: RTP/AVP/UDP;unicast;client_port=15000\r\n")
    try incoming("PLAY")
    try incoming("SET_PARAMETER", body: "wfd_idr_request\r\n")
    try incoming("PAUSE")
    try incoming("PLAY")
    try s.keepAlive()
    try ok(5)
    try incoming("TEARDOWN")
    precondition(plays == 2 && idrs == 1 && stops == 1 && pauses == 1)
    precondition(sent.contains { $0.contains("server_port=49152") })
    expectError { _ = try RTPOutput(target: "224.0.0.1") }
    expectError { _ = try RTPOutput(target: "127.0.0.1") }
    print("PASS discovery, Source Ready, fragmented RTSP, WFD setup/play/pause/IDR/teardown and rejection paths")
}

func synthetic(_ output: @escaping (Data) -> Void) throws {
    let mux = MPEGTSMuxer(useAAC: true, profile: 100, level: 40, onRTPPacket: output)
    let enc = try H264Encoder(width: 1920, height: 1080, fps: 30, profile: kVTProfileLevel_H264_High_4_0) {
        mux.writeVideoAccessUnit($0, pts90k: $1, isKeyframe: $2)
    }
    let audio = try AACADTSAudioEncoder { mux.writeAudioAAC($0, pts90k: $1) }
    for i in 0..<15 {
        var pixel: CVPixelBuffer?
        let status = CVPixelBufferCreate(nil, 1920, 1080, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, nil, &pixel)
        guard status == kCVReturnSuccess, let pixel else { throw DisplayError("pixel buffer") }
        CVPixelBufferLockBaseAddress(pixel, [])
        for plane in 0..<2 {
            memset(CVPixelBufferGetBaseAddressOfPlane(pixel, plane), plane == 0 ? Int32(16 + i*12) : 128,
                   CVPixelBufferGetHeightOfPlane(pixel, plane) * CVPixelBufferGetBytesPerRowOfPlane(pixel, plane))
        }
        CVPixelBufferUnlockBaseAddress(pixel, [])
        enc.encode(pixelBuffer: pixel, pts: CMTime(value: Int64(30+i), timescale: 30))
        let omega = 440.0 * 2.0 * Double.pi / 48000.0
        let samples = (0..<3200).map { j -> Int16 in
            let time = Double(j / 2 + i * 1600)
            return Int16(4000.0 * sin(time * omega))
        }
        audio.pushInterleavedInt16(samples, pts90k: UInt64(90000 + i*3000))
    }
    enc.finish()
}

@main struct Tests {
    static func main() throws {
        setbuf(stdout, nil)
        if !CommandLine.arguments.contains("--loopback") {
            try tests()
            var transportStream = Data()
            var pids = Set<Int>(), packets = 0, seq: UInt16?
            var lastTime: UInt32?
            try synthetic { d in
                let stamp = d[4..<8].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
                if let lastTime { precondition(stamp &- lastTime < 0x80000000) }
                lastTime = stamp
                precondition(d.count <= 1328 && (d.count-12)%188 == 0 && d[1] == 33)
                let current = UInt16(d[2]) << 8 | UInt16(d[3])
                if let seq { precondition(seq &+ 1 == current) }
                seq = current
                transportStream.append(d.dropFirst(12))
                packets += 1
                for i in stride(from:12, to:d.count, by:188) {
                    precondition(d[i] == 0x47)
                    pids.insert(Int(d[i+1]&31)*256+Int(d[i+2]))
                }
            }
            if let out = ProcessInfo.processInfo.environment["WFD_TEST_TS"] {
                try transportStream.write(to: URL(fileURLWithPath: out))
            }
            print("media RTP packets \(packets), PIDs \(pids)")
            precondition(pids == [0,0x100,0x1011,0x1100])
            print("PASS synthetic 1080p H.264 and 48kHz AAC over MPEG-TS/RTP")
        } else {
            let link = try DisplayLink(target:"127.0.0.1", port:17236, allowLoopback:true)
            link.onStatus = { print($0) }
            link.onPlay = { _ in
                DispatchQueue.global().async {
                    do { try synthetic { link.media.send($0) } }
                    catch { print(error); exit(2) }
                }
            }
            link.onEnd = { message in
                print(message)
                DispatchQueue.main.asyncAfter(deadline: .now()+0.3) { exit(message.contains("结束") ? 0 : 1) }
            }
            link.start(CommandLine.arguments.contains("--direct") ? .direct : .infrastructure)
            dispatchMain()
        }
    }
}
