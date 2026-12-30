import Foundation

public enum UpdateError: LocalizedError, Equatable {
    case cancelled, noResponse, tooManyRetries, board(String)

    public var errorDescription: String? {
        switch self {
        case .cancelled: return "Update stopped."
        case .noResponse: return "The board stopped responding. Check the wiring and try again."
        case .tooManyRetries: return "Too many transfer errors. Check the wiring and try again."
        case .board(let message): return "The board reported: \(message)"
        }
    }
}

/// Thread-safe stop button.
public final class CancelFlag {
    private let lock = NSLock()
    private var value = false
    public init() {}
    public func cancel() { lock.lock(); value = true; lock.unlock() }
    public var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return value }
}

/// Speaks the Hummingbird-M bootloader's update protocol.
///
/// 1. Send "2" repeatedly. At power-on the bootloader listens for about 50 ms and
///    enters update mode when it has at least four bytes that begin "222".
/// 2. It answers "CCC". Send the file as XMODEM-1K blocks with CRC-16.
/// 3. It erases the whole app region on receiving block 1, so that one reply is slow.
/// 4. Send EOT. The board acknowledges and starts the new firmware.
public final class Updater {
    public enum Event: Equatable {
        case waitingForBoard
        case erasing
        case progress(sent: Int, total: Int) // blocks
        case retry(block: Int)
        case finished
    }

    enum Byte {
        static let stx: UInt8 = 0x02, eot: UInt8 = 0x04, ack: UInt8 = 0x06
        static let nak: UInt8 = 0x15, can: UInt8 = 0x18, pad: UInt8 = 0x1A
        static let ready = UInt8(ascii: "C"), start = UInt8(ascii: "2")
    }

    static let blockSize = 1024
    static let maxRetries = 30

    private let port: Transport
    private let cancel: CancelFlag
    private let onEvent: (Event) -> Void
    private var pending: [UInt8] = []

    public init(port: Transport, cancel: CancelFlag, onEvent: @escaping (Event) -> Void) {
        self.port = port
        self.cancel = cancel
        self.onEvent = onEvent
    }

    public func run(_ firmware: Firmware) throws {
        do {
            try waitForBoard()
            try send(firmware.data)
            onEvent(.finished)
        } catch UpdateError.cancelled {
            port.discardOutput()
            try? port.write([Byte.can])
            throw UpdateError.cancelled
        }
    }

    // MARK: Steps

    private func waitForBoard() throws {
        onEvent(.waitingForBoard)
        port.discardInput()
        let burst = [UInt8](repeating: Byte.start, count: 4)
        var readyCount = 0
        while true {
            try checkCancel()
            try port.write(burst)
            for byte in try port.read(timeout: 0.005) {
                readyCount = byte == Byte.ready ? readyCount + 1 : 0
                if readyCount == 3 {
                    port.discardOutput()
                    port.discardInput()
                    return
                }
            }
        }
    }

    private func send(_ data: Data) throws {
        let total = (data.count + Self.blockSize - 1) / Self.blockSize
        onEvent(.erasing)
        for index in 0..<total {
            let start = index * Self.blockSize
            let chunk = data[start..<min(start + Self.blockSize, data.count)]
            // Block numbers start at 1 and wrap from 255 to 0.
            let packet = Self.packet(number: UInt8(truncatingIfNeeded: index + 1), payload: chunk)
            try deliver(packet, block: index + 1, timeout: index == 0 ? 90 : 10)
            onEvent(.progress(sent: index + 1, total: total))
        }
        try deliver([Byte.eot], block: total, timeout: 10)
    }

    /// Sends one packet and waits for its ACK, resending when the board asks.
    private func deliver(_ packet: [UInt8], block: Int, timeout: Double) throws {
        for attempt in 0...Self.maxRetries {
            if attempt > 0 { onEvent(.retry(block: block)) }
            try port.write(packet)
            if try waitForAck(timeout: timeout) { return }
        }
        try? port.write([Byte.can])
        throw UpdateError.tooManyRetries
    }

    /// True for ACK, false when the packet should be sent again.
    private func waitForAck(timeout: Double) throws -> Bool {
        let sentAt = Date()
        while Date().timeIntervalSince(sentAt) < timeout {
            try checkCancel()
            if pending.isEmpty { pending = try port.read(timeout: 0.1) }
            while !pending.isEmpty {
                switch pending.removeFirst() {
                case Byte.ack:
                    return true
                case Byte.nak:
                    pending.removeAll()
                    return false
                case Byte.can:
                    throw UpdateError.board(try readBoardMessage())
                case Byte.ready where Date().timeIntervalSince(sentAt) > 0.5:
                    // Still asking for a transfer to begin, so block 1 never arrived.
                    pending.removeAll()
                    return false
                default:
                    break // leftover "C"s or line noise
                }
            }
        }
        throw UpdateError.noResponse
    }

    /// After cancelling, the bootloader prints a line such as "ERR: read verify error".
    private func readBoardMessage() throws -> String {
        var bytes = pending
        pending.removeAll()
        let deadline = Date().addingTimeInterval(0.5)
        while Date() < deadline { bytes += try port.read(timeout: 0.1) }
        let text = String(decoding: bytes.filter { (0x20...0x7E).contains($0) }, as: UTF8.self)
            .replacingOccurrences(of: "ERR: ", with: "")
            .trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? "transfer cancelled" : text
    }

    private func checkCancel() throws {
        if cancel.isCancelled { throw UpdateError.cancelled }
    }

    // MARK: Packets

    static func packet(number: UInt8, payload: Data) -> [UInt8] {
        var body = [UInt8](payload)
        body += [UInt8](repeating: Byte.pad, count: blockSize - body.count)
        let crc = crc16(body)
        return [Byte.stx, number, ~number] + body + [UInt8(crc >> 8), UInt8(crc & 0xFF)]
    }

    /// CRC-16/XMODEM: polynomial 0x1021, initial value 0.
    public static func crc16(_ bytes: [UInt8]) -> UInt16 {
        var crc: UInt16 = 0
        for byte in bytes {
            crc ^= UInt16(byte) << 8
            for _ in 0..<8 { crc = crc & 0x8000 != 0 ? (crc << 1) ^ 0x1021 : crc << 1 }
        }
        return crc
    }
}
