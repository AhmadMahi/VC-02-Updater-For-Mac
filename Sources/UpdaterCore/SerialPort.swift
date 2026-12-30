import Foundation

/// Anything bytes can be sent to and read from: a real serial port, or a simulated board in tests.
public protocol Transport: AnyObject {
    func write(_ bytes: [UInt8]) throws
    /// Returns whatever has arrived, or an empty array once `timeout` seconds pass.
    func read(timeout: Double) throws -> [UInt8]
    func discardInput()
    func discardOutput()
    func close()
}

public enum SerialError: LocalizedError {
    case open(String, Int32), configure(Int32), disconnected, writeTimeout

    public var errorDescription: String? {
        switch self {
        case .open(let port, let code) where code == EBUSY:
            return "\(port) is in use by another app. Close it and try again."
        case .open(let port, let code):
            return "Could not open \(port): \(String(cString: strerror(code)))."
        case .configure(let code):
            return "This adapter did not accept 921600 baud: \(String(cString: strerror(code)))."
        case .disconnected:
            return "The serial adapter was disconnected."
        case .writeTimeout:
            return "The serial adapter stopped accepting data."
        }
    }
}

/// POSIX serial port, 8 data bits, no parity, 1 stop bit, no flow control.
public final class SerialPort: Transport {
    private var fd: Int32 = -1

    /// Pass nil for `baud` only with virtual ports, which have no line rate.
    public init(path: String, baud: UInt? = 921_600) throws {
        fd = open(path, O_RDWR | O_NOCTTY | O_NONBLOCK)
        guard fd >= 0 else { throw SerialError.open((path as NSString).lastPathComponent, errno) }
        do { try configure(baud: baud) } catch { close(); throw error }
    }

    deinit { close() }

    private func configure(baud: UInt?) throws {
        #if os(macOS)
        let claimExclusive: UInt = 0x2000_740D // TIOCEXCL
        _ = ioctl(fd, claimExclusive)
        #endif
        var options = termios()
        guard tcgetattr(fd, &options) == 0 else { throw SerialError.configure(errno) }
        cfmakeraw(&options)
        options.c_cflag |= tcflag_t(CREAD | CLOCAL | CS8)
        options.c_cflag &= ~tcflag_t(PARENB | CSTOPB)
        #if os(macOS)
        options.c_cflag &= ~tcflag_t(0x0003_0000) // CRTSCTS
        #endif
        cfsetspeed(&options, speed_t(B115200))
        guard tcsetattr(fd, TCSANOW, &options) == 0 else { throw SerialError.configure(errno) }
        #if os(macOS)
        // 921600 is not a standard macOS rate, so it is set through the driver.
        // This must come after tcsetattr, which would otherwise reset it.
        let setSpeed: UInt = 0x8008_5402 // IOSSIOSPEED
        if let baud = baud {
            var speed = speed_t(baud)
            guard ioctl(fd, setSpeed, &speed) == 0 else { throw SerialError.configure(errno) }
        }
        #endif
        tcflush(fd, TCIOFLUSH)
    }

    public func write(_ bytes: [UInt8]) throws {
        var sent = 0
        while sent < bytes.count {
            let n = bytes[sent...].withUnsafeBytes { systemWrite(fd, $0.baseAddress!, $0.count) }
            if n > 0 { sent += n; continue }
            guard n < 0, errno == EAGAIN || errno == EINTR else { throw SerialError.disconnected }
            guard try wait(for: Int16(POLLOUT), timeout: 3) else { throw SerialError.writeTimeout }
        }
    }

    public func read(timeout: Double) throws -> [UInt8] {
        guard try wait(for: Int16(POLLIN), timeout: timeout) else { return [] }
        var buffer = [UInt8](repeating: 0, count: 1024)
        let n = systemRead(fd, &buffer, buffer.count)
        if n > 0 { return Array(buffer[..<n]) }
        if n < 0, errno == EAGAIN || errno == EINTR { return [] }
        throw SerialError.disconnected
    }

    private func wait(for events: Int16, timeout: Double) throws -> Bool {
        var p = pollfd(fd: fd, events: events, revents: 0)
        let ready = poll(&p, 1, Int32(max(0, timeout) * 1000))
        if ready < 0 {
            if errno == EINTR { return false }
            throw SerialError.disconnected
        }
        if p.revents & events != 0 { return true }
        if p.revents & Int16(POLLHUP | POLLERR | POLLNVAL) != 0 { throw SerialError.disconnected }
        return false
    }

    public func discardInput() { tcflush(fd, TCIFLUSH) }
    public func discardOutput() { tcflush(fd, TCOFLUSH) }

    public func close() {
        guard fd >= 0 else { return }
        _ = systemClose(fd)
        fd = -1
    }

    /// Serial devices currently plugged in, USB adapters first.
    public static func available() -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: "/dev")) ?? []
        let hidden = ["Bluetooth", "debug-console", "wlan-debug"]
        return names
            .filter { name in name.hasPrefix("cu.") && !hidden.contains { name.contains($0) } }
            .sorted { (looksLikeUSB($0) ? 0 : 1, $0) < (looksLikeUSB($1) ? 0 : 1, $1) }
            .map { "/dev/" + $0 }
    }

    public static func looksLikeUSB(_ name: String) -> Bool {
        let n = name.lowercased()
        return ["usb", "wch", "slab"].contains { n.contains($0) }
    }
}

// The class has methods with the same names as these system calls.
private func systemWrite(_ fd: Int32, _ p: UnsafeRawPointer, _ n: Int) -> Int { write(fd, p, n) }
private func systemRead(_ fd: Int32, _ p: UnsafeMutableRawPointer, _ n: Int) -> Int { read(fd, p, n) }
private func systemClose(_ fd: Int32) -> Int32 { close(fd) }
