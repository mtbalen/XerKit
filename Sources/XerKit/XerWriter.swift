import Foundation

/// Writes a P6 export (.xer): an existing one with tables replaced, added or taken out, or a new one table by table.
///
/// Tables kept from a file are copied byte for byte, and its line ends kept, so an untouched export is written back
/// exactly as it was read.
/// Tables given as text are written in the encoding asked for: Windows-1252, as P6 writes and expects on most
/// machines (characters it lacks become "?"), or UTF-8.
public struct XerWriter: Sendable {
    public enum Encoding: Sendable { case windows1252, utf8 }

    /// The header line's fields after `ERMHDR`.
    public var header: [String]
    /// Windows line ends (CRLF), as P6 writes them; Unix ones (LF) if false. An existing file's are kept.
    public var usesCRLF = true
    /// A line end after `%E`, as P6 writes it.
    public var endsWithLineEnd = true
    var tables: [Table] = []
    var blankLinesAfterHeader = 0

    enum Rows: Sendable {
        case copied(bytes: [UInt8], ranges: [Range<Int>])
        case text([[String]])
    }

    struct Table: Sendable {
        var name: String
        var fields: [String]
        var rows: Rows
        /// Empty lines after it, as the file read had them.
        var blankLinesAfter = 0
    }

    /// A new export, empty until tables are added. The header is what P6 writes: version, date, the kind of export,
    /// the user's login and name, the database, the module and the currency.
    public init(version: String = "19.12", exportDate: String, user: String = "admin",
                database: String = "dbxDatabaseNoName", currency: String = "GBP") {
        header = [version, exportDate, "Project", user, user, database, "Project Management", currency]
    }

    /// An existing export, to change.
    public init(_ file: XerFile) {
        header = file.header
        usesCRLF = file.usesCRLF
        endsWithLineEnd = file.endsWithLineEnd
        blankLinesAfterHeader = file.blankLinesAfterHeader
        tables = file.tables.map {
            Table(name: $0.name, fields: $0.fields, rows: .copied(bytes: $0.bytes, ranges: $0.rowRanges),
                  blankLinesAfter: $0.blankLinesAfter)
        }
    }

    public var tableNames: [String] { tables.map(\.name) }

    /// Puts a table in, replacing one of the same name where it stands, or else adding it at the end.
    public mutating func setTable(_ name: String, fields: [String], rows: [[String]]) {
        let table = Table(name: name, fields: fields, rows: .text(rows))
        if let i = tables.firstIndex(where: { $0.name == name }) { tables[i] = table } else { tables.append(table) }
    }

    public mutating func removeTable(_ name: String) {
        tables.removeAll { $0.name == name }
    }

    /// The export's bytes, with P6's CRLF line ends and `%E` at the end.
    public func data(encoding: Encoding = .windows1252) -> Data {
        var out: [UInt8] = []
        out.reserveCapacity(tables.reduce(0) { total, table in
            if case .copied(_, let ranges) = table.rows { return total + ranges.reduce(0) { $0 + $1.count + 5 } }
            return total + 1024
        })
        func text(_ string: String) { out += Self.encode(string, encoding) }
        func end() { out += usesCRLF ? [0x0D, 0x0A] : [0x0A] }
        text("ERMHDR\t" + header.map(Self.clean).joined(separator: "\t"))
        end()
        for _ in 0..<blankLinesAfterHeader { end() }
        for table in tables {
            text("%T\t" + Self.clean(table.name))
            end()
            text("%F\t" + table.fields.map(Self.clean).joined(separator: "\t"))
            end()
            switch table.rows {
            case .copied(let bytes, let ranges):
                for range in ranges {
                    out += [UInt8(ascii: "%"), UInt8(ascii: "R"), 0x09]
                    out += bytes[range]
                    end()
                }
            case .text(let rows):
                for row in rows {
                    text("%R\t" + row.map(Self.clean).joined(separator: "\t"))
                    end()
                }
            }
            for _ in 0..<table.blankLinesAfter { end() }
        }
        text("%E")
        if endsWithLineEnd { end() }
        return Data(out)
    }

    public func write(to url: URL, encoding: Encoding = .windows1252) throws {
        try data(encoding: encoding).write(to: url, options: .atomic)
    }

    /// A value can't hold a tab, which would split it; line breaks are kept, as P6 keeps them in memos.
    static func clean(_ value: String) -> String { value.replacingOccurrences(of: "\t", with: " ") }

    static func encode(_ string: String, _ encoding: Encoding) -> [UInt8] {
        switch encoding {
        case .utf8: return Array(string.utf8)
        case .windows1252:
            var bytes: [UInt8] = []
            bytes.reserveCapacity(string.utf8.count)
            for scalar in string.unicodeScalars {
                let value = scalar.value
                if value < 0x80 || (value >= 0xA0 && value <= 0xFF) {
                    bytes.append(UInt8(value))
                } else if let i = XerText.windows1252.firstIndex(of: value) {
                    bytes.append(UInt8(0x80 + i))
                } else {
                    bytes.append(UInt8(ascii: "?"))
                }
            }
            return bytes
        }
    }
}

extension XerTable {
    /// Every row as text, in field order: the start of a table to change and write back with `XerWriter`.
    public var textRows: [[String]] { map { row in (0..<fields.count).map { row[$0] ?? "" } } }
}
