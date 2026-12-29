#if canImport(SwiftUI)
import SwiftUI

struct GuestDisplay: View {
    let screen: GuestScreen
    let tap: (Int) -> Void
    private func color(_ name: String) -> Color {
        if name.count == 9, name.hasPrefix("#"), let rgba = UInt32(name.dropFirst(),radix:16) {
            func channel(_ shift:Int) -> Double { Double(rgba >> shift & 255)/255 }
            return Color(.sRGB,red:channel(24),green:channel(16),blue:channel(8),opacity:channel(0))
        }
        switch name {
        case "systemBlueColor", "blueColor": return .blue
        case "systemGreenColor", "greenColor": return .green
        case "systemRedColor", "redColor": return .red
        case "systemOrangeColor", "orangeColor": return .orange
        case "systemPurpleColor", "purpleColor": return .purple
        case "systemYellowColor", "yellowColor": return .yellow
        case "systemTealColor": return .teal
        case "systemIndigoColor": return .indigo
        case "whiteColor": return .white
        case "blackColor": return .black
        case "grayColor", "systemGrayColor": return .gray
        case "clearColor": return .clear
        case "systemBackgroundColor":
            #if os(iOS)
            return Color(uiColor: .systemBackground)
            #else
            return Color(nsColor: .windowBackgroundColor)
            #endif
        default: return .primary
        }
    }
    @ViewBuilder
    private func render(_ label:GuestLabel,in r:[Double]) -> some View {
        let area = label.clipRect.map { GuestLabel.intersection(r,$0) } ?? r
        if area[2] > 0 && area[3] > 0 {
            if let picture = label.picture {
                GuestImageSurface(picture:picture,mode:label.imageMode)
                    .frame(width:r[2],height:r[3])
                    .background(color(label.background))
                    .offset(x:r[0]-area[0],y:r[1]-area[1])
                    .frame(width:area[2],height:area[3],alignment:.topLeading)
                    .clipped()
                    .opacity(label.opacity)
                    .allowsHitTesting(false)
                    .accessibilityLabel(Text(verbatim:label.accessibilityLabel ?? ""))
                    .accessibilityHidden(label.accessibilityHidden)
                    .offset(x:area[0],y:area[1])
            } else if let vector = label.vector {
                GuestVectorSurface(vector:vector,area:area)
                    .frame(width:area[2],height:area[3])
                    .clipped()
                    .opacity(label.opacity)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .offset(x:area[0],y:area[1])
            } else if let video = label.video {
                GuestVideoSurface(video:video)
                    .frame(width:r[2],height:r[3])
                    .offset(x:r[0]-area[0],y:r[1]-area[1])
                    .frame(width:area[2],height:area[3],alignment:.topLeading)
                    .clipped()
                    .opacity(label.opacity)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .offset(x:area[0],y:area[1])
            } else {
                let content = Text(verbatim:label.text)
                    .font(.system(size:label.fontSize,weight:label.bold ? .bold : .regular))
                    .foregroundStyle(color(label.color))
                    .lineLimit(label.lines == 0 ? nil : label.lines)
                    .multilineTextAlignment(label.alignment == 1 ? .center : label.alignment == 2 ? .trailing : .leading)
                    .truncationMode(label.lineBreakMode == 3 ? .head : label.lineBreakMode == 5 ? .middle : .tail)
                    .minimumScaleFactor(label.adjustsFontSize ? max(0.01,label.minimumScale) : 1)
                    .padding(EdgeInsets(top:label.contentInsets[0],leading:label.contentInsets[1],
                                        bottom:label.contentInsets[2],trailing:label.contentInsets[3]))
                    .frame(width:r[2],height:r[3],
                           alignment:label.alignment == 1 ? .center : label.alignment == 2 ? .trailing : .leading)
                    .background {
                        if let background = label.buttonBackground {
                            GuestImageSurface(picture:background,mode:0)
                                .frame(width:r[2],height:r[3])
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
                    .background(color(label.background))
                    .offset(x:r[0]-area[0],y:r[1]-area[1])
                    .frame(width:area[2],height:area[3],alignment:.topLeading)
                    .clipped()
                    .opacity(label.opacity)
                    .contentShape(Rectangle())
                Group {
                    if let id = label.button {
                        Button { tap(id) } label: { content }.buttonStyle(.plain)
                    } else { content }
                }
                .accessibilityLabel(Text(verbatim:label.accessibilityLabel ?? label.text))
                .accessibilityHidden(label.accessibilityHidden)
                .offset(x:area[0],y:area[1])
            }
        }
    }
    var body: some View {
        GeometryReader { proxy in
            let width = screen.layout == nil ? 390.0 : max(320.0, Double(proxy.size.width))
            let height = screen.layout == nil ? 844.0 : max(320.0, Double(proxy.size.height))
            let scale = min(proxy.size.width / width, proxy.size.height / height)
            let frames = try? screen.rectangles(width:width,height:height)
            ZStack(alignment: .topLeading) {
                color(screen.background)
                ForEach(screen.labels.indices, id: \.self) { i in
                    let label = screen.labels[i]
                    render(label,in:frames?[i] ?? label.rect)
                }
            }
            .frame(width:width,height:height)
            .clipped()
            .scaleEffect(scale)
            .position(x:proxy.size.width/2,y:proxy.size.height/2)
        }
    }
}
#endif

