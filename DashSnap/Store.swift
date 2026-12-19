import Foundation
import SwiftData
import Observation

@Model final class AddressRecord {
    var fields: [String]
    var gate = ""
    init(_ row:[String]) { fields = row }
    var flagged: Bool { fields[5].localizedCaseInsensitiveContains("DO NOT DELIVER") }
}
@Model final class ApartmentRecord {
    var fields: [String]
    init(_ row:[String]) { fields = row }
}
@Model final class GateCodeRecord {
    var fields: [String]
    init(_ row:[String]) { fields = row }
}
@Model final class CompletedOrder {
    var fields: [String]
    var unit: String
    var basePay = 0.0
    var tips = 0.0
    init(_ row:[String]) {
        fields = row
        unit = row[2].unitID.isEmpty ? row[15].orderUnit : row[2].unitID
    }
    var full: String { fields[2].house + (unit.isEmpty ? "" : ", Apt " + unit) }
    var summary: String {
        fields[0] + " - $" + money(fields[11].amount) + (fields[7].amount > 0 ? " (" + fields[7] + " items)" : "")
    }
}
@Model final class PendingDropoff {
    var data: Data
    var offerData: Data
    init() { data = Data(); offerData = Data() }
    var held: Scan? {
        get { try? JSONDecoder().decode(Scan.self,from:data) }
        set { data = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }
    var offer: Scan? {
        get { try? JSONDecoder().decode(Scan.self,from:offerData) }
        set { offerData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }
}

func stamp(_ format:String, _ date:Date = Date()) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier:"en_US_POSIX")
    f.dateFormat = format
    return f.string(from:date)
}

@MainActor @Observable final class Store {
    static let shared = try! Store()
    let memory:Bool
    let container: ModelContainer
    let db: ModelContext
    var addresses:[AddressRecord]
    var apartments:[ApartmentRecord]
    var gates:[GateCodeRecord]
    var orders:[CompletedOrder]
    let pending:PendingDropoff

    init(memory:Bool = false) throws {
        self.memory = memory
        let container = try ModelContainer(for:AddressRecord.self,ApartmentRecord.self,GateCodeRecord.self,CompletedOrder.self,PendingDropoff.self, configurations:ModelConfiguration(isStoredInMemoryOnly:memory))
        self.container = container
        let context = container.mainContext
        db = context
        addresses = try context.fetch(FetchDescriptor<AddressRecord>())
        apartments = try context.fetch(FetchDescriptor<ApartmentRecord>())
        gates = try context.fetch(FetchDescriptor<GateCodeRecord>())
        orders = try context.fetch(FetchDescriptor<CompletedOrder>())
        pending = try context.fetch(FetchDescriptor<PendingDropoff>()).first ?? PendingDropoff()
        if pending.modelContext == nil { context.insert(pending) }
        try repairRecords()
    }
    func record(_ full:String) -> AddressRecord {
        if let a = addresses.first(where:{ $0.fields[0].key == full.key }) { return a }
        let a = AddressRecord([full,"","0","0","0","",""])
        db.insert(a)
        addresses.append(a)
        return a
    }
    func gate(_ full:String) -> String {
        guard !full.isEmpty else { return "" }
        for key in [full.key,full.house.key] {
            if let a = addresses.first(where:{$0.fields[0].key == key && !$0.gate.isEmpty}) { return a.gate }
        }
        if let a = apartments.first(where:{$0.fields[1].normalized == full.normalized && !$0.fields[5].isEmpty}) { return a.fields[5] }
        return gates.first { $0.fields[0].normalized == full.street }?.fields[4] ?? ""
    }
    func history(_ full:String,wholeHouse:Bool = false) -> [CompletedOrder] {
        let key = wholeHouse ? full.normalized : full.key
        return orders.filter { !$0.full.isEmpty && (wholeHouse ? $0.full.normalized : $0.full.key) == key }.sorted { $0.fields[0...1].lexicographicallyPrecedes($1.fields[0...1]) }
    }
    var today:[CompletedOrder] {
        let days = ["yyyy-MM-dd","M/d/yyyy","MM/dd/yyyy","M/d/yy","MM/dd/yy"].map { stamp($0) }
        return orders.filter { days.contains($0.fields[0]) }
    }
    func flagged(_ full:String) -> Bool {
        guard !full.house.isEmpty else { return false }
        let keys = [full.key,full.house.key]
        return addresses.contains { $0.flagged && keys.contains($0.fields[0].key) }
    }
    func process(_ s:Scan,metrics:OfferMetrics = .current) throws -> String {
        var lines:[String] = []
        var source:Scan?
        var saved:CompletedOrder?
        switch s.kind {
        case .unknown: return ""
        case .offer:
            pending.offer = s
            lines = accessLines(s.full,showName:true)
            let previous = history(s.full,wholeHouse:s.unit.isEmpty)
            var repeatCustomer = !previous.isEmpty
            if !s.address.isEmpty {
                let a = record(s.full)
                a.fields[3] = String(Int(a.fields[3].amount) + 1)
                if flagged(s.full) { lines.insert("DO NOT DELIVER",at:0) }
                repeatCustomer = repeatCustomer || a.fields[2].amount > 0 || (s.unit.isEmpty && addresses.contains { $0.fields[0].normalized == s.address.normalized && $0.fields[2].amount > 0 })
            }
            lines.append(repeatCustomer ? "Repeat customer" : "New customer")
            lines += previous.map(\.summary)
            lines += metrics.lines(for:s)
        case .dropoff:
            guard !s.address.isEmpty else { return "" }
            var held = s
            if let offer = pending.offer, matches(offer,s) {
                held.pay = offer.pay
                held.hasPlus = offer.hasPlus
                held.minutes = offer.minutes
                held.store = offer.store
                held.units = offer.units
                held.stops = offer.stops
                held.banner = offer.banner
                if held.unit.isEmpty { held.unit = offer.unit }
                if held.items == 0 { held.items = offer.items }
                if held.miles == 0 { held.miles = offer.miles }
            }
            pending.held = held
            source = held
            let a = record(held.full)
            let apt = held.unit.isEmpty ? apartment(held.full) : ensureApartment(held.address)
            if let code = held.gateCode,!code.isEmpty {
                if let apt {
                    apt.fields[4] = "true"
                    apt.fields[5] = code
                } else { a.gate = code }
            }
            lines = accessLines(held.full,showName:false)
            if flagged(held.full) { lines.insert("DO NOT DELIVER",at:0) }
            lines.append("Held: " + held.full)
            if !held.unit.isEmpty { lines += history(held.full).map(\.summary) }
        case .payout:
            guard s.pay > 0 else { return "Payout unreadable" }
            source = pending.held ?? pending.offer
            let h = source ?? Scan()
            let o = pending.offer.flatMap { matches($0,h) ? $0 : nil } ?? h
            let offerPay = o.pay > 0 ? o.pay : s.pay
            let hiddenTip = max(0,s.pay - offerPay)
            let now = Date()
            let notes = [o.minutes > 0 ? "Estimate \(o.minutes) min" : "",h.notes,h.unit.isEmpty ? "" : "Apt " + h.unit].filter { !$0.isEmpty }.joined(separator:" | ")
            let row = [stamp("yyyy-MM-dd",now),stamp("HH:mm:ss",now),h.address,o.store,money(offerPay),String(o.hasPlus),o.banner,String(h.items > 0 ? h.items : o.items),String(o.units),String(h.miles > 0 ? h.miles : o.miles),String(o.stops),money(s.pay),money(hiddenTip),"false","false",notes]
            let order = CompletedOrder(row)
            order.unit = h.unit
            order.basePay = s.base
            order.tips = s.tips
            db.insert(order)
            orders.append(order)
            saved = order
            adjust(order,by:1)
            pending.held = nil
            pending.offer = nil
            lines = ["Paid $" + money(s.pay) + " (" + (h.address.isEmpty ? "no held address" : h.full) + ")"]
        }
        try db.save()
        emit(s.kind.rawValue,scan:s,source:source,order:saved,full:source?.full ?? s.full)
        return lines.joined(separator:"\n")
    }
}
