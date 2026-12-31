import Foundation
import LoomCore
import LoomUI
import PlatformServices
@testable import RichTextEditorViews
import RichTextEditorCore
import XCTest

/// Writes what the Swift editor does, one JSON line per step, into RECORD_DIR.
final class RecordStepsTests: AppKitTestCase {
    private typealias Canvas = DocumentCanvasSession
    private struct Step {
        var doc = "a"
        let command: [String: Any]
        let run: (Canvas) -> Void
        /// For a command that names a block, which only the running editor knows.
        var resolve: ((Canvas) -> ([String: Any], (Canvas) -> Void)?)? = nil
    }

    private func json<T: Encodable>(_ value: T) -> Any {
        try! JSONSerialization.jsonObject(with: JSONEncoder().encode(value), options: [.fragmentsAllowed])
    }

    private func model(_ block: CanvasModelBlock) -> (String, Any) {
        switch block {
        case let .core(b): return (b.id.rawValue, json(b))
        case let .media(m):
            let value: [String: Any] = ["id": m.id.rawValue, "kind": m.kind.rawValue, "mediaID": m.mediaID, "spoiler": m.spoiler, "caption": json(m.caption)]
            return (m.id.rawValue, ["type": "appMedia", "value": value] as [String: Any])
        case let .mediaGroup(g):
            let value: [String: Any] = ["id": g.id.rawValue, "kind": g.kind.rawValue, "mediaIDs": g.mediaIDs, "spoilers": g.spoilers, "caption": json(g.caption)]
            return (g.id.rawValue, ["type": "appMediaGroup", "value": value] as [String: Any])
        }
    }

    private func line(_ value: Any) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes]), as: UTF8.self)
    }

    private final class Recorded {
        let canvas: Canvas
        let manager: UndoManager
        var known: [String: String] = [:]
        init(_ canvas: Canvas, _ manager: UndoManager) { (self.canvas, self.manager) = (canvas, manager) }
    }

    private func state(_ document: Recorded, _ doc: String, _ command: [String: Any], _ pasteboard: FakePasteboard) -> [String: Any] {
        let canvas = document.canvas, shown = canvas.currentModelBlocks().map(model)
        var changed: [Any] = []
        for (id, value) in shown where document.known[id] != line(value) { changed.append(value); document.known[id] = line(value) }
        var out: [String: Any] = ["doc": doc, "command": command, "order": shown.map { $0.0 }, "changed": changed,
                                  "anchor": canvas.anchor, "head": canvas.head, "undo": document.manager.canUndo, "redo": document.manager.canRedo]
        if !canvas.pendingFormatToggles.isEmpty { out["pending"] = canvas.pendingFormatToggles.map { "\($0)" }.sorted() }
        if let marked = canvas.markedTextState?.range { out["marked"] = [marked.location, marked.length] }
        if let table = canvas.tableSelection {
            out["table"] = ["block": table.table.rawValue, table.kind.isColumn ? "columns" : "rows": [table.kind.range.lowerBound, table.kind.range.upperBound]] as [String: Any]
        }
        if ["copy", "cut"].contains(command["do"] as? String) {
            let rich = pasteboard.richFragment.flatMap { try? JSONSerialization.jsonObject(with: $0) }
            out["pasteboard"] = ["text": pasteboard.string ?? "", "rich": rich ?? NSNull()] as [String: Any]
        }
        return out
    }

    private func record(_ name: String, _ documents: [String: [CanvasModelBlock]], _ steps: [Step], into folder: URL) {
        let pasteboard = FakePasteboard()
        var open: [String: Recorded] = [:], windows: [TestWindow] = [], lines: [String] = []
        for doc in documents.keys.sorted() {
            let canvas = Canvas()
            canvas.setModelBlocks(documents[doc]!, width: 400)
            canvas.frame = CGRect(x: 0, y: 0, width: 400, height: 600)
            windows.append(showInWindow(canvas.view))
            canvas.layoutSubtreeIfNeeded()
            canvas.pasteboard = pasteboard
            let manager = undoManager(canvas)
            manager.levelsOfUndo = 100
            open[doc] = Recorded(canvas, manager)
            lines.append(line(state(open[doc]!, doc, ["do": "start"], pasteboard)))
        }
        for step in steps {
            let document = open[step.doc]!, verb = step.command["do"] as! String
            var command = step.command, run = step.run
            if let resolve = step.resolve {
                guard let (named, resolved) = resolve(document.canvas) else { continue }
                command.merge(named) { $1 }
                run = resolved
            }
            if verb == "undo" || verb == "redo" { run(document.canvas) } else { edit(document.manager) { run(document.canvas) } }
            document.canvas.layoutSubtreeIfNeeded()
            if verb == "select" { (command["anchor"], command["head"]) = (document.canvas.anchor, document.canvas.head) }
            lines.append(line(state(document, step.doc, command, pasteboard)))
        }
        // The editor makes random ids: number them in the order they appear.
        var text = lines.joined(separator: "\n") + "\n", ids: [String] = []
        let uuid = try! NSRegularExpression(pattern: "[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}", options: [.caseInsensitive])
        for match in uuid.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)) {
            let id = (text as NSString).substring(with: match.range)
            if !ids.contains(id) { ids.append(id) }
        }
        for (index, id) in ids.enumerated() { text = text.replacingOccurrences(of: id, with: "new\(index + 1)") }
        try! text.write(to: folder.appendingPathComponent(name + ".jsonl"), atomically: true, encoding: .utf8)
        withExtendedLifetime(windows) {}
    }

    private func step(_ verb: String, _ arguments: [String: Any] = [:], _ run: @escaping (Canvas) -> Void) -> Step {
        Step(command: arguments.merging(["do": verb]) { $1 }, run: run)
    }
    private func action(_ name: String) -> Step { step(name) { _ = $0.performCommand(name + ":") } }
    private func type(_ text: String) -> Step { commit(text) }
    /// The Return key, the way the view hands it to the editor.
    private func enter(shift: Bool = false) -> Step {
        step("return", ["shift": shift]) { pressReturn($0, shift: shift, in: $0.view.window) }
    }
    private func tableMenu(_ action: String) -> Step { step("tableMenu", ["action": action]) { $0.performTableMenuAction(action) } }
    private func select(_ anchor: Int, _ head: Int) -> Step { step("select") { $0.selectedGlobalRange = (anchor, head) } }
    private func caret(_ box: Int, _ offset: Int = 0) -> Step {
        step("select") { c in let at = c.boxes[box].textStart + offset; c.setCaret(global: at) }
    }
    private func cellCaret(_ box: Int, _ row: Int, _ column: Int) -> Step {
        step("select") { c in c.setCaret(global: (c.boxes[box] as! TableBlockBox).cellTextStart(row: row, column: column)!) }
    }
    private func toggle(_ format: String) -> Step {
        step("toggle", ["format": format]) { c in
            switch format {
            case "bold": c.toggleBold()
            case "italic": c.toggleItalic()
            case "strikethrough": c.toggleStrikethrough()
            case "underline": c.toggleUnderline()
            case "spoiler": c.toggleSpoiler()
            default: c.toggleInlineCode()
            }
        }
    }
    private func list(_ marker: ListMarker?) -> Step { step("setList", ["marker": marker?.rawValue as Any? ?? NSNull()]) { $0.setList(marker) } }
    private var indent: Step { step("indent") { $0.indent() } }
    private var outdent: Step { step("outdent") { $0.outdent() } }
    private var undo: Step { step("undo") { _ = $0.performCommand("undo:") } }
    private var redo: Step { step("redo") { _ = $0.performCommand("redo:") } }
    private var copy: Step { action("copy") }
    private var paste: Step { action("paste") }
    private var cut: Step { step("cut") { $0.cut() } }
    private func collapse(_ box: Int, _ id: String) -> Step {
        step("toggleCollapsed", ["block": id]) { c in c.toggleCollapsed(box: c.boxes[box] as! BlockQuoteBox) }
    }
    private func selectTable(_ box: Int, rows: ClosedRange<Int>) -> Step {
        step("selectTable", ["rows": [rows.lowerBound, rows.upperBound]]) { c in c.selectTable(.rows(rows), in: c.boxes[box] as? TableBlockBox) }
    }
    private func selectTable(_ box: Int, columns: ClosedRange<Int>) -> Step {
        step("selectTable", ["columns": [columns.lowerBound, columns.upperBound]]) { c in c.selectTable(.columns(columns), in: c.boxes[box] as? TableBlockBox) }
    }
    private func link(_ url: String) -> Step { step("setLink", ["url": url]) { $0.setLink(url) } }
    private func mark(_ text: String) -> Step {
        step("mark", ["text": text, "selected": [(text as NSString).length, 0]]) {
            $0.mark(text, selecting: NSRange(location: (text as NSString).length, length: 0), replacing: NSRange(location: NSNotFound, length: 0))
        }
    }
    private func commit(_ text: String) -> Step { step("insertText", ["text": text]) { $0.insert(text, replacing: NSRange(location: NSNotFound, length: 0)) } }
    private func media(_ kind: RichTextEditorViews.MediaKind, _ id: String) -> Step { step("insertMedia", ["kind": kind.rawValue, "mediaID": id]) { $0.insertMediaBlock(kind: kind, mediaID: id) } }
    private func group(_ ids: [String]) -> Step { step("insertMediaGroup", ["kind": "collage", "mediaIDs": ids]) { $0.insertMediaGroup(kind: .collage, mediaIDs: ids) } }
    private func button(_ verb: String, _ button: ButtonRef) -> Step {
        step(verb, ["button": json(button)]) { c in if verb == "insertButtonRow" { c.insertButtonRow(with: button) } else { c.insertInlineButton(with: button) } }
    }

    private func blockID(_ c: Canvas, _ box: Int) -> BlockID { c.boxes[box].id }
    private func onBlock(_ verb: String, _ box: Int, _ arguments: [String: Any] = [:], _ run: @escaping (Canvas, BlockID) -> Void) -> Step {
        var made = step(verb, arguments) { _ in }
        made.resolve = { c in c.boxes.indices.contains(box) ? (["block": c.boxes[box].id.rawValue], { run($0, c.boxes[box].id) }) : nil }
        return made
    }
    private func at(_ verb: String, _ position: Int, _ run: @escaping (Canvas, Int) -> Void) -> Step { step(verb, ["at": position]) { run($0, position) } }

    private var mixed: [CanvasModelBlock] {
        [.core(para("a", "Alpha beta gamma")),
         .core(para("l1", "first item", list: ListMembership(marker: .bullet))),
         .core(para("l2", "second item", list: ListMembership(marker: .ordered, level: 1))),
         .core(.blockQuote(BlockQuote(id: BlockID("q"), children: [para("q1", "quoted line"), para("q2", "and another")]))),
         .core(codeBlock("c", language: "swift", "let x = 1")),
         .core(tableBlock([cell("a1", "One"), cell("b1", "Two")], [cell("a2", "Three"), cell("b2", "Four")])),
         .media(RichTextEditorViews.MediaBlock(id: BlockID("m"), kind: .image, mediaID: "photo", caption: [TextRun(text: "A caption")])),
         .core(para("z", "The end"))]
    }

    private var pool: [Step] {
        let moves = ["moveLeft", "moveRight", "moveUp", "moveDown", "moveWordLeft", "moveWordRight", "moveToBeginningOfDocument", "moveToEndOfDocument"].map(action)
        return moves + [enter(), enter(), enter(), enter(shift: true), tableMenu("addRowBelow"), tableMenu("deleteColumns"), tableMenu("addColumnLeft"), type("a"), type("word "), type("й"), type("🙂"), action("insertNewline"), action("deleteBackward"), action("deleteBackward"),
                        action("deleteForward"), action("insertTab"), action("insertBacktab"), toggle("bold"), toggle("italic"), toggle("spoiler"), toggle("inlineCode"),
                        list(.bullet), list(.ordered), list(.checklist), list(nil), indent, outdent,
                        step("setParagraphStyle", ["style": "heading2"]) { $0.setParagraphStyle(.heading2) },
                        step("setParagraphStyle", ["style": "body"]) { $0.setParagraphStyle(.body) },
                        step("quote") { $0.wrapInBlockQuote() }, step("codeBlock") { $0.makeCodeBlock() }, step("pullQuote") { $0.makePullQuote() },
                        step("insertTable", ["rows": 2, "columns": 2]) { $0.insertTable(rows: 2, columns: 2) },
                        step("insertTableRowBelow") { $0.insertTableRowBelow() }, step("insertTableColumnRight") { $0.insertTableColumnRight() },
                        step("deleteTableRow") { $0.deleteTableRow() }, step("deleteTableColumn") { $0.deleteTableColumn() },
                        media(.image, "p2"), group(["g1", "g2"]), copy, cut, paste, paste, link("https://telegram.org"), mark("にほん"), commit("日本"),
                        action("selectAll"), undo, undo, undo, redo]
    }

    func testRandom() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["RECORD_DIR"], let seed = environment["RECORD_SEED"].flatMap(UInt64.init) else { throw XCTSkip("RECORD_SEED is not set") }
        var random = seed &* 0x9E3779B97F4A7C15
        func next(_ bound: Int) -> Int { random = random &* 6364136223846793005 &+ 1442695040888963407; return Int((random >> 33) % UInt64(bound)) }
        let commands = pool
        var steps: [Step] = []
        for _ in 0 ..< 40 {
            if next(3) == 0 {
                let a = next(100_000), b = next(100_000), caret = next(2) == 0
                steps.append(step("select") { c in
                    let size = c.lastRenderableGlobal() + 1
                    let x = a % size, y = caret ? x : b % size
                    c.selectedGlobalRange = (min(x, y), max(x, y))
                })
            }
            steps.append(commands[next(commands.count)])
        }
        record(String(format: "random%03d", Int(seed)), ["a": mixed], steps, into: URL(fileURLWithPath: path))
    }

    func testRecord() throws {
        guard let path = ProcessInfo.processInfo.environment["RECORD_DIR"] else { throw XCTSkip("RECORD_DIR is not set") }
        let folder = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func core(_ blocks: [Block]) -> [CanvasModelBlock] { blocks.map { .core($0) } }
        func one(_ name: String, _ blocks: [CanvasModelBlock], _ steps: [Step]) { record(name, ["a": blocks], steps, into: folder) }
        let two = core([para("a", "Alpha beta"), para("b", "Gamma")])
        let three = core([para("a", "Alpha beta"), para("b", "Gamma delta"), para("c", "Epsilon")])
        let table = core([para("a", "Above"), tableBlock([cell("a1", "One"), cell("b1", "Two")], [cell("a2", "Three"), cell("b2", "Four")]), para("z", "Below")])
        let quote = core([para("a", "Above"), .blockQuote(BlockQuote(id: BlockID("q"), children: [para("q1", "First line"), para("q2", "Second line"), para("q3", "Third line")])), para("z", "Below")])

        one("paragraphs", two, [caret(0, 5), type("!"), action("insertNewline"), type("new"), action("deleteBackward"), select(1, 4), toggle("bold"),
                                toggle("spoiler"), undo, redo, caret(1), action("deleteBackward"), undo])
        one("undo-across-blocks", three, [select(7, 27), action("deleteBackward"), undo, redo, undo, select(3, 20), type("X"), undo, redo,
                                          select(1, 33), toggle("italic"), list(.bullet), undo, undo])
        one("lists", two, [caret(0), list(.ordered), caret(0, 10), action("insertNewline"), indent, type("sub"), action("insertNewline"),
                           action("insertNewline"), outdent, list(.checklist), undo, undo])
        one("styles", two, [caret(0), step("setParagraphStyle", ["style": "heading1"]) { $0.setParagraphStyle(.heading1) }, caret(1),
                            step("quote") { $0.wrapInBlockQuote() }, action("insertNewline"), type("in quote"), step("codeBlock") { $0.makeCodeBlock() },
                            type("x = 1"), undo, undo])
        one("quote-collapsed", quote, [collapse(1, "q"), caret(0, 5), type("."), collapse(1, "q"), undo, undo, undo, redo, caret(2), action("deleteBackward"), undo])
        one("quote-collapsed-across", quote, [collapse(1, "q"), select(1, 12), action("deleteBackward"), undo, caret(2), action("deleteBackward"), undo, redo])
        one("table", table, [cellCaret(1, 0, 0), type("X"), step("insertTableRowBelow") { $0.insertTableRowBelow() },
                             step("insertTableColumnRight") { $0.insertTableColumnRight() },
                             step("setColumnAlignment", ["alignment": "center"]) { $0.setTableColumnAlignment(.center) },
                             selectTable(1, rows: 1 ... 1), step("deleteTableRow") { $0.deleteTableRow() }, undo, redo,
                             selectTable(1, columns: 0 ... 0), copy, caret(2), paste, undo])
        one("media", two, [caret(0, 10), media(.image, "m1"), type("caption"), group(["m2", "m3"]), action("deleteBackward"), action("deleteBackward"),
                           undo, undo, redo, select(3, 14), action("deleteBackward"), undo])
        one("buttons", two, [caret(0, 10), button("insertButtonRow", ButtonRef(label: [TextRun(text: "Open")], action: .url("https://t.me"))), caret(0, 2),
                             button("insertInlineButton", ButtonRef(label: [TextRun(text: "Go")], action: .disabled)), undo, undo, redo])
        one("clipboard", two, [select(1, 8), copy, caret(1, 5), paste, select(1, 14), cut, paste, undo, select(1, 5), link("https://telegram.org"), undo])
        one("marked", two, [caret(0, 5), mark("かん"), mark("かんじ"), commit("漢字"), undo, redo])
        one("formats", two, [select(1, 6), toggle("bold"), toggle("italic"), toggle("underline"), toggle("strikethrough"), toggle("inlineCode"), toggle("bold"),
                             link("https://telegram.org"), step("removeLink") { $0.removeLink() }, caret(1, 5), toggle("bold"), type(" bold"), toggle("bold"), type(" plain"), undo, undo])
        one("pull-quote", two, [caret(0, 3), step("pullQuote") { $0.makePullQuote() }, type("!"), action("insertNewline"), type("author"),
                                action("deleteBackward"), undo, undo, redo])
        one("table-columns", two, [caret(1, 5), step("insertTable", ["rows": 2, "columns": 3]) { $0.insertTable(rows: 2, columns: 3) }, type("a"),
                                   step("insertTableRowAbove") { $0.insertTableRowAbove() }, step("insertTableColumnLeft") { $0.insertTableColumnLeft() },
                                   type("b"), step("deleteTableColumn") { $0.deleteTableColumn() }, action("insertNewline"), type("c"),
                                   select(1, 20), action("deleteBackward"), undo, undo, undo, redo])
        var other: [Step] = []
        for (doc, next) in [("a", [select(1, 8), copy]), ("b", [caret(0, 3), paste, undo, redo]), ("a", [select(4, 16), cut]), ("b", [caret(1), paste]),
                            ("a", [undo]), ("b", [undo])] as [(String, [Step])] {
            other += next.map { var step = $0; step.doc = doc; return step }
        }
        record("paste-between-documents", ["a": three, "b": core([para("x", "Other text"), para("y", "End")])], other, into: folder)
        let caretIn = { (box: Int, offset: Int) in self.caret(box, offset) }
        func key(_ name: String) -> Step { action(name) }
        one("navigation", mixed, [caretIn(0, 3), key("moveRight"), key("moveLeft"), key("moveWordRight"), key("moveWordRight"), key("moveWordLeft"), key("moveDown"), key("moveDown"), key("moveDown"),
                                   key("moveDown"), key("moveDown"), key("moveDown"), key("moveDown"), key("moveDown"), key("moveDown"), key("moveDown"), key("moveUp"), key("moveUp"),
                                   key("moveToEndOfDocument"), key("moveLeft"), key("moveToBeginningOfDocument"), key("moveRight"), key("selectAll")])
        one("selection", mixed, [at("selectWord", 3) { $0.selectWord(at: $1) }, type("W"), at("selectParagraph", 20) { $0.selectParagraph(at: $1) }, type("P"), step("selectAll") { $0.selectAllText() },
                                  action("deleteBackward"), undo, redo, undo])
        one("list-levels", mixed, [caret(1, 5), indent, indent, indent, outdent, outdent, outdent, outdent, action("insertTab"), action("insertBacktab"), caret(2, 0), action("deleteBackward"), action("deleteBackward"),
                                    onBlock("toggleChecklist", 1) { c, _ in if let box = c.boxes[1] as? BlockBox { c.toggleChecklist(box) } }, caret(1, 0), list(.checklist),
                                    onBlock("toggleChecklist", 1) { c, _ in if let box = c.boxes[1] as? BlockBox { c.toggleChecklist(box) } }, undo, undo])
        var styles: [Step] = []
        for name in ["title", "heading1", "heading2", "heading3", "body"] {
            if let style = ParagraphStyleName(rawValue: name) { styles += [step("setParagraphStyle", ["style": name]) { $0.setParagraphStyle(style) }, type("."), action("insertNewline")] }
        }
        one("paragraph-styles", two, [caret(0, 5)] + styles + [undo, undo, undo])
        one("code-block", mixed, [caret(4, 3), type("yz"), action("insertNewline"), type("  indented"), action("insertTab"), toggle("bold"),
                                   step("setCodeBlockLanguage", ["language": "rust"]) { $0.setCodeBlockLanguage("rust") }, action("insertNewline"), action("insertNewline"), action("insertNewline"),
                                   select(1, 1), step("codeBlock") { $0.makeCodeBlock() }, undo, undo, undo])
        one("quotes", mixed, [caret(3, 0), type("in "), action("insertNewline"), action("insertNewline"), action("insertNewline"), type("out"), caret(0, 6), step("pullQuote") { $0.makePullQuote() }, type("!"),
                              select(1, 30), step("quote") { $0.wrapInBlockQuote() }, undo, undo, undo, redo])
        one("table-cells", table, [cellCaret(1, 0, 0), action("insertTab"), type("t"), action("insertTab"), type("u"), action("insertBacktab"), action("insertNewline"), type("v"),
                                    action("moveUp"), action("moveDown"), action("moveRight"), action("moveLeft"), action("deleteBackward"), action("deleteForward"),
                                    cellCaret(1, 1, 1), action("insertTab"), type("new row"), undo, undo, redo,
                                    selectTable(1, columns: 1 ... 1), step("deleteTableSelection", ["columns": true]) { $0.deleteTableSelection(columns: true) }, undo,
                                    selectTable(1, rows: 0 ... 1), action("deleteBackward"), undo])
        one("table-across-cells", table, [step("select") { c in let box = c.boxes[1] as! TableBlockBox; c.selectedGlobalRange = (box.cellTextStart(row: 0, column: 0)! + 1, box.cellTextStart(row: 1, column: 1)! + 2) },
                                           type("Z"), undo, step("select") { c in c.selectedGlobalRange = (2, (c.boxes[1] as! TableBlockBox).cellTextStart(row: 1, column: 0)!) },
                                           action("deleteBackward"), undo, cellCaret(1, 0, 1), step("toggleTableBordered") { $0.toggleTableBordered() },
                                           step("toggleTableCompact") { $0.toggleTableCompact() }, undo])
        one("media-group", two, [caret(0, 10), group(["m1", "m2", "m3"]),
                                  onBlock("setMediaSpoiler", 1, ["tile": 1, "spoiler": true]) { $0.setMediaSpoiler(blockID: $1, tileIndex: 1, spoiler: true) },
                                  onBlock("removeCollageTile", 1, ["index": 0]) { $0.removeCollageTile(group: $1, index: 0) },
                                  onBlock("addMediaToGroup", 1, ["mediaIDs": ["m4"]]) { $0.addMediaToGroup(groupID: $1, mediaIDs: ["m4"]) },
                                  onBlock("setMediaGroupKind", 1, ["kind": "slideshow"]) { $0.setMediaGroupKind(groupID: $1, kind: .slideshow) },
                                  onBlock("removeMedia", 1) { $0.removeMediaBlock(id: $1) }, undo, undo, undo, redo])
        one("media-single", mixed, [caret(6, 9), type(" more"), action("insertNewline"), type("after"), caret(6, 0), action("deleteBackward"),
                                     onBlock("setMediaSpoiler", 6, ["spoiler": true]) { $0.setMediaSpoiler(blockID: $1, tileIndex: nil, spoiler: true) },
                                     onBlock("convertMediaToGroup", 6, ["mediaIDs": ["m5"]]) { $0.convertMediaToGroup(blockID: $1, addingMediaIDs: ["m5"]) }, undo, undo])
        one("inline-atoms", two, [caret(0, 5), step("insertEmoji", ["id": "5368324170671202286", "altText": "🙂"]) { $0.insertEmoji(id: "5368324170671202286", altText: "🙂") }, type("x"),
                                   step("insertFormula", ["latex": "a^2"]) { $0.insertFormula(latex: "a^2") }, action("moveLeft"), action("moveLeft"), action("deleteBackward"), action("deleteBackward"), undo, undo])
        one("marked-over-selection", mixed, [select(1, 6), mark("に"), mark("にほ"), commit("日本"), undo, cellCaret(5, 0, 0), mark("zh"), commit("中"), caret(3, 2), mark("한"), type("글"), undo])
        one("after-collapsed-quote", quote, [collapse(1, "q"), caret(2, 2), type("after"), action("insertNewline"), type("more"), action("deleteBackward"), caret(0, 1), type("before"), caret(2, 3), type("x"), undo, redo])
        one("after-table", table, [caret(2, 2), type("after"), action("insertNewline"), type("more"), cellCaret(1, 1, 1), type("inside"), caret(2, 1), type("y"), action("deleteBackward"), undo, redo])
        one("after-code-and-pull-quote", [.core(codeBlock("c", language: "swift", "let a = 1")), .core(para("p", "Quote me")), .core(para("z", "Tail"))],
            [caret(1, 0), step("pullQuote") { $0.makePullQuote() }, type("A "), action("insertNewline"), type("Author"), caret(2, 2), type("after"), caret(0, 3), type("x"), caret(2, 1), type("y"), undo, undo])
        func typed(_ text: String) -> [Step] { text.map { type(String($0)) } }
        one("return-paragraph", two, [caret(0, 5), enter(), type("x"), enter(), enter(), type("y"), enter(shift: true), caret(1, 0), enter(), caret(2, 5), enter(), type("end"), select(2, 9), enter(), undo, undo, redo])
        one("return-list", two, [caret(0), list(.ordered), caret(0, 10), enter(), type("second"), enter(), enter(), type("out"), caret(0, 5), enter(), indent, caret(1, 0), enter(shift: true), list(.checklist), enter(), enter(), enter(), undo, undo])
        one("return-code", mixed, [caret(4, 3), enter(), type("z"), enter(), enter(), enter(), type("below"), caret(4, 0), enter(shift: true), type("after"), undo, undo, undo])
        one("return-quote", quote, [caret(1, 0), step("select") { c in c.setCaret(global: (c.boxes[1] as! BlockQuoteBox).children.boxes[0].textStart + 5) }, enter(), type("q"),
                                    enter(), enter(), enter(), type("outside"), step("select") { c in c.setCaret(global: (c.boxes[1] as! BlockQuoteBox).children.boxes[0].textStart) }, enter(shift: true), undo, undo, undo])
        one("return-pull-quote", two, [caret(0, 3), step("pullQuote") { $0.makePullQuote() }, enter(), type("a"), enter(), enter(), type("b"), caret(0, 0), enter(shift: true), type("c"), undo, undo, undo])
        one("return-cell-and-caption", [.core(tableBlock([cell("a1", "One"), cell("b1", "Two")])), .media(RichTextEditorViews.MediaBlock(id: BlockID("m"), kind: .image, mediaID: "photo", caption: [TextRun(text: "A caption")])), .core(para("z", "End"))],
            [cellCaret(0, 0, 0), enter(), type("v"), enter(), enter(shift: true), type("w"), caret(1, 4), enter(), type("c"), enter(shift: true), type("d"), undo, undo, redo])
        one("delete-code", mixed, [caret(4, 5), action("deleteBackward"), action("deleteBackward"), action("deleteForward"), undo, caret(4, 0), action("deleteBackward"), action("deleteBackward"), caret(4, 2), select(1, 1),
                                   step("select") { c in c.setCaret(global: c.boxes[4].leafRegions()[0].globalStart) }, type("py"), action("deleteBackward"), undo, undo, undo])
        one("delete-pull-quote", [.core(para("a", "Quote me please")), .core(para("z", "Tail"))],
            [caret(0, 0), step("pullQuote") { $0.makePullQuote() }, caret(0, 5), action("deleteBackward"), action("deleteForward"), type("Q"), caret(0, 0), action("deleteBackward"), caret(1, 0), action("deleteBackward"), action("deleteBackward"), undo, undo, undo, redo])
        one("undo-after-typing", two, [caret(0, 5)] + typed("abc de") + [undo, redo, action("deleteBackward"), action("deleteBackward"), action("deleteBackward"), undo, caret(1, 5)] + typed("fg") + [caret(1, 2)] + typed("hi") + [undo, undo, undo, undo, redo, redo])
        one("undo-limit", two, [caret(0, 5)] + Array(repeating: enter(), count: 105) + Array(repeating: undo, count: 104))
        one("table-menu", table, [selectTable(1, rows: 0 ... 0), tableMenu("addRowBelow"), selectTable(1, rows: 1 ... 1), tableMenu("addRowAbove"), selectTable(1, columns: 1 ... 1), tableMenu("addColumnRight"),
                                  selectTable(1, columns: 0 ... 0), tableMenu("addColumnLeft"), selectTable(1, columns: 0 ... 1), tableMenu("alignRight"), selectTable(1, rows: 1 ... 2), tableMenu("deleteRows"),
                                  selectTable(1, columns: 1 ... 1), tableMenu("deleteColumns"), selectTable(1, rows: 0 ... 0), tableMenu("borders"), selectTable(1, rows: 0 ... 0), tableMenu("compact"), undo, undo, undo, redo])
        record("paste-blocks-between-documents", ["a": mixed, "b": two], [
            step("selectAll") { $0.selectAllText() }, copy,
            Step(doc: "b", command: ["do": "select"], run: { $0.setCaret(global: $0.boxes[0].textStart + 5) }),
            Step(doc: "b", command: ["do": "paste"], run: { _ = $0.performCommand("paste:") }),
            Step(doc: "b", command: ["do": "undo"], run: { _ = $0.performCommand("undo:") }),
            Step(doc: "b", command: ["do": "redo"], run: { _ = $0.performCommand("redo:") }),
            step("select") { c in c.selectedGlobalRange = (c.boxes[3].nodeStart + 3, c.boxes[5].nodeStart + 5) }, cut,
            Step(doc: "b", command: ["do": "paste"], run: { _ = $0.performCommand("paste:") }),
            undo], into: folder)
    }

    // MARK: Keys that depend on how lines break

    /// Where each line of each text starts, in UTF-16 from the start of that text.
    private func lines(_ c: Canvas) -> [[String: Any]] {
        c.allLeafRegions().map { region in
            var starts: [Int] = []
            region.layout.flow.visitLines { line in
                starts.append(min(region.length, line.paragraphStart + line.range.location))
                return true
            }
            // The flow reports no fragment for the empty line after a last new line.
            if region.layout.attributedString.string.hasSuffix("\n"), starts.last != region.length { starts.append(region.length) }
            return ["at": region.globalStart, "starts": starts]
        }
    }

    /// What the layout answers about the caret before the key up or down.
    private func vertical(_ c: Canvas, down: Bool) -> [String: Any] {
        let head = c.head, here = c.caretRect(forGlobal: head)
        let place = c.verticalPosition(from: head, down: down), there = c.caretRect(forGlobal: place)
        var out: [String: Any] = ["place": place, "atEdge": place == head || (down ? there.maxY <= here.maxY + 0.5 : there.minY >= here.minY - 0.5)]
        if let box = c.resolveBox(at: head)?.box {
            out["firstLine"] = here.minY <= c.caretRect(forGlobal: box.textStart).minY + 0.5
            out["lastLine"] = here.maxY >= box.textOrigin.y + box.textLayout.boundingHeight - 1.0
        }
        return out
    }

    private func line(_ verb: String) -> Step {
        var made = step(verb) { _ in }
        made.resolve = { c in
            c.layoutSubtreeIfNeeded()
            var named: [String: Any] = ["lines": self.lines(c)]
            if verb.hasPrefix("moveUp") || verb.hasPrefix("moveDown") {
                // The x the editor keeps between presses of up and down, or the caret's.
                named["x"] = Double(c.verticalGoal ?? c.caretRect(forGlobal: c.head).midX)
                named["vertical"] = self.vertical(c, down: verb.hasPrefix("moveDown"))
            }
            return (named, { _ = $0.performCommand(verb + ":") })
        }
        return made
    }

    private var lineKeys: [Step] {
        ["moveUp", "moveDown", "moveToBeginningOfLine", "moveToEndOfLine"].flatMap { [line($0), line($0 + "AndModifySelection")] }
    }

    private var long: String { "The quick brown fox jumps over the lazy dog while the five boxing wizards jump quickly past a sphinx of black quartz, judging my vow." }

    private var wrapped: [CanvasModelBlock] {
        [.core(para("a", long)),
         .core(para("h", "A heading that is long enough to take a second line on this page", style: .heading2)),
         .core(para("l", long, list: ListMembership(marker: .bullet))),
         .core(para("e")),
         .core(.blockQuote(BlockQuote(id: BlockID("q"), children: [para("q1", long), para("q2", "short")]))),
         .core(codeBlock("c", language: "swift", "let first = 1\n\nlet aMuchLongerName = first + first + first + first + first + first + first\nend")),
         .core(tableBlock([cell("a1", long), cell("b1", "Two")], [cell("a2", "Three"), cell("b2", "Four and then some more words to wrap")])),
         .media(RichTextEditorViews.MediaBlock(id: BlockID("m"), kind: .image, mediaID: "photo", caption: [TextRun(text: long)])),
         .core(para("z", "Emoji 🙂🙂 and にほんご にほんご にほんご にほんご にほんご にほんご にほんご にほんご end"))]
    }

    func testLines() throws {
        guard let path = ProcessInfo.processInfo.environment["RECORD_DIR"] else { throw XCTSkip("RECORD_DIR is not set") }
        let folder = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func one(_ name: String, _ blocks: [CanvasModelBlock], _ steps: [Step]) { record("lines-" + name, ["a": blocks], steps, into: folder) }
        func times(_ count: Int, _ verb: String) -> [Step] { (0 ..< count).map { _ in line(verb) } }
        one("down-and-up", wrapped, [caret(0, 12)] + times(40, "moveDown") + times(40, "moveUp"))
        one("from-the-end", wrapped, [caret(0, 60)] + times(25, "moveDown") + [caret(8, 30)] + times(25, "moveUp"))
        var ends: [Step] = []
        for box in [0, 1, 2, 3, 5, 7, 8] {
            ends += [caret(box, box == 3 ? 0 : 7), line("moveToEndOfLine"), line("moveToEndOfLine"), line("moveToBeginningOfLine"), line("moveToBeginningOfLine"),
                     line("moveDown"), line("moveToEndOfLine"), line("moveDown"), line("moveDown"), line("moveUp")]
        }
        one("line-ends", wrapped, ends)
        one("extending", wrapped, [caret(0, 20)] + times(6, "moveDownAndModifySelection") + times(8, "moveUpAndModifySelection")
            + [line("moveToEndOfLineAndModifySelection"), line("moveToBeginningOfLineAndModifySelection"), line("moveDown"),
               caret(2, 30), line("moveToEndOfLineAndModifySelection"), line("moveDownAndModifySelection"), line("moveUp"), line("moveDown")])
        var cells: [Step] = []
        for (row, column) in [(0, 0), (0, 1), (1, 0), (1, 1)] {
            cells += [cellCaret(6, row, column)] + times(5, "moveDown") + [cellCaret(6, row, column)] + times(5, "moveUp")
        }
        one("table", wrapped, cells)
        let short = [CanvasModelBlock.core(para("h", "Head", style: .heading2))]
        one("edges", short, [caret(0, 2)] + times(3, "moveUp") + times(4, "moveDown"))
        one("trapped", [.core(codeBlock("c", "one\ntwo"))], [caret(0, 1)] + times(3, "moveUp") + [caret(1, 1)] + times(4, "moveDown"))
    }

    func testLinesRandom() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["RECORD_DIR"], let seed = environment["RECORD_SEED"].flatMap(UInt64.init) else { throw XCTSkip("RECORD_SEED is not set") }
        var random = seed &* 0x9E3779B97F4A7C15
        func next(_ bound: Int) -> Int { random = random &* 6364136223846793005 &+ 1442695040888963407; return Int((random >> 33) % UInt64(bound)) }
        let keys = lineKeys
        let commands = keys + keys + keys + [action("moveLeft"), action("moveRight"), type("a"), type("word "), enter(), action("deleteBackward")]
        var steps: [Step] = []
        for _ in 0 ..< 40 {
            if next(6) == 0 {
                let a = next(100_000)
                steps.append(step("select") { c in let x = a % (c.lastRenderableGlobal() + 1); c.selectedGlobalRange = (x, x) })
            }
            steps.append(commands[next(commands.count)])
        }
        record(String(format: "lines-random%02d", Int(seed)), ["a": wrapped], steps, into: URL(fileURLWithPath: path))
    }
}
