import SwiftUI

/// The same deterministic particle field can be drawn by every client. Uses
/// the existing aurora phase (1.25×), never owns a timer or retains particles.
enum HolidaySnow {
    struct Particle {
        let center: CGPoint
        let radius: CGFloat
        let alpha: Double
        let angle: Double
    }

    private static func fraction(_ x: Double) -> Double { x - floor(x) }
    static func count(in size: CGSize) -> Int {
        guard size.width > 0, size.height > 0 else { return 0 }
        return max(32, min(48, Int((42 * Double(size.width * size.height) / 372_000).rounded())))
    }

    static func particles(in size: CGSize, phase: TimeInterval, animated: Bool) -> [Particle] {
        let time = max(0, phase)
        let margin: CGFloat = 10
        let n = count(in: size)
        return (0..<n).map { i in
            let k = Double(i) + 1
            let origin = fraction(k * 0.61803398875)
            let lane = fraction(k * 0.7548776662)
            let period = 32 + 24 * fraction(k * 0.41421356237)
            let vertical = fraction(origin + time / period)
            let x = lane * Double(size.width) + (6 + 8 * fraction(k * 0.232051)) * sin(time * 2 * .pi / (8 + 6 * fraction(k * 0.271828)) + k)
            // Wrap fully outside the viewport; no teleport on screen.
            let y = vertical * Double(size.height + margin*2) - Double(margin)
            let radius = 2.5 + 2.9 * fraction(k * 0.381966)
            let alpha = (0.20 + 0.25 * fraction(k * 0.569840)) * (animated ? 1 : 0.58)
            return Particle(center: CGPoint(x: x, y: y), radius: radius, alpha: alpha,
                            angle: k + time * (i.isMultiple(of: 2) ? 0.09 : -0.07))
        }
    }

    static func draw(in context: inout GraphicsContext, size: CGSize, phase: TimeInterval, animated: Bool) {
        // Snow has normal alpha blending, not the aurora's additive blend mode.
        var snow = context
        snow.blendMode = .normal
        for p in particles(in: size, phase: phase, animated: animated) {
            let color = Color.white.opacity(p.alpha)
            // Every particle is a six-armed crystal with forked spokes,
            // including the smallest ones: never replace it with a dot.
            var path = Path()
            for arm in 0..<6 {
                let a = p.angle + Double(arm) * .pi / 3
                let v = CGVector(dx:cos(a),dy:sin(a))
                let end = CGPoint(x:p.center.x+v.dx*p.radius,y:p.center.y+v.dy*p.radius)
                path.move(to:p.center)
                path.addLine(to:end)
                for turn in [-0.62,0.62] {
                    let junction=CGPoint(x:p.center.x+v.dx*p.radius*0.60,y:p.center.y+v.dy*p.radius*0.60)
                    path.move(to:junction)
                    path.addLine(to:CGPoint(x:junction.x+cos(a+turn)*p.radius*0.32,
                                             y:junction.y+sin(a+turn)*p.radius*0.32))
                }
            }
            snow.stroke(path, with:.color(color), style:StrokeStyle(lineWidth:0.65 + p.radius*0.045,lineCap:.round))
        }
    }
}
