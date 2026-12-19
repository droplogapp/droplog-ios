import Foundation

enum CSV: String, CaseIterable {
    case addresses, apartments, gate_codes, completed_orders
    var header:String {
        switch self {
        case .addresses: return "address,store,order_count,offers_seen,avg_hidden_tip,tags,notes"
        case .apartments: return "name,address,city,zip,gated,gate_code,units_delivered,notes,source"
        case .gate_codes: return "street,community,city,zip,gate_code,verified_inside_gate,notes,source"
        case .completed_orders: return "date,time,address,store,offer_pay,has_plus,banner,items,units,miles,stops,payout,hidden_tip,alcohol,test_order,notes"
        }
    }
    func read(_ text:String) throws -> [[String]] {
        var rows:[[String]] = [], row:[String] = [], field = ""
        var quoted = false, closed = false
        let error = CocoaError(.fileReadCorruptFile)
        var chars = (text.drop(while:{$0 == "\u{feff}"}) + "\n").makeIterator()
        while let c = chars.next() {
            if c == "\"" {
                if quoted { quoted = false; closed = true }
                else if closed { field.append(c); quoted = true; closed = false }
                else if field.isEmpty { quoted = true }
                else { throw error }
            } else if !quoted && (c == "," || c.isNewline) {
                row.append(field)
                field = ""
                closed = false
                if c.isNewline {
                    if row != [""] { rows.append(row) }
                    row = []
                }
            } else if closed { throw error }
            else { field.append(c) }
        }
        let columns = header.components(separatedBy:",")
        guard !quoted,rows.first == columns,rows.allSatisfy({$0.count == columns.count}) else { throw error }
        return Array(rows.dropFirst())
    }
    func encode(_ rows:[[String]]) -> String {
        ([header] + rows.map { row in
            row.map { "\"" + $0.replacingOccurrences(of:"\"",with:"\"\"") + "\"" }.joined(separator:",")
        }).joined(separator:"\r\n") + "\r\n"
    }
    static func export(_ orders:[CompletedOrder],backup:Bool = false) -> String {
        func sortKey(_ a:String) -> (Int,String,String) {
            (Int(a.cap(#"^(\d+)"#)) ?? Int.max,a.street,a.key)
        }
        return completed_orders.encode(orders.sorted { sortKey($0.full) < sortKey($1.full) }.map {
            var r = $0.fields
            if !$0.unit.isEmpty && r[15].orderUnit.isEmpty { r[15] = r[15].withOrderUnit($0.unit) }
            if backup { r[15] += "\n[DropLog pay] "+money($0.basePay)+","+money($0.tips) }
            return r
        })
    }
}
extension Store {
    func load(_ type:CSV,_ text:String) throws -> Int {
        let rows = try type.read(text)
        if type == .addresses { deduplicateAddresses() }
        if type == .completed_orders { try repairRecords() }
        var imported = Set<String>()
        func identity(_ r:[String]) -> [String] {
            [r[0],r[1],r[2].normalized,r[2].unitID.isEmpty ? r[15].orderUnit.lowercased() : r[2].unitID.lowercased()]
        }
        var index = Dictionary(orders.map { (identity($0.fields),$0) },uniquingKeysWith:{a,_ in a})
        for r in rows {
            switch type {
            case .addresses:
                var values = r
                let a = record(r[0])
                var overrideCode = ""
                if let marker = values[6].range(of:"\n[DropLog gate] ",options:.backwards) {
                    overrideCode = String(values[6][marker.upperBound...])
                    values[6] = String(values[6][..<marker.lowerBound])
                }
                if imported.insert(r[0].key).inserted {
                    a.fields = values
                    if !overrideCode.isEmpty { a.gate = overrideCode }
                } else {
                    mergeAddress(a,values,gate:overrideCode)
                }
            case .apartments:
                if let a = apartments.first(where:{$0.fields[1].normalized == r[1].normalized && $0.fields[3] == r[3]}) { a.fields = r }
                else { let a = ApartmentRecord(r); db.insert(a); apartments.append(a) }
            case .gate_codes:
                if let g = gates.first(where:{$0.fields[0].normalized == r[0].normalized && $0.fields[3] == r[3]}) { g.fields = r }
                else { let g = GateCodeRecord(r); db.insert(g); gates.append(g) }
            case .completed_orders:
                let key = identity(r)
                let order = CompletedOrder(r)
                if let old = index[key] { old.fields = r; old.unit = order.unit }
                else { db.insert(order); orders.append(order); index[key] = order }
                if let marker = r[15].range(of:"\n[DropLog pay] ",options:.backwards),let entry = index[key] {
                    let components = r[15][marker.upperBound...].split(separator:",")
                    if components.count == 2 {
                        entry.basePay = Double(components[0]) ?? 0
                        entry.tips = Double(components[1]) ?? 0
                        entry.fields[15] = String(r[15][..<marker.lowerBound])
                    }
                }
                if !r[2].isEmpty { _ = record(order.full) }
            }
        }
        try db.save()
        return rows.count
    }
}

extension Store {
    func backup() throws -> [URL] {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        return try CSV.allCases.map { type in
            let csv:String
            switch type {
            case .addresses:
                csv = type.encode(addresses.map { a in
                    var row = a.fields
                    if !a.gate.isEmpty { row[6] += "\n[DropLog gate] "+a.gate }
                    return row
                })
            case .apartments: csv = type.encode(apartments.map(\.fields))
            case .gate_codes: csv = type.encode(gates.map(\.fields))
            case .completed_orders: csv = CSV.export(orders,backup:true)
            }
            let file = folder.appendingPathComponent(type.rawValue+".csv")
            try csv.write(to:file,atomically:true,encoding:.utf8)
            return file
        }
    }
}
