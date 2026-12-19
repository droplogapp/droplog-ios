import Foundation
import SwiftData

extension Store {
    func matches(_ offer:Scan,_ held:Scan) -> Bool {
        offer.address.normalized == held.address.normalized &&
        (offer.unit.isEmpty || held.unit.isEmpty || offer.unit.lowercased() == held.unit.lowercased())
    }

    func apartment(_ full:String) -> ApartmentRecord? {
        apartments.first { $0.fields[1].normalized == full.normalized }
    }
    func ensureApartment(_ full:String) -> ApartmentRecord {
        if let a = apartment(full) { return a }
        let a = ApartmentRecord(["",full.house,"","","false","","","","DropLog"])
        db.insert(a)
        apartments.append(a)
        return a
    }
    func accessLines(_ full:String,showName:Bool) -> [String] {
        guard !full.isEmpty else { return [] }
        let apt = apartment(full)?.fields
        let code = gate(full)
        var lines = [String]()
        if !code.isEmpty { lines.append("Gate: "+code) }
        if let apt {
            if showName && !apt[0].isEmpty { lines.append(apt[0]) }
            if code.isEmpty && ["true","1","yes","y"].contains(apt[4].lowercased()) && !apt[7].isEmpty {
                lines.append(apt[7])
            }
        }
        return lines
    }

    // Apply deltas to preserve any earlier aggregate history from CSV.
    func adjust(_ order:CompletedOrder,by delta:Int) {
        guard !order.fields[2].clean.isEmpty else { return }
        let a = record(order.full)
        let n = a.fields[2].amount
        let count = max(0,n+Double(delta))
        let sum = a.fields[4].amount*n+Double(delta)*order.fields[12].amount
        a.fields[4] = count == 0 ? "0.00" : money(sum/count)
        a.fields[2] = String(Int(count))
        if delta > 0 && !order.fields[3].isEmpty { a.fields[1] = order.fields[3] }
        guard !order.unit.isEmpty else { return }
        let apt = ensureApartment(order.full)
        var units = apt.fields[6].components(separatedBy:",").map(\.clean).filter { !$0.isEmpty }
        if delta > 0 {
            if !units.contains(where:{$0.lowercased() == order.unit.lowercased()}) { units.append(order.unit) }
        } else if !orders.contains(where:{$0 !== order && $0.full.key == order.full.key}) {
            units.removeAll { $0.lowercased() == order.unit.lowercased() }
        }
        apt.fields[6] = units.joined(separator:", ")
    }

    func manual(_ existing:CompletedOrder?,row:[String],unit:String) throws {
        var r = row
        let u = unit.clean
        r[12] = money(max(0,r[11].amount-r[4].amount))
        r[15] = r[15].withOrderUnit(u)
        let o = existing ?? CompletedOrder(r)
        if existing != nil { adjust(o,by:-1) }
        else { db.insert(o); orders.append(o) }
        o.fields = r
        o.unit = u
        adjust(o,by:1)
        try db.save()
        emit("manual_order",order:o,full:o.full)
    }
    func remove(_ order:CompletedOrder) throws {
        let payload = snapshot("manual_order",order:order,full:order.full)
        adjust(order,by:-1)
        orders.removeAll { $0 === order }
        db.delete(order)
        try db.save()
        if !memory {
            var deleted = payload
            deleted.deleted = true
            Webhook.send(deleted)
        }
    }
    func snapshot(_ event:String,scan:Scan? = nil,source:Scan? = nil,order:CompletedOrder? = nil,full:String) -> HookPayload {
        var p = HookPayload(event:event,scan:scan,source:source)
        p.scan?.notes = ""
        p.source?.notes = ""
        if let order {
            var fields = CSV.completed_orders.named(order.fields)
            fields["unit"] = order.unit
            fields["base_pay"] = money(order.basePay)
            fields["tips"] = money(order.tips)
            p.order = fields
        }
        if !full.isEmpty {
            if let a = addresses.first(where:{$0.fields[0].key == full.key}) {
                p.address = CSV.addresses.named(a.fields)
                p.address?["gate_code"] = gate(full)
            }
            if let apt = apartment(full) { p.apartment = CSV.apartments.named(apt.fields) }
            if let street = gates.first(where:{$0.fields[0].normalized == full.street}) {
                p.street = CSV.gate_codes.named(street.fields)
            }
        }
        return p
    }
    func emit(_ event:String,scan:Scan? = nil,source:Scan? = nil,order:CompletedOrder? = nil,full:String) {
        guard !memory,UserDefaults.standard.bool(forKey:"hookEnabled") else { return }
        Webhook.send(snapshot(event,scan:scan,source:source,order:order,full:full))
    }
}
