import Foundation
import IOKit
import Darwin

final class Pairing {
    static var available: Bool {
        let device = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("ItlDisplayRadio"))
        guard device != IO_OBJECT_NULL else { return false }
        IOObjectRelease(device)
        return true
    }

    private var listener: DispatchSourceRead?
    private var reader: DispatchSourceRead?
    private var buffer = Data()
    private var path = ""
    private var socketFD: Int32 = -1
    private var directory = ""
    private let process = Process()
    var onEvent: ((String) -> Void)?

    func begin() throws {
        let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/DisplayRadio").path
        guard FileManager.default.isExecutableFile(atPath: helper) else {
            throw DisplayError(String(localized: "应用缺少直连助手。"))
        }
        var template = Array("/tmp/eric-wfd-XXXXXXXX".utf8CString)
        guard mkdtemp(&template) != nil else { throw POSIXError(.EIO) }
        directory = String(cString: template)
        path = directory + "/radio"
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &addr.sun_path) { $0.copyBytes(from: path.utf8) }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw POSIXError(.ENFILE) }
        let result = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0, listen(fd, 1) == 0, fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else {
            close(fd)
            throw POSIXError(.EIO)
        }
        let acceptSource = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        acceptSource.setEventHandler { [weak self] in self?.acceptRadio(fd) }
        acceptSource.setCancelHandler { close(fd) }
        listener = acceptSource
        acceptSource.resume()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        let script = """
        on run argv
            do shell script (quoted form of (item 1 of argv) & " " & quoted form of (item 2 of argv)) with administrator privileges
        end run
        """
        process.arguments = ["-e", script, helper, path]
        process.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.reader == nil else { return }
                self.onEvent?("ERROR AUTH")
            }
        }
        try process.run()
    }

    private func acceptRadio(_ fd: Int32) {
        let s = accept(fd, nil, nil)
        guard s >= 0 else { return }
        var uid: uid_t = 0, group: gid_t = 0, one: Int32 = 1
        guard socketFD < 0, getpeereid(s, &uid, &group) == 0, uid == 0,
              setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout.size(ofValue: one))) == 0 else {
            close(s)
            return
        }
        socketFD = s
        listener?.cancel()
        listener = nil
        let source = DispatchSource.makeReadSource(fileDescriptor: s, queue: .main)
        source.setEventHandler { [weak self] in self?.readRadio(s) }
        source.setCancelHandler { close(s) }
        reader = source
        source.resume()
    }

    private func readRadio(_ fd: Int32) {
        var bytes = [UInt8](repeating: 0, count: 1024)
        let n = read(fd, &bytes, bytes.count)
        if n < 0 && (errno == EAGAIN || errno == EINTR) { return }
        guard n > 0, buffer.count < 4096 else { onEvent?("ERROR RADIO"); return }
        buffer.append(contentsOf: bytes.prefix(n))
        while let i = buffer.firstIndex(of: 10) {
            let line = String(decoding: buffer[..<i], as: UTF8.self)
            buffer.removeSubrange(...i)
            onEvent?(line)
        }
    }

    func select(_ index: Int) throws {
        var value = UInt8(clamping: index)
        guard (0..<32).contains(index), socketFD >= 0, write(socketFD, &value, 1) == 1 else {
            throw DisplayError(String(localized: "电视列表已失效，请重新查找。"))
        }
    }

    func stop() {
        onEvent = nil
        listener?.cancel()
        reader?.cancel()
        if socketFD >= 0 { shutdown(socketFD, SHUT_RDWR); socketFD = -1 }
        if !path.isEmpty { unlink(path); path = "" }
        if !directory.isEmpty { rmdir(directory); directory = "" }
    }

    deinit { stop() }
}
