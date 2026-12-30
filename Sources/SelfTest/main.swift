import Foundation
import UpdaterCore

// Flashes a simulated board through a virtual serial port. The board follows the
// logic of the real bootloader, including its error replies.

setvbuf(stdout, nil, _IONBF, 0)

final class FakeBoard {
    struct Faults { var corruptBlock = 0, loseAckFor = 0, failVerifyAt = 0 }
    let path: String
    private let fd: Int32
    private let faults: Faults
    private(set) var flash = [UInt8]()
    private(set) var booted = false

    init(_ faults: Faults = Faults()) {
        self.faults = faults
        fd = posix_openpt(O_RDWR | O_NOCTTY)
        grantpt(fd); unlockpt(fd)
        path = String(cString: ptsname(fd))
        var t = termios(); tcgetattr(fd, &t); cfmakeraw(&t); tcsetattr(fd, TCSANOW, &t)
    }

    func byte(_ ms: Int32) -> UInt8? {
        var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        guard poll(&p, 1, ms) > 0, p.revents & Int16(POLLIN) != 0 else { return nil }
        var b: UInt8 = 0
        return read(fd, &b, 1) == 1 ? b : nil
    }
    func send(_ b: [UInt8]) { _ = write(fd, b, b.count) }
    func fail(_ s: String) { send([0x18, 0x18, 0x18]); send(Array("ERR: \(s)\n".utf8)) }

    /// Powers on after a delay and runs the bootloader.
    func start(after delay: Double) {
        Thread.detachNewThread { [self] in
            Thread.sleep(forTimeInterval: delay)
            tcflush(fd, TCIFLUSH)
            let until = Date().addingTimeInterval(0.05)
            var got = [UInt8]()
            while Date() < until, got.count < 4 { if let b = byte(2) { got.append(b) } }
            guard got.count >= 4, got.prefix(3) == [0x32, 0x32, 0x32] else { return }
            send(Array("enter update mode\n".utf8))
            receive()
        }
    }

    private func receive() {
        var expected: UInt8 = 1, erased = false, started = false, blocks = 0
        var tries = 3, lostAck = false, corrupted = false
        while true {
            var header: UInt8?
            for _ in 0..<10 {
                if !started { send([0x43, 0x43, 0x43]) }
                if let b = byte(100), [0x02, 0x04, 0x18].contains(b) { header = b; break }
            }
            guard let h = header else {
                if tries == 0 { return fail("addr sync error") }
                tries -= 1; send([0x15]); continue
            }
            tries = 3
            if h == 0x04 { send([0x06]); booted = true; return }
            if h == 0x18 { return fail("canceled by remote") }
            started = true
            var p = [UInt8]()
            while p.count < 1028, let b = byte(1000) { p.append(b) }
            if p.count == 1028, Int(expected) == faults.corruptBlock, !corrupted { p[500] ^= 0xFF; corrupted = true }
            let body = p.count == 1028 ? Array(p[2..<1026]) : []
            let duplicate = !p.isEmpty && p[0] == expected &- 1
            guard p.count == 1028, p[0] == ~p[1], p[0] == expected || duplicate,
                  Updater.crc16(body) == UInt16(p[1026]) << 8 | UInt16(p[1027]) else { send([0x15]); continue }
            if !erased { Thread.sleep(forTimeInterval: 1.5); erased = true }
            if !duplicate {
                blocks += 1
                if blocks == faults.failVerifyAt { return fail("read verify error") }
                flash += body; expected &+= 1
            }
            if blocks == faults.loseAckFor, !lostAck { lostAck = true; continue }
            send([0x06])
        }
    }
}

var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    print(ok ? "PASS " : "FAIL ", name, detail)
    if !ok { failures += 1 }
}

func flash(_ fw: Firmware, _ faults: FakeBoard.Faults = .init(), delay: Double = 0.4,
           cancelAfter: Double? = nil) throws -> (FakeBoard, String, Int) {
    let board = FakeBoard(faults), flag = CancelFlag()
    let port = try SerialPort(path: board.path, baud: nil)
    defer { port.close() }
    var retries = 0, result = "ok"
    board.start(after: delay)
    if let s = cancelAfter { DispatchQueue.global().asyncAfter(deadline: .now() + s) { flag.cancel() } }
    do {
        try Updater(port: port, cancel: flag) { if case .retry = $0 { retries += 1 } }.run(fw)
    } catch { result = error.localizedDescription }
    return (board, result, retries)
}

guard CommandLine.arguments.count > 1 else { print("Usage: SelfTest <file_update.bin>"); exit(2) }
let url = URL(fileURLWithPath: CommandLine.arguments[1])
check("CRC-16 check value", Updater.crc16(Array("123456789".utf8)) == 0x31C3)
let fw = try Firmware(url: url)

func problem(_ d: Data) -> Firmware.Problem? {
    do { _ = try Firmware(url: url, data: d); return nil } catch { return error as? Firmware.Problem }
}
check("rejects empty file", problem(Data()) == .empty)
check("rejects unrelated file", problem(Data(repeating: 7, count: 5000)) == .notFirmware)
check("rejects factory image", problem(fw.data.prefix(0x10000) + fw.data) == .fullImage)
check("rejects oversized file", problem(fw.data + Data(repeating: 0, count: 0x1F0000)) == .tooLarge)

func intact(_ b: FakeBoard) -> Bool {
    let n = fw.data.count
    return b.booted && b.flash.count >= n && Data(b.flash[..<n]) == fw.data && b.flash[n...].allSatisfy { $0 == 0x1A }
}
var r = try flash(fw)
check("full update, flash matches file", r.1 == "ok" && intact(r.0), "(\(r.0.flash.count) bytes)")
r = try flash(fw, .init(corruptBlock: 5))
check("corrupted block is resent", r.1 == "ok" && intact(r.0) && r.2 == 1)
r = try flash(fw, .init(loseAckFor: 300))
check("lost reply does not duplicate data", r.1 == "ok" && intact(r.0) && r.2 >= 1)
r = try flash(fw, .init(failVerifyAt: 20))
check("board error is reported", r.1.contains("read verify error"), "(\(r.1))")
r = try flash(fw, delay: 60, cancelAfter: 0.5)
check("stop while waiting", r.1 == "Update stopped.")
var hits = 0
let small = try Firmware(url: url, data: fw.data.prefix(3000))
for i in 0..<20 { if try flash(small, delay: 0.1 + Double(i) * 0.0037).1 == "ok" { hits += 1 } }
check("catches the 50 ms power-on window", hits == 20, "(\(hits)/20)")
print(failures == 0 ? "All checks passed." : "\(failures) failed.")
exit(failures == 0 ? 0 : 1)
