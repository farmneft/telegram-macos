#if os(Windows)
import Foundation
import PlatformServices
import PlatformWindows
import WinSDK
import XCTest

final class WindowsClipboardInteropTests: XCTestCase {
    private var previous: PlatformServicing!
    private var board: PlatformPasteboard { Platform.current.pasteboard }
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Clipboard \(UUID().uuidString)")

    override func setUpWithError() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["CI"] != nil || environment["TELEGRAM_CLIPBOARD_TESTS"] == "1", "Replaces the user's clipboard")
        previous = Platform.current
        Platform.install(Platform.headless(pasteboard: WindowsGeneralPasteboard()))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        guard let previous else { return }
        board.clearContents()
        Platform.install(previous)
        try? FileManager.default.removeItem(at: folder)
    }

    private func start(_ script: String) throws -> (process: Process, output: Pipe) {
        let system = ProcessInfo.processInfo.environment["SystemRoot"] ?? "C:\\Windows", process = Process(), output = Pipe()
        let prelude = "$ErrorActionPreference='Stop'; $ProgressPreference='SilentlyContinue'; Add-Type -AssemblyName System.Windows.Forms;"
            + "function Text($b) { [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($b)) };"
            + "function Encoded($s) { [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($s)) };"
        let command = Data((prelude + script).utf16.flatMap { [UInt8(truncatingIfNeeded: $0), UInt8($0 >> 8)] }).base64EncodedString()
        process.executableURL = URL(fileURLWithPath: system + "\\System32\\WindowsPowerShell\\v1.0\\powershell.exe")
        process.arguments = ["-NoProfile", "-NonInteractive", "-STA", "-EncodedCommand", command]
        process.standardOutput = output
        try process.run()
        return (process, output)
    }

    private func run(_ script: String) throws -> [String] {
        let (process, output) = try start(script)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        return String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).map(String.init)
    }

    private func encoded(_ string: String) -> String { Data(string.utf8).base64EncodedString() }
    private func decoded(_ line: String) -> String? { Data(base64Encoded: line).flatMap { String(data: $0, encoding: .utf8) } }

    private func makeFiles() throws -> [URL] {
        try ["z 🎨.txt", "a%20#1.txt", "東京.txt"].map { name in
            let file = folder.appendingPathComponent(name)
            try Data(name.utf8).write(to: file)
            return file
        }
    }

    func testAnotherProcessReadsOurText() throws {
        XCTAssertTrue(board.copy("one\ntwo 👩‍👩‍👧 🦋 東京 e\u{301}"))
        XCTAssertEqual(try run("Encoded (Get-Clipboard -Raw)").map(decoded), ["one\r\ntwo 👩‍👩‍👧 🦋 東京 e\u{301}"])
        XCTAssertEqual(board.string(forType: .string), "one\ntwo 👩‍👩‍👧 🦋 東京 e\u{301}")
    }

    func testWeReadTheTextOfAnotherProcess() throws {
        let count = board.changeCount
        _ = try run("Set-Clipboard -Value (Text '\(encoded("one\r\ntwo 👩‍👩‍👧 🦋 東京"))')")
        XCTAssertGreaterThan(board.changeCount, count)
        XCTAssertEqual(board.string(forType: .string), "one\ntwo 👩‍👩‍👧 🦋 東京")
        XCTAssertFalse(board.setString("late", forType: .string))
        XCTAssertEqual(board.types.first, .string)
    }

    func testAnotherProcessReadsOurFilesInOrder() throws {
        let files = try makeFiles()
        XCTAssertTrue(board.writeFileURLs(files + [files[0]]))
        let names = try run("foreach ($file in (Get-Clipboard -Format FileDropList)) { Encoded ($file.Name + '|' + $file.Exists) }").map(decoded)
        XCTAssertEqual(names, (files + [files[0]]).map { $0.lastPathComponent + "|True" })
    }

    func testWeReadTheFilesOfAnotherProcessInOrder() throws {
        let files = try makeFiles(), paths = try files.map { try XCTUnwrap(windowsPath($0)) }
        _ = try run("Set-Clipboard -LiteralPath @(\(paths.map { "(Text '\(encoded($0))')" }.joined(separator: ",")))")
        let found = try XCTUnwrap(board.filePaths)
        XCTAssertEqual(found.map { $0.split(separator: "\\").last.map(String.init) }, files.map(\.lastPathComponent))
        XCTAssertEqual(try board.pasteboardItems.map { try Data(contentsOf: XCTUnwrap($0.fileURL)) }, files.map { Data($0.lastPathComponent.utf8) })
    }

    private func windowsPath(_ url: URL) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: true).map { String($0.path.dropFirst()).replacingOccurrences(of: "/", with: "\\") }
    }

    func testPicturesCrossProcessesByteForByte() throws {
        board.clearContents()
        XCTAssertTrue(board.setData(ClipboardFixture.png, forType: .png))
        XCTAssertEqual(try run("[Convert]::ToBase64String([Windows.Forms.Clipboard]::GetData('PNG').ToArray())"), [ClipboardFixture.png.base64EncodedString()])
        XCTAssertEqual(board.data(forType: .png), ClipboardFixture.png)
        board.clearContents()
        _ = try run("$data = New-Object Windows.Forms.DataObject; $bytes = [Convert]::FromBase64String('\(ClipboardFixture.png.base64EncodedString())');"
            + "$data.SetData('PNG', $false, (New-Object IO.MemoryStream(,$bytes))); [Windows.Forms.Clipboard]::SetDataObject($data, $true)")
        XCTAssertTrue(board.canReadImage)
        XCTAssertEqual(board.data(forType: .png), ClipboardFixture.png)
    }

    func testAnotherProcessReadsOurLinkAndOurMarkForSecrets() throws {
        board.declareTypes([.url, .concealed])
        XCTAssertTrue(board.setString("https://telegram.org/?q=🦋", forType: .url))
        XCTAssertEqual(try run("Encoded (Get-Clipboard -Raw); [Windows.Forms.Clipboard]::ContainsData('ExcludeClipboardContentFromMonitorProcessing')").map { decoded($0) ?? $0 },
                       ["https://telegram.org/?q=🦋", "True"])
        XCTAssertEqual(board.string(forType: .url), "https://telegram.org/?q=🦋")
    }

    func testTextThatItsOwnerRendersLateIsReadWithoutCountingAChange() throws {
        let (process, output) = try start("[Windows.Forms.Clipboard]::SetDataObject((Text '\(encoded("late 🦋"))'), $false); [Console]::Out.WriteLine('ready');"
            + "$end = (Get-Date).AddSeconds(20); while ((Get-Date) -lt $end) { [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 5 }")
        defer {
            process.terminate()
            process.waitUntilExit()
        }
        XCTAssertTrue(String(decoding: output.fileHandleForReading.availableData, as: UTF8.self).contains("ready"))
        let count = board.changeCount
        XCTAssertEqual(board.string(forType: .string), "late 🦋")
        XCTAssertEqual(board.changeCount, count)
    }

    func testAClipboardHeldByAnotherWindowIsReportedBusy() throws {
        XCTAssertTrue(board.copy("kept"))
        let held = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0), done = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            let name = Array("STATIC".utf16) + [0]
            let window = CreateWindowExW(0, name, nil, 0, 0, 0, 0, 0, nil, nil, nil, nil)
            XCTAssertTrue(OpenClipboard(window))
            held.signal()
            release.wait()
            CloseClipboard()
            DestroyWindow(window)
            done.signal()
        }
        held.wait()
        XCTAssertNil(board.string(forType: .string))
        XCTAssertFalse(board.copy("lost"))
        release.signal()
        done.wait()
        XCTAssertEqual(board.string(forType: .string), "kept")
    }

    func testHandlesReturnToTheirBaseline() throws {
        let files = try makeFiles()
        func handles() -> [DWORD] {
            var kernel: DWORD = 0
            GetProcessHandleCount(GetCurrentProcess(), &kernel)
            return [kernel, GetGuiResources(GetCurrentProcess(), 1), GetGuiResources(GetCurrentProcess(), 0)]
        }
        func cycle(_ index: Int) {
            board.declareTypes([.png, .string, .url])
            XCTAssertTrue(board.setData(ClipboardFixture.png, forType: .png))
            XCTAssertTrue(board.setString("cycle \(index) 🦋", forType: .string))
            XCTAssertTrue(board.setString("https://telegram.org/\(index)", forType: .url))
            XCTAssertEqual(board.data(forType: .png), ClipboardFixture.png)
            XCTAssertEqual(board.string(forType: .string), "cycle \(index) 🦋")
            XCTAssertTrue(board.writeFileURLs(files))
            XCTAssertEqual(board.filePaths?.count, files.count)
        }
        (0 ..< 5).forEach(cycle)
        let returned = (0 ..< 3).contains { _ in
            let before = handles()
            (0 ..< 100).forEach(cycle)
            let after = handles()
            print("clipboard: 100 cycles, kernel/user/GDI handles \(before) -> \(after)")
            return zip(before, after).allSatisfy { $0 >= $1 }
        }
        XCTAssertTrue(returned)
    }
}
#endif
