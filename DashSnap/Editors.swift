import SwiftUI
import SwiftData

struct OrderSelection:Identifiable {
    let id = UUID()
    var order:CompletedOrder?
    var active:ActiveOrder?
}

// Snapshot both pending blobs so a new scan cannot be completed by an old sheet.
struct ActiveOrder {
    let scan:Scan
    let heldData:Data
    let offerData:Data

    @MainActor init?(_ store:Store) {
        guard let current = store.pending.held ?? store.pending.offer else { return nil }
        scan = current
        heldData = store.pending.data
        offerData = store.pending.offerData
    }
}

enum CompletionError:String,LocalizedError {
    case invalid = "Enter a payout greater than $0.00."
    case changed = "The active order changed. Close this sheet and try again."
    var errorDescription:String? { rawValue }
}

extension Store {
    func completeActive(_ active:ActiveOrder,payout:String) throws {
        let input = payout.clean.replacingOccurrences(of:",",with:".")
        guard !input.cap(#"\A(?:[0-9]+(?:\.[0-9]{0,2})?|\.[0-9]{1,2})\z"#,0).isEmpty,
              let value = Double(input),value.isFinite,value > 0 else { throw CompletionError.invalid }
        guard pending.data == active.heldData,pending.offerData == active.offerData else {
            throw CompletionError.changed
        }
        _ = try process(Scan(kind:.payout,pay:value))
    }

    func saveGate(_ value:String,original:String,full:String) throws {
        guard !full.house.clean.isEmpty,value.clean != original.clean else { return }
        record(full).gate = value.clean
        try db.save()
        emit("address_update",full:full)
    }
}

@MainActor struct OrderEditor:View {
    @Environment(\.dismiss) private var dismiss
    let db = Store.shared
    let order:CompletedOrder?
    let active:ActiveOrder?
    let originalGate:String
    @State private var gate:String
    @State private var savedAddress:String?
    @State private var row:[String]
    @State private var unit:String
    @State private var date:Date
    @State private var confirm = false
    @State private var error = ""

    init(_ order:CompletedOrder?,active:ActiveOrder? = nil) {
        self.order = order
        self.active = active
        let full = active?.scan.full ?? order?.full ?? ""
        let original = Store.shared.gate(full)
        originalGate = original
        _gate = State(initialValue:original)
        var r = order?.fields ?? ["","","","","","false","","","","","","","","false","false",""]
        if let h = active?.scan {
            r[2] = h.address
            r[3] = h.store
            r[4] = h.pay > 0 ? money(h.pay) : ""
            r[7] = String(h.items)
            r[9] = String(h.miles)
        }
        r[2] = r[2].house
        _row = State(initialValue:r)
        _unit = State(initialValue:active?.scan.unit ?? order?.unit ?? "")
        let f = DateFormatter()
        f.locale = Locale(identifier:"en_US_POSIX")
        var parsed:Date?
        for day in ["yyyy-MM-dd","M/d/yyyy","M/d/yy"] {
            for time in ["HH:mm:ss","HH:mm","h:mm a","h:mm:ss a",""] {
                f.dateFormat = (day+" "+time).clean
                parsed = f.date(from:(r[0]+" "+(time.isEmpty ? "" : r[1])).clean)
                if parsed != nil { break }
            }
            if parsed != nil { break }
        }
        _date = State(initialValue:parsed ?? Date())
    }
    var body:some View {
        NavigationStack {
            Form {
                Section("Delivery") {
                    if let h = active?.scan {
                        LabeledContent("Address",value:h.full.isEmpty ? "No held address" : h.full)
                        if !h.store.isEmpty { LabeledContent("Store",value:h.store) }
                    } else {
                        Group {
                            TextField("Address",text:$row[2])
                            TextField("Unit (optional)",text:$unit)
                            TextField("Store",text:$row[3])
                            DatePicker("Delivered",selection:$date)
                        }.disabled(savedAddress != nil)
                    }
                    TextField("Gate code (optional)",text:$gate).autocorrectionDisabled()
                }
                Section("Order") {
                    field("Payout",11)
                    if active != nil {
                        LabeledContent("Offer pay",value:row[4].isEmpty ? "Use payout" : "$"+row[4])
                        LabeledContent("Items",value:row[7])
                        LabeledContent("Miles",value:row[9])
                    } else {
                        field("Offer pay",4)
                        field("Items",7)
                        field("Miles",9)
                    }
                }.disabled(savedAddress != nil)
                if let order, savedAddress == nil {
                    Button("Delete order",role:.destructive) { confirm = true }
                        .confirmationDialog("Delete this order?",isPresented:$confirm) {
                            Button("Delete order",role:.destructive) {
                                do { try db.remove(order); dismiss() } catch { self.error = error.localizedDescription }
                            }
                        }
                }
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
            }.navigationTitle(active != nil ? "Complete order" : (order == nil ? "New order" : "Edit order"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement:.confirmationAction) { Button("Save",action:save) }
            }
        }
    }
    func field(_ label:String,_ index:Int) -> some View {
        LabeledContent(label) {
            TextField(label,text:$row[index]).keyboardType(index == 7 ? .numberPad : .decimalPad)
                .multilineTextAlignment(.trailing)
        }
    }
    func save() {
        do {
            if savedAddress == nil {
                if let active {
                    try db.completeActive(active,payout:row[11])
                    savedAddress = active.scan.full
                } else {
                    savedAddress = try saveManual()
                }
            }
            if let savedAddress {
                try db.saveGate(gate,original:originalGate,full:savedAddress)
                dismiss()
            }
        } catch {
            self.error = (savedAddress == nil ? "" : "Order saved. Gate update failed. ")+error.localizedDescription
        }
    }
    func saveManual() throws -> String? {
        var r = row
        guard !r[2].house.isEmpty else { error = "Enter an address."; return nil }
        for i in [11,4,7,9] {
            if i != 11 && r[i].clean.isEmpty { continue }
            let value = r[i].clean.replacingOccurrences(of:",",with:".").replacingOccurrences(of:"$",with:"")
            guard let n = Double(value),n.isFinite,n >= 0,i != 7 || Int(value) != nil else {
                error = "Check the payout, offer pay, items and miles."; return nil
            }
            r[i] = i == 11 || i == 4 ? money(n) : value
        }
        if r[4].clean.isEmpty { r[4] = r[11] }
        r[0] = stamp("yyyy-MM-dd",date)
        r[1] = stamp("HH:mm:ss",date)
        let u = unit.clean.isEmpty ? r[2].unitID : unit.clean
        r[2] = r[2].house
        try db.manual(order,row:r,unit:u)
        return r[2] + (u.isEmpty ? "" : ", Apt "+u)
    }
}

struct PlaceSelection:Identifiable {
    let id = UUID()
    var address:AddressRecord?
    var apartment:ApartmentRecord?
    var street:GateCodeRecord?
}

@MainActor struct PlaceEditor:View {
    @Environment(\.dismiss) private var dismiss
    let db = Store.shared
    let selection:PlaceSelection
    @State private var kind = 0
    @State private var name = ""
    @State private var location = ""
    @State private var gate = ""
    @State private var notes = ""
    @State private var flagged = false
    @State private var gated = false
    @State private var error = ""
    @State private var editing:OrderSelection?
    @State private var loaded = false

    var body:some View {
        NavigationStack {
            Form {
                if selection.address == nil && selection.apartment == nil && selection.street == nil {
                    Picker("Record",selection:$kind) {
                        Text("Address").tag(0)
                        Text("Apartment").tag(1)
                        Text("Street").tag(2)
                    }.pickerStyle(.segmented)
                }
                Section {
                    TextField(kind == 2 ? "Street" : "Address including optional unit",text:$location)
                    if kind != 0 { TextField(kind == 1 ? "Complex name" : "Community",text:$name) }
                    TextField("Gate code",text:$gate)
                    if kind == 1 { Toggle("Gated",isOn:$gated) }
                    if kind == 0 {
                        Toggle("DO NOT DELIVER",isOn:$flagged)
                        if !db.gate(location).isEmpty { Text("Current gate: "+db.gate(location)) }
                    }
                    TextField("Delivery notes",text:$notes,axis:.vertical)
                }
                if let apt = db.apartment(location) {
                    Text("Units delivered: "+apt.fields[6])
                }
                if kind != 2 {
                    Section("Order history") {
                        ForEach(db.orders.filter { kind == 0 ? $0.full.key == location.key : $0.full.normalized == location.normalized }) { o in
                            Button { editing = OrderSelection(order:o) } label: {
                                VStack(alignment:.leading) {
                                    Text(o.summary)
                                    if !o.fields[15].isEmpty { Text(o.fields[15]).font(.caption) }
                                }
                            }
                        }
                    }
                }
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
            }
            .sheet(item:$editing) { OrderEditor($0.order) }
            .navigationTitle("Location").navigationBarTitleDisplayMode(.inline)
            .onAppear { if !loaded { load(); loaded = true } }
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement:.confirmationAction) { Button("Save",action:save).disabled(location.clean.isEmpty) }
            }
        }
    }
    func load() {
        if let a = selection.address {
            location = a.fields[0]; notes = a.fields[6]; gate = a.gate; flagged = a.flagged
        } else if let a = selection.apartment {
            kind = 1; location = a.fields[1]; name = a.fields[0]; gate = a.fields[5]; notes = a.fields[7]
            gated = ["true","yes","1","y"].contains(a.fields[4].lowercased())
        } else if let g = selection.street {
            kind = 2; location = g.fields[0]; name = g.fields[1]; gate = g.fields[4]; notes = g.fields[6]
        }
    }
    func save() {
        let full = location.clean
        switch kind {
        case 0:
            if db.addresses.contains(where:{$0 !== selection.address && $0.fields[0].key == full.key}) {
                error = "Address already exists. Edit it from Lookup."; return
            }
            let a = selection.address ?? db.record(full)
            if a.fields[0] != full {
                for o in db.history(a.fields[0]) {
                    o.fields[2] = full.house
                    o.unit = full.unitID
                    o.fields[15] = o.fields[15].withOrderUnit(o.unit)
                }
            }
            a.fields[0] = full
            a.fields[6] = notes
            a.gate = gate.clean
            if flagged != a.flagged {
                a.fields[5] = flagged ? (a.fields[5]+" DO NOT DELIVER").clean : a.fields[5].replacingOccurrences(of:"DO NOT DELIVER",with:"",options:.caseInsensitive).clean
            }
        case 1:
            if let other = db.apartment(full),other !== selection.apartment { error = "Edit the existing complex in Lookup."; return }
            let a = selection.apartment ?? db.ensureApartment(full)
            a.fields[0] = name.clean; a.fields[1] = full.house; a.fields[4] = String(gated || !gate.clean.isEmpty)
            a.fields[5] = gate.clean; a.fields[7] = notes
        default:
            if db.gates.contains(where:{$0 !== selection.street && $0.fields[0].normalized == full.normalized}) { error = "Street already exists."; return }
            let g = selection.street ?? GateCodeRecord(["","","","","","false","","DropLog"])
            if selection.street == nil { db.db.insert(g); db.gates.append(g) }
            g.fields[0] = full; g.fields[1] = name.clean; g.fields[4] = gate.clean; g.fields[6] = notes
        }
        do { try db.db.save(); db.emit("address_update",full:full); dismiss() }
        catch { self.error = error.localizedDescription }
    }
}
