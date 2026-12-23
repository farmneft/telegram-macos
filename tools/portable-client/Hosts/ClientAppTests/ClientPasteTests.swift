@testable import ClientApp
import Foundation
import PlatformServices
import XCTest

final class ClientPasteTests: XCTestCase {
    func testFilesKeepTheirOrderAndTakePriorityInTheComposer() {
        let board = MemoryPasteboard()
        let files = [URL(fileURLWithPath: "/tmp/second file.txt"), URL(fileURLWithPath: "/tmp/первый.txt")]
        XCTAssertTrue(board.writeFileURLs(files))
        XCTAssertTrue(board.setString("selected text", forType: .string))
        XCTAssertEqual(ClientPaste(board, attachments: true), .files(files))
        XCTAssertEqual(ClientPaste(board, attachments: false), .text("selected text"))
    }

    func testImageBytesAreOfferedOnlyInTheComposerAfterText() {
        let board = MemoryPasteboard()
        let bytes = Data([0x89, 0x50, 0x4e, 0x47])
        XCTAssertTrue(board.setData(bytes, forType: .png))
        XCTAssertEqual(ClientPaste(board, attachments: true), .png(bytes))
        XCTAssertNil(ClientPaste(board, attachments: false))
        XCTAssertTrue(board.setString("plain text", forType: .string))
        XCTAssertEqual(ClientPaste(board, attachments: true), .text("plain text"))
        XCTAssertTrue(board.setString("", forType: .string))
        XCTAssertEqual(ClientPaste(board, attachments: true), .png(bytes))
    }

    func testDIBIsOnlyReadAsAnAttachmentFallback() {
        let board = MemoryPasteboard()
        let dib = Data([40, 0, 0, 0])
        XCTAssertEqual(ClientPaste(board, attachments: true, readDIB: { dib }), .dib(dib))
        XCTAssertNil(ClientPaste(board, attachments: false, readDIB: { XCTFail("read DIB outside the composer"); return dib }))
        XCTAssertTrue(board.setData(Data([0x89]), forType: .png))
        XCTAssertEqual(ClientPaste(board, attachments: true, readDIB: { XCTFail("read DIB with PNG available"); return dib }), .png(Data([0x89])))
    }
}
