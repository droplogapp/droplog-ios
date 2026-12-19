import XCTest
@testable import DashSnap

final class GitHubPullTests: XCTestCase {
    private func source(branch:String = "main") throws -> GitHubPull {
        try GitHubPull(repository:"owner/"+UUID().uuidString,branch:branch)
    }

    func testRequests() throws {
        let pull = try source(branch:"")
        let publicRequest = try pull.request(.gate_codes,token:"")
        XCTAssertEqual(publicRequest.httpMethod,"GET")
        XCTAssertEqual(publicRequest.url?.absoluteString,"https://api.github.com/repos/\(pull.repository)/contents/gate_codes.csv?ref=main")
        XCTAssertEqual(publicRequest.value(forHTTPHeaderField:"Accept"),"application/vnd.github.raw+json")
        XCTAssertEqual(publicRequest.value(forHTTPHeaderField:"X-GitHub-Api-Version"),"2022-11-28")
        XCTAssertNil(publicRequest.value(forHTTPHeaderField:"Authorization"))
        let token = UUID().uuidString
        let branch = "feature/a+b&c"
        let request = try source(branch:branch).request(.addresses,token:token)
        XCTAssertEqual(request.value(forHTTPHeaderField:"Authorization"),"Bearer "+token)
        let url = try XCTUnwrap(request.url)
        let parts = URLComponents(url:url,resolvingAgainstBaseURL:false)
        XCTAssertEqual(parts?.queryItems,[URLQueryItem(name:"ref",value:branch)])
        for bad in ["", "owner", "../file", "a/b/c", "a/b?ref=x", "a/.."] {
            XCTAssertThrowsError(try GitHubPull(repository:bad,branch:"main"))
        }
    }

    @MainActor func testAllImportsAndRepeatPull() async throws {
        let db = try Store(memory:true)
        let pull = try source()
        let rows: [CSV:[String]] = [
            .addresses:["123 Main St","","1","2","0","","Call, then ring"],
            .apartments:["Example Apartments","123 Main Street","","","false","","","",""],
            .gate_codes:["Main St","","","","","false","",""],
            .completed_orders:["2026-01-01","12:00:00","123 Main St","","10","false","","2","","","","10","0","false","false",""]
        ]
        for _ in 0..<2 {
            var paths = [String]()
            let report = try await pull.run(store:db,token:"") { request in
                let file = try XCTUnwrap(request.url?.lastPathComponent)
                paths.append(file)
                let type = try XCTUnwrap(CSV(rawValue:String(file.dropLast(4))))
                return (Data(type.encode([try XCTUnwrap(rows[type])]).utf8),200)
            }
            XCTAssertEqual(paths,CSV.allCases.map { $0.rawValue+".csv" })
            XCTAssertEqual(report,"Pulled · 1 address, 1 apartment, 1 gate code, 1 order")
            XCTAssertEqual([db.addresses.count,db.apartments.count,db.gates.count,db.orders.count],[1,1,1,1])
        }
    }

    @MainActor func testMissingFilesContinue() async throws {
        let db = try Store(memory:true)
        let pull = try source()
        let report = try await pull.run(store:db,token:"") { request in
            if request.url?.lastPathComponent == "completed_orders.csv" {
                return (Data(CSV.completed_orders.header.utf8),200)
            }
            return (Data(),404)
        }
        XCTAssertTrue(report.contains("0 orders"))
        XCTAssertTrue(report.contains("Skipped (404): addresses.csv, apartments.csv, gate_codes.csv"))
    }

    @MainActor func testErrorsAndPreflight() async throws {
        let db = try Store(memory:true)
        let pull = try source()
        for status in [401,403,404,429,500] {
            do {
                _ = try await pull.run(store:db,token:"") { _ in (Data(),status) }
                XCTFail("Expected HTTP error")
            } catch { XCTAssertTrue(error.localizedDescription.contains(String(status))) }
        }
        do {
            _ = try await pull.run(store:db,token:"") { _ in throw URLError(.notConnectedToInternet) }
            XCTFail("Expected network error")
        } catch { XCTAssertTrue(error.localizedDescription.contains("addresses.csv")) }
        do {
            _ = try await pull.run(store:db,token:"") { request in
                if request.url?.lastPathComponent == "addresses.csv" {
                    return (Data((CSV.addresses.header+"\n123 Main St,,0,0,0,,").utf8),200)
                }
                return (Data("wrong headers".utf8),200)
            }
            XCTFail("Expected CSV error")
        } catch { XCTAssertTrue(error.localizedDescription.contains("apartments.csv")) }
        XCTAssertTrue(db.addresses.isEmpty)
    }

    func testKeychainIsolationAndReplacement() throws {
        let repo = try source().repository
        defer { try? PullKey.remove(repo) }
        let token = UUID().uuidString
        try PullKey.save(token,for:repo)
        XCTAssertTrue(try PullKey.read(repo) == token)
        XCTAssertTrue(try PullKey.read(source().repository).isEmpty)
        let replacement = UUID().uuidString
        try PullKey.save(replacement,for:repo)
        XCTAssertTrue(try PullKey.read(repo) == replacement)
        try PullKey.remove(repo)
        XCTAssertTrue(try PullKey.read(repo).isEmpty)
    }
}
