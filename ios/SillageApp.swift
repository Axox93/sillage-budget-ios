import SwiftUI

private let lagoon = Color(red: 0.02, green: 0.36, blue: 0.33)
private let night = Color(red: 0.05, green: 0.19, blue: 0.20)
private let mist = Color(red: 0.91, green: 0.96, blue: 0.94)

@main
struct SillageApp: App {
    @StateObject private var store = BudgetStore()

    var body: some Scene {
        WindowGroup {
            Dashboard(store: store)
                .environment(\.locale, Locale(identifier: "fr_FR"))
                .tint(lagoon)
                .task { await store.load() }
                .onOpenURL { url in Task { await store.returned(url) } }
        }
    }
}

struct Dashboard: View {
    @ObservedObject var store: BudgetStore
    @Environment(\.openURL) private var openURL
    @State private var tab = 0
    @State private var month = Display.month
    @State private var account: String?
    @State private var category: Category?
    @State private var selectedOperation: Operation?
    @State private var selectedBudget: Category?
    @State private var settings = false
    @State private var bankPicker = false

    private var data: Snapshot { store.snapshot }

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack { home }
                .tabItem { Label("Accueil", systemImage: "square.grid.2x2") }.tag(0)
            NavigationStack { operations }
                .tabItem { Label("Opérations", systemImage: "list.bullet.rectangle") }.tag(1)
            NavigationStack { budgets }
                .tabItem { Label("Budgets", systemImage: "chart.bar.xaxis") }.tag(2)
            NavigationStack { accounts }
                .tabItem { Label("Comptes", systemImage: "wallet.bifold") }.tag(3)
        }
        .sheet(item: $selectedOperation) { operation in
            OperationEditor(store: store, operation: operation)
        }
        .sheet(item: $selectedBudget) { category in
            LimitEditor(store: store, category: category, month: month,
                        current: data.limits[month]?[category.rawValue])
        }
        .sheet(isPresented: $settings) { ServerSettings(store: store) }
        .sheet(isPresented: $bankPicker) {
            NavigationStack {
                List(store.banks) { bank in
                    Button(bank.name) {
                        bankPicker = false
                        Task { await connect(bank) }
                    }
                }
                .overlay {
                    if store.busy { ProgressView() }
                    else if store.banks.isEmpty {
                        ContentUnavailableView("Aucune banque disponible", systemImage: "building.columns")
                    }
                }
                .navigationTitle("Choisir une banque")
                .toolbar { Button("Fermer") { bankPicker = false } }
                .task { await store.loadBanks() }
            }
        }
        .alert("Sillage", isPresented: Binding(
            get: { store.notice != nil }, set: { if !$0 { store.notice = nil } }
        )) { Button("OK", role: .cancel) { store.notice = nil } }
        message: { Text(store.notice ?? "") }
        .onChange(of: store.access == nil) { _, _ in
            account = nil
            category = nil
            month = Display.month
        }
    }

    private func connect(_ institution: Institution) async {
        await store.connect(institution) { url in openURL(url) }
    }

    private var home: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if store.access == nil || data.mode == "sandbox" {
                    Label(store.access == nil ? "Mode démo" : "Banques de test", systemImage: "circle.dotted")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .foregroundStyle(night)
                        .background(mist, in: Capsule())
                }
                VStack(alignment: .leading, spacing: 8) {
                    Label("Solde total", systemImage: "wallet.bifold")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white.opacity(0.82))
                    let balances = data.accounts.compactMap(\.balance)
                    Text(balances.isEmpty ? "—" : Display.money(balances.reduce(0, +)))
                        .font(.system(.largeTitle, design: .rounded, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                    if !balances.isEmpty && balances.count != data.accounts.count {
                        Text("Certains soldes sont indisponibles").font(.caption).foregroundStyle(.white)
                    } else {
                        Text("\(data.accounts.count) compte(s)").font(.caption).foregroundStyle(.white)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(22)
                .background(LinearGradient(colors: [night, lagoon], startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: RoundedRectangle(cornerRadius: 24))
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Dépenses du mois").font(.headline)
                        Text(Display.monthLabel(Display.month)).font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(Display.money(data.spending(month: Display.month))).font(.title3.bold()).monospacedDigit()
                }
                let caps = data.limits[Display.month] ?? [:]
                if !caps.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("Budgets").font(.headline)
                            Spacer()
                            Button("Voir mes budgets") { month = Display.month; tab = 2 }.font(.subheadline)
                        }
                        ForEach(Category.allCases.filter { caps[$0.rawValue] != nil }.prefix(3)) { kind in
                            budgetRow(kind, month: Display.month)
                        }
                    }
                }
                HStack {
                    Text("Dernières opérations").font(.headline)
                    Spacer()
                    Button("Tout voir") { month = Display.month; account = nil; category = nil; tab = 1 }
                        .font(.subheadline)
                }
                if data.transactions.isEmpty {
                    Text("Les opérations apparaîtront après la première synchronisation.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                ForEach(data.transactions.prefix(5)) { operation in operationRow(operation) }
            }
            .padding(20)
        }
        .navigationTitle("Sillage")
        .refreshable { await store.synchronize() }
    }

    private var availableMonths: [String] {
        let dates = data.transactions.map { String($0.date.prefix(7)) }
        let recent = (0..<12).compactMap { offset in
            Calendar.current.date(byAdding: .month, value: -offset, to: Date())
                .map { Display.dateKey($0, format: "yyyy-MM") }
        }
        return Set(dates + Array(data.limits.keys) + recent).sorted(by: >)
    }

    private var monthMenu: some View {
        Picker("Mois", selection: $month) {
            ForEach(availableMonths, id: \.self) { Text(Display.monthLabel($0)).tag($0) }
        }
        .pickerStyle(.menu)
    }

    private var operations: some View {
        let filtered = data.transactions.filter {
            $0.date.hasPrefix(month + "-") && (account == nil || $0.accountId == account) &&
            (category == nil || $0.category == category)
        }
        return List {
            Section("Filtres") {
                monthMenu
                Picker("Compte", selection: $account) {
                    Text("Tous les comptes").tag(String?.none)
                    ForEach(data.accounts) { Text($0.name).tag(Optional($0.id)) }
                }
                Picker("Catégorie", selection: $category) {
                    Text("Toutes").tag(Category?.none)
                    ForEach(Category.allCases) { Text($0.name).tag(Optional($0)) }
                }
            }
            Section("Historique") {
                if filtered.isEmpty {
                    ContentUnavailableView("Aucune opération", systemImage: "list.bullet.rectangle")
                }
                ForEach(filtered) { operationRow($0) }
            }
        }
        .navigationTitle("Opérations")
        .refreshable { await store.synchronize() }
    }

    private func operationRow(_ operation: Operation) -> some View {
        Button {
            selectedOperation = operation
        } label: {
            HStack(spacing: 12) {
                Image(systemName: operation.category.icon)
                    .frame(width: 38, height: 38)
                    .foregroundStyle(night)
                    .background(mist, in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(operation.label).font(.subheadline.weight(.semibold))
                    Text(operation.excluded ? "Hors budget · " + operation.date : operation.category.name + " · " + operation.date)
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Text(Display.money(operation.amount))
                    .font(.subheadline.weight(.semibold)).monospacedDigit()
            }
            .padding(.vertical, 4)
            .foregroundStyle(.primary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    private var budgets: some View {
        List {
            Section {
                monthMenu
                LabeledContent("Dépenses", value: Display.money(data.spending(month: month)))
            }
            Section("Plafonds par catégorie") {
                ForEach(Category.allCases) { kind in
                    Button { selectedBudget = kind } label: {
                        HStack(spacing: 12) {
                            budgetRow(kind, month: month)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                        }
                        .foregroundStyle(.primary)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .navigationTitle("Budgets")
    }

    private func budgetRow(_ kind: Category, month: String) -> some View {
        let spent = data.spending(month: month, category: kind)
        let cap = data.limits[month]?[kind.rawValue] ?? 0
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(kind.name, systemImage: kind.icon).font(.subheadline.weight(.semibold))
                Spacer()
                Text(cap > 0 ? "\(Display.money(spent)) / \(Display.money(cap))" : Display.money(spent))
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            if cap > 0 {
                ProgressView(value: min(Double(spent) / Double(cap), 1))
                    .tint(spent > cap ? .red : lagoon)
                    .accessibilityLabel("Progression du budget " + kind.name)
                Text(spent > cap ? "Dépassement de " + Display.money(spent - cap)
                     : "Reste " + Display.money(cap - spent))
                    .font(.caption)
                    .foregroundStyle(spent > cap ? Color.red : Color.secondary)
            } else {
                Text("Aucun plafond").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private var accounts: some View {
        List {
            Section("Mes comptes") {
                if data.accounts.isEmpty {
                    ContentUnavailableView("Aucun compte", systemImage: "wallet.bifold")
                }
                ForEach(data.accounts) { account in
                    VStack(alignment: .leading, spacing: 5) {
                        LabeledContent(account.name, value: account.balance.map(Display.money) ?? "Solde indisponible")
                        Text(account.bank).font(.caption).foregroundStyle(.secondary)
                        if let synced = account.syncedAt {
                            Text("Mis à jour " + Display.timestamp(synced)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section("Connexions bancaires") {
                ForEach(data.connections) { connection in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(connection.name).font(.headline)
                        if connection.expired {
                            Label("Autorisation expirée", systemImage: "exclamationmark.circle").foregroundStyle(.orange)
                            Button("Reconnecter") { Task { await connect(connection.institution) } }
                        } else {
                            if let synced = connection.syncedAt {
                                Text("Dernière synchronisation " + Display.timestamp(synced))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Button("Renouveler l’autorisation") { Task { await connect(connection.institution) } }
                        }
                    }
                }
                if store.access != nil {
                    Button { bankPicker = true } label: {
                        Label("Ajouter une banque", systemImage: "plus.circle")
                    }
                    Button { Task { await store.synchronize() } } label: {
                        Label("Actualiser les comptes", systemImage: "arrow.clockwise")
                    }
                    .disabled(store.busy || data.connections.isEmpty)
                    if store.busy { ProgressView("Synchronisation ou chargement…") }
                } else {
                    Button("Configurer mon serveur") { settings = true }
                }
            }
        }
        .navigationTitle("Comptes")
        .toolbar {
            Button { settings = true } label: { Label("Réglages", systemImage: "gearshape") }
        }
        .refreshable { await store.synchronize() }
    }
}

private struct OperationEditor: View {
    @ObservedObject var store: BudgetStore
    let operation: Operation
    @State private var category: Category
    @State private var excluded: Bool
    @Environment(\.dismiss) private var dismiss

    init(store: BudgetStore, operation: Operation) {
        self.store = store
        self.operation = operation
        _category = State(initialValue: operation.category)
        _excluded = State(initialValue: operation.excluded)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(operation.label) {
                    LabeledContent("Montant", value: Display.money(operation.amount))
                    LabeledContent("Date", value: operation.date)
                }
                Picker("Catégorie", selection: $category) {
                    ForEach(Category.allCases) { Text($0.name).tag($0) }
                }
                Toggle("Exclure du budget", isOn: $excluded)
            }
            .navigationTitle("Modifier l’opération")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Enregistrer") {
                        Task {
                            await store.edit(operation, category: category, excluded: excluded)
                            dismiss()
                        }
                    }.disabled(store.busy)
                }
            }
        }
    }
}

private struct LimitEditor: View {
    @ObservedObject var store: BudgetStore
    let category: Category
    let month: String
    @State private var amount: String
    @Environment(\.dismiss) private var dismiss

    init(store: BudgetStore, category: Category, month: String, current: Int?) {
        self.store = store
        self.category = category
        self.month = month
        _amount = State(initialValue: current.map { String(describing: Decimal($0) / 100) } ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(Display.monthLabel(month)) {
                    TextField("Plafond en euros", text: $amount).keyboardType(.decimalPad)
                    if !amount.isEmpty && Display.cents(amount) == nil {
                        Text("Saisissez un montant valide en euros.").foregroundStyle(.red)
                    }
                }
                Button("Retirer le plafond", role: .destructive) { save(0) }.disabled(store.busy)
            }
            .navigationTitle(category.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Enregistrer") {
                        if let cents = Display.cents(amount) { save(cents) }
                    }.disabled(Display.cents(amount) == nil || store.busy)
                }
            }
        }
    }

    private func save(_ cents: Int) {
        Task { await store.limit(cents, for: category, month: month); dismiss() }
    }
}

private struct ServerSettings: View {
    @ObservedObject var store: BudgetStore
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var key = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Serveur privé") {
                    TextField("https://budget.exemple.fr", text: $address)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("Clé d’accès", text: $key)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Se connecter") {
                        Task {
                            await store.configure(address: address, key: key)
                            dismiss()
                        }
                    }.disabled(store.busy || address.isEmpty || key.isEmpty)
                }
                if store.access != nil {
                    Button("Revenir au mode démo", role: .destructive) { store.demoMode(); dismiss() }
                        .disabled(store.busy)
                }
            }
            .navigationTitle("Réglages")
            .toolbar { Button("Fermer") { dismiss() } }
        }
    }
}
