import SwiftUI

enum AssistantMarkdown {
    static func render(_ source: String) -> AttributedString {
        guard let document = try? AttributedString(markdown: source), !document.characters.isEmpty else {
            return AttributedString(source)
        }
        var result = AttributedString()
        var precedingItem: Int?
        var table = MarkdownTable()
        for (intent, range) in document.runs[\.presentationIntent] {
            var block = AttributedString(document[range])
            if let cell = TableCell(intent) {
                table.append(block, at: cell)
                continue
            }
            table.flush(into: &result)
            var item: Int?
            var ordinal: Int?
            var ordered = false
            var indent = 0
            for component in intent?.components ?? [] {
                switch component.kind {
                case .header(let level):
                    block.font = level <= 2 ? .title3.bold() : .headline
                case .listItem(let number):
                    if item == nil { item = component.identity; ordinal = number }
                case .orderedList, .unorderedList:
                    if indent == 0, case .orderedList = component.kind { ordered = true }
                    indent += 1
                case .codeBlock:
                    block.font = .system(.body, design: .monospaced)
                default:
                    break
                }
            }
            if !result.characters.isEmpty {
                result += AttributedString(item != nil && precedingItem != nil ? "\n" : "\n\n")
            }
            if let item, item != precedingItem, let ordinal {
                let prefix = String(repeating: "  ", count: max(0, indent - 1)) + (ordered ? "\(ordinal). " : "• ")
                result += AttributedString(prefix)
            }
            result += block
            precedingItem = item
        }
        table.flush(into: &result)
        return result
    }

    private struct TableCell {
        let tableID: Int
        let rowID: Int
        let column: Int
        let header: Bool

        init?(_ intent: PresentationIntent?) {
            var tableID: Int?
            var rowID: Int?
            var column: Int?
            var header = false
            for component in intent?.components ?? [] {
                switch component.kind {
                case .table: tableID = component.identity
                case .tableRow: rowID = component.identity
                case .tableHeaderRow: rowID = component.identity; header = true
                case .tableCell(let index): column = index
                default: break
                }
            }
            guard let tableID, let rowID, let column else { return nil }
            self.tableID = tableID
            self.rowID = rowID
            self.column = column
            self.header = header
        }
    }

    private struct MarkdownTable {
        private var headers: [Int: AttributedString] = [:]
        private var rows = AttributedString()
        private var lastRow: Int?
        private var tableID: Int?

        mutating func append(_ value: AttributedString, at cell: TableCell) {
            if cell.tableID != tableID {
                appendHeaderIfEmpty()
                tableID = cell.tableID
                headers.removeAll()
                lastRow = nil
            }
            if cell.header {
                headers[cell.column] = value
                return
            }
            if !rows.characters.isEmpty {
                rows += AttributedString(lastRow == cell.rowID ? "\n" : "\n\n")
            }
            if var title = headers[cell.column], !title.characters.isEmpty {
                title.font = .body.bold()
                rows += title
                rows += AttributedString(": ")
            }
            rows += value
            lastRow = cell.rowID
        }

        private mutating func appendHeaderIfEmpty() {
            guard lastRow == nil, !headers.isEmpty else { return }
            let header = headers.sorted { $0.key < $1.key }.map { String($0.value.characters) }.joined(separator: " · ")
            if !rows.characters.isEmpty { rows += AttributedString("\n\n") }
            rows += AttributedString(header)
        }

        mutating func flush(into output: inout AttributedString) {
            guard tableID != nil else { return }
            appendHeaderIfEmpty()
            if !output.characters.isEmpty { output += AttributedString("\n\n") }
            output += rows
            self = MarkdownTable()
        }
    }
}


struct AssistantMessageText: View, Equatable {
    let source: String
    let mine: Bool

    var body: some View {
        Text(mine ? AttributedString(source) : AssistantMarkdown.render(source))
    }
}
