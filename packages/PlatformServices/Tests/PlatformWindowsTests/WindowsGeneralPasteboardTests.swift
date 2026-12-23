import PlatformServices
@testable import PlatformWindows
import XCTest

final class WindowsGeneralPasteboardTests: XCTestCase {
    private let bus = FakeClipboard()
    private var cancelled = false
    private var waits: [TimeInterval] = []
    private lazy var board = WindowsGeneralPasteboard(bus: bus, isCancelled: { [unowned self] in cancelled }, wait: { [unowned self] in waits.append($0) })

    private func wide(_ string: String) -> [UInt8] { ClipboardFixture.wide(string) }

    func testTextKeepsUnicodeAndUsesWindowsLineBreaks() {
        let text = "a\nb\r\nc\rd 👩‍👩‍👧 東京 \u{202E}x e\u{301}"
        XCTAssertTrue(board.copy(text))
        XCTAssertEqual(bus.bytes(.text), wide("a\r\nb\r\nc\r\nd 👩‍👩‍👧 東京 \u{202E}x e\u{301}"))
        XCTAssertEqual(board.string(forType: .string), "a\nb\nc\nd 👩‍👩‍👧 東京 \u{202E}x e\u{301}")
        XCTAssertEqual(board.data(forType: .string), board.string(forType: .string).map { Data($0.utf8) })
        XCTAssertTrue(board.copy(""))
        XCTAssertEqual(board.string(forType: .string), "")
        XCTAssertTrue(board.hasString)
    }

    func testTextWithANullIsRefusedAndReadUpToIt() {
        XCTAssertTrue(board.copy("kept"))
        XCTAssertFalse(board.setString("a\0b", forType: .string))
        XCTAssertEqual(board.string(forType: .string), "kept")
        bus.offer([(.text, wide("shown\0hidden"))])
        XCTAssertEqual(board.string(forType: .string), "shown")
    }

    func testMalformedTextIsRepairedOrRefused() {
        bus.offer([(.text, ClipboardFixture.wide([0x61, 0xD83D, 0x62, 0]))])
        XCTAssertEqual(board.string(forType: .string), "a\u{FFFD}b")
        bus.offer([(.text, Array(wide("a").dropLast(2)))])
        XCTAssertNil(board.string(forType: .string))
        XCTAssertFalse(board.hasString)
        XCTAssertEqual(board.types, [])
        bus.offer([(.text, [0x61])])
        XCTAssertNil(board.string(forType: .string))
    }

    func testLinksCarryTheirTextForOtherProgramsAndRejectOtherAddresses() {
        let link = "https://例え.jp/?q=🦋"
        board.clearContents()
        XCTAssertTrue(board.setString(link, forType: .url))
        XCTAssertEqual(bus.offers.map(\.format), [.link, .text])
        XCTAssertEqual(board.string(forType: .url), link)
        XCTAssertEqual(board.string(forType: .string), link)
        XCTAssertTrue(board.setString("Title", forType: .string))
        XCTAssertEqual(board.string(forType: .string), "Title")
        XCTAssertEqual(board.string(forType: .url), link)
        for wrong in ["", "C:\\a", "file:///C:/a", "https:", "https://", "https:///a", "https://a b", "https://a\nb", "no scheme", "1a:b"] {
            XCTAssertFalse(board.setString(wrong, forType: .url), wrong)
        }
        XCTAssertTrue(board.setString("tg://resolve?domain=a", forType: .url))
    }

    func testABrokenLinkFallsBackToAWebAddressInTheText() {
        bus.offer([(.link, wide("not a link")), (.text, wide("https://telegram.org/a"))])
        XCTAssertEqual(board.string(forType: .url), "https://telegram.org/a")
        XCTAssertEqual(board.types, [.url, .string])
        bus.offer([(.text, wide("note: buy milk"))])
        XCTAssertEqual(board.types, [.string])
        bus.offer([(.text, wide("mailto:a@b"))])
        XCTAssertNil(board.string(forType: .url))
    }

    func testFilesKeepTheirOrderAndDuplicates() throws {
        let paths = ["C:\\Users\\z 🎨\\b.txt", "C:\\a%20#.txt", "\\\\server\\share\\東京.png", "C:\\Users\\z 🎨\\b.txt"]
        let urls = try paths.map { try XCTUnwrap(WindowsFilePath.fileURL(from: $0, isDirectory: false)) }
        let before = board.changeCount
        XCTAssertTrue(board.writeFileURLs(urls))
        XCTAssertEqual(board.changeCount, before + 1)
        XCTAssertEqual(bus.bytes(.files), ClipboardFixture.drop(ClipboardFixture.wide(paths.flatMap { Array($0.utf16) + [0] } + [0])))
        XCTAssertEqual(board.filePaths, paths)
        XCTAssertEqual(board.pasteboardItems.map(\.fileURL), urls)
        XCTAssertEqual(board.types, [.fileURL, .fileNames])
        XCTAssertEqual(board.string(forType: .fileURL), urls[0].absoluteString)
        board.clearContents()
        XCTAssertTrue(board.setString(urls[2].absoluteString, forType: .fileURL))
        XCTAssertEqual(board.filePaths, [paths[2]])
    }

    func testFileListsThatWindowsCannotNameLeaveTheClipboardAlone() throws {
        XCTAssertTrue(board.copy("kept"))
        let good = try XCTUnwrap(URL(string: "file:///C:/a"))
        for urls in [[], [good, try XCTUnwrap(URL(string: "https://telegram.org"))], [try XCTUnwrap(URL(string: "file:///etc/hosts"))],
                     Array(repeating: good, count: 4097)] {
            XCTAssertFalse(board.writeFileURLs(urls))
        }
        XCTAssertFalse(board.write(fileURLs: [], images: [.empty]))
        XCTAssertFalse(board.copyImage(.empty))
        XCTAssertEqual(board.string(forType: .string), "kept")
    }

    func testMalformedDropsAreRefusedAsAWhole() {
        let list = wide("C:\\a") + [0, 0], drops: [[UInt8]] = [
            [], [20, 0, 0, 0], ClipboardFixture.drop([0, 0]), ClipboardFixture.drop(wide("C:\\a")), ClipboardFixture.drop(list, isWide: false),
            ClipboardFixture.drop(list, offset: 19), ClipboardFixture.drop(list, offset: 255), ClipboardFixture.drop(Array(list.dropLast())),
            ClipboardFixture.drop(wide("C:\\a") + wide("..\\b") + [0, 0]), ClipboardFixture.drop(wide("\\\\?\\Volume{1}\\a") + [0, 0]),
            ClipboardFixture.drop(ClipboardFixture.wide([67, 58, 92, 0xDC00, 0]) + [0, 0]), Array(ClipboardFixture.drop(list).prefix(19)) + [1],
            [255, 255, 255, 255] + ClipboardFixture.drop(list).dropFirst(4),
        ]
        for (index, drop) in drops.enumerated() {
            bus.offer([(.files, drop), (.text, wide("text"))])
            XCTAssertNil(board.filePaths, "\(index)")
            XCTAssertEqual(board.availableType(from: [.fileURL, .string]), .string, "\(index)")
            XCTAssertEqual(board.types, [.string], "\(index)")
        }
        bus.offer([(.files, ClipboardFixture.drop([9, 9] + list, offset: 22))])
        XCTAssertEqual(board.filePaths, ["C:\\a"])
    }

    func testPictureBytesPassUntouchedWithinTheirLimit() {
        for bytes in [ClipboardFixture.png, Data("not a picture\0".utf8), Data(repeating: 7, count: 16 << 20)] {
            board.clearContents()
            XCTAssertTrue(board.setData(bytes, forType: .png))
            XCTAssertEqual(board.data(forType: .png), bytes)
            XCTAssertTrue(board.canReadImage)
        }
        XCTAssertTrue(board.setData(ClipboardFixture.png, forType: .png))
        XCTAssertFalse(board.setData(Data(count: (16 << 20) + 1), forType: .png))
        XCTAssertFalse(board.setData(Data(), forType: .png))
        XCTAssertEqual(board.data(forType: .png), ClipboardFixture.png)
        XCTAssertTrue(board.setData(nil, forType: .png))
        XCTAssertFalse(board.canReadImage)
    }

    func testOversizedAndLyingOffersAreNotRead() {
        var reads = 0
        bus.onRead = { reads += 1 }
        for format in [WindowsClipboardFormat.png, .text, .link, .files, .named("TelegramTextPboardType")] {
            bus.offer([(format, wide("https://a"))])
            for size in [format.maximumBytes + 1, Int.max, -1] {
                bus.claimedSize = size
                XCTAssertEqual(board.types, [])
            }
        }
        XCTAssertEqual(reads, 0)
        bus.claimedSize = 5
        XCTAssertNil(board.data(forType: .png))
        bus.claimedSize = nil
        XCTAssertFalse(board.setString(String(repeating: "a", count: 2 << 20), forType: .string))
        XCTAssertFalse(board.setData(Data(count: (4 << 20) + 1), forType: .string))
    }

    func testReadersChooseTheirFormatAndTypesKeepTheOfferedOrder() {
        bus.offer([(.png, Array(ClipboardFixture.png)), (.named("Other"), [1]), (.text, wide("t")), (.files, ClipboardFixture.drop(wide("C:\\a") + [0, 0]))])
        XCTAssertEqual(board.types, [.png, .string, .fileURL, .fileNames])
        XCTAssertEqual(board.availableType(from: [.html, .fileURL, .string]), .fileURL)
        XCTAssertEqual(board.availableType(from: [.string, .fileURL]), .string)
        XCTAssertNil(board.availableType(from: [.html, .rtf, .tiff]))
        board.declareTypes([.png, .string, .html])
        XCTAssertTrue(board.setString("t", forType: .string))
        XCTAssertTrue(board.setData(ClipboardFixture.png, forType: .png))
        XCTAssertEqual(bus.offers.map(\.format), [.png, .text])
        XCTAssertEqual(board.types, [.png, .string])
        XCTAssertFalse(board.setString("<b>", forType: .html))
    }

    func testTelegramFormatsStayOpaque() {
        let type = PlatformPasteboardType("TelegramTextPboardType"), data = Data([0, 255, 0, 1])
        board.declareTypes([type, .string])
        XCTAssertTrue(board.setData(data, forType: type))
        XCTAssertTrue(board.setString("plain", forType: .string))
        XCTAssertEqual(board.data(forType: type), data)
        XCTAssertEqual(board.types, [type, .string])
    }

    func testSecretsAskWindowsNotToKeepThem() {
        board.declareTypes([.string, .concealed])
        XCTAssertTrue(board.setString("password", forType: .string))
        XCTAssertEqual(bus.offers.map(\.format), [.concealed, .text])
        XCTAssertTrue(board.setString("password", forType: .concealed))
        XCTAssertEqual(bus.bytes(.concealed), [0])
        XCTAssertTrue(board.copy("public"))
        XCTAssertEqual(bus.offers.map(\.format), [.text])
    }

    func testChangesAreCountedOncePerCopyAndForeignChange() {
        let start = board.changeCount
        XCTAssertEqual(board.declareTypes([.string]), start + 1)
        XCTAssertTrue(board.setString("a", forType: .string))
        XCTAssertEqual(board.addTypes([.url]), start + 1)
        XCTAssertTrue(board.setString("https://a", forType: .url))
        XCTAssertEqual(board.string(forType: .string), "a")
        XCTAssertEqual(board.changeCount, start + 1)
        bus.offer([(.text, wide("b"))])
        XCTAssertEqual(board.changeCount, start + 2)
        XCTAssertEqual(board.changeCount, start + 2)
    }

    func testRenderingADelayedOfferIsNotAChange() {
        bus.offer([(.text, wide("late"))])
        let count = board.changeCount
        bus.onRead = { [bus] in bus.render() }
        XCTAssertEqual(board.string(forType: .string), "late")
        XCTAssertEqual(board.changeCount, count)
    }

    func testABusyClipboardIsRetriedAndThenLeftAlone() {
        XCTAssertTrue(board.copy("kept"))
        bus.refusedOpens = 3
        XCTAssertEqual(board.string(forType: .string), "kept")
        XCTAssertEqual(waits, [0.001, 0.002, 0.004])
        let opens = bus.opens, count = board.changeCount
        bus.refusedOpens = 8
        XCTAssertFalse(board.setString("lost", forType: .string))
        XCTAssertEqual(bus.opens, opens + 8)
        XCTAssertEqual(waits.count, 10)
        XCTAssertEqual(board.changeCount, count)
        XCTAssertEqual(board.string(forType: .string), "kept")
    }

    func testACopyThatCouldNotClearDoesNotMixWithTheOldContents() {
        board.clearContents()
        XCTAssertTrue(board.setString("https://old", forType: .url))
        bus.refusedOpens = 8
        XCTAssertFalse(board.copy("new"))
        XCTAssertEqual(board.string(forType: .string), "https://old")
    }

    func testAnotherOwnerIsNeverOverwrittenByALaterFormat() {
        XCTAssertFalse(board.setString("nobody cleared", forType: .string))
        board.declareTypes([.string, .png])
        XCTAssertTrue(board.setString("ours", forType: .string))
        bus.offer([(.text, wide("theirs"))])
        XCTAssertFalse(board.setData(ClipboardFixture.png, forType: .png))
        board.addTypes([.url])
        XCTAssertEqual(board.types, [.string])
        XCTAssertEqual(board.string(forType: .string), "theirs")
    }

    func testLosingTheClipboardWhileClosingFailsTheCopy() {
        let theirs = wide("theirs")
        bus.onClose = { [bus] in
            bus.onClose = nil
            bus.offer([(.text, theirs)])
        }
        let before = board.changeCount
        board.clearContents()
        XCTAssertFalse(board.setString("ours", forType: .string))
        XCTAssertGreaterThan(board.changeCount, before)
        XCTAssertEqual(board.string(forType: .string), "theirs")
    }

    func testAFailedWriteLeavesNoHalfOffer() {
        board.declareTypes([.string, .png])
        XCTAssertTrue(board.setString("t", forType: .string))
        bus.refusedFormat = .png
        XCTAssertFalse(board.setData(ClipboardFixture.png, forType: .png))
        XCTAssertTrue(bus.offers.isEmpty)
        XCTAssertFalse(bus.isOpen)
        bus.refusedFormat = nil
        XCTAssertTrue(board.copy("again"))
    }

    func testCancellationStopsBeforeTheClipboardIsTouched() {
        XCTAssertTrue(board.copy("kept"))
        let opens = bus.opens
        cancelled = true
        XCTAssertFalse(board.copy("new"))
        XCTAssertNil(board.string(forType: .string))
        XCTAssertEqual(bus.opens, opens)
        cancelled = false
        XCTAssertTrue(board.copy("kept"))
        bus.onRead = { [unowned self] in cancelled = true }
        XCTAssertNil(board.string(forType: .string))
        cancelled = false
        XCTAssertFalse(board.setString("https://a", forType: .url))
        cancelled = false
        bus.onRead = nil
        XCTAssertFalse(bus.isOpen)
        XCTAssertEqual(board.string(forType: .string), "kept")
        XCTAssertEqual(bus.offers.map(\.format), [.text])
        bus.onEmpty = { [unowned self] in cancelled = true }
        XCTAssertTrue(board.setString("finished", forType: .string))
        cancelled = false
        XCTAssertEqual(board.string(forType: .string), "finished")
    }

    func testCancellationEndsTheWaitForABusyClipboard() {
        bus.refusedOpens = 8
        let board = WindowsGeneralPasteboard(bus: bus, isCancelled: { [unowned self] in cancelled }, wait: { [unowned self] _ in cancelled = true })
        XCTAssertNil(board.string(forType: .string))
        XCTAssertEqual(bus.opens, 1)
    }

    func testACallbackDuringAReadCannotReenter() {
        bus.offer([(.text, wide("outer"))])
        var inner: String?
        bus.onRead = { [unowned self] in
            bus.onRead = nil
            inner = board.string(forType: .string)
        }
        XCTAssertEqual(board.string(forType: .string), "outer")
        XCTAssertNil(inner)
    }

    func testNamedBoardsStayApartFromTheClipboard() {
        let platform = Platform.headless(pasteboard: board)
        XCTAssertTrue(platform.pasteboard === board)
        XCTAssertTrue(platform.pasteboard.copy("general"))
        let sequence = bus.sequence
        let first = platform.pasteboard(named: "drag"), second = platform.pasteboard(named: "find")
        XCTAssertTrue(first.copy("dragged"))
        XCTAssertNil(second.string(forType: .string))
        XCTAssertTrue(platform.pasteboard(named: "drag") === first)
        XCTAssertEqual(bus.sequence, sequence)
        XCTAssertEqual(platform.pasteboard.string(forType: .string), "general")
    }
}
