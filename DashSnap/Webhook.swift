import SwiftUI
import Security
import UIKit
import ImageIO

struct HookPayload: Encodable {
    let event:String
    var timestamp = ISO8601DateFormatter().string(from:Date())
    var scan:Scan?
    var source:Scan?
    var order:[String:String]?
    var address:[String:String]?
    var apartment:[String:String]?
    var street:[String:String]?
    var deleted:Bool?
    var image_base64:String?
    var mime_type:String?
    var in_app:Bool?

    static func screenshot(_ data:Data,inApp:Bool) -> HookPayload? {
        // Downsample during decode and apply the source orientation. Re-encoding
        // a fresh bitmap avoids forwarding the source file's metadata.
        guard let source = CGImageSourceCreateWithData(data as CFData,nil) else { return nil }
        let options:[CFString:Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways:true,
            kCGImageSourceCreateThumbnailWithTransform:true,
            kCGImageSourceThumbnailMaxPixelSize:1280
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary),
              let jpeg = UIImage(cgImage:image).jpegData(compressionQuality:0.72) else { return nil }
        return HookPayload(event:"screenshot",image_base64:jpeg.base64EncodedString(),
                           mime_type:"image/jpeg",in_app:inApp)
    }
}

extension CSV {
    func named(_ row:[String]) -> [String:String] {
        Dictionary(uniqueKeysWithValues:zip(header.components(separatedBy:","),row)).filter { $0.key != "notes" }
    }
}

enum HookKey {
    static func query(_ endpoint:String) -> [String:Any] {
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:"com.droplogapp.droplog.webhook",
         kSecAttrAccount as String:endpoint]
    }
    static func read(_ endpoint:String) -> String? {
        var q = query(endpoint)
        q[kSecReturnData as String] = true
        var result:CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary,&result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data:data,encoding:.utf8)
    }
    static func save(_ token:String,_ endpoint:String) -> Bool {
        var q = query(endpoint)
        let update = [kSecValueData as String:Data(token.utf8)]
        let result = SecItemUpdate(q as CFDictionary,update as CFDictionary)
        if result != errSecItemNotFound { return result == errSecSuccess }
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        q[kSecValueData as String] = Data(token.utf8)
        return SecItemAdd(q as CFDictionary,nil) == errSecSuccess
    }
}

final class Webhook:NSObject,URLSessionTaskDelegate {
    static func endpoint(_ text:String) -> URL? {
        guard let url = URL(string:text),url.scheme?.lowercased() == "https",
              url.host?.isEmpty == false,url.user == nil,url.password == nil,url.fragment == nil else { return nil }
        return url
    }
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,completionHandler:@escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
    static func send(_ payload:HookPayload) {
        _ = enqueue(event:payload.event) { payload }
    }

    static func sendScreenshot(_ data:Data,inApp:Bool) -> Bool {
        enqueue(event:"screenshot") { HookPayload.screenshot(data,inApp:inApp) }
    }

    private static func enqueue(event:String,makePayload:@escaping @Sendable () -> HookPayload?) -> Bool {
        let prefs = UserDefaults.standard
        guard prefs.bool(forKey:"hookEnabled"),let target = prefs.string(forKey:"hookURL"),
              let url = endpoint(target) else { return false }
        Task.detached(priority:.utility) {
            let defaults = UserDefaults.standard
            func report(_ message:String) {
                if defaults.string(forKey:"hookURL") == target {
                    defaults.set(stamp("MMM d HH:mm:ss")+" · "+event+" · "+message,forKey:"hookStatus")
                }
            }
            guard let token = HookKey.read(target),!token.isEmpty else { report("Token unavailable"); return }
            guard let payload = makePayload() else { report("Image conversion failed"); return }
            var request = URLRequest(url:url,timeoutInterval:15)
            request.httpMethod = "POST"
            request.setValue("Bearer "+token,forHTTPHeaderField:"Authorization")
            request.setValue("application/json",forHTTPHeaderField:"Content-Type")
            do {
                request.httpBody = try JSONEncoder().encode(payload)
                guard defaults.bool(forKey:"hookEnabled"),defaults.string(forKey:"hookURL") == target else { return }
                let session = URLSession(configuration:.ephemeral,delegate:Webhook(),delegateQueue:nil)
                defer { session.finishTasksAndInvalidate() }
                let (_,response) = try await session.data(for:request)
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                report((200..<300).contains(code) ? "Sent" : "Failed (HTTP \(code))")
            } catch { report("Not sent · check connection") }
        }
        return true
    }
}

struct HookSettings:View {
    @AppStorage("hookEnabled") var enabled = false
    @AppStorage("hookURL") var saved = ""
    @AppStorage("hookStatus") var status = "No sync yet"
    @State private var url = ""
    @State private var token = ""
    @State private var error = ""
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            Toggle("Enable Webhook",isOn:Binding(get:{enabled},set:{ value in
                if value { enabled = configure() } else { enabled = false }
            }))
            Text("When enabled, every image analyzed with Scan Drop or the picker is sent to your HTTPS webhook, even unrecognized screens and setup tests. Images can contain personal information. Parsed scans and edits, including addresses, gate codes and earnings, are sent separately.").font(.footnote).foregroundStyle(.secondary)
            TextField("Webhook URL",text:$url).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            SecureField(saved == url && !saved.isEmpty ? "Bearer token saved · enter to replace" : "Bearer Token",text:$token)
            Button("Test Webhook") {
                if configure() { status = "Testing…"; Webhook.send(HookPayload(event:"test")) }
            }.disabled(!enabled)
            if !error.isEmpty { Text(error).foregroundStyle(.red) }
            Text("Last sync · "+status).font(.footnote)
        }.textFieldStyle(.roundedBorder).card()
        .onAppear { url = saved }
        .onChange(of:url) { _,value in if value != saved { enabled = false } }
        .onChange(of:token) { _,value in if !value.isEmpty { enabled = false } }
    }
    func configure() -> Bool {
        guard Webhook.endpoint(url) != nil else { error = "Enter an HTTPS URL."; return false }
        if !token.isEmpty {
            guard !token.contains(where:{$0.isWhitespace}),HookKey.save(token,url) else { error = "Could not save token."; return false }
        } else if HookKey.read(url) == nil { error = "Enter a bearer token."; return false }
        saved = url
        token = ""
        error = ""
        return true
    }
}
