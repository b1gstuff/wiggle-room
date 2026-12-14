import SwiftUI

// A file map that shares a single coordinate system with the glass.
// The magnified cells track the current center throughout a spring.
private struct FileMap: View {
    private static let tiles: [[Int]] = [
        [0,0,1,1,2,2,2,3,3,4,0,0,0],
        [0,1,1,1,2,2,2,3,3,3,4,4,0],
        [1,1,1,1,1,2,2,2,3,3,3,4,4],
        [0,1,1,1,2,2,2,2,3,3,4,4,0],
        [0,0,0,1,1,2,2,3,3,4,4,0,0]
    ]
    private let colors: [Color] = [
        .clear, Color(red:0.76,green:0.35,blue:0.18),
        Color(red:0.97,green:0.61,blue:0.23), Color(red:0.17,green:0.59,blue:0.55),
        Color(red:0.21,green:0.42,blue:0.49)
    ]
    var body: some View {
        Canvas { context, _ in
            for (row, entries) in Self.tiles.enumerated() {
                for (col, id) in entries.enumerated() where id != 0 {
                    let x = CGFloat(col * 11 + 1)
                    let y = CGFloat(row * 11 + 1)
                    let cell = Path(roundedRect: CGRect(x:x,y:y,width:9,height:9),cornerRadius:2.55)
                    let fade = min(1, Double(min(col+1, 13-col)) * 0.26)
                    let variation = Double((col*3+row*7)%5)*0.065
                    let color = colors[id].opacity(fade * (1-variation))
                    context.fill(cell, with:.color(color))
                    context.fill(cell, with:.linearGradient(Gradient(colors:[.white.opacity(0.26),.clear,.black.opacity(0.065)]),
                                                           startPoint:CGPoint(x:x,y:y),endPoint:CGPoint(x:x+2,y:y+9)))
                }
            }
        }.frame(width:143,height:55)
    }
}

private struct InspectionLens: View, Animatable {
    var position: CGFloat
    var dark: Bool
    var opaque: Bool
    nonisolated var animatableData: CGFloat {
        get { position }
        set { position = newValue }
    }
    private var face: some View {
        let background = dark ? Color(red:0.08,green:0.11,blue:0.18) : Color(red:0.98,green:0.99,blue:1)
        return ZStack {
            Circle().fill(background)
            FileMap().scaleEffect(1.48).offset(x:-1.48*position)
                .frame(width:51,height:51).clipShape(Circle())
            if !opaque {
                Circle().fill(LinearGradient(colors:[.white.opacity(0.49),.clear,.clear,.cyan.opacity(0.12)],
                                              startPoint:.topLeading,endPoint:.bottomTrailing))
            }
            Circle().strokeBorder(.black.opacity(0.36),lineWidth:1.75)
            Circle().trim(from:0.535,to:0.74).stroke(.white.opacity(0.74),style:StrokeStyle(lineWidth:1.8,lineCap:.round)).padding(4)
        }.frame(width:51,height:51)
    }
    private var steel: some View {
        let tones: [Color] = [.white,.gray,Color(white:0.92),Color(white:0.48),.white,Color(white:0.65),.white]
        return Circle().fill(AngularGradient(colors:tones,center:.center,angle:.degrees(-38)))
            .overlay(Circle().strokeBorder(Color.black.opacity(0.3),lineWidth:0.55))
            .overlay(Circle().strokeBorder(Color.white.opacity(0.8),lineWidth:0.8).padding(0.55))
            .frame(width:59,height:59)
    }
    private var handle: some View {
        VStack(spacing:-1) {
            Rectangle().fill(LinearGradient(colors:[.gray,.white,.gray],startPoint:.leading,endPoint:.trailing))
                .frame(width:6,height:6)
            RoundedRectangle(cornerRadius:4,style:.continuous)
                .fill(LinearGradient(colors:[Color(white:0.13),Color(white:0.42),Color(white:0.21),Color(white:0.07)],startPoint:.leading,endPoint:.trailing))
                .overlay(RoundedRectangle(cornerRadius:4).strokeBorder(.white.opacity(0.35),lineWidth:0.6))
                .frame(width:10,height:22)
        }.offset(y:41).rotationEffect(.degrees(-44))
    }
    var body: some View {
        ZStack { handle; steel; face }
            .compositingGroup()
            .shadow(color:.black.opacity(0.18),radius:1.5,y:1)
            .shadow(color:Color(red:0.02,green:0.1,blue:0.3).opacity(0.23),radius:5,y:5)
            .offset(x:position)
    }
}

struct FindArtwork: View {
    var focus: Int?
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorScheme) private var mode
    @State private var entered = false

    private var center: CGFloat {
        if reduced { return 0 }
        if !entered { return -15 }
        guard let focus else { return 0 }
        return CGFloat(focus-1) * 32
    }

    var body: some View {
        ZStack {
            FileMap()
            InspectionLens(position:center,dark:mode == .dark,opaque:solid)
        }
        .frame(width:166,height:82)
        .accessibilityHidden(true).allowsHitTesting(false)
        .onAppear {
            if !reduced { withAnimation(.spring(duration:0.38,bounce:0)) { entered = true } }
        }
        .animation(reduced ? nil : .spring(response:0.32,dampingFraction:0.90),value:focus)
    }
}
