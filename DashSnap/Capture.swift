import AppIntents
import Vision
import UniformTypeIdentifiers
import UserNotifications

enum Capture {
    static func recognize(_ data:Data) async throws -> Scan {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["en-US"]
        try VNImageRequestHandler(data:data,options:[:]).perform([request])
        let text = request.results?.compactMap { $0.topCandidates(1).first?.string }.joined(separator:"\n") ?? ""
        if text.localizedCaseInsensitiveContains("DropLog Test Pattern") {
            return Scan(kind:.unknown,notes:"setupTest")
        }
        return DashScreenParser.parse(text)
    }
    @MainActor static func run(_ data:Data) async throws -> String {
        let scan = try await recognize(data)
        if scan.kind == .unknown && scan.notes == "setupTest" {
            UserDefaults.standard.set(true,forKey:"scanChecked")
            return "Scan Drop connected"
        }
        let message = try Store.shared.process(scan)
        if message.isEmpty { return "" }
        let content = UNMutableNotificationContent()
        content.body = message
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier:UUID().uuidString,content:content,trigger:nil))
        return message
    }
}
struct AnalyzeDashScreenshotIntent: AppIntent {
    static var title: LocalizedStringResource = "Scan Drop"
    static var openAppWhenRun = false
    @Parameter(title:"Screenshot")
    var screenshot:IntentFile
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message = try await Capture.run(screenshot.data)
        return .result(dialog:"\(message)")
    }
}
struct DashShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent:AnalyzeDashScreenshotIntent(),phrases:["Analyze screenshot with \(.applicationName)","Run \(.applicationName)"],shortTitle:"Scan Drop",systemImageName:"text.viewfinder")
    }
}
