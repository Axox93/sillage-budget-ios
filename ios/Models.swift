import Foundation

enum Category: String, CaseIterable, Identifiable, Codable {
    case groceries, dining, transport, home, leisure, shopping, other
    var id: String { rawValue }

    var name: String {
        switch self {
        case .groceries: "Courses"
        case .dining: "Restaurants"
        case .transport: "Transport"
        case .home: "Logement"
        case .leisure: "Loisirs"
        case .shopping: "Achats"
        case .other: "Autres"
        }
    }

    var icon: String {
        switch self {
        case .groceries: "basket"
        case .dining: "fork.knife"
        case .transport: "tram"
        case .home: "house"
        case .leisure: "ticket"
        case .shopping: "bag"
        case .other: "ellipsis"
        }
    }
}

struct Account: Codable, Identifiable {
    let id: String
    let name: String
    let bank: String
    let balance: Int?
    let syncedAt: String?
}

struct Operation: Codable, Identifiable {
    let id: String
    let accountId: String
    let date: String
    let label: String
    let amount: Int
    var category: Category
    var excluded: Bool
}

struct Institution: Codable, Identifiable {
    let name: String
    let country: String
    var id: String { country + ":" + name }
}

struct Connection: Codable, Identifiable {
    let id: String
    let name: String
    let country: String
    let expiresAt: String
    let expired: Bool
    let syncedAt: String?
    var institution: Institution { Institution(name: name, country: country) }
}

struct Snapshot: Codable {
    var accounts: [Account] = []
    var transactions: [Operation] = []
    var connections: [Connection] = []
    var limits: [String: [String: Int]] = [:]
    var mode: String?
    var bankingConfigured: Bool?

    func spending(month: String, category: Category? = nil) -> Int {
        transactions.filter {
            $0.date.hasPrefix(month + "-") && $0.amount < 0 && !$0.excluded &&
            (category == nil || $0.category == category)
        }.reduce(0) { $0 - $1.amount }
    }
}

enum Display {
    static let french = Locale(identifier: "fr_FR")
    static var month: String { dateKey(Date(), format: "yyyy-MM") }

    static func dateKey(_ date: Date, format: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = format
        return formatter.string(from: date)
    }

    static func monthLabel(_ key: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = french
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        guard let date = formatter.date(from: key + "-01") else { return key }
        formatter.dateFormat = "MMMM yyyy"
        return formatter.string(from: date).capitalized(with: french)
    }

    static func money(_ cents: Int) -> String {
        (Decimal(cents) / 100).formatted(.currency(code: "EUR").locale(french))
    }

    static func cents(_ input: String) -> Int? {
        let normalized = input.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        guard normalized.range(of: #"^\d+(\.\d{1,2})?$"#, options: .regularExpression) != nil,
              let value = Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX")),
              value <= 1_000_000 else { return nil }
        return NSDecimalNumber(decimal: value * 100).intValue
    }

    static func timestamp(_ value: String) -> String {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = iso.date(from: value) ?? ISO8601DateFormatter().date(from: value)
        return date?.formatted(.dateTime.day().month(.abbreviated).hour().minute().locale(french)) ?? value
    }
}

extension Snapshot {
    static var demo: Snapshot {
        let month = Display.month
        let day = Calendar.current.component(.day, from: Date())
        let items: [(String, String, Int, Category, Int)] = [
            ("Monoprix", "daily", -6240, .groceries, 0),
            ("Café des Arts", "daily", -1850, .dining, 1),
            ("Navigo", "daily", -8880, .transport, 2),
            ("Virement employeur", "daily", 265000, .other, 3),
            ("Librairie du quartier", "daily", -2490, .leisure, 4),
            ("Loyer", "daily", -79000, .home, 5),
            ("Marché du dimanche", "daily", -3710, .groceries, 6),
            ("Virement épargne", "daily", -15000, .other, 7),
            ("Virement épargne", "saving", 15000, .other, 7)
        ]
        let operations = items.enumerated().map { index, item in
            Operation(id: String(index), accountId: item.1,
                      date: month + String(format: "-%02d", max(1, day - item.4)),
                      label: item.0, amount: item.2, category: item.3, excluded: item.0 == "Virement épargne")
        }
        return Snapshot(
            accounts: [
                Account(id: "daily", name: "Compte courant", bank: "Banque de démonstration", balance: 243650, syncedAt: nil),
                Account(id: "saving", name: "Épargne", bank: "Banque de démonstration", balance: 580000, syncedAt: nil)
            ],
            transactions: operations,
            limits: [month: ["groceries": 28000, "dining": 16000, "transport": 8500, "home": 80000]]
        )
    }
}
