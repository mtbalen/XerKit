import Foundation

/// A Primavera P6 export (.xer) as its tables, fields and rows of text, before any meaning is given to them.
///
/// The format is tab-separated lines: `ERMHDR` first, then for each table `%T` and its name, `%F` and its field
/// names, a `%R` line for each row, and `%E` at the very end. Text is in the exporting machine's code page
/// (Windows-1252, nearly always) or UTF-8. Rows are only indexed when the file is read and are split into fields
/// when they're used, so a 100 MB export with a dozen tables nobody looks at opens quickly.
public struct XerFile: Sendable {
    /// P6's version, from the header: "16.2", "19.12" and so on.
    public let version: String
    /// The day the file was exported, as the header gives it ("2021-11-10").
    public let exportDate: String
    /// Every field of the header line after `ERMHDR`: the version, the export date, then what P6 adds (the kind of
    /// export, the user, the database, the module and the currency).
    public let header: [String]
    /// The file's line ends were Windows' (CRLF, as P6 writes them) rather than Unix's (LF).
    public let usesCRLF: Bool
    /// The file ended with a line end after its last line.
    public let endsWithLineEnd: Bool
    /// The tables' names in the order the file gives them.
    public let tableNames: [String]
    let tablesByName: [String: XerTable]
    /// Empty lines between the header and the first table.
    var blankLinesAfterHeader = 0

    public subscript(table name: String) -> XerTable? { tablesByName[name] }
    public var tables: [XerTable] { tableNames.compactMap { tablesByName[$0] } }

    /// A table's rows, or none if the export doesn't have the table.
    public func rows(_ name: String) -> XerTable {
        tablesByName[name] ?? XerTable(name: name, fields: [], bytes: [], rows: [])
    }

    public init(contentsOf url: URL) throws {
        try self.init(data: Data(contentsOf: url, options: .mappedIfSafe))
    }

    public init(data: Data) throws {
        try self.init(bytes: [UInt8](data))
    }

    /// Reads an export: XER, or P6's XML (`APIBusinessObjects`), which is turned into the same tables; its header
    /// then gives "XML" for the version.
    public init(bytes: [UInt8]) throws {
        guard !bytes.isEmpty else { throw XerError.notXer }
        if P6XML.isXML(bytes) {
            self = try XerFile(bytes: [UInt8](P6XML.xer(from: Data(bytes))))
            return
        }
        var header: [String]?
        var names: [String] = []
        var tables: [String: XerTable] = [:]
        var current: (name: String, fields: [String], rows: [Range<Int>], blank: Int)?
        var blankAfterHeader = 0

        func close() {
            guard let table = current else { return }
            current = nil
            if let earlier = tables[table.name] {
                // A table given twice (not something P6 does) keeps the first's fields; rows that fit them are kept.
                if earlier.fields == table.fields {
                    tables[table.name] = XerTable(name: table.name, fields: table.fields, bytes: bytes,
                                                  rows: earlier.rowRanges + table.rows)
                }
                return
            }
            names.append(table.name)
            var made = XerTable(name: table.name, fields: table.fields, bytes: bytes, rows: table.rows)
            made.blankLinesAfter = table.blank
            tables[table.name] = made
        }

        var lineStart = bytes.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0
        let count = bytes.count
        let firstNewline = bytes.firstIndex(of: 0x0A)
        usesCRLF = firstNewline.map { $0 > 0 && bytes[$0 - 1] == 0x0D } ?? true
        endsWithLineEnd = bytes.last == 0x0A
        try bytes.withUnsafeBufferPointer { buffer in
            let base = buffer.baseAddress!
            while lineStart < count {
                let newline = memchr(base + lineStart, 0x0A, count - lineStart)
                let end = newline.map { UnsafePointer($0.assumingMemoryBound(to: UInt8.self)) - base } ?? count
                var contentEnd = end
                if contentEnd > lineStart, buffer[contentEnd - 1] == 0x0D { contentEnd -= 1 }
                defer { lineStart = end + 1 }
                guard contentEnd > lineStart else {
                    // Empty lines (not something P6 writes) are counted where they stand, to be written back.
                    if current != nil { current!.blank += 1 } else if header != nil && names.isEmpty { blankAfterHeader += 1 }
                    continue
                }

                let line = lineStart..<contentEnd
                let tab = memchr(base + lineStart, 0x09, contentEnd - lineStart)
                let markerEnd = tab.map { UnsafePointer($0.assumingMemoryBound(to: UInt8.self)) - base } ?? contentEnd
                let marker = buffer[lineStart..<markerEnd]
                let rest = min(markerEnd + 1, contentEnd)..<contentEnd

                if header == nil {
                    guard marker.elementsEqual("ERMHDR".utf8) else { throw XerError.notXer }
                    header = XerTable.split(bytes, rest).map { XerText.decode(bytes[$0]) }
                    continue
                }
                switch marker.count == 2 && marker.first == UInt8(ascii: "%") ? marker.last : nil {
                case UInt8(ascii: "T"):
                    close()
                    current = (XerText.decode(bytes[rest]).trimmingCharacters(in: .whitespaces), [], [], 0)
                case UInt8(ascii: "F"):
                    current?.fields = XerTable.split(bytes, rest).map { XerText.decode(bytes[$0]) }
                case UInt8(ascii: "R"):
                    current?.rows.append(rest)
                case UInt8(ascii: "E"):
                    close()
                default:
                    // A line that isn't a record carries on the row before it: a memo with a line break in it.
                    if let last = current?.rows.last {
                        current!.rows[current!.rows.count - 1] = last.lowerBound..<line.upperBound
                    }
                }
            }
        }
        close()
        guard let header else { throw XerError.notXer }
        self.header = header
        version = header.count > 0 ? header[0] : ""
        exportDate = header.count > 1 ? header[1] : ""
        tableNames = names
        tablesByName = tables
        blankLinesAfterHeader = blankAfterHeader
    }
}

public enum XerError: Error, CustomStringConvertible, Equatable {
    /// The file doesn't start with P6's `ERMHDR` line.
    case notXer
    /// The file has no table that a schedule needs.
    case missingTable(String)
    /// No project of that code (or none at all) is in the file.
    case noSuchProject(String)

    public var description: String {
        switch self {
        case .notXer: "not a Primavera P6 export: neither an XER file (starting ERMHDR) nor P6 XML (APIBusinessObjects)"
        case .missingTable(let name): "the export has no \(name) table"
        case .noSuchProject(let code): code.isEmpty ? "the export has no projects" : "no project \(code) in the export"
        }
    }
}

/// One of an export's tables: its fields and rows.
public struct XerTable: Sendable, RandomAccessCollection {
    public let name: String
    public let fields: [String]
    let fieldIndex: [String: Int]
    let bytes: [UInt8]
    let rowRanges: [Range<Int>]
    /// Empty lines after the table's rows.
    var blankLinesAfter = 0

    init(name: String, fields: [String], bytes: [UInt8], rows: [Range<Int>]) {
        self.name = name
        self.fields = fields
        var index: [String: Int] = [:]
        for (i, field) in fields.enumerated() where index[field] == nil { index[field] = i }
        fieldIndex = index
        self.bytes = bytes
        rowRanges = rows
    }

    public var startIndex: Int { 0 }
    public var endIndex: Int { rowRanges.count }
    public subscript(position: Int) -> XerRow { XerRow(table: self, values: Self.split(bytes, rowRanges[position])) }

    public func hasField(_ field: String) -> Bool { fieldIndex[field] != nil }

    static func split(_ bytes: [UInt8], _ range: Range<Int>) -> [Range<Int>] {
        var values: [Range<Int>] = []
        var start = range.lowerBound
        var i = range.lowerBound
        while i < range.upperBound {
            if bytes[i] == 0x09 {
                values.append(start..<i)
                start = i + 1
            }
            i += 1
        }
        values.append(start..<range.upperBound)
        return values
    }
}

/// A row of a table. Its values are decoded as they're asked for.
public struct XerRow: Sendable {
    let table: XerTable
    let values: [Range<Int>]

    /// The value of a field: nil if the table has no such field, empty if the row leaves it empty.
    public subscript(field: String) -> String? {
        guard let i = table.fieldIndex[field] else { return nil }
        return self[i]
    }

    /// The value at a position: nil past the end of the row (P6 can leave trailing fields off).
    public subscript(index: Int) -> String? {
        index < values.count ? XerText.decode(table.bytes[values[index]]) : nil
    }

    /// A field's value, or nil if the field is missing or empty.
    public func value(_ field: String) -> String? {
        guard let value = self[field], !value.isEmpty else { return nil }
        return value
    }

    public func number(_ field: String) -> Double? { value(field).flatMap(Double.init) }
    public func date(_ field: String) -> XerDate? { value(field).flatMap(XerDate.init) }
    public func flag(_ field: String) -> Bool { value(field) == "Y" }
}

/// Bytes to text: UTF-8 if they are UTF-8, else Windows-1252, which is what P6 writes on most machines.
enum XerText {
    static func decode(_ bytes: ArraySlice<UInt8>) -> String {
        if !bytes.contains(where: { $0 >= 0x80 }) { return String(decoding: bytes, as: UTF8.self) }
        if let text = String(bytes: bytes, encoding: .utf8) { return text }
        var scalars = String.UnicodeScalarView()
        for byte in bytes {
            let value = byte >= 0x80 && byte < 0xA0 ? windows1252[Int(byte - 0x80)] : UInt32(byte)
            scalars.append(Unicode.Scalar(value) ?? "\u{FFFD}")
        }
        return String(scalars)
    }

    /// 0x80 to 0x9F in Windows-1252; the five it leaves undefined keep their own values, as Windows does.
    static let windows1252: [UInt32] = [
        0x20AC, 0x81, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021,
        0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x8D, 0x017D, 0x8F,
        0x90, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014,
        0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x9D, 0x017E, 0x0178,
    ]
}
