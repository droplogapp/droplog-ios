import SwiftUI
import Security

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

    var ocr_text:String?
    var scan_kind:String?
    var ocr_error:Bool?
    var ocr_truncated:Bool?

    static func screenshot(text:String,kind:Scan.Kind,inApp:Bool,ocrError:Bool = false) -> HookPayload {
        // Count JSON escaping and multibyte characters as well as the character limit.
        // Reserve room for the event envelope and never split a grapheme.
        var end = text.startIndex
        var budget = 9_000
        for character in text.prefix(8_000) {
            for scalar in character.unicodeScalars {
                switch scalar.value {
                case 8,9,10,12,13,34,47,92: budget -= 2
                case 0..<32: budget -= 6
                default: budget -= scalar.utf8.count
                }
            }
            if budget < 0 { break }
            text.formIndex(after:&end)
        }
        return HookPayload(event:"screenshot",in_app:inApp,ocr_text:String(text[..<end]),
                           scan_kind:kind.rawValue,ocr_error:ocrError ? true : nil,
                           ocr_truncated:end < text.endIndex ? true : nil)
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
    static var configuredTarget:String? {
        let prefs = UserDefaults.standard
        guard prefs.bool(forKey:"hookEnabled"),let target = prefs.string(forKey:"hookURL"),
              endpoint(target) != nil else { return nil }
        return target
    }

    static func send(_ payload:HookPayload) {
        guard let target = configuredTarget else { return }
        Task.detached(priority:.utility) {
            _ = await post(payload,target:target,timeout:15)
        }
    }

    static func sendScreenshot(text:String,kind:Scan.Kind,inApp:Bool,ocrError:Bool = false) async -> Bool {
        guard configuredTarget != nil else { return false }
        return await sendAndWait(.screenshot(text:text,kind:kind,inApp:inApp,ocrError:ocrError))
    }

    static func sendAndWait(_ payload:HookPayload) async -> Bool {
        guard let target = configuredTarget else { return false }
        return await post(payload,target:target,timeout:10)
    }

    private static func post(_ payload:HookPayload,target:String,timeout:TimeInterval) async -> Bool {
        guard let url = endpoint(target),configuredTarget == target else { return false }
        func report(_ message:String) {
            if configuredTarget == target {
                UserDefaults.standard.set(stamp("MMM d HH:mm:ss")+" · "+payload.event+" · "+message,forKey:"hookStatus")
            }
        }
        guard let token = HookKey.read(target),!token.isEmpty else { report("Token unavailable"); return false }
        var request = URLRequest(url:url,timeoutInterval:timeout)
        request.httpMethod = "POST"
        request.setValue("Bearer "+token,forHTTPHeaderField:"Authorization")
        request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        do {
            request.httpBody = try JSONEncoder().encode(payload)
            guard configuredTarget == target else { return false }
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForResource = timeout
            let session = URLSession(configuration:config,delegate:Webhook(),delegateQueue:nil)
            defer { session.finishTasksAndInvalidate() }
            let (_,response) = try await session.data(for:request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            let sent = (200..<300).contains(code)
            report(sent ? "Sent" : "Failed (HTTP \(code))")
            return sent
        } catch {
            report("Not sent · check connection")
            return false
        }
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
            Text("When enabled, every scan sends on-device OCR text to your HTTPS webhook, including unrecognized screens and setup tests. The image stays on this device. Text may include personal information. Parsed scans and edits, including addresses, gate codes and earnings, are sent separately.").font(.footnote).foregroundStyle(.secondary)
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
