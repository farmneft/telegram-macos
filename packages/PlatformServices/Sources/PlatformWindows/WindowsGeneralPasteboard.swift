import Foundation
import PlatformServices

public final class WindowsGeneralPasteboard: PlatformPasteboard {
    private typealias Kind = PlatformPasteboardType
    private typealias Format = WindowsClipboardFormat
    private typealias Coding = WindowsClipboardCoding

    private static let retryDelays: [TimeInterval] = [0.001, 0.002, 0.004, 0.008, 0.016, 0.032, 0.064]
    private static let ownTypePrefix = "Telegram"

    private let bus: WindowsClipboardBus
    private let isCancelled: () -> Bool
    private let wait: (TimeInterval) -> Void
    private let lock = NSRecursiveLock()
    private var isOpen = false
    private var seen: UInt32
    private var changes: Int
    private var owned: UInt32?
    private var declared: [PlatformPasteboardType] = []
    private var published: Set<WindowsClipboardFormat> = []

    public init(bus: WindowsClipboardBus, isCancelled: (() -> Bool)? = nil,
                wait: @escaping (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }) {
        (self.bus, self.isCancelled, self.wait) = (bus, isCancelled ?? Self.isTaskCancelled, wait)
        seen = bus.sequence
        changes = Int(seen)
    }

    #if os(Windows)
    public convenience init() { self.init(bus: WindowsSystemClipboard()) }
    #endif

    private static func isTaskCancelled() -> Bool {
        if #available(macOS 10.15, *) { return Task.isCancelled }
        return false
    }

    public var changeCount: Int {
        lock.withLock {
            if !isOpen { noticeChanges() }
            return changes
        }
    }

    public var types: [PlatformPasteboardType] { reading(offeredTypes) ?? [] }
    public var hasString: Bool { availableType(from: [.string]) != nil }
    public var canReadImage: Bool { availableType(from: [.png]) != nil }
    public var filePaths: [String]? { reading(loadPaths) }

    public var pasteboardItems: [PlatformPasteboardItem] {
        reading {
            let types = offeredTypes()
            if let paths = loadPaths() {
                return paths.map { PlatformPasteboardItem(types: types, fileURL: WindowsFilePath.fileURL(from: $0, isDirectory: false)) }
            }
            return types.isEmpty ? [] : [PlatformPasteboardItem(types: types, fileURL: nil)]
        } ?? []
    }

    public func availableType(from types: [PlatformPasteboardType]) -> PlatformPasteboardType? {
        reading { types.first(where: isUsable) }
    }

    public func string(forType type: PlatformPasteboardType) -> String? { reading { loadString(type) } }

    public func data(forType type: PlatformPasteboardType) -> Data? {
        reading {
            switch Self.format(type) {
            case .named where type != .url && type != .concealed: return Self.format(type).flatMap(load).map { Data($0) }
            default: return loadString(type).map { Data($0.utf8) }
            }
        }
    }

    public func clearContents() -> Int { declareTypes([]) }

    public func declareTypes(_ types: [PlatformPasteboardType]) -> Int {
        lock.withLock {
            replace([:], declaring: types)
            return changeCount
        }
    }

    public func addTypes(_ types: [PlatformPasteboardType]) -> Int {
        lock.withLock {
            let count = changeCount
            if owned == seen { declare(types) }
            return count
        }
    }

    public func setString(_ string: String, forType type: PlatformPasteboardType) -> Bool {
        switch type {
        case .string: return add(Coding.text(string), as: .text, type)
        case .url: return add(Coding.link(string), as: .link, type)
        case .fileURL: return add(URL(string: string).flatMap { Self.files([$0]) }, as: .files, type)
        case .concealed: return add([0], as: .concealed, type)
        default: return Self.isOwnType(type) && add(Array(string.utf8), as: .named(type.rawValue), type)
        }
    }

    public func setData(_ data: Data?, forType type: PlatformPasteboardType) -> Bool {
        guard let format = Self.format(type) else { return false }
        guard let data else { return update(format, nil, type) }
        guard data.count <= format.maximumBytes else { return false }
        if type == .png || Self.isOwnType(type) { return add(Array(data), as: format, type) }
        return String(data: data, encoding: .utf8).map { setString($0, forType: type) } ?? false
    }

    public func writeFileURLs(_ urls: [URL]) -> Bool {
        guard let files = Self.files(urls) else { return false }
        return lock.withLock { replace([.files: files], declaring: []) }
    }

    public func write(fileURLs: [URL], images: [PlatformImage]) -> Bool { writeFileURLs(fileURLs) }

    private static func isOwnType(_ type: PlatformPasteboardType) -> Bool { type.rawValue.hasPrefix(ownTypePrefix) }

    private static func format(_ type: PlatformPasteboardType) -> WindowsClipboardFormat? {
        switch type {
        case .string: return .text
        case .url: return .link
        case .fileURL, .fileNames: return .files
        case .png: return .png
        case .concealed: return .concealed
        default: return isOwnType(type) ? .named(type.rawValue) : nil
        }
    }

    private static func types(_ format: WindowsClipboardFormat) -> [PlatformPasteboardType] {
        switch format {
        case .text: return [.string]
        case .files: return [.fileURL, .fileNames]
        case let .named(name):
            for (known, type) in [(Format.link, Kind.url), (.png, .png), (.concealed, .concealed)] {
                if case let .named(other) = known, other.lowercased() == name.lowercased() { return [type] }
            }
            return isOwnType(Kind(name)) ? [Kind(name)] : []
        }
    }

    private static func files(_ urls: [URL]) -> [UInt8]? {
        let paths = urls.compactMap(WindowsFilePath.windowsPath)
        return paths.count == urls.count ? Coding.files(paths) : nil
    }

    private func isUsable(_ type: PlatformPasteboardType) -> Bool {
        guard let format = Self.format(type) else { return false }
        switch format {
        case .files: return loadPaths() != nil
        case .text, .link: return loadString(type) != nil
        default: return (1 ... format.maximumBytes).contains(bus.size(of: format))
        }
    }

    private func offeredTypes() -> [PlatformPasteboardType] {
        var result = owned == seen ? declared : []
        for type in bus.formats().flatMap(Self.types) + [.url] where !result.contains(type) && isUsable(type) { result.append(type) }
        return result
    }

    private func loadPaths() -> [String]? { load(.files).flatMap(Coding.files) }

    private func loadString(_ type: PlatformPasteboardType) -> String? {
        switch type {
        case .string: return load(.text).flatMap(Coding.text)
        case .url: return load(.link).flatMap(Coding.link) ?? load(.text).flatMap(Coding.text).flatMap(Coding.webLink)
        case .fileURL: return loadPaths()?.first.flatMap { WindowsFilePath.fileURL(from: $0, isDirectory: false) }?.absoluteString
        default: return Self.isOwnType(type) ? load(.named(type.rawValue)).flatMap { String(bytes: $0, encoding: .utf8) } : nil
        }
    }

    private func load(_ format: WindowsClipboardFormat) -> [UInt8]? {
        guard !isCancelled() else { return nil }
        let count = bus.size(of: format)
        guard (1 ... format.maximumBytes).contains(count), let bytes = bus.read(format, count: count), bytes.count == count else { return nil }
        return bytes
    }

    private func noticeChanges() {
        guard bus.sequence != seen else { return }
        seen = bus.sequence
        changes += 1
    }

    private func opened<T>(writing: Bool, _ body: () -> T?) -> T? {
        lock.withLock {
            guard !isOpen else { return nil }
            isOpen = true
            defer { isOpen = false }
            for delay in Self.retryDelays + [0] {
                guard !isCancelled() else { return nil }
                if bus.open(writing: writing) {
                    noticeChanges()
                    return body()
                }
                if delay > 0 { wait(delay) }
            }
            return nil
        }
    }

    private func reading<T>(_ body: () -> T?) -> T? {
        opened(writing: false) {
            let result = body()
            let rendered = bus.sequence
            if owned == seen { owned = rendered }
            seen = rendered
            _ = bus.close()
            return isCancelled() ? nil : result
        }
    }

    private func declare(_ types: [PlatformPasteboardType]) {
        for type in types where Self.format(type) != nil && !declared.contains(type) { declared.append(type) }
    }

    @discardableResult
    private func replace(_ contents: [WindowsClipboardFormat: [UInt8]], declaring types: [PlatformPasteboardType]) -> Bool {
        owned = nil
        let isPublished = opened(writing: true) { () -> Bool in
            declared = []
            declare(types)
            return publish(contents)
        } ?? false
        if isPublished { changes += 1 }
        return isPublished
    }

    private func add(_ bytes: [UInt8]?, as format: WindowsClipboardFormat, _ type: PlatformPasteboardType) -> Bool {
        guard let bytes, (1 ... format.maximumBytes).contains(bytes.count) else { return false }
        return update(format, bytes, type)
    }

    private func update(_ format: WindowsClipboardFormat, _ bytes: [UInt8]?, _ type: PlatformPasteboardType) -> Bool {
        opened(writing: true) {
            var contents: [Format: [UInt8]] = [:]
            guard owned == seen else { return abandon() }
            for kept in published where kept != format {
                guard let value = load(kept) else { return abandon() }
                contents[kept] = value
            }
            contents[format] = bytes
            if bytes != nil { declare([type]) }
            return publish(contents)
        } ?? false
    }

    private func abandon() -> Bool {
        _ = bus.close()
        return false
    }

    private func publish(_ contents: [WindowsClipboardFormat: [UInt8]]) -> Bool {
        guard !isCancelled(), bus.empty() else { return abandon() }
        (owned, published) = (nil, Set(contents.keys))
        var offers: [(format: Format, bytes: [UInt8])] = []
        if declared.contains(.concealed) { offers.append((.concealed, [0])) }
        var order = declared.compactMap(Self.format)
        order += contents.keys.filter { !order.contains($0) }
        for format in order where !offers.contains(where: { $0.format == format }) {
            if let bytes = contents[format] { offers.append((format, bytes)) }
        }
        if contents[.text] == nil, let link = contents[.link] { offers.append((.text, link)) }
        guard offers.allSatisfy({ bus.write($0.bytes, as: $0.format) }) else {
            _ = bus.empty()
            return abandon()
        }
        seen = bus.sequence
        guard let sequence = bus.close() else { return false }
        (seen, owned) = (sequence, sequence)
        return true
    }
}
