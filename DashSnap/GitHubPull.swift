import Foundation
import Security

struct PullError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

// Separate accounts prevent reuse of a private token when switching repositories.
enum PullKey {
    static let service = "com.droplogapp.droplog.githubpull"

    private static func query(_ repository: String) -> [String:Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: repository.clean.lowercased()]
    }

    private static func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else {
            throw PullError("GitHub token unavailable. Keychain error \(status).")
        }
    }

    static func read(_ repository: String) throws -> String {
        var q = query(repository)
        q[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &item)
        if status == errSecItemNotFound { return "" }
        try check(status)
        guard let data = item as? Data, let token = String(data: data, encoding: .utf8) else {
            throw PullError("Cannot read the saved GitHub token. Please replace it.")
        }
        return token
    }

    static func save(_ token: String, for repository: String) throws {
        guard !token.isEmpty, token.allSatisfy({ $0.isASCII && !$0.isWhitespace && !$0.isNewline }) else {
            throw PullError("Enter the GitHub token without spaces or a Bearer prefix.")
        }
        var q = query(repository)
        let value = [kSecValueData as String: Data(token.utf8)]
        let status = SecItemUpdate(q as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound {
            q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            q[kSecValueData as String] = Data(token.utf8)
            try check(SecItemAdd(q as CFDictionary, nil))
        } else {
            try check(status)
        }
    }

    static func remove(_ repository: String) throws {
        let status = SecItemDelete(query(repository) as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }
}

private final class PullRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct GitHubPull {
    let repository: String
    let branch: String
    typealias Fetch = (URLRequest) async throws -> (Data, Int)

    init(repository: String, branch: String) throws {
        let slug = repository.clean
        guard !slug.cap(#"\A[A-Za-z0-9-]+/[A-Za-z0-9._-]+\z"#,0).isEmpty,
              !slug.hasSuffix("/."), !slug.hasSuffix("/..") else {
            throw PullError("Enter the repository as owner/repo.")
        }
        self.repository = slug
        self.branch = branch.clean.isEmpty ? "main" : branch.clean
    }

    func request(_ type: CSV, token: String) throws -> URLRequest {
        var url = URLComponents()
        url.scheme = "https"
        url.host = "api.github.com"
        url.path = "/repos/\(repository)/contents/\(type.rawValue).csv"
        url.queryItems = [URLQueryItem(name: "ref", value: branch)]
        url.percentEncodedQuery = url.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let endpoint = url.url else { throw PullError("Invalid repository or branch.") }
        var request = URLRequest(url: endpoint, timeoutInterval: 25)
        request.setValue("application/vnd.github.raw+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        if !token.isEmpty { request.setValue("Bearer "+token, forHTTPHeaderField:"Authorization") }
        return request
    }

    @MainActor func run(store: Store, token: String) async throws -> String {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        let session = URLSession(configuration: config, delegate: PullRedirectPolicy(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        return try await run(store: store, token: token) { request in
            let (data,response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            return (data,http.statusCode)
        }
    }

    @MainActor func run(store: Store, token: String, fetch: Fetch) async throws -> String {
        var files: [(CSV,String)] = []
        var missing: [String] = []
        for type in CSV.allCases {
            let file = type.rawValue + ".csv"
            let response: (Data,Int)
            do { response = try await fetch(request(type,token:token)) }
            catch { throw PullError("\(file) · \(error.localizedDescription)") }
            let (data,status) = response
            switch status {
            case 404: missing.append(file); continue
            case 401: throw PullError("\(file) · HTTP 401. Check or replace the GitHub token.")
            case 403: throw PullError("\(file) · HTTP 403. Check Contents read access or GitHub rate limits.")
            case 429: throw PullError("\(file) · HTTP 429. GitHub rate limit reached. Try again later.")
            case 200: break
            default: throw PullError("\(file) · HTTP \(status) · "+HTTPURLResponse.localizedString(forStatusCode:status))
            }
            guard let text = String(data:data,encoding:.utf8) else {
                throw PullError("\(file) · Expected a UTF-8 CSV.")
            }
            // Check all available files before modifying the local store.
            do { _ = try type.read(text) }
            catch { throw PullError("\(file) · Invalid CSV. Check headers, quotes and column counts.") }
            files.append((type,text))
        }
        guard !files.isEmpty else {
            throw PullError("No CSVs found (404). Check repository, branch, file names and private access.")
        }
        try Task.checkCancellation()
        var results: [String] = []
        for (type,text) in files {
            let count: Int
            do { count = try store.load(type,text) }
            catch {
                let prior = results.isEmpty ? "" : " Already imported: "+results.joined(separator:", ")
                throw PullError("\(type.rawValue).csv · \(error.localizedDescription)"+prior)
            }
            let label: String
            switch type {
            case .addresses: label = count == 1 ? "address" : "addresses"
            case .apartments: label = count == 1 ? "apartment" : "apartments"
            case .gate_codes: label = count == 1 ? "gate code" : "gate codes"
            case .completed_orders: label = count == 1 ? "order" : "orders"
            }
            results.append("\(count) \(label)")
        }
        let skipped = missing.isEmpty ? "" : " · Skipped (404): "+missing.joined(separator:", ")
        return "Pulled · "+results.joined(separator:", ")+skipped
    }
}
