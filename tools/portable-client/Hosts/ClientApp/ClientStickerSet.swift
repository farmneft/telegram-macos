import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramLinks

final class ClientStickerSet: LoomAppDataBackend {
    let hub = LoomAppDataHub()
    let emoji: Bool
    private let account: ClientAccount
    private let reference: StickerPackReference
    private let media: ClientMedia
    private var pictures: [String: ClientItem] = [:]
    private var packId: ItemCollectionId?
    private lazy var sets = LoomStickerSets((
        references: [reference], emoji: emoji, composer: { (false, nil, false) },
        bind: { [weak self] files in
            guard let self else { return }
            pictures = files.mapValues { self.media.stickerPreview($0, pack: self.reference) }
        }, presentation: { NSObject() },
        rename: { call, _, _ in call.fail("unsupported") },
        pick: { call, _, _, _ in call.fail("unsupported") }
    ))

    init(_ account: ClientAccount, _ pack: ParsedStickerPack, media: ClientMedia) {
        self.account = account
        self.media = media
        switch pack {
        case let .stickers(name): (reference, emoji) = (.name(name), false)
        case let .emoji(name): (reference, emoji) = (.name(name), true)
        }
    }

    func setting(_ key: String) -> LoomAppSetting? { account.setting(key) }

    func present(_ native: Any, for call: LoomCall) { account.present(native, for: call) }

    func start(_ request: LoomReadRequest, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        switch request.operation {
        case .loadSets, .composer:
            return sets.start(account.engine, request, emit)
        case .setContents:
            return sets.start(account.engine, request) { [weak self] update in
                self?.packId = Self.collectionId(update.value.fields?["packs"]?.asList?.first)
                emit(update)
            }
        default:
            return account.start(request, emit)
        }
    }

    private static func collectionId(_ pack: Value?) -> ItemCollectionId? {
        guard let fields = pack?.fields, let value = fields["id"]?.asString, let id = Int64(value) else { return nil }
        let namespace: Int32
        switch fields["kind"]?.asString {
        case "emoji": namespace = Namespaces.ItemCollection.CloudEmojiPacks
        case "masks": namespace = Namespaces.ItemCollection.CloudMaskPacks
        case "stickers": namespace = Namespaces.ItemCollection.CloudStickerPacks
        default: return nil
        }
        return ItemCollectionId(namespace: namespace, id: id)
    }

    func perform(_ request: LoomActionRequest, _ call: LoomCall) {
        switch request.fields {
        case .installSets, .deleteSet, .renameSet, .editSticker, .deleteSticker, .moveSticker:
            sets.perform(account.engine, request, call)
        case let .removeStickerPack(_, id, archive):
            guard let packId, Int64(id) == packId.id else { return call.fail("invalid") }
            _ = (account.engine.stickers.removeStickerPackInteractively(id: packId, option: archive == true ? .archive : .delete)
                |> deliverOnMainQueue).start(completed: { call.reply(.null) })
        default:
            account.perform(request, call)
        }
    }

    func draw(_ name: String, _ canvas: Canvas, _ rect: CGRect) -> Bool {
        guard let picture = pictures[name] else { return false }
        return media.drawStickerPreview(picture, canvas, rect)
    }
}
