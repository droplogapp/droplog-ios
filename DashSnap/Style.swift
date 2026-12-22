import SwiftUI

extension Color {
    static let night = Color(red:0.055,green:0.052,blue:0.102)
    static let panel = Color(red:0.112,green:0.108,blue:0.18)
    static let iris = Color(red:0.73,green:0.66,blue:1)
    static let peach = Color(red:1,green:0.68,blue:0.47)
    static let sea = Color(red:0.39,green:0.9,blue:0.78)
}
extension View {
    func card(_ inset:CGFloat = 16) -> some View {
        padding(inset).frame(maxWidth:.infinity,alignment:.leading)
            .background(Color.panel,in:RoundedRectangle(cornerRadius:22))
            .overlay(RoundedRectangle(cornerRadius:22).stroke(.white.opacity(0.07)))
    }
    func primaryAction() -> some View {
        font(.headline).foregroundStyle(Color.night)
            .frame(maxWidth:.infinity).padding(.vertical,16)
            .background(LinearGradient(colors:[.iris,Color(red:0.86,green:0.78,blue:1)],startPoint:.leading,endPoint:.trailing),in:RoundedRectangle(cornerRadius:17))
    }
    func eyebrow() -> some View {
        font(.caption.bold()).textCase(.uppercase).tracking(1.45).foregroundStyle(Color.iris)
    }
}

struct Page<Content:View>:View {
    let title:String
    var add:(() -> Void)? = nil
    @ViewBuilder var content:()->Content
    var body:some View {
        ScrollView {
            LazyVStack(alignment:.leading,spacing:16) {
                HStack {
                    Text(title).font(.system(.largeTitle,design:.rounded,weight:.bold))
                    if let add { Button(action:add) { Image(systemName:"plus.circle.fill").font(.title2) }.accessibilityLabel("Add") }
                    Spacer()
                    HStack(spacing:5) {
                        Image(systemName:"bolt.fill").foregroundStyle(Color.peach)
                        Text("DropLog").font(.system(.subheadline,design:.rounded,weight:.bold))
                    }.foregroundStyle(Color.iris)
                }.padding(.top,8)
                content()
            }.padding(.horizontal,18).padding(.bottom,28)
        }.scrollDismissesKeyboard(.immediately)
        .background(LinearGradient(colors:[Color(red:0.13,green:0.1,blue:0.22),.night,.night],startPoint:.top,endPoint:.center).ignoresSafeArea())
        .toolbar(.hidden,for:.navigationBar)
    }
}

// A scalable dusk skyline, with two depths of buildings and a curving highway.
struct Dusk:View {
    var body:some View {
        Canvas { c,size in
            let w = size.width, h = size.height
            c.scaleBy(x:w/360,y:h/190)
            func rect(_ x:CGFloat,_ y:CGFloat,_ width:CGFloat,_ height:CGFloat,_ color:Color) {
                c.fill(Path(CGRect(x:x,y:y,width:width,height:height)),with:.color(color))
            }
            let sky = Gradient(colors:[Color(red:0.23,green:0.16,blue:0.48),Color(red:0.63,green:0.36,blue:0.78),Color(red:1,green:0.53,blue:0.46),.peach])
            c.fill(Path(CGRect(x:0,y:0,width:360,height:190)),with:.linearGradient(sky,startPoint:.zero,endPoint:CGPoint(x:0,y:135)))
            for i in 0..<26 {
                rect(CGFloat(164+(i*73)%196),CGFloat(6+(i*31)%64),1.4,1.4,.white.opacity(0.7))
            }
            for r in [55,44,34] {
                let d = CGFloat(r)
                c.fill(Path(ellipseIn:CGRect(x:276-d,y:81-d,width:2*d,height:2*d)),with:.color(r==34 ? Color(red:1,green:0.85,blue:0.57) : .peach.opacity(0.16)))
            }
            for i in 0..<5 { rect(232,81+CGFloat(i*6),90,CGFloat(i+1)*0.7,.pink.opacity(0.35)) }
            for i in 0..<26 {
                let y = CGFloat(88+(i*13)%29)
                rect(CGFloat(i*15),y,16,110,Color(red:0.41,green:0.27,blue:0.57))
            }
            let ink = Color(red:0.12,green:0.10,blue:0.26)
            for (i,top) in [97,82,94,55,90,117,126,132,108,78,63,92].enumerated() {
                let x = CGFloat(164+i*17), y = CGFloat(top)
                rect(x,y,18,190-y,ink)
                if top < 80 { rect(x+4,y-6,10,6,ink); rect(x+8,y-18,1,15,ink) }
                for j in 0..<10 {
                    for k in 0..<3 where (j*3+k+i*7)%5 < 2 {
                        rect(x+3+CGFloat(k*5),y+5+CGFloat(j*7),2.4,3,(j+i)%3 == 0 ? .peach : .iris.opacity(0.65))
                    }
                }
            }
            rect(0,141,360,50,ink)
            for (i,end) in [160,189,231,297,330].enumerated() {
                var p = Path()
                p.move(to:CGPoint(x:278,y:121))
                p.addCurve(to:CGPoint(x:CGFloat(end),y:198),control1:CGPoint(x:216,y:143),control2:CGPoint(x:374,y:139))
                c.stroke(p,with:.color([Color.iris,.peach,.white,.peach,.iris][i]),lineWidth:i==2 ? 1 : 2.5)
            }
            let shade = Color(red:0.16,green:0.12,blue:0.34)
            c.fill(Path(CGRect(x:0,y:0,width:360,height:190)),with:.linearGradient(Gradient(colors:[shade,shade.opacity(0.95),shade.opacity(0)]),startPoint:CGPoint(x:54,y:0),endPoint:CGPoint(x:261,y:0)))
        }.accessibilityHidden(true)
    }
}

struct DailyGoal {
    let target:Double
    let total:Double
    init(target:Double,total:Double) {
        self.target = (target * 100).rounded() / 100
        self.total = (total * 100).rounded() / 100
    }
    var isSet:Bool { target > 0 }
    var remaining:Double { isSet ? max(0,(target*100-total*100).rounded()/100) : 0 }
    var progress:Double { isSet ? min(1,max(0,total/target)) : 0 }
    var status:String {
        guard isSet else { return "" }
        if remaining > 0 { return "$"+money(remaining)+" left" }
        return total > target ? "Goal met · +$"+money(total-target) : "Goal met"
    }
}

struct Earnings:View {
    @AppStorage("dailyEarningsGoal") private var target = 0.0
    @State private var draft = ""
    @State private var editing = false
    private var amount:Double? {
        let input = draft.clean.replacingOccurrences(of:",",with:".")
        if input.isEmpty { return 0 }
        guard let n = Double(input),n >= 0,(n*100).isFinite else { return nil }
        return (n*100).rounded()/100
    }
    let orders:[CompletedOrder]
    var body:some View {
        let total = orders.reduce(0) { $0 + $1.fields[11].amount }
        VStack(alignment:.leading,spacing:8) {
            let goal = DailyGoal(target:target,total:total)
            HStack {
                Text("Today’s earnings").eyebrow()
                Spacer()
                Button {
                    draft = goal.isSet ? money(target) : ""
                    editing = true
                } label: {
                    Label(goal.isSet ? "Edit goal" : "Set goal",systemImage:"target")
                        .font(.caption.bold()).padding(.horizontal,10).padding(.vertical,7)
                        .foregroundStyle(.white).background(Color.night.opacity(0.82),in:Capsule())
                }.buttonStyle(.plain)
            }
            Text("$"+money(total)).font(.system(size:46,weight:.bold,design:.rounded))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
            HStack(spacing:12) {
                Label(orders.count == 1 ? "1 order" : "\(orders.count) orders",systemImage:"bag.fill")
                if !orders.isEmpty { Text("$"+money(total / Double(orders.count))+" avg") }
            }.font(.footnote.bold()).padding(.top,4)
            if goal.isSet {
                VStack(alignment:.leading,spacing:8) {
                    HStack {
                        Text("Goal $"+money(target))
                        Spacer()
                        Text(goal.status).foregroundStyle(Color.sea)
                    }.font(.footnote.bold()).monospacedDigit()
                    ProgressView(value:goal.progress).tint(Color.sea)
                        .accessibilityLabel("Daily earnings goal")
                }.padding(12).background(Color.night.opacity(0.85),in:RoundedRectangle(cornerRadius:14))
            }
        }.padding(20).frame(maxWidth:.infinity,minHeight:172,alignment:.leading)
            .background(Dusk()).clipShape(RoundedRectangle(cornerRadius:26))
            .overlay(RoundedRectangle(cornerRadius:26).stroke(.white.opacity(0.13)))
            .alert("Daily earnings goal",isPresented:$editing) {
                TextField("Amount in dollars",text:$draft).keyboardType(.decimalPad)
                Button("Save") { if let amount { target = amount } }.disabled(amount == nil)
                if target > 0 { Button("Clear goal",role:.destructive) { target = 0 } }
                Button("Cancel",role:.cancel) {}
            } message: {
                Text("Set a daily target in dollars. Enter 0 to clear it.")
            }
    }
}
struct Tile:View {
    let icon:String
    let color:Color
    init(_ icon:String,_ color:Color = .iris) { self.icon = icon; self.color = color }
    var body:some View {
        Image(systemName:icon).font(.body.bold()).foregroundStyle(color)
            .frame(width:42,height:42).background(color.opacity(0.13),in:Circle())
    }
}
struct RowTitle:View {
    let title:String
    let detail:String
    let icon:String
    let color:Color
    init(_ title:String,_ detail:String,_ icon:String,_ color:Color = .iris) {
        self.title = title
        self.detail = detail
        self.icon = icon
        self.color = color
    }
    var body:some View {
        HStack(spacing:12) {
            Tile(icon,color)
            VStack(alignment:.leading,spacing:4) {
                Text(title).font(.headline).foregroundStyle(.white)
                if !detail.isEmpty { Text(detail).font(.subheadline).foregroundStyle(.white.opacity(0.7)) }
            }
            Spacer(minLength:0)
        }.multilineTextAlignment(.leading)
    }
}
