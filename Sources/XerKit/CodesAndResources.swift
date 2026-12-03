/// An activity code's value on an activity: "Area" set to "L2", say, described as "Level 2".
public struct ActivityCodeValue: Sendable, Hashable, Codable {
    /// The code's name ("Area"): what values are compared by between programmes.
    public let type: String
    /// The value's short name ("L2").
    public let value: String
    public let description: String

    public init(type: String, value: String, description: String) {
        self.type = type
        self.value = value
        self.description = description
    }
}

/// An activity code: its name, where it applies, and its values.
public struct ActivityCodeType: Sendable, Hashable {
    public let id: String
    public let name: String
    /// Global, EPS or project ("AS_Global", "AS_EPS", "AS_Project").
    public let scope: String
    /// The project it belongs to, for a project code.
    public let projectID: String?
    public let values: [ActivityCodeValue]
}

public struct Resource: Sendable, Hashable {
    public let id: String
    /// The Resource ID people see ("rsrc_short_name"): what resources are matched by between programmes.
    public let code: String
    public let name: String
    /// Labour, nonlabour or material ("RT_Labor", "RT_Equip", "RT_Mat").
    public let type: String
    /// The resource's own calendar, on which its assignments are scheduled in resource-dependent activities.
    public let calendarID: String?
    public let parentID: String?
    /// Its rates over time, earliest first.
    public let rates: [ResourceRate]

    public init(id: String, code: String, name: String, type: String, calendarID: String? = nil, parentID: String? = nil,
                rates: [ResourceRate] = []) {
        self.id = id
        self.rates = rates
        self.code = code
        self.name = name
        self.type = type
        self.calendarID = calendarID
        self.parentID = parentID
    }
}

extension Resource {
    /// The price per unit in force on a date, at one of P6's five price levels (1 to 5).
    public func price(on date: XerDate, level: Int = 1) -> Double? {
        let rate = rates.last { ($0.start ?? XerDate(minutes: .min)) <= date } ?? rates.first
        guard let rate, (1...rate.prices.count).contains(level) else { return nil }
        return rate.prices[level - 1]
    }
}

/// A resource's rate from a date: its five prices per unit and the most it can do in an hour.
public struct ResourceRate: Sendable, Hashable {
    public let start: XerDate?
    /// Price per unit, price per unit 2 … 5.
    public let prices: [Double]
    public let maxUnitsPerHour: Double?

    public init(start: XerDate?, prices: [Double], maxUnitsPerHour: Double? = nil) {
        self.start = start
        self.prices = prices
        self.maxUnitsPerHour = maxUnitsPerHour
    }
}

/// A role: a kind of resource ("Site engineer"), which an assignment can name with or without a resource.
public struct Role: Sendable, Hashable {
    public let id: String
    /// The Role ID people see ("role_short_name").
    public let code: String
    public let name: String
    public let parentID: String?
    /// Price per unit, price per unit 2 … 5; empty if the export has no rates for it.
    public let prices: [Double]

    public init(id: String, code: String, name: String, parentID: String? = nil, prices: [Double] = []) {
        self.id = id
        self.prices = prices
        self.code = code
        self.name = name
        self.parentID = parentID
    }
}

/// How an assignment's units are spread over its duration: the percentage used in each twentieth of it.
public struct ResourceCurve: Sendable, Hashable {
    public let id: String
    public let name: String
    public let isDefault: Bool
    /// P6's 21 points, at 0%, 5% … 100% of the duration.
    public let percentages: [Double]

    public init(id: String, name: String, isDefault: Bool = false, percentages: [Double] = []) {
        self.id = id
        self.name = name
        self.isDefault = isDefault
        self.percentages = percentages
    }
}

/// A resource or role on an activity: its units (hours, for labour) and costs, budgeted, actual and remaining, its
/// dates and the curve its units follow.
public struct ResourceAssignment: Sendable, Hashable {
    public let id: String
    public let resourceID: String?
    /// The resource's Resource ID, or its internal id in brackets if the export doesn't include it.
    public let resourceCode: String?
    public let roleID: String?
    public let roleCode: String?
    /// The curve the units follow; none means P6's default, spread evenly.
    public let curveID: String?
    public let curveName: String?
    public let budgetedUnits: Double
    public let actualUnits: Double
    public let remainingUnits: Double
    public let budgetedCost: Double
    public let actualCost: Double
    public let remainingCost: Double
    /// The price per unit the assignment's costs are worked out at.
    public let pricePerUnit: Double?
    /// Which of the resource's (or role's) five prices it uses: "COST_PER_QTY", "COST_PER_QTY2" … in P6's terms.
    public let rateType: String?
    /// Where its price comes from: the resource ("ST_Rsrc"), the role ("ST_Role") or typed in ("ST_Override").
    public let rateSource: String?
    public let actualStart: XerDate?
    public let actualFinish: XerDate?
    public let remainingStart: XerDate?
    public let remainingFinish: XerDate?
    public let plannedStart: XerDate?
    public let plannedFinish: XerDate?
    /// User-defined fields on the assignment, by their titles.
    public let userFields: [String: UserFieldValue]

    public init(id: String = "", resourceID: String?, resourceCode: String?, roleID: String? = nil,
                roleCode: String? = nil, curveID: String? = nil, curveName: String? = nil,
                budgetedUnits: Double = 0, actualUnits: Double = 0, remainingUnits: Double = 0,
                budgetedCost: Double = 0, actualCost: Double = 0, remainingCost: Double = 0,
                pricePerUnit: Double? = nil, rateType: String? = nil, rateSource: String? = nil,
                actualStart: XerDate? = nil, actualFinish: XerDate? = nil,
                remainingStart: XerDate? = nil, remainingFinish: XerDate? = nil,
                plannedStart: XerDate? = nil, plannedFinish: XerDate? = nil,
                userFields: [String: UserFieldValue] = [:]) {
        self.id = id
        self.resourceID = resourceID
        self.resourceCode = resourceCode
        self.roleID = roleID
        self.roleCode = roleCode
        self.curveID = curveID
        self.curveName = curveName
        self.budgetedUnits = budgetedUnits
        self.actualUnits = actualUnits
        self.remainingUnits = remainingUnits
        self.budgetedCost = budgetedCost
        self.actualCost = actualCost
        self.remainingCost = remainingCost
        self.pricePerUnit = pricePerUnit
        self.rateType = rateType
        self.rateSource = rateSource
        self.actualStart = actualStart
        self.actualFinish = actualFinish
        self.remainingStart = remainingStart
        self.remainingFinish = remainingFinish
        self.plannedStart = plannedStart
        self.plannedFinish = plannedFinish
        self.userFields = userFields
    }

    /// What the assignment is matched by between programmes: its Resource ID, or "role" and its Role ID when it names
    /// only a role.
    public var key: String { resourceCode ?? roleCode.map { "role \($0)" } ?? "[\(id)]" }

    /// Actual plus remaining: what the assignment is now expected to take in all.
    public var unitsAtCompletion: Double { actualUnits + remainingUnits }
    public var costAtCompletion: Double { actualCost + remainingCost }
    public var start: XerDate? { actualStart ?? remainingStart ?? plannedStart }
    public var finish: XerDate? { actualFinish ?? remainingFinish ?? plannedFinish }
}
