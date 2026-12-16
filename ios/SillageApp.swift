import Charts
import SwiftUI

private let lagoon = Color(red: 0.02, green: 0.54, blue: 0.93)
private let night = Color(red: 0.015, green: 0.13, blue: 0.21)
private let jade = Color(red: 0, green: 0.51, blue: 0.37)
private let mist = Color(red: 0.92, green: 0.95, blue: 0.99)
private var sky: some View { LinearGradient(stops: [
    .init(color: Color(red: 0.21, green: 0.68, blue: 1), location: 0),
    .init(color: mist, location: 0.15),
    .init(color: .white, location: 1)
], startPoint: .top, endPoint: .bottom).ignoresSafeArea() }

private extension View {
    func panel() -> some View {
        padding(15).background(.white, in: RoundedRectangle(cornerRadius: 18))
            .shadow(color: night.opacity(0.11), radius: 7, y: 3)
    }
}

private extension Category {
    var ink: Color {
        switch self {
        case .groceries: return .pink
        case .transport: return .blue
        case .dining: return .orange
        case .home: return .cyan
        case .leisure: return .purple
        case .shopping: return .indigo
        case .other: return .green
        }
    }
}

private extension Account {
    var group: Int {
        let key = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR"))
        if ["livret","epargne","pea","assurance vie","ldds","titres","bourso+","pel ","ord ","contrat"].contains(where: { key.contains($0) }) { return 2 }
        if ["pret ","credit immobilier","emprunt","credit conso"].contains(where: { key.contains($0) }) { return 3 }
        return 1
    }
}

@main
struct SillageApp: App {
    @StateObject private var store = BudgetStore()

    var body: some Scene {
        WindowGroup {
            Dashboard(store: store)
                .environment(\.locale, Locale(identifier: "fr_FR"))
                .tint(lagoon)
                .preferredColorScheme(.light)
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
            wallet.tabItem { Label("Comptes", systemImage: "house") }.tag(0)
            analysis.tabItem { Label("Analyse", systemImage: "chart.pie") }.tag(1)
            NavigationStack { operations.scrollContentBackground(.hidden).background(sky) }
                .tabItem { Label("Activités", systemImage: "tray") }.tag(2)
            NavigationStack { budgets.scrollContentBackground(.hidden).background(sky) }
                .tabItem { Label("Budgets", systemImage: "wallet.bifold") }.tag(3)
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

    @State private var section = 0
    @State private var flow = 1
    @State private var collapsed = Set<String>()
    @State private var query = ""
    @State private var direction = 0
    @State private var hidden = false
    @State private var simple = false
    @State private var showSummary = true

    private var visible: [Account] {
        data.accounts.filter { section == 0 || $0.group == section }
    }

    private func amount(_ rows: [Account]) -> String {
        let values = rows.compactMap(\.balance)
        guard !hidden else { return "•••• €" }
        guard !values.isEmpty else { return "—" }
        return Display.money(values.reduce(0,+)) + (values.count < rows.count ? "*" : "")
    }

    private func header(_ title: String?) -> some View {
        HStack {
            Button { settings = true } label: {
                Image(systemName: "person.crop.circle").font(.title2).frame(width: 44, height: 44)
            }.background(.white.opacity(0.65), in: Circle()).accessibilityLabel("Réglages")
            Spacer()
            if let title { Text(title).font(.headline) }
            else {
                Button { hidden.toggle() } label: {
                    VStack(spacing: 3) {
                        Text(amount(visible)).font(.title2.bold()).lineLimit(1).minimumScaleFactor(0.55)
                        Text(["SOLDE TOTAL","COMPTES COURANTS","ÉPARGNE TOTALE","CRÉDITS"][section])
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            Spacer()
            Button {
                account = nil
                category = nil
                direction = 0
                query = ""
                tab = 2
            } label: {
                Image(systemName: "magnifyingglass").font(.title3).frame(width: 44, height: 44)
            }.background(.white.opacity(0.65), in: Circle()).accessibilityLabel("Rechercher une opération")
        }.foregroundStyle(night).padding(.bottom, 8)
    }

    private func segments(_ names: [String], _ selection: Binding<Int>) -> some View {
        HStack(spacing: 0) {
            ForEach(names.indices, id: \.self) { i in
                Button { withAnimation(.easeOut(duration: 0.18)) { selection.wrappedValue = i } } label: {
                    Text(names[i]).font(.subheadline).lineLimit(1).minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, minHeight: 30)
                        .foregroundStyle(selection.wrappedValue == i ? Color.white : night.opacity(0.72))
                        .background(selection.wrappedValue == i ? night : Color.clear, in: Capsule())
                        .contentShape(Capsule())
                }.accessibilityAddTraits(selection.wrappedValue == i ? .isSelected : [])
            }
        }.padding(4).background(.white, in: Capsule())
            .overlay(Capsule().stroke(night.opacity(0.08)))
            .shadow(color: night.opacity(0.08), radius: 5, y: 3)
    }

    private var wallet: some View {
        VStack(spacing: 0) {
            header(nil).padding(.horizontal,16)
            ScrollView {
                VStack(spacing: 15) {
                    segments(["Tous","Courant","Épargne","Crédit"], $section)
                    if store.access == nil || data.mode == "sandbox" {
                        Button(store.access == nil ? "Mode démo · Configurer mon serveur" : "Banques de test") { settings = true }
                    }
                    if showSummary && !visible.isEmpty { summaryCard }
                    if visible.isEmpty {
                        ContentUnavailableView("Aucun compte", systemImage: "wallet.bifold",
                            description: Text(section == 0 ? "Ajoute une banque pour commencer." : "Aucun compte dans ce filtre."))
                            .panel()
                    }
                    ForEach(Set(visible.map(\.bank)).sorted(), id: \.self) { bank in
                        bankCard(bank, visible.filter { $0.bank == bank })
                    }
                    if visible.contains(where: { $0.balance == nil }) {
                        Text("* Total hors soldes indisponibles").font(.caption)
                    }
                    connections.panel()
                }.padding(16)
            }.refreshable { await store.synchronize() }
        }.background(sky)
    }

    private var summaryCard: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: "chart.pie.fill").foregroundStyle(.cyan, .blue)
                    Text("Mon bilan du mois").bold().foregroundStyle(lagoon)
                    Spacer()
                    Button { showSummary = false } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Masquer le bilan")
                }
                Text(hidden ? "Dépenses masquées" : Display.money(data.spending(month: month)) + " de dépenses · Tous les comptes")
                    .foregroundStyle(.secondary).font(.subheadline)
                Button { flow = 1; tab = 1 } label: {
                    Text("Voir l’analyse").font(.subheadline.weight(.medium)).frame(maxWidth: .infinity)
                        .padding(9).overlay(Capsule().stroke(night.opacity(0.12)))
                }
            }.padding(14).background(.white, in: RoundedRectangle(cornerRadius: 19))
            HStack {
                Label(Display.monthLabel(month), systemImage: "calendar")
                Spacer()
                Text("Sillage")
            }.font(.caption).foregroundStyle(.white).padding(11)
        }.padding(3).background(lagoon, in: RoundedRectangle(cornerRadius: 22))
            .shadow(color: lagoon.opacity(0.2), radius: 7, y: 4)
    }

    private func bankCard(_ bank: String, _ rows: [Account]) -> some View {
        VStack(spacing: 13) {
            Button {
                withAnimation { if collapsed.contains(bank) { collapsed.remove(bank) } else { collapsed.insert(bank) } }
            } label: {
                VStack(spacing: 5) {
                    HStack {
                        Image(systemName: "location.north.fill").rotationEffect(.degrees(35)).foregroundStyle(lagoon)
                        Text(bank).font(.subheadline.bold())
                        Spacer()
                        Text(amount(rows)).bold().foregroundStyle(rows.compactMap(\.balance).reduce(0,+) < 0 ? Color.pink : jade)
                        Image(systemName: collapsed.contains(bank) ? "chevron.down" : "chevron.up").font(.caption)
                    }
                    HStack {
                        Text("\(rows.count) compte\(rows.count > 1 ? "s" : "")")
                        Spacer()
                        if let stamp = rows.compactMap(\.syncedAt).min() { Text("Mis à jour " + Display.timestamp(stamp)) }
                    }.font(.caption).foregroundStyle(.secondary)
                }
            }
            if !collapsed.contains(bank) {
                Divider()
                ForEach(rows) { row in
                    Button {
                        account = row.id
                        category = nil
                        direction = 0
                        query = ""
                        tab = 2
                    } label: {
                        HStack {
                            Text(row.name).font(.subheadline).multilineTextAlignment(.leading)
                            Spacer()
                            Text(amount([row])).foregroundStyle((row.balance ?? 0) < 0 ? Color.pink : jade)
                                .monospacedDigit().layoutPriority(1)
                        }.contentShape(Rectangle())
                    }
                }
            }
        }.foregroundStyle(night).panel()
    }

    private var analysis: some View {
        VStack(spacing: 0) {
            header("Analyse").padding(.horizontal,16)
            ScrollView {
                VStack(spacing: 16) {
                    VStack {
                        HStack {
                            arrow(1)
                            Spacer()
                            monthMenu.tint(night)
                            Spacer()
                            arrow(-1)
                        }
                        segments(["Entrées","Sorties","Récurrences"], $flow)
                    }.panel()
                    if flow == 2 { recurring }
                    else { breakdown }
                }.padding(16)
            }
        }.background(sky)
    }

    private func arrow(_ delta: Int) -> some View {
        let index = (availableMonths.firstIndex(of: month) ?? 0) + delta
        return Button {
            month = availableMonths[index]
        } label: {
            Image(systemName: delta > 0 ? "chevron.left.circle" : "chevron.right.circle").font(.title3)
        }.disabled(!availableMonths.indices.contains(index))
    }

    private var monthly: [Operation] {
        data.transactions.filter { !$0.excluded && $0.date.hasPrefix(month + "-") }
    }

    private var breakdown: some View {
        let rows = monthly.filter { flow == 0 ? $0.amount > 0 : $0.amount < 0 }
        let groups = Dictionary(grouping: rows, by: \.category)
        let totals = groups.mapValues { $0.reduce(0) { $0 + abs($1.amount) } }
        let total = totals.values.reduce(0,+)
        let keys = totals.keys.sorted { totals[$0, default: 0] > totals[$1, default: 0] }
        return VStack(spacing: 16) {
            VStack(spacing: 20) {
                ZStack {
                    Circle().strokeBorder(mist, lineWidth: 21)
                    Chart(keys) { key in
                        SectorMark(angle: .value("Montant", totals[key, default: 0]),
                                   innerRadius: .ratio(0.79), angularInset: 1)
                            .cornerRadius(3).foregroundStyle(key.ink)
                    }
                    VStack {
                        Text(Display.money(total)).font(.title2.bold()).lineLimit(1).minimumScaleFactor(0.5)
                        Text(flow == 0 ? "Revenus" : "Dépenses").font(.subheadline).foregroundStyle(.secondary)
                    }.frame(width: 150)
                }.frame(width: 208, height: 208).padding(.top, 6)
                Button { section = 0; tab = 0 } label: {
                    Label("\(data.accounts.count) compte(s)  ›", systemImage: "building.columns")
                }.font(.subheadline)
                segments(["Catégories","Simplifié"], Binding(get: { simple ? 1 : 0 }, set: { simple = $0 == 1 }))
                    .padding(.horizontal, 12)
            }.frame(maxWidth: .infinity).panel()
            Button { tab = 3 } label: {
                HStack {
                    Image(systemName: "chart.pie.fill").font(.title).foregroundStyle(.orange,.purple)
                    VStack(alignment: .leading) {
                        Text("Mon budget").bold()
                        Text("Plafonds par catégorie").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("Gérer  +").font(.caption.bold()).foregroundStyle(.white).padding(11).background(night,in: Capsule())
                }
            }.panel()
            VStack(spacing: 14) {
                if keys.isEmpty { Text("Aucune opération ce mois-ci").foregroundStyle(.secondary) }
                ForEach(keys) { key in
                    let value = totals[key, default: 0]
                    Button {
                        category = key
                        account = nil
                        direction = flow == 0 ? 1 : 2
                        query = ""
                        tab = 2
                    } label: {
                        HStack {
                            Image(systemName: key.icon).foregroundStyle(.white).frame(width: 35,height: 35).background(key.ink,in: Circle())
                            VStack(alignment: .leading) {
                                Text(key.name)
                                if !simple {
                                    Text("\(Int(Double(value) * 100 / Double(max(total,1)))) % · \(groups[key]?.count ?? 0) opération(s)")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Text(Display.money(value)).monospacedDigit()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                        }.font(.subheadline)
                    }
                    if key != keys.last { Divider() }
                }
            }.frame(maxWidth: .infinity).panel()
        }.foregroundStyle(night)
    }

    private var recurring: some View {
        let calendar = Calendar(identifier: .gregorian)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let base = formatter.date(from: month + "-01") ?? Date()
        func previous(_ offset: Int) -> [Operation] {
            let key = Display.dateKey(calendar.date(byAdding: .month, value: -offset, to: base) ?? base, format: "yyyy-MM")
            return data.transactions.filter { !$0.excluded && $0.amount < 0 && $0.date.hasPrefix(key + "-") }
        }
        func identity(_ op: Operation) -> String { op.accountId + "|" + op.label.lowercased() + "|" + String(op.amount) }
        let last = previous(1)
        let earlier = Set(previous(2).map(identity))
        let known = Set(last.map(identity))
        let paid = monthly.filter { known.contains(identity($0)) }
        let done = Set(paid.map(identity))
        let estimates = last.filter { earlier.contains(identity($0)) && !done.contains(identity($0)) }
        let spent = paid.reduce(0) { $0 - $1.amount }
        let estimate = estimates.reduce(spent) { $0 - $1.amount }
        return VStack(alignment: .leading, spacing: 16) {
            VStack(spacing: 8) {
                Text(Display.money(spent)).font(.largeTitle.bold())
                Text("sur " + Display.money(estimate) + " estimés").foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity).panel()
            Label("Estimation selon les débits de même montant et de même libellé sur un même compte les mois précédents.", systemImage: "calendar.badge.clock")
                .font(.footnote).panel()
            if !estimates.isEmpty {
                Text("Échéances estimées").bold()
                ForEach(estimates) { item in
                    HStack {
                        Image(systemName: item.category.icon).foregroundStyle(item.category.ink)
                        Text(item.label)
                        Spacer()
                        Text(Display.money(item.amount))
                    }.panel()
                }
            }
            Text("Déjà payées").bold()
            if paid.isEmpty { Text("Aucune récurrence détectée").foregroundStyle(.secondary) }
            ForEach(paid) { operationRow($0).panel() }
        }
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
            (category == nil || $0.category == category) &&
            (query.isEmpty || $0.label.localizedCaseInsensitiveContains(query)) &&
            (direction == 0 || (!$0.excluded && (direction == 1 ? $0.amount > 0 : $0.amount < 0)))
        }
        return List {
            Section("Filtres") {
                Picker("Flux", selection: $direction) {
                    Text("Tous").tag(0)
                    Text("Entrées").tag(1)
                    Text("Sorties").tag(2)
                }.pickerStyle(.segmented)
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
        .navigationTitle("Activités")
        .searchable(text: $query, prompt: "Rechercher une opération")
        .refreshable { await store.synchronize() }
    }

    private func operationRow(_ operation: Operation) -> some View {
        Button {
            selectedOperation = operation
        } label: {
            HStack(spacing: 12) {
                Image(systemName: operation.category.icon)
                    .frame(width: 38, height: 38)
                    .foregroundStyle(.white)
                    .background(operation.category.ink, in: Circle())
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

    private var connections: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Connexions bancaires").font(.headline)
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
