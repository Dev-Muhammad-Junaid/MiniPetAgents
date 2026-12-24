import Foundation

/// Where the Claude Code plugin's script knocks, one connection per event.
/// A socket file only this user can open; nothing listens on the network.
final class HookServer {
    private let path: String
    private let fd: Int32
    private let source: DispatchSourceRead
    private let queue = DispatchQueue(label: "com.minipetagents.hooks", attributes: .concurrent)

    /// `heard` is called on the main thread.
    init?(path: String, heard: @escaping ([String: Any], HookCall) -> Void) {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let name = Array(path.utf8CString)
        guard name.count <= MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { space in name.withUnsafeBytes { space.copyMemory(from: $0) } }

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        unlink(path)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard bound == 0, chmod(path, 0o600) == 0, listen(fd, 64) == 0 else { close(fd); return nil }

        self.path = path
        self.fd = fd
        source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [queue] in
            let client = accept(fd, nil, nil)
            guard client >= 0 else { return }
            queue.async {
                let call = HookCall(client)
                guard let event = call.read() else { return call.finish() }
                DispatchQueue.main.async { heard(event, call) }
            }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
    }

    deinit {
        source.cancel()
        unlink(path)
    }
}

/// One event. Claude waits on the other end until this is finished.
final class HookCall {
    private var fd: Int32

    init(_ fd: Int32) {
        self.fd = fd
        var on: Int32 = 1, limit = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
    }

    deinit { finish() }

    fileprivate func read() -> [String: Any]? {
        var user: uid_t = 0, group: gid_t = 0
        guard getpeereid(fd, &user, &group) == 0, user == getuid() else { return nil }
        var data = Data(), chunk = [UInt8](repeating: 0, count: 65_536)
        while data.count < 8_000_000 {
            let n = Darwin.read(fd, &chunk, chunk.count)
            guard n > 0 else { break }
            data.append(contentsOf: chunk[..<n])
        }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    /// Claude stopped waiting: the question was answered where it was asked.
    var isOver: Bool { fd < 0 || send(fd, "", 0, 0) < 0 }

    /// With no reply, Claude goes on exactly as if this app were not here.
    func finish(_ reply: [String: Any]? = nil) {
        guard fd >= 0 else { return }
        if let reply, let data = try? JSONSerialization.data(withJSONObject: reply) {
            data.withUnsafeBytes { bytes in
                var sent = 0
                while sent < bytes.count {
                    let n = write(fd, bytes.baseAddress! + sent, bytes.count - sent)
                    guard n > 0 else { break }
                    sent += n
                }
            }
        }
        close(fd)
        fd = -1
    }
}
