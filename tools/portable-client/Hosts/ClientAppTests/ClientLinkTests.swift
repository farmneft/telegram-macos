@testable import ClientApp
import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientLinkTests: XCTestCase {
    private func title(_ run: SampleApp) -> String? { run.app.window?.value("chat").fields?["title"]?.asString }

    private func shows(_ run: SampleApp, notice key: String) throws {
        let text = run.app.strings.localized(key)
        try run.settle(key) { run.dialog == text }
        try run.tap("dialog-ok")
    }

    func testALinkOfTheCommandLineOpensItsChat() throws {
        let run = try SampleApp(self, ["tg://resolve?domain=mira"], opensSettings: false)
        try run.settle("chat") { title(run) == "Mira Lindqvist" }
    }

    func testLinksOpenInTheRunningClient() throws {
        let run = try SampleApp(self), app = run.app
        app.visit("https://t.me/cloud_diary_sample")
        try run.settle("channel") { title(run) == "Cloud Diary" }
        app.screens["history"]?.opened?(ClientLink.masked + "tg://resolve?domain=mira")
        try run.settle("chat") { title(run) == "Mira Lindqvist" }
        app.visit("tg://join?invite=sample-kite-club")
        try run.settle("group") { title(run) == "Kite Club" }
        app.visit("https://t.me/+expired")
        try shows(run, notice: "Link.Expired")
        app.visit("tg://privatepost?channel=99&post=1")
        try shows(run, notice: "Alert.PrivateChannel.AccessError")
        app.screens["history"]?.opened?(ClientLink.masked + "file:///etc/passwd")
        try shows(run, notice: "InAppLinks.InvalidWalletLink")
        app.visit("tg://settings")
        try shows(run, notice: "MediaCell.Unsupported")
        XCTAssertEqual(title(run), "Kite Club")
    }

    func testStickerSetInstallsAndRemovesCachedPackOffline() throws {
        let run = try SampleApp(self, opensSettings: false)
        let postbox = run.account.postbox
        let pack = ItemCollectionId(namespace: Namespaces.ItemCollection.CloudStickerPacks, id: 4271)
        let name = "SampleThumb"
        let link = "https://t.me/addstickers/" + name
        // Cache a real sample sticker by short name without installing the pack.
        let seeded = first(postbox.transaction { transaction -> Bool in
            let source = ItemCollectionId(namespace: Namespaces.ItemCollection.CloudAnimatedEmoji, id: 0)
            guard let item = transaction.getItemCollectionItems(collectionId: source).first as? StickerPackItem else { return false }
            let info = StickerPackCollectionInfo(id: pack, flags: [], accessHash: 0, title: "Sample Thumb", shortName: name,
                                                thumbnail: nil, thumbnailFileId: nil, immediateThumbnailData: nil, hash: 1, count: 1)
            guard let entry = CodableEntry(CachedStickerPack(info: info, items: [item], hash: info.hash)) else { return false }
            let key = CachedStickerPack.cacheKey(shortName: name.lowercased())
            transaction.putItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedStickerPacks, key: key), entry: entry)
            return transaction.getItemCollectionInfo(collectionId: pack) == nil
        })
        XCTAssertEqual(seeded, true)
        run.app.visit(link)
        try run.tap("modal-primary")
        try run.settle("closed sticker sheet") { run.app.screens["modal"] == nil }
        XCTAssertEqual(first(postbox.transaction { transaction in
            transaction.getItemCollectionItems(collectionId: pack).count
        }), 1)

        run.app.visit("tg://addstickers?set=" + name)
        try run.settle("installed sticker pack") { run.sheet == "Sample Thumb" && !run.shows("modal-primary") }
        try run.tap("modal-more")
        try run.pick(run.app.strings.localized("Message.Context.Delete"))
        try run.settle("removed sticker sheet") { run.app.screens["modal"] == nil }
        XCTAssertEqual(first(postbox.transaction { transaction in
            transaction.getItemCollectionInfo(collectionId: pack) == nil
        }), true)
    }

    func testStickerSetRemovalDistinguishesCollectionsWithTheSameId() {
        for (kind, namespace) in [("stickers", Namespaces.ItemCollection.CloudStickerPacks),
                                  ("emoji", Namespaces.ItemCollection.CloudEmojiPacks),
                                  ("masks", Namespaces.ItemCollection.CloudMaskPacks)] {
            XCTAssertEqual(ClientStickerSet.collectionId(kind: kind, id: "42"), ItemCollectionId(namespace: namespace, id: 42))
        }
        XCTAssertNil(ClientStickerSet.collectionId(kind: "unknown", id: "42"))
        XCTAssertNil(ClientStickerSet.collectionId(kind: "emoji", id: "invalid"))
        XCTAssertNil(ClientStickerSet.collectionId(kind: nil, id: "42"))
    }

    func testStickerAndEmojiLinksPresentThePackSheetOffline() throws {
        let run = try SampleApp(self, opensSettings: false)
        for (link, emoji) in [
            ("https://t.me/addstickers/Animals", false),
            ("tg://addstickers?set=Animals", false),
            ("https://t.me/addemoji/Custom_Animals", true),
            ("tg://addemoji?set=Custom_Animals", true),
        ] {
            let previous = run.app.screens["modal"]
            run.app.visit(link)
            let sheet = try XCTUnwrap(run.app.screens["modal"], link)
            XCTAssertFalse(sheet === previous, link)
            XCTAssertEqual(sheet.value("emoji"), .bool(emoji), link)
            XCTAssertEqual(sheet.value("linkPrefix"), .string("https://t.me/"), link)
        }
    }

    func testAProxyLinkAsksBeforeItConnects() throws {
        let run = try SampleApp(self), manager = run.app.session.manager
        func server() -> ProxyServerSettings? {
            first(manager.sharedData(keys: [SharedDataKeys.proxySettings]))?.entries[SharedDataKeys.proxySettings]?.get(ProxySettings.self)?.effectiveActiveServer
        }
        let old = server()
        run.app.visit("tg://socks?server=other.example.net&port=1080&user=guest&pass=hidden-word")
        try run.settle("proxy") { run.dialog.contains("other.example.net") }
        XCTAssertTrue(run.dialog.contains("1080") && run.dialog.contains("guest"), run.dialog)
        XCTAssertFalse(run.dialog.contains("hidden-word"))
        XCTAssertEqual(server(), old)
        try run.tap("dialog-ok")
        let wanted = ProxyServerSettings(host: "other.example.net", port: 1080, connection: .socks5(username: "guest", password: "hidden-word"))
        try run.settle("connection") { server() == wanted }
    }

    func testAnInviteTellsWhatItOpens() throws {
        let strings = try SampleApp(self).app.strings
        let group = ClientInvite(title: "Kite Club", about: "Open field on Saturdays", members: 6, isChannel: false, needsApproval: true).dialog(strings)
        XCTAssertEqual([group.title, group.ok], ["Kite Club", "Request to Join"])
        XCTAssertEqual(group.text, "6 members\n\nOpen field on Saturdays\n\n" + strings.localized("RequestJoin.Desc.Group"))
        let channel = ClientInvite(title: "Cloud Diary", about: "", members: 0, isChannel: true, needsApproval: false).dialog(strings)
        XCTAssertEqual([channel.title, channel.text, channel.ok], ["Cloud Diary", "", "Join"])
    }

    #if os(Linux) || os(Windows)
    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("client-" + String(UUID().uuidString.prefix(8)))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    func testASecondStartHandsItsLinksOver() throws {
        let folder = try folder()
        var received: [[String]] = []
        ClientInstance.received = { received.append($0) }
        defer { ClientInstance.received = { _ in } }
        let links = ["tg://resolve?domain=mira", "https://t.me/durov"]
        XCTAssertFalse(ClientInstance.hand(links, in: folder.path))
        XCTAssertTrue(ClientInstance.hand(links, in: folder.path))
        XCTAssertTrue(ClientInstance.hand([], in: folder.path))
        let end = Date().addingTimeInterval(10)
        while received.count < 2, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertEqual(received, [links, []])
    }
    #endif

    #if os(Linux)
    func testOnlyTheUserReachesTheSocket() throws {
        let folder = try folder(), own = folder.appendingPathComponent("instance"), files = FileManager.default
        try files.createDirectory(at: own, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        XCTAssertFalse(ClientInstance.hand([], in: folder.path))
        let modes = try ["", "/socket", "/lock"].map { try files.attributesOfItem(atPath: own.path + $0)[.posixPermissions] as? Int }
        XCTAssertEqual(modes, [0o700, 0o600, 0o600])
    }

    func testALinkToAnotherFolderIsNotUsed() throws {
        let folder = try folder(), other = try self.folder(), files = FileManager.default
        try files.createSymbolicLink(at: folder.appendingPathComponent("instance"), withDestinationURL: other)
        XCTAssertFalse(ClientInstance.hand([], in: folder.path))
        XCTAssertEqual(try files.contentsOfDirectory(atPath: other.path), [])
    }
    #endif
}
