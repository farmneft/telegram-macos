import Foundation
@testable import PlatformWindows

final class FakeClipboard: WindowsClipboardBus {
    private(set) var sequence: UInt32 = 40
    private(set) var offers: [(format: WindowsClipboardFormat, bytes: [UInt8])] = []
    private(set) var opens = 0
    private(set) var isOpen = false
    var refusedOpens = 0
    var refusedFormat: WindowsClipboardFormat?
    var claimedSize: Int?
    var onRead: (() -> Void)?
    var onEmpty: (() -> Void)?
    var onClose: (() -> Void)?
    private var isWriting = false
    private var isOwner = false
    private var isChanged = false

    func offer(_ offers: [(format: WindowsClipboardFormat, bytes: [UInt8])]) {
        self.offers = offers
        sequence += 1 + UInt32(offers.count)
        isOwner = false
    }

    func render() { sequence += 1 }

    func bytes(_ format: WindowsClipboardFormat) -> [UInt8]? { offers.first { $0.format == format }?.bytes }

    func open(writing: Bool) -> Bool {
        opens += 1
        guard !isOpen, refusedOpens == 0 else {
            refusedOpens -= 1
            return false
        }
        (isOpen, isWriting, isChanged) = (true, writing, false)
        return true
    }

    func close() -> UInt32? {
        precondition(isOpen)
        isOpen = false
        if isChanged { sequence += 1 }
        let completed = sequence
        onClose?()
        return isWriting && !isOwner ? nil : completed
    }

    func empty() -> Bool {
        precondition(isOpen && isWriting)
        offers = []
        sequence += 1
        (isOwner, isChanged) = (true, true)
        onEmpty?()
        return true
    }

    func formats() -> [WindowsClipboardFormat] {
        precondition(isOpen)
        return offers.map(\.format)
    }

    func size(of format: WindowsClipboardFormat) -> Int {
        precondition(isOpen)
        return bytes(format).map { claimedSize ?? $0.count } ?? 0
    }

    func read(_ format: WindowsClipboardFormat, count: Int) -> [UInt8]? {
        precondition(isOpen)
        onRead?()
        return bytes(format)
    }

    func write(_ bytes: [UInt8], as format: WindowsClipboardFormat) -> Bool {
        precondition(isOpen && isWriting && isOwner)
        guard format != refusedFormat else { return false }
        offers.append((format, bytes))
        sequence += 1
        return true
    }
}

enum ClipboardFixture {
    static let png = Data(base64Encoded: [
        "iVBORw0KGgoAAAANSUhEUgAAABgAAAAQCAYAAAAMJL+VAAAAyklEQVR4nK3QTU7DMBCA0ZfE+U9aVSAOh8/ne7JgFqWCkqTZPY1mbOmr8DlTZszks53cFCpUmep0JzcxrAs16lOd3MSP",
        "NZpMU2hO812iOoYJKZNO8UOiJhbaQov2Zf+SKMVCl+kK3Uv+I1EbCz36TH/YTxJ1sTwUBgyH/E+iPpbHzFgYd3tDoiGWJ0yZaZc3JhrjcC7MmDd7R6IpDpfMUlg2eWeiOQ5XrJn1iT+w",
        "Hkm0xCOXwgWXB7//mB9MtMYj18y1cA2/3fl7/gWgEYrki3Q4uQAAAABJRU5ErkJggg==",
    ].joined())!

    static func wide(_ units: [UInt16]) -> [UInt8] { units.flatMap { [UInt8(truncatingIfNeeded: $0), UInt8($0 >> 8)] } }
    static func wide(_ string: String) -> [UInt8] { wide(Array(string.utf16) + [0]) }

    static func drop(_ list: [UInt8], offset: UInt8 = 20, isWide: Bool = true) -> [UInt8] {
        [offset] + [UInt8](repeating: 0, count: 15) + [isWide ? 1 : 0, 0, 0, 0] + list
    }
}
