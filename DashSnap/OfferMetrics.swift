import SwiftUI

struct OfferMetrics {
    var hourly = true
    var mileage = false
    var minimumHour = ""
    var minimumMile = ""

    static var current:OfferMetrics {
        let defaults = UserDefaults.standard
        return OfferMetrics(hourly:defaults.object(forKey:"showHourly") as? Bool ?? true,
                            mileage:defaults.bool(forKey:"showMileage"),
                            minimumHour:defaults.string(forKey:"minimumHour") ?? "",
                            minimumMile:defaults.string(forKey:"minimumMile") ?? "")
    }

    func lines(for offer:Scan) -> [String] {
        var result:[String] = []
        func cue(_ value:Double,_ input:String,_ unit:String) -> String {
            let text = input.clean.replacingOccurrences(of:",",with:".")
            guard let threshold = Double(text),threshold.isFinite,threshold > 0,
                  value + 0.0000001 < threshold else { return "" }
            let amount = unit == "hr" && threshold.rounded() == threshold
                ? String(money(threshold).dropLast(3)) : money(threshold)
            return " (below $\(amount)/\(unit))"
        }
        if hourly && offer.minutes > 0 {
            let rate = offer.pay * 60 / Double(offer.minutes)
            result.append("About $"+String(format:"%.0f",rate.rounded())+"/hr"+cue(rate,minimumHour,"hr"))
        }
        if mileage && offer.miles > 0 {
            let rate = offer.pay / offer.miles
            result.append("$"+money(rate)+"/mi"+cue(rate,minimumMile,"mi"))
        }
        return result
    }
}

struct MetricPreferences:DynamicProperty {
    @AppStorage("showHourly") var hourly = true
    @AppStorage("showMileage") var mileage = false
    @AppStorage("minimumHour") var minimumHour = ""
    @AppStorage("minimumMile") var minimumMile = ""
    var metrics:OfferMetrics {
        OfferMetrics(hourly:hourly,mileage:mileage,minimumHour:minimumHour,minimumMile:minimumMile)
    }
}

struct MetricSettings:View {
    private var prefs = MetricPreferences()
    var body:some View {
        VStack(spacing:14) {
            Toggle("Show $/hr",isOn:prefs.$hourly)
            threshold("Minimum $/hr",prefs.$minimumHour)
            Divider()
            Toggle("Show $/mile",isOn:prefs.$mileage)
            threshold("Minimum $/mile",prefs.$minimumMile)
            Text("Leave a minimum blank or enter 0 to turn it off.")
                .font(.footnote).foregroundStyle(.secondary)
        }.card()
    }
    func threshold(_ title:String,_ binding:Binding<String>) -> some View {
        LabeledContent(title) {
            TextField("Off",text:binding).keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing).textFieldStyle(.roundedBorder).frame(width:98)
        }
    }
}

struct ActiveMetrics:View {
    let offer:Scan
    init(offer:Scan) { self.offer = offer }
    private var prefs = MetricPreferences()
    var body:some View {
        ForEach(prefs.metrics.lines(for:offer),id:\.self) { line in
            Text(line).font(.subheadline.bold()).monospacedDigit().foregroundStyle(Color.iris)
        }
    }
}
