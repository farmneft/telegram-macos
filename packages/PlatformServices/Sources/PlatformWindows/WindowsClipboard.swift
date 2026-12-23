import Foundation
import PlatformWindowsNative
#if os(Windows)
import WinSDK
#endif

public enum WindowsClipboardFormat: Hashable {
    case text
    case files
    case named(String)

    static let link = WindowsClipboardFormat.named("UniformResourceLocatorW")
    static let png = WindowsClipboardFormat.named("PNG")
    static let concealed = WindowsClipboardFormat.named("ExcludeClipboardContentFromMonitorProcessing")

    var maximumBytes: Int {
        switch self {
        case .png: return 16 << 20
        case .link: return 128 << 10
        default: return 4 << 20
        }
    }
}

public protocol WindowsClipboardBus: AnyObject {
    var sequence: UInt32 { get }
    func open(writing: Bool) -> Bool
    func close() -> UInt32?
    func empty() -> Bool
    func formats() -> [WindowsClipboardFormat]
    func size(of format: WindowsClipboardFormat) -> Int
    func read(_ format: WindowsClipboardFormat, count: Int) -> [UInt8]?
    func write(_ bytes: [UInt8], as format: WindowsClipboardFormat) -> Bool
}

enum WindowsClipboardCoding {
    static let maximumPaths = 4096
    private static let dropHeaderBytes = 20

    static func text(_ string: String) -> [UInt8]? {
        let limit = WindowsClipboardFormat.text.maximumBytes / 2
        var units: [UInt16] = []
        var previous: UInt16 = 0
        for unit in string.utf16 {
            guard unit != 0, units.count < limit else { return nil }
            if unit == 10, previous != 13 { units.append(13) }
            if previous == 13, unit != 10 { units.append(10) }
            units.append(unit)
            previous = unit
        }
        if previous == 13 { units.append(10) }
        return units.count < limit ? bytes(units + [0]) : nil
    }

    static func text(_ bytes: [UInt8]) -> String? {
        guard let units = terminated(bytes, from: 0) else { return nil }
        var result: [UInt16] = []
        result.reserveCapacity(units.count)
        for unit in units {
            if unit == 10, result.last == 13 { result.removeLast() }
            result.append(unit)
        }
        return String(decoding: result, as: UTF16.self)
    }

    static func link(_ string: String) -> [UInt8]? {
        guard isLink(string) else { return nil }
        return bytes(Array(string.utf16) + [0])
    }

    static func link(_ bytes: [UInt8]) -> String? {
        terminated(bytes, from: 0).flatMap(exact).flatMap { isLink($0) ? $0 : nil }
    }

    static func webLink(_ text: String) -> String? {
        let scheme = text.prefix { $0 != ":" }.lowercased()
        return ["http", "https"].contains(scheme) && isLink(text) ? text : nil
    }

    static func files(_ paths: [String]) -> [UInt8]? {
        guard (1 ... maximumPaths).contains(paths.count), paths.allSatisfy(WindowsFilePath.validWindowsPath) else { return nil }
        var header = [UInt8](repeating: 0, count: dropHeaderBytes)
        header[0] = UInt8(dropHeaderBytes)
        header[16] = 1
        let drop = header + bytes(paths.flatMap { Array($0.utf16) + [0] } + [0])
        return drop.count <= WindowsClipboardFormat.files.maximumBytes ? drop : nil
    }

    static func files(_ bytes: [UInt8]) -> [String]? {
        guard bytes.count > dropHeaderBytes, bytes[16 ..< 20].contains(where: { $0 != 0 }) else { return nil }
        var start = bytes.prefix(4).reversed().reduce(0) { $0 << 8 | Int($1) }
        guard start >= dropHeaderBytes, start < bytes.count else { return nil }
        var paths: [String] = []
        while let units = terminated(bytes, from: start) {
            if units.isEmpty { return paths.isEmpty ? nil : paths }
            guard paths.count < maximumPaths, let path = exact(units).flatMap(WindowsFilePath.normalizeReturnedPath) else { return nil }
            paths.append(path)
            start += (units.count + 1) * 2
        }
        return nil
    }

    private static func isLink(_ string: String) -> Bool {
        guard string.utf16.count < WindowsClipboardFormat.link.maximumBytes / 2, let colon = string.utf8.firstIndex(of: 58),
              !string.unicodeScalars.contains(where: { $0.value < 33 || $0.value == 127 || $0.properties.isWhitespace }) else { return false }
        let scheme = string[..<colon].lowercased(), rest = string[string.utf8.index(after: colon)...]
        guard scheme.utf8.count > 1, scheme != "file", !rest.isEmpty, scheme.utf8.first.map((97 ... 122).contains) == true,
              scheme.utf8.allSatisfy({ (97 ... 122).contains($0) || (48 ... 57).contains($0) || [43, 45, 46].contains($0) }) else { return false }
        guard ["http", "https"].contains(scheme) else { return true }
        return rest.hasPrefix("//") && rest.dropFirst(2).first.map { !"/?#:".contains($0) } == true
    }

    private static func bytes(_ units: [UInt16]) -> [UInt8] {
        var result: [UInt8] = []
        result.reserveCapacity(units.count * 2)
        for unit in units {
            result.append(UInt8(truncatingIfNeeded: unit))
            result.append(UInt8(unit >> 8))
        }
        return result
    }

    private static func terminated(_ bytes: [UInt8], from start: Int) -> [UInt16]? {
        var units: [UInt16] = []
        var index = start
        while index + 1 < bytes.count {
            let unit = UInt16(bytes[index]) | UInt16(bytes[index + 1]) << 8
            if unit == 0 { return units }
            units.append(unit)
            index += 2
        }
        return nil
    }

    private static func exact(_ units: [UInt16]) -> String? {
        let string = String(decoding: units, as: UTF16.self)
        return string.utf16.elementsEqual(units) ? string : nil
    }
}

#if os(Windows)
public final class WindowsSystemClipboard: WindowsClipboardBus {
    private static let firstRegisteredFormat: UINT = 0xC000
    private var window: HWND?
    private var isWriting = false

    public init() {}

    public var sequence: UInt32 { GetClipboardSequenceNumber() }

    public func open(writing: Bool) -> Bool {
        let name = Array("STATIC".utf16) + [0]
        guard let owner = CreateWindowExW(0, name, nil, 0, 0, 0, 0, 0, nil, nil, nil, nil) else { return false }
        guard OpenClipboard(owner) else {
            DestroyWindow(owner)
            return false
        }
        (window, isWriting) = (owner, writing)
        return true
    }

    public func close() -> UInt32? {
        defer {
            if let window { DestroyWindow(window) }
            window = nil
        }
        guard CloseClipboard() else { return nil }
        let completed = sequence
        return !isWriting || GetClipboardOwner() == window ? completed : nil
    }

    public func empty() -> Bool { EmptyClipboard() }

    public func formats() -> [WindowsClipboardFormat] {
        var result: [WindowsClipboardFormat] = []
        var identifier = EnumClipboardFormats(0)
        while identifier != 0 {
            if identifier == UINT(CF_UNICODETEXT) {
                result.append(.text)
            } else if identifier == UINT(CF_HDROP) {
                result.append(.files)
            } else if identifier >= Self.firstRegisteredFormat {
                var name = [UInt16](repeating: 0, count: 256)
                let count = Int(GetClipboardFormatNameW(identifier, &name, 256))
                if count > 0 { result.append(.named(String(decoding: name.prefix(count), as: UTF16.self))) }
            }
            identifier = EnumClipboardFormats(identifier)
        }
        return result
    }

    public func size(of format: WindowsClipboardFormat) -> Int {
        Self.identifier(format).map { Int(windows_clipboard_size($0)) } ?? 0
    }

    public func read(_ format: WindowsClipboardFormat, count: Int) -> [UInt8]? {
        guard let identifier = Self.identifier(format) else { return nil }
        var bytes = [UInt8](repeating: 0, count: count)
        return windows_clipboard_read(identifier, &bytes, Int64(count)) ? bytes : nil
    }

    public func write(_ bytes: [UInt8], as format: WindowsClipboardFormat) -> Bool {
        Self.identifier(format).map { windows_clipboard_write($0, bytes, Int64(bytes.count)) } ?? false
    }

    private static func identifier(_ format: WindowsClipboardFormat) -> UInt32? {
        switch format {
        case .text: return UInt32(CF_UNICODETEXT)
        case .files: return UInt32(CF_HDROP)
        case let .named(name):
            let identifier = RegisterClipboardFormatW(Array(name.utf16) + [0])
            return identifier == 0 ? nil : UInt32(identifier)
        }
    }
}
#endif
