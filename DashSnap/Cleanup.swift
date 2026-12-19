import Foundation
import SwiftData
import UserNotifications

extension Store {
    // Keep the most complete aggregate instead of summing repeated CSV snapshots.
    func mergeAddress(_ target:AddressRecord,_ row:[String],gate:String = "") {
        var result = target.fields
        if result[0].contains("(") && !row[0].contains("(") { result[0] = row[0] }
        if result[1].isEmpty { result[1] = row[1] }
        if row[2].amount > result[2].amount {
            result[2] = row[2]
            result[4] = row[4]
        }
        if row[3].amount > result[3].amount { result[3] = row[3] }
        for i in [5,6] where !row[i].isEmpty && !result[i].components(separatedBy:"\n").contains(row[i]) {
            result[i] = [result[i],row[i]].filter { !$0.isEmpty }.joined(separator:"\n")
        }
        if target.gate.isEmpty { target.gate = gate }
        target.fields = result
    }

    func deduplicateAddresses() {
        var seen:[String:AddressRecord] = [:]
        var unique:[AddressRecord] = []
        for a in addresses {
            let key = a.fields[0].key
            if let existing = seen[key] {
                mergeAddress(existing,a.fields,gate:a.gate)
                db.delete(a)
            } else {
                seen[key] = a
                unique.append(a)
            }
        }
        if unique.count != addresses.count { addresses = unique }
    }

    func repairRecords() throws {
        // Re-encode old pending blobs without deprecated fields. Don't change
        // unreadable blobs in case a newer app version wrote them.
        if var held = pending.held {
            held.notes = held.notes.safeInstruction
            pending.held = held
        }
        if var offer = pending.offer {
            offer.notes = ""
            pending.offer = offer
        }
        deduplicateAddresses()
        for o in orders {
            let addressUnit = o.fields[2].unitID
            let explicit = addressUnit.isEmpty ? o.fields[15].orderUnit : addressUnit
            let hashes = o.fields[15].matches(of: #/#\s*([\w-]+)/#)
            let inferred = !o.unit.isEmpty && hashes.contains { String($0.1).lowercased() == o.unit.lowercased() }
            guard (inferred || o.unit.isEmpty),explicit != o.unit else { continue }
            let old = o.full
            o.unit = explicit
            guard !o.fields[2].isEmpty else { continue }
            _ = record(o.full)
            if inferred && !orders.contains(where:{$0.full.key == old.key}) {
                if let apt = apartment(old) {
                    apt.fields[6] = apt.fields[6].components(separatedBy:",").map(\.clean)
                        .filter { $0.lowercased() != old.unitID.lowercased() }.joined(separator:", ")
                }
                // Only discard empty placeholders. Never discard flags or gate overrides.
                if let a = addresses.first(where:{$0.fields[0].key == old.key}),
                   a.fields[1].isEmpty,a.fields[2].amount == 0,a.fields[3].amount == 0,
                   a.fields[5].isEmpty,a.fields[6].isEmpty,a.gate.isEmpty {
                    addresses.removeAll { $0 === a }
                    db.delete(a)
                }
            }
        }
        if db.hasChanges { try db.save() }
    }

    func clearLocalData() throws {
        do {
            for order in orders { db.delete(order) }
            for address in addresses { db.delete(address) }
            for apt in apartments { db.delete(apt) }
            for street in gates { db.delete(street) }
            for state in try db.fetch(FetchDescriptor<PendingDropoff>()) where state !== pending {
                db.delete(state)
            }
            pending.data = Data()
            pending.offerData = Data()
            try db.save()
        } catch {
            db.rollback()
            throw error
        }
        orders = []
        addresses = []
        apartments = []
        gates = []
        if !memory {
            UNUserNotificationCenter.current().removeAllDeliveredNotifications()
            UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
        }
    }
}
