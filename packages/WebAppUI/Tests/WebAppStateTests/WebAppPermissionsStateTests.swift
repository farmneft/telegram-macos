import AccountTestSupport
import Foundation
import InAppSettings
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import WebAppState

final class WebAppPermissionsStateTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("web-app-permissions-\(UUID().uuidString)")
    private var engine: TelegramEngine!

    override func setUpWithError() throws { engine = TelegramEngine(account: try OfflineAccount.open(at: folder.path).account) }

    override func tearDown() {
        engine = nil
        OfflineAccount.removeAccountDirectory(folder)
    }

    private func entry(_ id: Int64) -> EngineCodableEntry? {
        let key = EngineDataBuffer(length: 8)
        key.setInt64(0, value: id)
        guard case let .value(entry) = outcome(engine.data.get(TelegramEngine.EngineData.Item.ItemCache.Item(collectionId: ApplicationSpecificItemCacheCollectionId.webAppPermissionsState, id: key))) else { return nil }
        return entry
    }

    private func update(_ id: Int64, _ change: @escaping (WebAppPermissionsState?) -> WebAppPermissionsState?) -> Signal<Never, NoError> {
        updateWebAppPermissionsStateInteractively(engine: engine, peerId: personId(id), change)
    }

    private func whileTheDatabaseIsBusy(_ work: () -> Void) {
        let release = DispatchSemaphore(value: 0)
        _ = update(9) { _ in release.wait(); return nil }.start()
        work()
        release.signal()
    }

    func testPermissionsOfABotAreKeptInTheDatabase() {
        _ = outcome(update(1) { .init(location: .init(isRequested: true, isAllowed: true), emojiStatus: $0?.emojiStatus) })
        _ = outcome(update(1) { .init(location: $0?.location, emojiStatus: .init(isRequested: true)) })
        let state = entry(1)?.get(WebAppPermissionsState.self)
        XCTAssertEqual(state?.location?.isAllowed, true)
        XCTAssertEqual(state?.emojiStatus?.isRequested, true)
        XCTAssertNil(entry(2))
        _ = outcome(update(1) { _ in nil })
        XCTAssertNil(entry(1))
    }

    func testTwoQuickChangesOfABotBothStay() {
        whileTheDatabaseIsBusy {
            _ = update(1) { .init(location: .init(isRequested: true, isAllowed: true), emojiStatus: $0?.emojiStatus) }.start()
            _ = update(1) { .init(location: $0?.location, emojiStatus: .init(isRequested: true)) }.start()
        }
        let state = entry(1)?.get(WebAppPermissionsState.self)
        XCTAssertEqual(state?.location?.isAllowed, true)
        XCTAssertEqual(state?.emojiStatus?.isRequested, true)
    }

    func testACancelledChangeIsNotWritten() {
        whileTheDatabaseIsBusy { update(1) { _ in .init(location: nil, emojiStatus: .init(isRequested: true)) }.start().dispose() }
        XCTAssertNil(entry(1))
    }
}
