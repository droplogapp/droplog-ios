import SwiftUI
import PhotosUI
import UIKit
import UserNotifications
import UniformTypeIdentifiers

@main struct DropLogApp: App {
    @State private var tab = Int(ProcessInfo.processInfo.environment["DASH_TAB"] ?? "") ?? 0
    @AppStorage("setupOffered") private var offered = false
    @State private var setup = false
    var body: some Scene {
        WindowGroup {
            TabView(selection:$tab) {
                Today().tag(0).tabItem { Label("Today",systemImage:"sun.horizon.fill") }
                Lookup().tag(1).tabItem { Label("Lookup",systemImage:"magnifyingglass") }
                SyncView().tag(2).tabItem { Label("Sync / CSV",systemImage:"arrow.up.arrow.down") }
                Preferences().tag(3).tabItem { Label("Settings",systemImage:"gear") }
            }.preferredColorScheme(.dark).tint(Color.iris)
            .onAppear {
                let demo = ProcessInfo.processInfo.environment["DASH_TAB"]
                if demo == "4" { tab = 0; setup = true }
                if demo == nil && !offered && ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
                    offered = true
                    setup = true
                }
            }
            .sheet(isPresented:$setup) { ScanSetup() }
        }
    }
}
@MainActor struct Today:View {
    let store = Store.shared
    @State private var editor:OrderSelection?
    @State private var all = false
    @State private var photo:PhotosPickerItem?
    @State private var result = ""
    @State private var busy = false
    var body:some View {
        let orders = store.today
        let pickerTitle = busy ? "Reading…" : "Analyze Screenshot"
        NavigationStack {
            Page(title:"Today") {
                Earnings(orders:orders)
                PhotosPicker(selection:$photo,matching:.images) {
                    Label(pickerTitle,systemImage:"text.viewfinder").primaryAction()
                }.buttonStyle(.plain).disabled(busy)
                Button { editor = OrderSelection() } label: {
                    Label("Add Order",systemImage:"plus.circle.fill")
                        .font(.subheadline.bold()).foregroundStyle(Color.iris)
                        .frame(maxWidth:.infinity).padding(.vertical,10)
                        .background(Color.iris.opacity(0.12),in:RoundedRectangle(cornerRadius:14))
                }.buttonStyle(.plain)
                if !result.isEmpty { Text(result).font(.callout).card() }
                if let h = store.pending.held ?? store.pending.offer {
                    VStack(alignment:.leading,spacing:16) {
                        HStack {
                            Circle().fill(Color.sea).frame(width:8,height:8)
                            Text(store.pending.held == nil ? "Active offer" : "Active dropoff").eyebrow()
                            Spacer()
                            Button("Clear",role:.destructive) {
                                store.pending.held = nil
                                store.pending.offer = nil
                                save()
                            }.font(.subheadline)
                        }
                        Button {
                            editor = OrderSelection(active:ActiveOrder(store))
                        } label: {
                            VStack(alignment:.leading,spacing:12) {
                                if store.flagged(h.full) {
                                    Label("DO NOT DELIVER",systemImage:"exclamationmark.triangle.fill")
                                        .font(.headline.bold()).foregroundStyle(.white).padding(10)
                                        .frame(maxWidth:.infinity).background(Color(red:0.76,green:0.04,blue:0.08),in:RoundedRectangle(cornerRadius:12))
                                }
                                if store.pending.held == nil { ActiveMetrics(offer:h) }
                                RowTitle(h.full.isEmpty ? "Address not visible" : h.full,h.notes,"mappin.and.ellipse",.sea)
                                let gate = store.gate(h.full)
                                if !gate.isEmpty {
                                    Label("Gate  "+gate,systemImage:"key.fill")
                                        .font(.subheadline.bold()).foregroundStyle(Color.peach)
                                        .padding(.horizontal,12).padding(.vertical,7)
                                        .background(Color.peach.opacity(0.12),in:Capsule())
                                }
                                Label("Tap to enter payout",systemImage:"dollarsign.circle")
                                    .font(.subheadline.bold()).foregroundStyle(Color.iris)
                            }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        HStack(spacing:12) {
                            metric("Items","bag",input(\.items),.numberPad)
                            metric("Miles","road.lanes",input(\.miles),.decimalPad)
                        }
                    }.card()
                } else {
                    RowTitle("Ready for an offer","Scan an offer, then the payout. Add a dropoff for unit or gate details.","mappin.and.ellipse",.sea).card()
                }
                Picker("Orders",selection:$all) { Text("Today").tag(false); Text("All orders").tag(true) }.pickerStyle(.segmented)
                Text("Completed · \(all ? store.orders.count : orders.count)").eyebrow().padding(.top,4)
                if (all ? store.orders : orders).isEmpty { Text("Your payouts will appear here.").foregroundStyle(.secondary) }
                ForEach(all ? store.orders : orders) { o in
                    Button { editor = OrderSelection(order:o) } label: {
                    HStack {
                        RowTitle(o.full.isEmpty ? "No held address" : o.full,[o.fields[1],o.fields[3]].filter { !$0.isEmpty }.joined(separator:" · "),"checkmark",.sea)
                        Text("$"+money(o.fields[11].amount)).font(.headline).foregroundStyle(Color.sea)
                    }.card(14)
                    }.buttonStyle(.plain)
                }
            }.sheet(item:$editor) { OrderEditor($0.order,active:$0.active) }.onChange(of:photo) { _,item in
                    guard let item else { return }
                    busy = true
                    Task {
                        defer { busy = false; photo = nil }
                        do {
                            guard let data = try await item.loadTransferable(type:Data.self) else { throw CocoaError(.fileReadCorruptFile) }
                            result = try await Capture.run(data,inApp:true)
                        } catch { result = error.localizedDescription }
                    }
                }
        }
    }
    func metric(_ name:String,_ icon:String,_ value:Binding<String>,_ keyboard:UIKeyboardType) -> some View {
        HStack {
            Label(name,systemImage:icon).font(.caption.bold()).foregroundStyle(Color.iris)
            TextField("0",text:value).keyboardType(keyboard).multilineTextAlignment(.trailing).font(.headline)
                .accessibilityLabel(name)
        }.padding(12).background(Color.night.opacity(0.75),in:RoundedRectangle(cornerRadius:13))
    }
    func save() {
        do { try store.db.save() } catch { result = error.localizedDescription }
    }
    func input<T:LosslessStringConvertible & AdditiveArithmetic>(_ key:WritableKeyPath<Scan,T>) -> Binding<String> {
        Binding(get:{
            guard let n = (store.pending.held ?? store.pending.offer)?[keyPath:key], n != .zero else { return "" }
            return String(n)
        },set:{ value in
            let number = T(value) ?? .zero
            if let held = store.pending.held {
                store.pending.held?[keyPath:key] = number
                // Payout falls back to the offer when a held metric is cleared.
                if let offer = store.pending.offer, store.matches(offer,held) {
                    store.pending.offer?[keyPath:key] = number
                }
            } else { store.pending.offer?[keyPath:key] = number }
            save()
        })
    }
}
@MainActor struct Lookup:View {
    let store = Store.shared
    @State private var place:PlaceSelection?
    @State private var query = ""
    func matches(_ row:[String]) -> Bool { query.isEmpty || row.joined(separator:" ").localizedCaseInsensitiveContains(query) }
    var body:some View {
        NavigationStack {
            Page(title:"Lookup",add:{ place = PlaceSelection() }) {
                HStack {
                    Image(systemName:"magnifyingglass").foregroundStyle(Color.iris)
                    TextField("Search addresses, buildings or streets",text:$query)
                    if !query.isEmpty { Button { query = "" } label: { Image(systemName:"xmark.circle.fill") } }
                }.card()
                Group {
                    Text("Addresses").eyebrow()
                    ForEach(store.addresses.filter { matches($0.fields) }) { a in
                        Button { place = PlaceSelection(address:a) } label: {
                            RowTitle(a.fields[0],a.flagged ? "DO NOT DELIVER" : a.fields[2]+" completed",a.flagged ? "exclamationmark.triangle.fill" : "house.fill",a.flagged ? .red : .iris)
                            .card(14)
                        }
                    }
                }
                Group {
                    Text("Apartments").eyebrow()
                    ForEach(store.apartments.filter { matches($0.fields) }) { a in
                        Button { place = PlaceSelection(apartment:a) } label: { RowTitle(a.fields[0].isEmpty ? "Apartment" : a.fields[0],a.fields[1],"building.2.fill",.sea).card(14) }
                    }
                }
                Group {
                    Text("Gated streets").eyebrow()
                    ForEach(store.gates.filter { matches($0.fields) }) { g in
                        Button { place = PlaceSelection(street:g) } label: { RowTitle(g.fields[0],g.fields[1],"key.fill",.peach).card(14) }
                    }
                }
            }.buttonStyle(.plain).sheet(item:$place) { PlaceEditor(selection:$0) }
        }
    }
}
struct BackupFiles:Identifiable {
    let id = UUID()
    let urls:[URL]
}
struct ShareBackup:UIViewControllerRepresentable {
    let urls:[URL]
    func makeUIViewController(context:Context) -> UIActivityViewController {
        UIActivityViewController(activityItems:urls,applicationActivities:nil)
    }
    func updateUIViewController(_ controller:UIActivityViewController,context:Context) {}
}
@MainActor struct SyncView:View {
    let store = Store.shared
    @State private var type = CSV.addresses
    @State private var picking = false
    @State private var pulling = false
    @State private var status = ""
    @State private var file:URL?
    @State private var backup:BackupFiles?
    @State private var confirmingReset = false
    var body:some View {
        NavigationStack {
            Page(title:"Sync / CSV") {
                Button {
                    do { backup = BackupFiles(urls:try store.backup()) }
                    catch { status = error.localizedDescription }
                } label: { Label("Backup All (4 CSVs)",systemImage:"square.and.arrow.up").primaryAction() }
                .sheet(item:$backup) { ShareBackup(urls:$0.urls) }
                Text("Import from Files").eyebrow()
                LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],spacing:12) {
                    ForEach(CSV.allCases,id:\.self) { t in
                        Button { type = t; picking = true } label: {
                            VStack(alignment:.leading,spacing:12) {
                                HStack {
                                    Tile(symbol(t),t == .gate_codes ? .peach : .iris)
                                    Spacer()
                                    Image(systemName:"arrow.down.left").foregroundStyle(.secondary)
                                }
                                Text(t.rawValue.replacingOccurrences(of:"_",with:" ").capitalized).font(.headline)
                                Text(t.rawValue+".csv").font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
                            }.frame(minHeight:116,alignment:.topLeading).card(14)
                        }.buttonStyle(.plain)
                    }
                }
                .disabled(pulling)
                GitHubPullCard(store:store,pulling:$pulling) {
                    file = nil
                    status = ""
                }
                Text("Export orders").eyebrow().padding(.top,8)
                VStack(spacing:16) {
                    Button { export(store.today,"today") } label: { RowTitle("Today","\(store.today.count) orders","calendar",.sea) }
                    Divider()
                    Button { export(store.orders,"completed_orders") } label: { RowTitle("All orders","\(store.orders.count) orders","tray.full.fill",.sea) }
                }.card()
                if let file { ShareLink(item:file) { Label("Share "+file.lastPathComponent,systemImage:"square.and.arrow.up").primaryAction() } }
                if !status.isEmpty { Text(status).font(.callout) }
                Button("Clear All Local Data",role:.destructive) { confirmingReset = true }
                    .buttonStyle(.bordered).padding(.top,12).disabled(pulling)
                    .confirmationDialog("Clear All Local Data?",isPresented:$confirmingReset,titleVisibility:.visible) {
                        Button("Delete all delivery records",role:.destructive) {
                            do {
                                try store.clearLocalData()
                                file = nil
                                backup = nil
                                status = "Delivery records cleared. Ready to import."
                            } catch { status = error.localizedDescription }
                        }
                        Button("Cancel",role:.cancel) {}
                    } message: {
                        Text("Deletes orders, addresses, apartments, gate codes and pending scans from this device. Settings and exported files stay intact. Back up first. This cannot be undone.")
                    }
            }.fileImporter(isPresented:$picking,allowedContentTypes:[.commaSeparatedText,.plainText]) { result in
                do {
                    let url = try result.get()
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    let count = try store.load(type,String(contentsOf:url,encoding:.utf8))
                    status = "\(count) rows processed"
                    file = nil
                } catch { status = error.localizedDescription }
            }
        }
    }
    func symbol(_ type:CSV) -> String {
        switch type {
        case .addresses: return "house.fill"
        case .apartments: return "building.2.fill"
        case .gate_codes: return "key.fill"
        case .completed_orders: return "bag.fill"
        }
    }
    func export(_ orders:[CompletedOrder],_ name:String) {
        do {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(name+".csv")
            try CSV.export(orders).write(to:url,atomically:true,encoding:.utf8)
            file = url
            status = "\(orders.count) rows exported"
        } catch { status = error.localizedDescription }
    }
}
struct Preferences:View {
    @State private var showSetup = false
    @State private var status = "Checking…"
    @Environment(\.scenePhase) private var phase
    var body:some View {
        NavigationStack {
            Page(title:"Settings") {
                Button { showSetup = true } label: {
                    VStack(alignment:.leading,spacing:12) {
                        Text("Scan Drop").font(.title.bold())
                        Text("Siri & Action Button").font(.subheadline)
                        Label("Set up",systemImage:"arrow.up.right").font(.headline)
                            .padding(.horizontal,16).padding(.vertical,9)
                            .foregroundStyle(Color.night).background(Color.iris,in:Capsule())
                    }.padding(20).frame(maxWidth:.infinity,alignment:.leading)
                        .background(Dusk()).clipShape(RoundedRectangle(cornerRadius:24))
                }.buttonStyle(.plain).sheet(isPresented:$showSetup) { ScanSetup() }
                Text("Offer Metrics").eyebrow()
                MetricSettings()
                Text("Notifications").eyebrow()
                VStack(spacing:16) {
                    RowTitle("Local alerts",status,"bell.fill",.peach)
                    Button("Request permission") {
                        Task {
                            do {
                                _ = try await UNUserNotificationCenter.current().requestAuthorization(options:[.alert])
                                await refresh()
                            } catch { status = error.localizedDescription }
                        }
                    }.buttonStyle(.bordered).frame(maxWidth:.infinity,alignment:.leading)
                }.card()
                Text("AI Webhook").eyebrow()
                HookSettings()
                Label("OCR and lookup run on this iPhone.",systemImage:"lock.fill").font(.footnote).foregroundStyle(.secondary)
            }.task(id:phase) { await refresh() }
        }
    }
    func refresh() async {
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .denied: status = "Denied · Enable in iOS Settings"
        case .notDetermined: status = "Not requested"
        default: status = "Allowed"
        }
    }
}
