import Foundation

extension String {
    var clean: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    func cap(_ pattern: String, _ index: Int = 1) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive,.anchorsMatchLines]),
              let hit = re.firstMatch(in:self, range:NSRange(startIndex...,in:self)),
              let r = Range(hit.range(at:index),in:self) else { return "" }
        return String(self[r]).clean
    }
    var amount: Double { Double(filter { $0.isNumber || ".-".contains($0) }) ?? 0 }
    var unitID: String {
        let text = replacingOccurrences(of:#"(?i)\b(?:gate|code)\b[\s:=-]*#\s*[\w-]+"#,with:" ",options:.regularExpression)
        return text.cap(#"(?:\b(?:apt|apartment|unit|suite|bldg|building)\b[ .:#-]*|#\s*)([\w-]+)"#)
    }
    // Notes can also contain a bare gate hash. Only explicit unit labels
    // identify an apartment in this column.
    var orderUnit:String {
        cap(#"(?:^|\|\s*|,\s*)(?:apt|apartment|unit|suite|bldg|building)\b[ .:#-]+([\w-]+)(?=\s*(?:\||$))"#)
    }
    func withOrderUnit(_ unit:String) -> String {
        var parts = components(separatedBy:" | ").filter { !$0.isEmpty && $0.orderUnit.isEmpty }
        if !unit.isEmpty { parts.append("Apt "+unit) }
        return parts.joined(separator:" | ")
    }
    // Only fixed instructions and numeric access details can move from OCR
    // into the log. Never copy arbitrary text following a heading.
    var safeInstruction:String {
        clean.cap(#"^(?:call|text|leave (?:it )?at (?:my |the )?door|hand it to me|gate(?: code)?[ :]*#?\d+|code[ :]*#?\d+|dial \*?\d+|#\d+)$"#,0)
    }
    var house: String { replacingOccurrences(of:#"(?i)[ ,]*(?:\b(?:apt|apartment|unit|suite|bldg|building)\b|#).*"#,with:"",options:.regularExpression).clean }
    var normalized: String {
        let aliases = ["lane":"ln","street":"st","avenue":"ave","road":"rd","drive":"dr","court":"ct","boulevard":"blvd","place":"pl","circle":"cir","parkway":"pkwy","north":"n","south":"s","east":"e","west":"w","trail":"trl","point":"pt"]
        let streetName = house.replacingOccurrences(of:#"\([^()]*\)"#,with:" ",options:.regularExpression)
        return streetName.lowercased().replacingOccurrences(of:".",with:"").split { !$0.isLetter && !$0.isNumber }.map { aliases[String($0)] ?? String($0) }.joined(separator:" ")
    }
    var street: String { normalized.replacingOccurrences(of:#"^\d+\w* "#,with:"",options:.regularExpression) }
    var key: String { normalized + "|" + unitID.lowercased() }
}
func money(_ n: Double) -> String { String(format:"%.2f",locale:Locale(identifier:"en_US_POSIX"),n) }
struct Scan: Codable {
    enum Kind: String,Codable { case unknown,offer,dropoff,payout }
    var kind = Kind.unknown
    var address = "", unit = "", store = "", banner = "", notes = ""
    var pay = 0.0, base = 0.0, tips = 0.0, miles = 0.0
    var minutes = 0, items = 0, units = 0, stops = 0
    var gateCode: String?
    var hasPlus = false
    var full: String { address + (unit.isEmpty ? "" : ", Apt " + unit) }
}
enum DashScreenParser {
    static func parse(_ t: String) -> Scan {
        var s = Scan()
        func has(_ p:String) -> Bool { !t.cap(p,0).isEmpty }
        let price = #"\$\s*(\d+(?:\.\d{1,2})?)"#
        let summary = has("this offer") && has("continue dashing|this dash so far")
        let breakdown = has("base pay|door ?dash pay") && has("customer tips?|delivery complete|total payout")
        if summary || breakdown { return payout(t) }

        let delivery = has(#"\b(?:leave it at the door|hand it to customer|drop[ -]?off instructions|deliver by|complete delivery|take photo|call customer|message customer|handed order to customer|leave at my door|hand it to me)\b"#)
        let isOffer = !delivery && has(price) && ((has(#"\b(accept|decline|guaranteed|per offer)\b"#) && has(#"\b(min|minutes?|hrs?|items?|mi|miles?|doordash|delivery|pickup|shop|offer|guaranteed)\b|^\d{1,6} [a-z]"#)) ||
            (has(#"\boffer\b"#) && has(#"delivery address|\b(?:min|hr|items?|mi|doordash)\b"#)))
        if isOffer {
            // Never persist an arbitrary line above a house as the merchant.
            s.store = t.cap(#"^(?:store|pick ?up(?: at)?|shop at)\b[ \t:]+([a-z][^\n]*)"#)
            if s.store.isEmpty {
                s.store = t.cap(#"^([a-z][a-z .&'-]*\b(?:market|grocery|pharmacy|restaurant|store|foods|pizza|cafe))\b"#)
            }
        }
        let suffix = #"\b(?:ln|lane|dr|drive|ct|court|rd|road|st|street|ave|avenue|blvd|boulevard|way|pkwy|parkway|cir|circle|pl|place|trl|trail|pt|point|loop|pass)\.?(?=\s|,|#|$)"#
        let metadata = #"^\d+[a-z]?\s+(?:floor|bags?|items?|units?|stops?|mi|miles?|min(?:ute)?s?|hrs?|hours?|orders?|deliveries|packages?|steps?|ft|feet)\b"#
        struct Candidate {
            let house:String
            let unit:String
            let rank:Int
            let pickup:Bool
            let belowPrice:Bool
        }
        var candidates:[Candidate] = []
        var labeled = false
        let lines = t.components(separatedBy:.newlines).map(\.clean).filter { !$0.isEmpty }
        let priceIndex = isOffer ? lines.firstIndex { !$0.cap(price,0).isEmpty } : nil

        // Only the offer sheet has merchants. Street labels on the map are
        // often immediately above a numbered destination.
        func pickupContext(at index:Int) -> Bool {
            guard let priceIndex, index > priceIndex else { return false }
            let following = lines.dropFirst(index+1).prefix(3)
            if following.contains(where:{ !$0.cap(#"\b(?:shop for|pick ?up|customer drop[ -]?off)\b"#,0).isEmpty }) {
                return true
            }
            let preceding = lines[max(priceIndex+1,index-2)..<index]
            for above in preceding.reversed() {
                // Do not carry merchant context past another numbered address.
                if !above.cap(#"^\d+\s+items?\b"#,0).isEmpty { continue }
                if !above.cap(#"^\d"#,0).isEmpty { break }
                if !above.cap(#"^(?:store|pick ?up|shop at|merchant)\b"#,0).isEmpty { return true }
                if !s.store.isEmpty && above.localizedCaseInsensitiveContains(s.store) { return true }
                if !above.cap(suffix,0).isEmpty { break }
                if !above.cap(#"^[•·\s-]*[a-z][a-z0-9 .&'’()•·-]+$"#,0).isEmpty &&
                    above.cap(#"^(?:deliver|customer|drop|address|accept|decline|guaranteed|offer|total|directions|map|estimated|shop and deliver|shop & deliver)\b"#,0).isEmpty {
                    return true
                }
            }
            return false
        }
        for (index,line) in lines.enumerated() {
            let label = line.cap(#"^(?:deliver to|delivery address|drop[ -]?off|address)\s*:?\s*"#,0)
            let candidate = String(line.dropFirst(label.count)).clean
            defer { labeled = !label.isEmpty && candidate.isEmpty }
            guard !candidate.cap(#"^\d{1,6}[a-z]?\s+[a-z0-9][a-z0-9.' -]*"#,0).isEmpty,
                  candidate.cap(metadata,0).isEmpty else { continue }
            let location = candidate.replacingOccurrences(of:#"(?i)[ ,;|]+\b(?:gate|code|notes?|instructions)\b.*"#,with:"",options:.regularExpression)
            let house = location.house.components(separatedBy:",")[0].clean
            guard !house.cap(#"\s+[a-z]"#,0).isEmpty else { continue }
            let marked = labeled || !label.isEmpty
            let rank = (house.cap(suffix,0).isEmpty ? 1 : 4) + (marked ? (isOffer ? 6 : 2) : 0)
            let belowPrice = priceIndex.map { index > $0 } ?? false
            candidates.append(Candidate(house:house, unit:location.unitID, rank:rank,
                                        pickup:belowPrice && !marked && pickupContext(at:index),
                                        belowPrice:belowPrice))
        }
        // Retain a lone pickup as a fallback if OCR missed the destination.
        // Weak number-and-word fragments must not displace a real street.
        if candidates.contains(where:{ !$0.pickup && $0.rank >= 4 }) {
            candidates.removeAll { $0.pickup }
        }
        var winner:Candidate?
        for candidate in candidates {
            guard let current = winner else { winner = candidate; continue }
            let sheetTie = candidate.rank == current.rank && candidate.rank <= 4 &&
                candidate.belowPrice && current.belowPrice
            if candidate.rank > current.rank || sheetTie { winner = candidate }
        }
        if let best = winner {
            s.address = best.house
            s.unit = best.unit
        }
        if isOffer {
            s.kind = .offer
            s.pay = t.cap(price).amount
            s.hasPlus = !t.cap(price + #"(\+)"#,2).isEmpty
            func count(_ label:String) -> Int { Int(t.cap(#"(\d+)\s*(?:"# + label + #")\b"#)) ?? 0 }
            s.minutes = count("hrs?|hours?") * 60 + count("mins?|minutes?")
            s.items = count("items?")
            s.units = count("units?")
            s.stops = count("stops?")
            s.miles = t.cap(#"(\d+(?:\.\d+)?)\s*(?:mi|miles?)\b"#).amount
            s.banner = t.cap(#"\b(Pro|Silver|Gold|Platinum|Diamond)\b"#)
        } else if !s.address.isEmpty && (delivery || has(#"deliver to|delivery instructions|drop[ -]?off|leave at my door|complete delivery|hand it to me|delivery address|leave it at the door|hand it to customer|handed order to customer|\bdirections\b|\bby\s+\d{1,2}:\d{2}\s*[ap]m\b"#)) {
            s.kind = .dropoff
            if s.unit.isEmpty {
                for line in lines where line.cap(#"\b(?:gate|code)\b"#,0).isEmpty {
                    let unit = line.cap(#"^(?:apt/suite|apt|unit|suite|bldg|building)\b[ .:#-]*(?:(?:apt|unit|suite)\b[ .:#-]*)?([a-z0-9-]+)\b"#)
                    if !unit.isEmpty { s.unit = unit; break }
                }
            }
            s.notes = t.cap(#"(?:instructions|notes)\s*:?\s*([^\n]+)"#).safeInstruction
            // Bare hashes are ambiguous. Only treat them as gates in instructions
            // or on their own line, never in the merchant or address text.
            let explicit = t.cap(#"\b(?:gate(?:\s+code)?|code|dial)\b[ :#=-]*(\*?\d{3,8}#?)\b"#)
            let bare = t.cap(#"^(?:[^\n]*(?:instructions|notes|buzz|enter|access)[^\n]*?)?#[ ]*(\d{3,8})\b"#)
            let code = explicit.isEmpty ? bare : explicit
            if !code.isEmpty { s.gateCode = code }
            if s.unit.isEmpty {
                s.unit = t.cap(#"^#\s*([a-z0-9-]{1,2}|[a-z]*\d+[a-z]+)$"#)
            }
        }
        return s
    }

    private static func payout(_ text:String) -> Scan {
        var s = Scan(kind:.payout)
        // Exclude the session total from all order-level searches.
        let t = text.replacingOccurrences(of:#"(?i)this dash so far[\s:]*\$\s*[\d,]+(?:\.\d{2})?"#,with:"",options:.regularExpression)
        s.pay = t.cap(#"this offer[\s\S]*?\$\s*(\d+\.\d{2})"#).amount
        if s.pay == 0 {
            s.pay = t.cap(#"(?:total payout|total earned|total|you earned)\s*:?\s*\$?\s*(\d+(?:\.\d{1,2})?)"#).amount
        }
        // Vision may read the label column before the amount column.
        // Prefer Base pay over the enclosing DoorDash pay subtotal.
        let baseLabel = t.cap("base pay",0).isEmpty ? "door ?dash pay" : "base pay"
        if let start = t.range(of:baseLabel,options:[.regularExpression,.caseInsensitive]) {
            let rows = String(t[start.upperBound...])
            let peak = !rows.cap("peak pay",0).isEmpty
            let tips = !rows.cap("customer tips?",0).isEmpty
            let amounts = rows.matches(of: #/\$\s*(\d+(?:\.\d{1,2})?)/#).map { String($0.1).amount }
            let needed = 1 + (peak ? 1 : 0) + (tips ? 1 : 0)
            if amounts.count >= needed {
                s.base = amounts[0] + (peak ? amounts[1] : 0)
                if tips { s.tips = amounts[needed-1] }
            } else {
                func inline(_ label:String) -> Double {
                    t.cap(label + #"\s*:?\s*\$?\s*(\d+(?:\.\d{1,2})?)"#).amount
                }
                s.base = inline(baseLabel) + inline("peak pay")
                s.tips = inline("customer tips?")
            }
        }
        if s.pay == 0 { s.pay = s.base + s.tips }
        return s
    }
}
