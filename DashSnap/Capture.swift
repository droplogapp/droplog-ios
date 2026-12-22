import AppIntents
import Vision
import UIKit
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
    static func notification(_ message:String,flagged:Bool) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = flagged ? "DO NOT DELIVER" : "DropLog"
        content.sound = nil
        content.interruptionLevel = flagged ? .timeSensitive : .active
        let prefix = "DO NOT DELIVER\n"
        content.body = flagged && message.hasPrefix(prefix) ? String(message.dropFirst(prefix.count)) : message
        return content
    }
    @MainActor static func run(_ data:Data,inApp:Bool = false) async throws -> String {
        // Start the independent image event before Vision, even if OCR later fails.
        let queued = Webhook.sendScreenshot(data,inApp:inApp)
        let scan = try await recognize(data)
        if scan.kind == .unknown && scan.notes == "setupTest" {
            UserDefaults.standard.set(true,forKey:"scanChecked")
            return "Scan Drop connected"
        }
        let message = try Store.shared.process(scan)
        if message.isEmpty { return queued ? "Queued for webhook" : "" }
        let store = Store.shared
        let flagged = (scan.kind == .offer && store.flagged(scan.full)) ||
            (scan.kind == .dropoff && store.flagged(store.pending.held?.full ?? scan.full))
        if flagged && inApp { UINotificationFeedbackGenerator().notificationOccurred(.error) }
        let content = notification(message,flagged:flagged)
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
