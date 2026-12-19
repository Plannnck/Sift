import SwiftUI
import SiftCore

/// A layered lakeside scene. Its left bank fades into the storage readout.
struct Landscape: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let night = scheme == .dark
        Canvas { context, size in
            context.scaleBy(x: size.width / 350, y: size.height / 140)
            let bounds = CGRect(x: 0, y: 0, width: 350, height: 140)
            func point(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }
            func shade(_ day: UInt32, _ dark: UInt32) -> Color { Color(night ? dark : day) }
            func polygon(_ coords: [(Double, Double)], _ tint: Color) {
                var p = Path()
                p.addLines(coords.map { point($0.0, $0.1) })
                p.closeSubpath()
                context.fill(p, with: .color(tint))
            }
            func circle(_ x: Double, _ y: Double, _ r: Double, _ color: Color) {
                context.fill(Path(ellipseIn: .init(x: x-r, y: y-r, width: r*2, height: r*2)), with: .color(color))
            }
            let sky = [shade(0xA9DED9, 0x173558), shade(0xFAEFCF, 0x467587)]
            context.fill(Path(bounds), with: .linearGradient(Gradient(colors: sky), startPoint: .zero, endPoint: point(0,97)))
            let sun = shade(0xFFFBE2, 0xEDFFF8)
            circle(272, 40, 33, sun.opacity(0.13))
            circle(272, 40, 25, sun.opacity(0.24))
            circle(272, 40, 17, sun)
            if night {
                for (x,y) in [(180,40),(204,13),(212,24),(238,14),(301,26),(320,17),(252,35)] {
                    circle(Double(x),Double(y),0.9, sun.opacity(0.75))
                }
            } else {
                for (x,y,w) in [(211.0,33.0,4.0),(227,27,3.2),(222,39,2.7)] {
                    var bird = Path()
                    bird.addLines([point(x-w,y-1.9),point(x,y),point(x+w,y-2.4)])
                    context.stroke(bird, with: .color(Color(0x48888B)), style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
                }
            }
            polygon([(80,98),(159,60),(177,66),(194,58),(214,67),(237,53),(254,65),
                     (267,63),(281,68),(320,45),(350,59),(350,99)], shade(0x99CCC0,0x365D75))
            polygon([(160,92),(211,72),(244,83),(262,74),(281,65),(290,57),(301,54),
                     (319,34),(324,38),(333,45),(344,51),(350,49),(350,102)], shade(0x65AFAB,0x2A5269))
            polygon([(319,34),(311,54),(305,56),(292,73),(286,70),(276,68),(290,57),(301,54)],shade(0x78BEB7,0x37637A))
            polygon([(302,53),(319,34),(333,45),(322,41),(319,46),(316,43),(311,49),(310,46)],sun.opacity(0.83))
            polygon([(96,67),(153,52),(173,56),(186,65),(200,63),(215,68),(240,82),(270,91),(268,103),(88,101)],
                    shade(0x519E99,0x255265))
            polygon([(244,95),(269,83),(286,81),(299,76),(316,75),(328,69),(350,65),(350,104)],shade(0x3F8E87,0x214655))
            let lake = [shade(0xA3DAD1,0x42758A),shade(0x69BEBC,0x24516A)]
            context.fill(Path(CGRect(x: 0, y: 94, width: 350, height: 46)),
                         with: .linearGradient(Gradient(colors: lake), startPoint: point(0,94), endPoint: point(0,140)))
            for i in 0..<32 {
                let x = Double((i * 79) % 197 + 149)
                let y = Double(97 + (i * 31) % 43)
                let w = Double(5 + (i * 13) % 22)
                context.fill(Path(roundedRect: .init(x:x,y:y,width:w,height:1.1),cornerRadius:0.55),
                             with: .color(sun.opacity(0.36)))
            }
            for i in 0..<9 {
                let w = Double(5 + i * 7 % 13)
                let x = 271.0 - w/2 + Double((i*5)%7) - 4
                let y = 96.0 + Double(i)*2.9
                context.fill(Path(roundedRect: .init(x:x,y:y,width:w,height:1.4),cornerRadius:0.7),
                             with: .color(sun.opacity(0.85 - Double(i)*0.063)))
            }
            func fir(_ x: Double, _ y: Double, _ h: Double, _ color: Color) {
                polygon([(x,y-h),(x+h*0.10,y-h*0.63),(x+h*0.05,y-h*0.65),
                         (x+h*0.15,y-h*0.35),(x+h*0.085,y-h*0.39),(x+h*0.19,y),
                         (x-h*0.19,y),(x-h*0.085,y-h*0.39),(x-h*0.14,y-h*0.35),
                         (x-h*0.05,y-h*0.65),(x-h*0.10,y-h*0.63)],color)
            }
            let pines = shade(0x246F6D,0x173C4C)
            for i in 0..<18 {
                fir(150+Double(i)*4.7, 90 + Double(i)*0.7, Double((i*13)%17+9), pines)
            }
            polygon([(122,79),(172,88),(194,92),(235,99),(246,103),(205,104),(160,102)],pines)
            let near = shade(0x105658,0x0D2D3D)
            polygon([(221,141),(261,132),(287,130),(309,119),(350,108),(350,140)],near)
            for (x,y,h) in [(290,131,13),(298,129,25),(305,126,33),(312,123,21),
                            (319,124,57),(328,123,40),(335,121,67),(346,121,52),(350,119,82)] {
                fir(Double(x),Double(y),Double(h),near)
            }
            let fade = shade(0xE2F4EF,0x1D3D49)
            let stops: [Gradient.Stop] = [.init(color: fade, location: 0), .init(color: fade, location: 0.37),
                                           .init(color: fade.opacity(0.78), location: 0.46),
                                           .init(color: fade.opacity(0), location: 0.68)]
            context.fill(Path(bounds), with: .linearGradient(Gradient(stops:stops), startPoint:.zero,endPoint:point(350,0)))
        }.accessibilityHidden(true)
    }
}

struct StorageBanner: View {
    let health: HealthSnapshot?
    var body: some View {
        ZStack(alignment: .leading) {
            Landscape()
            VStack(alignment: .leading, spacing: 5) {
                Label("Available space", systemImage: "internaldrive").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.tide)
                Text(health?.diskAvailable.map(bytes) ?? "—")
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                    .kerning(-0.5).lineLimit(1).minimumScaleFactor(0.72)
                Text(health?.diskTotal.map { "of \(bytes($0)) total" } ?? "Reading disk…")
                    .font(.system(size: 12.5, weight: .medium)).foregroundStyle(Color.muted)
                if let value = health?.diskUsage {
                    Meter(value: 1 - value, color: .tide).frame(width: 136).padding(.top, 7)
                        .accessibilityElement(children: .ignore).accessibilityLabel("\(percent(1 - value)) available")
                        .help("\(percent(1 - value)) available")
                }
            }.frame(width: 170, alignment: .leading).padding(.leading, 18)
        }
        .frame(height: 140)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.tide.opacity(0.1), lineWidth: 0.8))
    }
}
