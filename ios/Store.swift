import Foundation
import Security
import SwiftUI

struct Access: Codable {
    let origin: URL
    let key: String
}

enum Vault {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "fr.sillage.budget",
        kSecAttrAccount as String: "server-access"
    ]

    static func read() -> Access? {
        var request = query
        request[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(Access.self, from: data)
    }

    static func save(_ access: Access) throws {
        let data = try JSONEncoder().encode(access)
        let attributes = [kSecValueData as String: data]
        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw AppError.message("Impossible d’enregistrer la clé dans le trousseau.") }
    }

    static func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw AppError.message("Impossible de supprimer la clé du trousseau.")
        }
    }
}

enum AppError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let value): value }
    }
}

struct API {
    let access: Access
    private struct Failure: Decodable { let message: String }

    func request<T: Decodable>(_ path: String, method: String = "GET", data: [String: Any]? = nil) async throws -> T {
        let url = access.origin.appendingPathComponent("api").appendingPathComponent(path)
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 90)
        request.httpMethod = method
        request.setValue("Bearer " + access.key, forHTTPHeaderField: "Authorization")
        if let data {
            request.httpBody = try JSONSerialization.data(withJSONObject: data)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (body, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw AppError.message("Réponse serveur invalide.") }
        guard (200..<300).contains(response.statusCode) else {
            let failure = try? JSONDecoder().decode(Failure.self, from: body)
            throw AppError.message(failure?.message ?? "Serveur temporairement indisponible.")
        }
        return try JSONDecoder().decode(T.self, from: body)
    }
}

@MainActor
final class BudgetStore: ObservableObject {
    @Published private(set) var access: Access?
    @Published private(set) var snapshot: Snapshot
    @Published private(set) var busy = false
    @Published var notice: String?
    @Published var banks: [Institution] = []

    private struct SyncResult: Decodable { let snapshot: Snapshot; let message: String? }
    private struct Link: Decodable { let url: URL }
    private static let demoKey = "demo-snapshot"

    init() {
        let storedAccess = Vault.read()
        access = storedAccess
        snapshot = storedAccess == nil ? Self.demoSnapshot() : Snapshot()
    }

    private static func demoSnapshot() -> Snapshot {
        guard let data = UserDefaults.standard.data(forKey: demoKey),
              let stored = try? JSONDecoder().decode(Snapshot.self, from: data) else { return .demo }
        return stored
    }

    private func persistDemo() {
        if let data = try? JSONEncoder().encode(snapshot) {
            UserDefaults.standard.set(data, forKey: Self.demoKey)
        }
    }

    private func perform(_ action: () async throws -> Void) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do { try await action() }
        catch let error as AppError { notice = error.localizedDescription }
        catch { notice = "Connexion momentanément indisponible. Réessayez dans quelques instants." }
    }

    func load() async {
        guard let access else { return }
        await perform { snapshot = try await API(access: access).request("snapshot") }
    }

    func configure(address: String, key: String) async {
        await perform {
            guard let url = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
                  url.scheme == "https", url.host != nil, url.user == nil, url.password == nil,
                  url.query == nil, url.fragment == nil,
                  ["", "/", "/functions/v1/sillage", "/functions/v1/sillage/"].contains(url.path),
                  key.count >= 32 else { throw AppError.message("Saisissez une adresse HTTPS et une clé d’accès valide.") }
            let candidate = Access(origin: url, key: key)
            let data: Snapshot = try await API(access: candidate).request("snapshot")
            try Vault.save(candidate)
            access = candidate
            snapshot = data
            banks = []
        }
    }

    func demoMode() {
        guard !busy else { return }
        do {
            try Vault.remove()
            access = nil
            snapshot = Self.demoSnapshot()
            banks = []
        } catch { notice = error.localizedDescription }
    }

    func loadBanks() async {
        guard let access else { return }
        await perform {
            banks = try await API(access: access).request("banks")
            banks.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }

    func connect(_ institution: Institution, open: (URL) -> Void) async {
        guard let access else { return }
        await perform {
            let result: Link = try await API(access: access).request(
                "connect", method: "POST", data: ["name": institution.name, "country": institution.country]
            )
            open(result.url)
        }
    }

    func returned(_ url: URL) async {
        guard url.scheme == "sillage-budget", url.host == "bank-return", access != nil else { return }
        let result = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "result" }
        guard result?.value == "ok" else {
            notice = "Autorisation bancaire interrompue. Vous pouvez relancer la connexion."
            return
        }
        await load()
        await synchronize()
    }

    func synchronize() async {
        guard let access else { return }
        await perform {
            let result: SyncResult = try await API(access: access).request("sync", method: "POST")
            snapshot.accounts = result.snapshot.accounts
            snapshot.transactions = result.snapshot.transactions
            snapshot.connections = result.snapshot.connections
            snapshot.limits = result.snapshot.limits
            notice = result.message
        }
    }

    func edit(_ operation: Operation, category: Category, excluded: Bool) async {
        if let access {
            await perform {
                let fresh: Snapshot = try await API(access: access).request("transaction", method: "PATCH",
                    data: ["id": operation.id, "category": category.rawValue, "excluded": excluded])
                snapshot.transactions = fresh.transactions
            }
        } else if let index = snapshot.transactions.firstIndex(where: { $0.id == operation.id }) {
            snapshot.transactions[index].category = category
            snapshot.transactions[index].excluded = excluded
            persistDemo()
        }
    }

    func limit(_ cents: Int, for category: Category, month: String) async {
        if let access {
            await perform {
                let fresh: Snapshot = try await API(access: access).request("limit", method: "PUT",
                    data: ["month": month, "category": category.rawValue, "amount": cents])
                snapshot.limits = fresh.limits
            }
        } else {
            snapshot.limits[month, default: [:]][category.rawValue] = cents == 0 ? nil : cents
            persistDemo()
        }
    }
}
