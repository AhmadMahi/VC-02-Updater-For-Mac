import Foundation

/// A firmware file that has passed the same signature check the board's bootloader runs.
public struct Firmware {
    public let url: URL
    public let data: Data

    public var name: String { url.lastPathComponent }

    /// The bootloader occupies the first 64 KB of flash; the app region follows it.
    static let bootloaderSize = 0x10000
    /// Space the bootloader erases for the app. Anything larger cannot fit.
    static let maxSize = 0x1F0000

    public enum Problem: LocalizedError, Equatable {
        case empty, tooLarge, notFirmware, fullImage

        public var errorDescription: String? {
            switch self {
            case .empty:
                return "This file is empty."
            case .tooLarge:
                return "This file is too large for the board's flash."
            case .notFirmware:
                return "This is not a VC02 firmware file."
            case .fullImage:
                return "This is the full factory image. Choose the file ending in _update.bin instead."
            }
        }
    }

    public init(url: URL) throws {
        try self.init(url: url, data: Data(contentsOf: url))
    }

    public init(url: URL, data: Data) throws {
        let bytes = Data(data) // zero-based indices
        guard !bytes.isEmpty else { throw Problem.empty }
        guard Self.hasSignature(bytes, at: 0) else { throw Problem.notFirmware }
        // A factory image starts with the bootloader, so the app signature repeats at 64 KB.
        guard !Self.hasSignature(bytes, at: Self.bootloaderSize) else { throw Problem.fullImage }
        guard bytes.count <= Self.maxSize else { throw Problem.tooLarge }
        self.url = url
        self.data = bytes
    }

    /// Vector table of jump instructions (0x48 in every 4th byte), then a magic number at 0xC0.
    private static func hasSignature(_ d: Data, at base: Int) -> Bool {
        guard d.count >= base + 0xC4 else { return false }
        for offset in stride(from: 0, to: 0xA4, by: 4) where d[base + offset] != 0x48 { return false }
        return Array(d[(base + 0xC0)..<(base + 0xC4)]) == [0xC9, 0xBD, 0xBE, 0xB0]
    }
}
