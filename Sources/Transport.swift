import Foundation
import Darwin
import Network

// Bind both channels to the same local address. A peer cannot redirect RTP
// to another host by including an address in its RTSP headers.
final class RTPOutput {
    let localIP: String
    let localPort: UInt16
    let target: String
    private let fd: Int32
    private let lock = NSLock()
    private var sending = false
    private var destination = sockaddr_in()
    private var errors = 0
    var onFailure: (() -> Void)?

    init(target: String, allowLoopback: Bool = false) throws {
        var remote = sockaddr_in()
        remote.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        remote.sin_family = sa_family_t(AF_INET)
        remote.sin_port = UInt16(7236).bigEndian
        guard inet_pton(AF_INET, target, &remote.sin_addr) == 1 else {
            throw DisplayError(String(localized: "请输入接收端的 IPv4 地址。"))
        }
        let ip = remote.sin_addr.s_addr.bigEndian
        let allowed = ip >> 24 == 10 || ip >> 20 == 0xac1 || ip >> 16 == 0xc0a8 || ip >> 16 == 0xa9fe
        guard (allowed || (allowLoopback && ip == 0x7f000001)), ip & 255 != 255 else {
            throw DisplayError(String(localized: "请选择可信局域网或直连网络内的接收端。"))
        }
        let route = socket(AF_INET, SOCK_DGRAM, 0)
        guard route >= 0 else { throw POSIXError(.ENETDOWN) }
        defer { close(route) }
        var local = sockaddr_in()
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let ok = withUnsafePointer(to: &remote) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(route, $0, size) }
        }
        guard ok == 0, withUnsafeMutablePointer(to: &local, { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(route, $0, &size) }
        }) == 0 else { throw DisplayError(String(localized: "找不到通往接收端的网络。")) }
        var address = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        guard inet_ntop(AF_INET, &local.sin_addr, &address, socklen_t(address.count)) != nil else { throw POSIXError(.EINVAL) }
        self.localIP = String(cString: address)
        self.target = target
        self.destination = remote
        local.sin_port = 0
        let media = socket(AF_INET, SOCK_DGRAM, 0)
        guard media >= 0 else { throw POSIXError(.ENOBUFS) }
        let result = withUnsafeMutablePointer(to: &local) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa -> Int32 in
                guard bind(media, sa, size) == 0 else { return -1 }
                return getsockname(media, sa, &size)
            }
        }
        guard result == 0 else { close(media); throw POSIXError(.EADDRNOTAVAIL) }
        self.fd = media
        self.localPort = UInt16(bigEndian: local.sin_port)
    }

    deinit { close(fd) }

    func start(port: UInt16) {
        lock.lock()
        destination.sin_port = port.bigEndian
        sending = true
        lock.unlock()
    }

    func pause() {
        lock.lock()
        sending = false
        lock.unlock()
    }

    func send(_ packet: Data) {
        lock.lock()
        defer { lock.unlock() }
        guard sending else { return }
        let sent = withUnsafePointer(to: &destination) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                packet.withUnsafeBytes {
                    sendto(fd, $0.baseAddress, $0.count, MSG_DONTWAIT, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        errors = sent == packet.count ? 0 : errors + 1
        if errors == 32 { sending = false; onFailure?() }
    }
}

final class DisplayLink {
    let media: RTPOutput
    private let listener: NWListener
    private var control: NWConnection?
    private var signalling: NWConnection?
    private var session: WFDSession?
    private var received = Data()
    private var timer: DispatchSourceTimer?
    private let sourceID = UUID()
    private(set) var stopped = false
    private let rtspPort: UInt16
    var onPlay: ((Format) -> Void)?
    var onIDR: (() -> Void)?
    var onStatus: ((String) -> Void)?
    var onEnd: ((String) -> Void)?

    init(target: String, port: UInt16 = 7236, allowLoopback: Bool = false) throws {
        media = try RTPOutput(target: target, allowLoopback: allowLoopback)
        self.rtspPort = port
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: .init(media.localIP), port: .init(rawValue: port)!)
        listener = try NWListener(using: params)
        media.onFailure = { [weak self] in
            DispatchQueue.main.async { self?.stop(String(localized: "媒体网络已断开。")) }
        }
    }

    func start(_ transport: Transport) {
        listener.stateUpdateHandler = { [weak self] state in
            guard let self, !self.stopped else { return }
            switch state {
            case .ready:
                self.onStatus?(String(localized: "等待接收端连接 \(self.media.localIP) · \(String(self.rtspPort))"))
                if transport == .infrastructure { self.announce() }
            case .failed(let error): self.stop(error.localizedDescription)
            default: break
            }
        }
        listener.newConnectionHandler = { [weak self] c in
            guard let self, !self.stopped, self.control == nil,
                  case .hostPort(.ipv4(let address), _) = c.endpoint,
                  address.rawValue == IPv4Address(self.media.target)?.rawValue else { c.cancel(); return }
            self.control = c
            c.stateUpdateHandler = { [weak self] state in
                guard let self, !self.stopped else { return }
                switch state {
                case .ready: self.negotiate()
                case .failed(let e): self.stop(e.localizedDescription)
                default: break
                }
            }
            c.start(queue: .main)
        }
        listener.start(queue: .main)
        let t = DispatchSource.makeTimerSource(queue: .main)
        timer = t
        t.schedule(deadline: .now() + 35, repeating: 20)
        t.setEventHandler { [weak self] in
            guard let self else { return }
            guard let session = self.session else {
                self.stop(String(localized: "接收端没有连接。请确认已开启无线显示、已建立连接，并允许本机接收入站请求。"))
                return
            }
            do { try session.keepAlive() } catch { self.stop(error.localizedDescription) }
        }
        t.resume()
    }

    private func announce() {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: .init(media.localIP), port: .any)
        let connection = NWConnection(host: .init(media.target), port: 7250, using: params)
        signalling = connection
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, !self.stopped else { return }
            switch state {
            case .ready:
                let packet = MICE.message(name: Host.current().localizedName ?? "Mac", port: self.rtspPort, id: self.sourceID)
                connection?.send(content: packet, completion: .contentProcessed { [weak self] error in
                    if let error { self?.stop(error.localizedDescription) }
                })
            case .failed(let e): if self.control == nil { self.stop(String(localized: "无法建立 MS-MICE 连接。\(e.localizedDescription)")) }
            default: break
            }
        }
        connection.start(queue: .main)
    }

    private func negotiate() {
        guard session == nil else { return }
        onStatus?(String(localized: "正在协商画面与声音…"))
        let s = WFDSession(localIP: media.localIP, rtpPort: media.localPort) { [weak self] text in
            self?.control?.send(content: Data(text.utf8), completion: .contentProcessed { [weak self] e in
                if let e { self?.stop(e.localizedDescription) }
            })
        }
        session = s
        s.onPlay = { [weak self] f in
            self?.timer?.schedule(deadline: .now() + 15, repeating: 15)
            self?.media.start(port: f.sinkPort)
            self?.onPlay?(f)
        }
        s.onPause = { [weak self] in self?.media.pause(); self?.onStatus?(String(localized: "接收端已暂停")) }
        s.onIDR = { [weak self] in self?.onIDR?() }
        s.onStop = { [weak self] in self?.stop(String(localized: "接收端已结束投屏。")) }
        s.start()
        read()
    }

    private func read() {
        control?.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, eof, error in
            guard let self, !self.stopped else { return }
            do {
                if let data { self.received.append(data) }
                while !self.stopped, let m = try RTSP.next(&self.received) { try self.session?.receive(m) }
                if let error { throw error }
                if eof { self.stop(String(localized: "接收端已断开。")) }
                else if !self.stopped { self.read() }
            } catch { self.stop(error.localizedDescription) }
        }
    }

    func stop(_ reason: String) {
        guard !stopped else { return }
        stopped = true
        media.pause()
        timer?.cancel()
        listener.cancel()
        if let c = signalling, c.state == .ready {
            let stop = MICE.message(name: "", port: rtspPort, id: sourceID, stop: true)
            c.send(content: stop, completion: .contentProcessed { _ in c.cancel() })
        } else { signalling?.cancel() }
        if let c = control, c.state == .ready {
            c.send(content: nil, contentContext: .finalMessage, isComplete: true,
                   completion: .contentProcessed { _ in c.cancel() })
        } else { control?.cancel() }
        onEnd?(reason)
    }
}
