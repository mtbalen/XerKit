/// A user-defined field: a column a P6 database has added to activities, WBS, resources, assignments or projects.
public struct UserFieldType: Sendable, Hashable {
    public let id: String
    /// The table it's on: "TASK", "PROJWBS", "RSRC", "TASKRSRC", "PROJECT" and so on.
    public let table: String
    /// The title P6 shows ("udf_type_label"), which values are keyed and matched by; its internal name if it has none.
    public let title: String
    /// P6's type: "FT_TEXT", "FT_START_DATE", "FT_END_DATE", "FT_INT", "FT_FLOAT_2_DECIMALS", "FT_MONEY",
    /// "FT_STATICTYPE" (an indicator) or "FT_CODE".
    public let dataType: String
}

/// A user-defined field's value.
public enum UserFieldValue: Sendable, Hashable, Codable, CustomStringConvertible {
    case text(String)
    case number(Double)
    case date(XerDate)
    /// A value from the field's own list of codes.
    case code(String)

    public var description: String {
        switch self {
        case .text(let text), .code(let text): text
        case .number(let number): Format.number(number)
        case .date(let date): date.dayText
        }
    }

    /// Reads a UDFVALUE row as its field's type says it's kept.
    init?(_ row: XerRow, type: UserFieldType?, codes: [String: String]) {
        if let code = row.value("udf_code_id") {
            self = .code(codes[code] ?? code)
            return
        }
        switch type?.dataType ?? "" {
        case "FT_START_DATE", "FT_END_DATE":
            guard let date = row.date("udf_date") else { return nil }
            self = .date(date)
        case "FT_INT", "FT_FLOAT_2_DECIMALS", "FT_MONEY", "FT_FLOAT":
            guard let number = row.number("udf_number") else { return nil }
            self = .number(number)
        default:
            if let text = row.value("udf_text") { self = .text(text) }
            else if let number = row.number("udf_number") { self = .number(number) }
            else if let date = row.date("udf_date") { self = .date(date) }
            else { return nil }
        }
    }
}
