import XCTest
import UIKit
import UserNotifications
@testable import DashSnap

final class DashSnapTests:XCTestCase {
    func testScreens() {
        let a = DashScreenParser.parse("Pro offer\n$59.85\n1 hr 9 min\n12.5 mi\n4 items 6 units 2 stops\nExample Market\nAccept")
        XCTAssertEqual(a.kind,.offer)
        XCTAssertEqual(a.pay,59.85)
        XCTAssertEqual(a.minutes,69)
        XCTAssertEqual(a.miles,12.5)
        XCTAssertEqual([a.items,a.units,a.stops],[4,6,2])
        XCTAssertEqual(a.store,"Example Market")
        XCTAssertEqual(a.banner,"Pro")
        let b = DashScreenParser.parse("$10.10+\n24 min\nAccept")
        XCTAssertTrue(b.hasPlus)
        XCTAssertEqual(b.minutes,24)
        let h = DashScreenParser.parse("Dropoff\n101 Pixelbrook Ln, Apt 3B\nCustomer: Sample\nNotes: Call")
        XCTAssertEqual(h.kind,.dropoff)
        XCTAssertEqual(h.full,"101 Pixelbrook Ln, Apt 3B")
        XCTAssertFalse(String(decoding:try! JSONEncoder().encode(h),as:UTF8.self).contains("Sample"))
        XCTAssertEqual(h.notes,"Call")
        let p = DashScreenParser.parse("Total $12.25\nBase pay $4.25\nCustomer tips $8.00")
        XCTAssertEqual(p.kind,.payout)
        XCTAssertEqual([p.pay,p.base,p.tips],[12.25,4.25,8])
        XCTAssertEqual(DashScreenParser.parse("Weather").kind,.unknown)
    }
    func testKeys() {
        XCTAssertEqual("101 Pixelbrook Ln.".key,"101 PIXELBROOK Lane".key)
        for (a,b) in [("101 Pixelbrook Ln","107 Pixelbrook Ln"),("222 Cloudberry Way","223 Cloudberry Way"),("314 Moonbeam Ct","308 Moonbeam Ct"),("314 Moonbeam Ct #2","314 Moonbeam Ct Apt 3")] {
            XCTAssertNotEqual(a.key,b.key)
        }
    }
    @MainActor func testFlow() async throws {
        let db = try Store(memory:true)
        _ = try db.load(.gate_codes,CSV.gate_codes.header+"\nPixelbrook Lane,Park,,,0001,true,,local")
        XCTAssertEqual(db.gate("107 Pixelbrook Ln"),"0001")
        let h = DashScreenParser.parse("Deliver to: 101 Pixelbrook Ln Apt 2")
        XCTAssertEqual(try db.process(h),"Gate: 0001\nHeld: 101 Pixelbrook Ln, Apt 2")
        db.pending.held?.items = 4
        let p = DashScreenParser.parse("Base pay $3\nCustomer tips $7")
        XCTAssertEqual(try db.process(p),"Paid $10.00 (101 Pixelbrook Ln, Apt 2)")
        XCTAssertNil(db.pending.held)
        db.record(h.full).fields[5] = "do not deliver"
        let o = DashScreenParser.parse("Offer $10.10+\n24 min\nDelivery address: 101 Pixelbrook Ln Apt 2")
        XCTAssertEqual(try db.process(o),"DO NOT DELIVER\nGate: 0001\nRepeat customer\n\(db.orders[0].fields[0]) - $10.00 (4 items)\nAbout $25/hr")
        XCTAssertEqual(try db.process(p),"Paid $10.00 (101 Pixelbrook Ln, Apt 2)")
        XCTAssertEqual(try db.process(p),"Paid $10.00 (no held address)")
    }
    @MainActor func testCSV() async throws {
        let db = try Store(memory:true)
        let rows = ["100 Elm","20 Oak","20 Ash"].map { ["2026-01-01","10:00",$0,"","1","false","","","","","","1","0","false","false","say \"hi\",\nagain"] }
        let text = CSV.completed_orders.encode(rows)
        for _ in 0..<2 { XCTAssertEqual(try db.load(.completed_orders,text),3) }
        let out = try CSV.completed_orders.read(CSV.export(db.orders))
        XCTAssertEqual(out.map{$0[2]},["20 Ash","20 Oak","100 Elm"])
        XCTAssertEqual(out[0][15],rows[0][15])
    }
    func testAddressSelectionAndGateCodes() {
        let h = DashScreenParser.parse("Dropoff\n2 bags\n3 Blue boxes\n2nd floor\n5G\n314 Moonbeam Ct\nNotes: Gate #0000")
        XCTAssertEqual(h.full,"314 Moonbeam Ct")
        XCTAssertEqual(h.notes,"Gate #0000")
        XCTAssertEqual("Code: #0002".unitID,"")
        XCTAssertEqual("Gate #0000".unitID,"")
        XCTAssertEqual(DashScreenParser.parse("Deliver to: 314 Moonbeam Ct #7B\nNotes: Gate #0000").full,"314 Moonbeam Ct, Apt 7B")
        XCTAssertEqual(DashScreenParser.parse("Dropoff\n314 Moonbeam Ct, Gate code #0000").full,"314 Moonbeam Ct")
        XCTAssertEqual(DashScreenParser.parse("Delivery address: 101 Pixelbrook\nNotes: #0002").full,"101 Pixelbrook")
        XCTAssertEqual(DashScreenParser.parse("Dropoff\n2 bags\n2nd floor\n5G").kind,.unknown)
    }

    @MainActor func testBuildingFlags() async throws {
        let store = try Store(memory:true)
        let building = store.record("314 Moonbeam Court")
        building.fields[5] = "do not deliver"
        let offer = Scan(kind:.offer,address:"314 Moonbeam Ct",unit:"7B")
        XCTAssertEqual(try store.process(offer),"DO NOT DELIVER\nNew customer")
        building.fields[5] = ""
        store.record("314 Moonbeam Ct Apt 8").fields[5] = "DO NOT DELIVER"
        XCTAssertEqual(try store.process(offer),"New customer")
        store.record(offer.full).fields[5] = "DO NOT DELIVER"
        XCTAssertEqual(try store.process(offer),"DO NOT DELIVER\nNew customer")
    }

    func testCollapsedPayout() {
        let s = DashScreenParser.parse("This dash so far\n$14.62\nTotal online time\n2 hr 33 min\nThis offer v\nYour Pro Shopper ratings gave you priority for this offer\n$14.62\nContinue dashing")
        XCTAssertEqual(s.kind,.payout)
        XCTAssertEqual(s.pay,14.62)
        XCTAssertEqual(DashScreenParser.parse("This dash so far\n$81.03\nThis offer\n$14.62").pay,14.62)
    }

    func testStackedPayout() {
        let s = DashScreenParser.parse("This dash so far\n$86.90\nThis offer ^\n$37.17\nDoor Dash pay\nBase pay\nCustomer tips\nExample Market #001 DSD\n$5.95\n$31.22\nContinue dashing")
        XCTAssertEqual(s.kind,.payout)
        XCTAssertEqual([s.pay,s.base,s.tips],[37.17,5.95,31.22])
        let peak = DashScreenParser.parse("This offer\n$41.91\nDoorDash pay\nBase pay\nPeak pay\nCustomer tips\n$8.60\n$2.00\n$31.31\nContinue dashing")
        XCTAssertEqual([peak.pay,peak.base,peak.tips],[41.91,10.60,31.31])
        let onlyRows = DashScreenParser.parse("Door Dash pay\nCustomer tips\n$5.95\n$31.22")
        XCTAssertEqual(onlyRows.kind,.payout)
        XCTAssertEqual(onlyRows.pay,37.17,accuracy:0.001)
    }

    func testSeparateDropoffUnit() {
        for marker in ["Hand it to customer","Handed order to customer","Directions","Leave it at the door","by 9:02 AM","by 12:30 PM"] {
            let s = DashScreenParser.parse("\(marker)\n314 Moonbeam Ct\nExample Market #001\nGate #0000\nCode #123\nApt/Suite Apt 448")
            XCTAssertEqual(s.kind,.dropoff,marker)
            XCTAssertEqual(s.full,"314 Moonbeam Ct, Apt 448")
        }
        XCTAssertEqual(DashScreenParser.parse("Directions\n314 Moonbeam Ct #7B\nUnit 448").unit,"7B")
        XCTAssertEqual(DashScreenParser.parse("Directions\n314 Moonbeam Ct\nExample Market #001\nGate #0000").unit,"")
    }

    func testOfferSkipsStore() {
        let offer = "Accept\n$19.95\nExample Market\n123 Market St, Testville, 00000 XX"
        let s = DashScreenParser.parse(offer + "\n101 Pixelbrook Ln, Testville, XX")
        XCTAssertEqual(s.kind,.offer)
        XCTAssertEqual(s.store,"Example Market")
        XCTAssertEqual(s.address,"101 Pixelbrook Ln")
        XCTAssertEqual(s.full.key,"101 Pixelbrook Lane (Testville)".key)
        XCTAssertEqual(DashScreenParser.parse(offer).address,"123 Market St")
    }

    @MainActor func testUnreadablePayoutPreservesHold() async throws {
        let db = try Store(memory:true)
        _ = try db.process(Scan(kind:.dropoff,address:"101 Pixelbrook Ln"))
        let scan = DashScreenParser.parse("This dash so far\n$86.90\nThis offer\nContinue dashing")
        XCTAssertEqual(scan.kind,.payout)
        XCTAssertEqual(scan.pay,0)
        _ = try db.process(scan)
        XCTAssertEqual(db.pending.held?.address,"101 Pixelbrook Ln")
        XCTAssertTrue(db.orders.isEmpty)
    }

    @MainActor func testEmptyAndTwoScans() async throws {
        let db = try Store(memory:true)
        XCTAssertEqual([db.orders.count,db.addresses.count,db.apartments.count,db.gates.count],[0,0,0,0])
        let offer = DashScreenParser.parse("Offer $12.00\n20 min\n3 items 5 units 2.5 mi\nPickup: Test Market\n123 Market St\n456 Main St\nAccept")
        XCTAssertEqual(offer.address,"456 Main St")
        _ = try db.process(offer)
        XCTAssertEqual(try db.process(DashScreenParser.parse("Weather update")),"")
        XCTAssertEqual(db.pending.offer?.address,offer.address)
        _ = try db.process(Scan(kind:.payout,pay:14))
        let o = try XCTUnwrap(db.orders.first)
        XCTAssertEqual(o.full,offer.address)
        XCTAssertEqual(Array(o.fields[7...9]),["3","5","2.5"])
        XCTAssertNil(db.pending.held)
        XCTAssertNil(db.pending.offer)
    }

    @MainActor func testMiddleScanLearning() async throws {
        let db = try Store(memory:true)
        let offer = Scan(kind:.offer,address:"123 Main St",pay:10,miles:3,minutes:22,items:2,units:4)
        for cue in ["Leave it at the door","Hand it to customer","Dropoff instructions","Deliver by","Complete delivery","Take photo","Call customer","Message customer"] {
            XCTAssertEqual(DashScreenParser.parse("Offer $10\nAccept\n123 Main St\n"+cue).kind,.dropoff)
        }
        for (note,code) in [("gate #0000","0000"),("code 0001","0001"),("dial *0002","*0002"),("#0003","0003")] {
            XCTAssertEqual(DashScreenParser.parse("Take photo\n123 Main St\nInstructions: "+note).gateCode,code)
        }
        _ = try db.process(offer)
        let drop = DashScreenParser.parse("Deliver by 1:00 PM\n123 Main Street\nBldg 4\nInstructions: dial *0002")
        _ = try db.process(drop)
        _ = try db.process(Scan())
        XCTAssertEqual(db.pending.held?.minutes,22)
        XCTAssertEqual(db.pending.held?.pay,10)
        XCTAssertEqual(db.pending.offer?.items,2)
        XCTAssertEqual(db.gate(offer.full),"*0002")
        XCTAssertEqual(db.apartments.count,1)
        _ = try db.process(Scan(kind:.payout,pay:14))
        XCTAssertEqual(db.history("123 Main St Apt 4").count,1)
        XCTAssertTrue(try db.process(drop).contains("$14.00 (2 items)"))
        let apt = try XCTUnwrap(db.apartments.first)
        apt.fields[0] = "Example Apartments"
        apt.fields[5] = ""
        apt.fields[7] = "Use buzzer"
        let summary = try db.process(offer)
        XCTAssertTrue(summary.contains("Example Apartments"))
        XCTAssertTrue(summary.contains("Gated, no code"))
        XCTAssertFalse(summary.contains("Use buzzer"))
    }

    @MainActor func testEditsAndBackup() async throws {
        let db = try Store(memory:true)
        var row = ["2026-01-01","11:22:33","123 Main St","","10","false","","2","","3","","12","","false","false",""]
        try db.manual(nil,row:row,unit:"1")
        let o = try XCTUnwrap(db.orders.first)
        row[2] = "456 Main St"
        try db.manual(o,row:row,unit:"2")
        XCTAssertEqual(db.record("123 Main St Apt 1").fields[2],"0")
        db.record(o.full).gate = "0000"
        let files = try db.backup()
        XCTAssertEqual(files.count,4)
        let copy = try Store(memory:true)
        for url in files {
            let kind = try XCTUnwrap(CSV(rawValue:url.deletingPathExtension().lastPathComponent))
            _ = try copy.load(kind,String(contentsOf:url,encoding:.utf8))
        }
        XCTAssertEqual(copy.orders.first?.unit,"2")
        XCTAssertEqual(copy.gate(o.full),"0000")
        try db.remove(o)
        XCTAssertTrue(db.orders.isEmpty)
        XCTAssertEqual(db.record("456 Main St Apt 2").fields[2],"0")
    }

    @MainActor func testLegacyPendingAndGateOnlyBackup() async throws {
        let db = try Store(memory:true)
        let offer = Scan(kind:.offer,address:"123 Main St",pay:10,minutes:20)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(offer)) as? [String:Any])
        json.removeValue(forKey:"gateCode")
        db.pending.offerData = try JSONSerialization.data(withJSONObject:json)
        XCTAssertEqual(db.pending.offer?.minutes,20)
        let drop = DashScreenParser.parse("Complete delivery\n123 Main St\nInstructions: #0000")
        _ = try db.process(drop)
        let unrelated = DashScreenParser.parse("Accept\n$100.00\nPayment request")
        XCTAssertEqual(unrelated.kind,.unknown)
        XCTAssertEqual(try db.process(unrelated),"")
        XCTAssertEqual(db.pending.held?.address,offer.address)
        XCTAssertEqual(db.pending.offer?.pay,10)
        _ = try db.process(Scan(kind:.payout,pay:15,base:5,tips:10))
        let restored = try Store(memory:true)
        for url in try db.backup() {
            let kind = try XCTUnwrap(CSV(rawValue:url.deletingPathExtension().lastPathComponent))
            _ = try restored.load(kind,String(contentsOf:url,encoding:.utf8))
        }
        let order = try XCTUnwrap(restored.orders.first)
        XCTAssertTrue(order.unit.isEmpty)
        XCTAssertEqual(order.tips,10)
        XCTAssertEqual(order.basePay,5)
        XCTAssertEqual(restored.gate(order.full),"0000")
        XCTAssertTrue(restored.apartments.isEmpty)
    }

    @MainActor func testWebhookSnapshotWithoutNetwork() async throws {
        let db = try Store(memory:true)
        let offer = Scan(kind:.offer,address:"123 Main St",pay:10,minutes:20)
        _ = try db.process(offer)
        let payout = Scan(kind:.payout,pay:15,base:5,tips:10)
        _ = try db.process(payout)
        let p = db.snapshot("payout",scan:payout,source:offer,order:db.orders.first,full:offer.full)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(p)) as? [String:Any])
        XCTAssertEqual(json["event"] as? String,"payout")
        XCTAssertNotNil(json["timestamp"])
        XCTAssertEqual(p.order?["payout"],"15.00")
        XCTAssertEqual(p.source?.minutes,20)
        XCTAssertNil(Webhook.endpoint(""))
        XCTAssertNil(Webhook.endpoint("invalid"))
    }

    func testOfferCandidates() {
        func address(_ body:String) -> String {
            DashScreenParser.parse("Offer $15.00\n20 min\n"+body+"\nAccept").address
        }
        for marker in ["Shop at","Pick up","Example Market","Unlabeled Merchant"] {
            XCTAssertEqual(address(marker+"\n123 Main St"),"123 Main St")
            XCTAssertEqual(address(marker+"\n123 Main St\n456 Second Rd\n789 Other Dr"),"789 Other Dr")
        }
        XCTAssertEqual(address("123 Main St\n456 Other Rd"),"456 Other Rd")
        XCTAssertEqual(address("123 Main St\n2 Map Points"),"123 Main St")
        XCTAssertEqual(address("123 Main St\nDelivery address: 456 Second Rd"),"456 Second Rd")
    }

    @MainActor func testNoNameCaptureOrForwarding() async throws {
        let db = try Store(memory:true)
        let drop = DashScreenParser.parse("Dropoff\n123 Main St\nCustomer: Placeholder\nInstructions: Call Placeholder")
        _ = try db.process(drop)
        XCTAssertFalse(String(decoding:db.pending.data,as:UTF8.self).contains("Placeholder"))
        _ = try db.process(Scan(kind:.payout,pay:12))
        let order = try XCTUnwrap(db.orders.first)
        XCTAssertFalse(order.fields[15].contains("Placeholder"))
        order.fields[15] = "Placeholder | Apt 1"
        db.record(drop.full).fields[6] = "Placeholder"
        let payload = db.snapshot("manual_order",scan:drop,order:order,full:drop.full)
        let text = String(decoding:try JSONEncoder().encode(payload),as:UTF8.self)
        XCTAssertFalse(text.contains("Placeholder"))
        XCTAssertFalse(text.contains("\"customer\""))
    }

    @MainActor func testRepairAndHouseHistory() async throws {
        let db = try Store(memory:true)
        var row = ["2026-01-01","11:22:33","123 Main Street","","10","false","","3","","","","12","","false","false","Order #001"]
        let legacy = CompletedOrder(row)
        legacy.unit = "001"
        db.db.insert(legacy)
        db.orders.append(legacy)
        _ = db.record(legacy.full)
        let csv = CSV.completed_orders.encode([row])
        _ = try db.load(.completed_orders,csv)
        XCTAssertEqual(db.orders.count,1)
        XCTAssertEqual(legacy.unit,"")
        XCTAssertFalse(db.addresses.contains { $0.fields[0].unitID == "001" })
        row[2] = "456 Second Rd"
        row[15] = "Order #001 | Suite 2B"
        _ = try db.load(.completed_orders,CSV.completed_orders.encode([row]))
        let house = Scan(kind:.offer,address:"456 Second Road")
        XCTAssertTrue(try db.process(house).contains("Repeat customer\n2026-01-01 - $12.00 (3 items)"))
        XCTAssertEqual(try db.process(Scan(kind:.offer,address:house.address,unit:"3B")),"New customer")
        XCTAssertEqual(db.history("456 Second Rd Apt 2B").count,1)
    }

    @MainActor func testDuplicateAddressesAndReset() async throws {
        let db = try Store(memory:true)
        let row = ["123 Main St (Testville)","","2","3","0","DO NOT DELIVER","Side door"]
        let other = ["123 Main Street","","1","5","0","","Ring bell"]
        let csv = CSV.addresses.encode([row,other])
        for _ in 0..<2 { _ = try db.load(.addresses,csv) }
        XCTAssertEqual(db.addresses.count,1)
        XCTAssertTrue(db.addresses[0].flagged)
        XCTAssertEqual(db.addresses[0].fields[3],"5")
        let duplicate = AddressRecord(row)
        db.db.insert(duplicate)
        db.addresses.append(duplicate)
        _ = try db.load(.addresses,csv)
        XCTAssertEqual(db.addresses.count,1)
        _ = try db.process(Scan(kind:.offer,address:"123 Main St",unit:"1"))
        _ = try db.process(Scan(kind:.payout,pay:12))
        _ = try db.process(Scan(kind:.offer,address:"123 Main St"))
        _ = try db.process(Scan(kind:.dropoff,address:"123 Main St",unit:"2"))
        _ = try db.load(.gate_codes,CSV.gate_codes.header+"\nMain St,,,,0000,true,,test")
        try db.clearLocalData()
        XCTAssertNil(db.pending.offer)
        XCTAssertNil(db.pending.held)
        XCTAssertEqual([db.addresses.count,db.apartments.count,db.gates.count,db.orders.count],[0,0,0,0])
        _ = try db.load(.addresses,csv)
        XCTAssertEqual(db.addresses.count,1)
    }

    func testShopAndDeliverMapBubbleAbovePrice() {
        // Keep the Vision reading order and punctuation with fictional locations.
        let text = """
        Maple Brook Ln
        Blue Lake Ln
        1234 Meadow Fields Ln
        $15.25 incl. tips
        2 stops (1.2 mi) · 33 min
        Shop & deliver
        M-K-T
        5678 E Sample City Pkwy, Sample City, 00000 XX
        Shop for 15 items (17 units, ~23 min)
        Customer dropoff
        Accept
        """
        let scan = DashScreenParser.parse(text)
        XCTAssertEqual(scan.kind,.offer)
        XCTAssertEqual(scan.address,"1234 Meadow Fields Ln")
        XCTAssertEqual(scan.pay,15.25)
        XCTAssertEqual(scan.minutes,33)
        XCTAssertEqual(scan.items,15)
        XCTAssertEqual(scan.miles,1.2)
    }

    func testMapAndSheetCandidatePriority() {
        func address(_ lines:String) -> String {
            DashScreenParser.parse(lines+"\nAccept\n33 min").address
        }
        let map = "Blue Lake Ln\n123 Main St\n$15.25\n"
        XCTAssertEqual(address(map+"456 Market Rd"),"123 Main St")
        XCTAssertEqual(address(map+"M-K-T\n456 Market Rd"),"123 Main St")
        for label in ["Deliver to","Delivery address","Drop-off"] {
            XCTAssertEqual(address(map+label+"\n789 Oak Ln\nShop for 3 items"),"789 Oak Ln")
        }
        // Neither the position of the pickup nor its merchant name is required.
        for cue in ["Shop for 3 items","Pick up","Customer dropoff"] {
            XCTAssertEqual(address("$15.25\n123 Main St\n456 Market Rd\n•\n•\n"+cue),"123 Main St")
        }
        XCTAssertEqual(address("$15.25\n123 Main St\nM-K-T\n456 Market Rd"),"123 Main St")
        XCTAssertEqual(address("123 Main St\n456 Oak Ln\n$15.25"),"123 Main St")
        XCTAssertEqual(address("$15.25\n123 Main St\n456 Oak Ln"),"456 Oak Ln")
    }

    func testLastOfferDestination() {
        for merchant in ["Market (15 items)", "• Market\n15 items (17 units)", "Market • (15 items)"] {
            let offer = "Accept\n$15.00\n\(merchant)\n100 Market Pkwy\n200 Oak Ln"
            XCTAssertEqual(DashScreenParser.parse(offer).address,"200 Oak Ln")
            XCTAssertEqual(DashScreenParser.parse(offer+"\n2 Blue boxes").address,"200 Oak Ln")
            XCTAssertEqual(DashScreenParser.parse(offer+"\nDeliver to: 300 Third Rd\n400 Fourth St").address,"300 Third Rd")
        }
        XCTAssertEqual(DashScreenParser.parse("Dropoff\n100 Main St\n200 Oak Ln").address,"100 Main St")
    }

    @MainActor func testAutomaticOfferPay() async throws {
        let db = try Store(memory:true)
        for (offer,paid,plus,tip) in [(10.0,13.25,true,"3.25"),(10,10,false,"0.00"),(10,8,true,"0.00"),(0,8,false,"0.00")] {
            if offer > 0 {
                _ = try db.process(Scan(kind:.offer,address:"123 Main St",pay:offer,hasPlus:plus))
            }
            _ = try db.process(Scan(kind:.payout,pay:paid))
            let row = try XCTUnwrap(db.orders.last?.fields)
            XCTAssertEqual(row[4],money(offer > 0 ? offer : paid))
            XCTAssertEqual(row[5],String(plus))
            XCTAssertEqual(row[12],tip)
        }
    }

    @MainActor func testMetricThresholds() async throws {
        let db = try Store(memory:true)
        let offer = Scan(kind:.offer,address:"123 Main St",pay:12,miles:8,minutes:30)
        XCTAssertEqual(OfferMetrics().lines(for:offer),["About $24/hr"])
        var prefs = OfferMetrics(mileage:true,minimumHour:"25",minimumMile:"2")
        XCTAssertEqual(try db.process(offer,metrics:prefs),"New customer\nAbout $24/hr (below $25/hr)\n$1.50/mi (below $2.00/mi)")
        prefs.hourly = false
        prefs.minimumMile = "1.50"
        XCTAssertEqual(prefs.lines(for:offer),["$1.50/mi"])
        prefs.minimumMile = "0"
        XCTAssertEqual(prefs.lines(for:offer),["$1.50/mi"])
        XCTAssertTrue(prefs.lines(for:Scan()).isEmpty)
    }

    @MainActor func testSilentFlaggedNotifications() async throws {
        let db = try Store(memory:true)
        db.record("123 Main Street").fields[5] = "DO NOT DELIVER"
        for kind in [Scan.Kind.offer,.dropoff] {
            let scan = Scan(kind:kind,address:"123 Main St",unit:"2")
            let message = try db.process(scan)
            XCTAssertTrue(message.hasPrefix("DO NOT DELIVER\n"))
            let content = Capture.notification(message,flagged:db.flagged(scan.full))
            XCTAssertNil(content.sound)
            XCTAssertEqual(content.title,"DO NOT DELIVER")
            XCTAssertEqual(content.interruptionLevel,.timeSensitive)
            XCTAssertFalse(content.body.contains("DO NOT DELIVER"))
        }
        let content = Capture.notification("New customer",flagged:false)
        XCTAssertEqual(content.title,"DropLog")
        XCTAssertNil(content.sound)
        XCTAssertEqual(content.interruptionLevel,.active)
    }

    @MainActor func testScreenshotWebhookVisionText() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let size = CGSize(width:1000,height:400)
        let image = UIGraphicsImageRenderer(size:size,format:format).pngData { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin:.zero,size:size))
            ("DropLog Test Pattern" as NSString).draw(at:CGPoint(x:40,y:80),
                withAttributes:[.font:UIFont.systemFont(ofSize:50,weight:.medium),.foregroundColor:UIColor.black])
        }
        let result = try await Capture.recognizeWithText(image)
        let scan = try await Capture.recognize(image)
        XCTAssertFalse(result.text.isEmpty)
        XCTAssertEqual(scan.notes,"setupTest")
        XCTAssertEqual(result.scan.notes,scan.notes)
        XCTAssertEqual(result.scan.kind,.unknown)
        for inApp in [true,false] {
            let payload = HookPayload.screenshot(text:result.text,kind:result.scan.kind,inApp:inApp)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(payload)) as? [String:Any])
            XCTAssertEqual(Set(json.keys),["event","timestamp","scan_kind","ocr_text","in_app"])
            XCTAssertEqual(json["event"] as? String,"screenshot")
            XCTAssertEqual(json["in_app"] as? Bool,inApp)
            XCTAssertEqual(json["scan_kind"] as? String,"unknown")
            XCTAssertEqual(json["ocr_text"] as? String,result.text)
        }
    }

    func testScreenshotLimitsAndError() throws {
        for value in ["A","💡\n\"/"] {
            let text = String(repeating:value,count:8100)
            let payload = HookPayload.screenshot(text:text,kind:.offer,inApp:false)
            let prefix = try XCTUnwrap(payload.ocr_text)
            XCTAssertTrue(text.hasPrefix(prefix))
            if value == "A" { XCTAssertEqual(prefix.count,8000) }
            XCTAssertEqual(payload.ocr_truncated,true)
            XCTAssertEqual(payload.scan_kind,"offer")
            XCTAssertLessThan(try JSONEncoder().encode(payload).count,10000)
        }
        let failed = HookPayload.screenshot(text:"",kind:.unknown,inApp:false,ocrError:true)
        XCTAssertEqual(failed.ocr_text,"")
        XCTAssertEqual(failed.ocr_error,true)
    }

    @MainActor func testActiveCompletion() async throws {
        let db = try Store(memory:true)
        _ = try db.process(Scan(kind:.offer,address:"123 Main St",store:"Example Market",pay:12,miles:2,minutes:30,items:3,units:4,hasPlus:true))
        _ = try db.process(Scan(kind:.dropoff,address:"123 Main St",unit:"2"))
        db.pending.held?.items = 6
        db.pending.held?.miles = 3.5
        let active = try XCTUnwrap(ActiveOrder(db))
        for input in ["","0","-1","invalid","1.234"] {
            XCTAssertThrowsError(try db.completeActive(active,payout:input))
        }
        XCTAssertTrue(db.orders.isEmpty)
        try db.completeActive(active,payout:"15.25")
        XCTAssertThrowsError(try db.completeActive(active,payout:"15.25"))
        XCTAssertEqual(db.orders.count,1)
        let order = try XCTUnwrap(db.orders.first)
        XCTAssertEqual(order.unit,"2")
        XCTAssertEqual([3,4,7,9,11,12,15].map { order.fields[$0] },
                       ["Example Market","12.00","6","3.5","15.25","3.25","Estimate 30 min | Apt 2"])
        XCTAssertNil(db.pending.held)
        XCTAssertNil(db.pending.offer)
        XCTAssertEqual(db.record(order.full).fields[2],"1")
        XCTAssertEqual(db.record(order.full).fields[4],"3.25")
    }

    @MainActor func testActiveOfferOnly() async throws {
        let db = try Store(memory:true)
        _ = try db.process(Scan(kind:.offer,address:"123 Main St"))
        try db.completeActive(XCTUnwrap(ActiveOrder(db)),payout:"10")
        XCTAssertEqual(db.orders.first?.fields[4],"10.00")
        XCTAssertEqual(db.orders.first?.fields[12],"0.00")
        XCTAssertNil(db.pending.offer)
    }

    @MainActor func testOrderGateOverride() async throws {
        let db = try Store(memory:true)
        let full = "123 Main St, Apt 2"
        _ = try db.load(.gate_codes,CSV.gate_codes.header+"\nMain St,,,,0001,true,,test")
        XCTAssertEqual(db.gate(full),"0001")
        try db.saveGate("0001",original:db.gate(full),full:full)
        XCTAssertTrue(db.addresses.isEmpty)
        let apt = db.ensureApartment(full)
        apt.fields[5] = "0002"
        try db.saveGate("0002",original:db.gate(full),full:full)
        XCTAssertTrue(db.addresses.isEmpty)
        try db.saveGate(" 0003 ",original:db.gate(full),full:full)
        XCTAssertEqual(db.gate(full),"0003")
        try db.saveGate("",original:db.gate(full),full:full)
        XCTAssertEqual(db.record(full).gate,"")
        XCTAssertEqual(db.gate(full),"0002")
        XCTAssertEqual(db.gates.first?.fields[4],"0001")
    }

    func testDailyGoal() {
        let unset = DailyGoal(target:0,total:50)
        XCTAssertFalse(unset.isSet)
        XCTAssertEqual(unset.progress,0)
        XCTAssertEqual(unset.remaining,0)
        let partial = DailyGoal(target:100,total:32.75)
        XCTAssertEqual(partial.remaining,67.25)
        XCTAssertEqual(partial.progress,0.3275,accuracy:0.00001)
        let exact = DailyGoal(target:0.30,total:0.10+0.20)
        XCTAssertEqual(exact.remaining,0)
        XCTAssertEqual(exact.progress,1)
        XCTAssertEqual(exact.status,"Goal met")
        let over = DailyGoal(target:100,total:115.25)
        XCTAssertEqual(over.remaining,0)
        XCTAssertEqual(over.progress,1)
        XCTAssertEqual(over.status,"Goal met · +$15.25")
    }

    @MainActor func testApartmentBannerNeverContainsNotes() async throws {
        let db = try Store(memory:true)
        let address = "123 Main St"
        let apt = db.ensureApartment(address)
        let notes = "Leasing office 555-0100. Listing research: call before arrival."
        apt.fields[0] = "Example Apartments"
        apt.fields[4] = "true"
        apt.fields[7] = notes
        for kind in [Scan.Kind.offer,.dropoff] {
            for code in ["0000",""] {
                apt.fields[5] = code
                let message = try db.process(Scan(kind:kind,address:address,unit:"2"))
                let banner = Capture.notification(message,flagged:false).body
                XCTAssertTrue(banner.contains("Example Apartments"))
                XCTAssertTrue(banner.contains(code.isEmpty ? "Gated, no code" : "Gate: 0000"))
                XCTAssertEqual(banner.contains("Gated, no code"),code.isEmpty)
                XCTAssertFalse(banner.contains("Leasing"))
                XCTAssertFalse(banner.contains("555-0100"))
                XCTAssertFalse(banner.contains("Listing"))
                XCTAssertEqual(apt.fields[7],notes)
            }
        }
        apt.fields[4] = "false"
        XCTAssertEqual(db.accessLines(address),["Example Apartments"])
    }
}
