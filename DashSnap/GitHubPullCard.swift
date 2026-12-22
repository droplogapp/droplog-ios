import SwiftUI

@MainActor struct GitHubPullCard: View {
    let store: Store
    @Binding var pulling: Bool
    let imported: () -> Void
    @AppStorage("githubPullRepository") private var repository = ""
    @AppStorage("githubPullBranch") private var branch = "main"
    @State private var token = ""
    @State private var saved = false
    @State private var status = ""
    @State private var failed = false

    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            Label("Cloud CSV Pull (GitHub)",systemImage:"icloud.and.arrow.down")
                .font(.headline)
            Text("Optional · Imports from the repository root only when you tap Pull.")
                .font(.footnote).foregroundStyle(.secondary)
            Group {
                VStack(alignment:.leading,spacing:5) {
                    Text("Repository").font(.caption)
                    TextField("username/droplog-data",text:$repository)
                }
                VStack(alignment:.leading,spacing:5) {
                    Text("Branch").font(.caption)
                    TextField("main",text:$branch)
                }
                VStack(alignment:.leading,spacing:5) {
                    Text("GitHub Token").font(.caption)
                    SecureField(saved ? "Token saved · enter to replace" : "Optional for public repositories",text:$token)
                }
            }.textInputAutocapitalization(.never).autocorrectionDisabled().textFieldStyle(.roundedBorder)
            if !token.isEmpty || saved {
                HStack {
                    if !token.isEmpty {
                        Button(saved ? "Replace token" : "Save token") {
                            do {
                                let source = try GitHubPull(repository:repository,branch:branch)
                                try saveToken(source)
                                report("Token saved")
                            } catch { report(error.localizedDescription,error:true) }
                        }
                    }
                    if saved {
                        Spacer()
                        Button("Remove token",role:.destructive) {
                            do {
                                try PullKey.remove(repository)
                                token = ""
                                saved = false
                                report("Token removed")
                            } catch { report(error.localizedDescription,error:true) }
                        }
                    }
                }.font(.subheadline)
            }
            Button {
                pulling = true
                status = ""
                Task { await pull() }
            } label: {
                Label(pulling ? "Pulling…" : "Pull CSVs from GitHub",systemImage:"arrow.down.circle")
                    .primaryAction()
            }.buttonStyle(.plain).disabled(repository.clean.isEmpty)
            if !status.isEmpty {
                Text(status).font(.footnote).foregroundStyle(failed ? Color.peach : Color.sea)
                    .fixedSize(horizontal:false,vertical:true)
            }
        }.card().disabled(pulling)
        .onAppear { checkKey() }
        .onChange(of:repository) { _,_ in
            token = ""
            status = ""
            checkKey()
        }
        .onChange(of:branch) { _,_ in status = "" }
    }

    private func checkKey() {
        saved = false
        guard (try? GitHubPull(repository:repository,branch:branch)) != nil else { return }
        do { saved = try !PullKey.read(repository).isEmpty }
        catch { report(error.localizedDescription,error:true) }
    }
    private func saveToken(_ source:GitHubPull) throws {
        guard !token.isEmpty else { return }
        try PullKey.save(token.clean,for:source.repository)
        saved = true
        token = ""
    }
    private func report(_ message:String,error:Bool = false) {
        failed = error
        status = stamp("MMM d HH:mm:ss")+" · "+message
    }
    private func pull() async {
        defer { pulling = false }
        do {
            let source = try GitHubPull(repository:repository,branch:branch)
            try saveToken(source)
            let result = try await source.run(store:store,token:PullKey.read(source.repository))
            imported()
            report(result)
        } catch { report(error.localizedDescription,error:true) }
    }
}
