import SwiftUI
import UserNotifications

struct ScanSetup:View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var open
    @AppStorage("scanChecked") private var checked = false
    @State private var status = ""
    @State private var problem = ""
    @State private var testing = false
    let template = Bundle.main.url(forResource:"Scan Drop",withExtension:"shortcut")

    var body:some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment:.leading,spacing:8) {
                        Image(systemName:"text.viewfinder").font(.largeTitle)
                        Text("One press\nper screen").font(.title.bold())
                    }.padding(20).frame(maxWidth:.infinity,alignment:.leading)
                    .background(Dusk()).listRowInsets(EdgeInsets())
                    Text("Scan the offer and payout. A dropoff scan is optional. Images are read on this iPhone.").font(.callout)
                    Button("Allow notifications") {
                        Task {
                            do {
                                let yes = try await UNUserNotificationCenter.current().requestAuthorization(options:[.alert,.sound])
                                status = yes ? "Notifications enabled" : "Enable notifications in iPhone Settings."
                            } catch { status = error.localizedDescription }
                        }
                    }
                    if !status.isEmpty { Text(status).font(.footnote) }
                }
                Section("1 · Add Scan Drop") {
                    if let template {
                        ShareLink(item:template) { Label("Save Scan Drop shortcut",systemImage:"square.and.arrow.up") }
                        Text("Choose Save to Files. Open Scan Drop.shortcut in Files, review both actions and tap Add Shortcut. Keep the name Scan Drop.").font(.callout)
                    }
                    DisclosureGroup("Create manually",isExpanded:Binding(get:{ template == nil || expanded },set:{ expanded = $0 })) {
                        Text("Name the shortcut Scan Drop. Add these actions in order.")
                        RowTitle("Take Screenshot","Use the Apple action.","1.circle.fill")
                        RowTitle("Scan Drop","Select Screenshot from the first action as input. Tap Done.","2.circle.fill")
                        Button("Open shortcut editor") { launch("shortcuts://create-shortcut") }
                    }
                }
                Section("2 · Connect the Action Button") {
                    RowTitle("Choose Scan Drop","Open iPhone Settings → Action Button → Shortcut. You can also say “Siri, Scan Drop”.","button.programmable",.orange)
                }
                Section("3 · Check the connection") {
                    Button(checked ? "Test again" : "Show test screen") {
                        checked = false
                        testing = true
                    }
                }
                if !problem.isEmpty { Text(problem) }
            }.scrollContentBackground(.hidden).background(Color.night).navigationTitle("Set up Scan Drop").navigationBarTitleDisplayMode(.inline).tint(Color.iris)
            .toolbar { Button("Done") { dismiss() } }
            .sheet(isPresented:$testing) {
                VStack(spacing:24) {
                    Image(systemName:checked ? "checkmark.circle.fill" : "text.viewfinder")
                        .font(.system(size:64)).foregroundStyle(.teal)
                    Text("DropLog Test Pattern").font(.title2.bold())
                    Text(checked ? "Screenshot received. No order was saved." : "Keep this page visible and hold the Action Button or say “Siri, Scan Drop”. Allow access if asked.")
                        .multilineTextAlignment(.center)
                    Button("Done") { testing = false }.buttonStyle(.borderedProminent)
                }.padding(24)
            }
        }
    }
    @State private var expanded = false
    func launch(_ link:String) {
        guard let url = URL(string:link) else { return }
        open(url) { success in
            if !success { problem = "Open Apple Shortcuts and tap + to start." }
        }
    }
}
