import Foundation
import PlatformServices

enum ClientPaste: Equatable {
    case files([URL])
    case text(String)
    case png(Data)
    case dib(Data)

    init?(_ board: PlatformPasteboard, attachments: Bool, readDIB: () -> Data? = { nil }) {
        let revision = board.changeCount
        if attachments, let paths = board.filePaths, !paths.isEmpty {
            self = .files(paths.map { URL(fileURLWithPath: $0) })
        } else if let text = board.string(forType: .string), !text.isEmpty {
            self = .text(text)
        } else if attachments, let bytes = board.data(forType: .png), !bytes.isEmpty {
            self = .png(bytes)
        } else if attachments, let bytes = readDIB(), !bytes.isEmpty {
            self = .dib(bytes)
        } else {
            return nil
        }
        guard revision == board.changeCount else { return nil }
    }
}
