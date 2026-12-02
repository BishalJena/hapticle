import SwiftUI

/// Draws one blob as the design specifies: a flat circle at rest, and a
/// "peanut" while stretched — two equal circles (the anchor and the lobe)
/// joined by a neck that thins as they pull apart.
///
/// Points are in the canvas's coordinate space, so the shape is meant to fill
/// the whole blob canvas (like a `Canvas` layer).
struct BlobShape: Shape {
    var center: CGPoint
    var lobe: CGPoint
    var radius: CGFloat
    /// Distance at which the neck has thinned to (almost) nothing — the split point.
    var splitDistance: CGFloat

    func path(in rect: CGRect) -> Path {
        let body = Path(ellipseIn: Self.circleRect(center, radius))
        let distance = hypot(lobe.x - center.x, lobe.y - center.y)
        guard distance > 0.3 else { return body }

        // Boolean union (rather than stacking sub-paths) so overlapping parts
        // can never cancel out under the non-zero fill rule.
        var peanut = body.union(Path(ellipseIn: Self.circleRect(lobe, radius)))
        if let neck = Self.neckPath(from: center, to: lobe, radius: radius,
                                    splitDistance: splitDistance) {
            peanut = peanut.union(neck)
        }
        return peanut
    }

    private static func circleRect(_ c: CGPoint, _ r: CGFloat) -> CGRect {
        CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
    }

    /// Neck "spread": how far round each circle the neck attaches. Wide when
    /// the circles are close (a chubby peanut), narrowing toward the split so
    /// the middle visibly thins out before it snaps.
    static func neckSpread(distance: CGFloat, splitDistance: CGFloat) -> CGFloat {
        let t = min(max(distance / splitDistance, 0), 1)
        return 0.8 - 0.3 * t
    }

    /// The concave bridge between two equal circles (metaball connector, after
    /// Hiroyuki Sato's construction). Returns `nil` when the circles coincide
    /// or are past the split distance.
    static func neckPath(from c1: CGPoint, to c2: CGPoint, radius r: CGFloat,
                         splitDistance: CGFloat, handleSize: CGFloat = 2.4) -> Path? {
        let d = hypot(c2.x - c1.x, c2.y - c1.y)
        guard d > 0, d <= splitDistance else { return nil }

        let v = neckSpread(distance: d, splitDistance: splitDistance)
        // How much the circles overlap (0 once they're apart).
        let overlap: CGFloat = d < 2 * r ? acos(d / (2 * r)) : 0
        let maxSpread: CGFloat = .pi / 2          // equal radii: acos(0)
        let axis = atan2(c2.y - c1.y, c2.x - c1.x)

        let a1 = axis + overlap + (maxSpread - overlap) * v
        let a2 = axis - overlap - (maxSpread - overlap) * v
        let a3 = axis + .pi - overlap - (.pi - overlap - maxSpread) * v
        let a4 = axis - .pi + overlap + (.pi - overlap - maxSpread) * v

        let p1 = point(c1, r, a1), p2 = point(c1, r, a2)
        let p3 = point(c2, r, a3), p4 = point(c2, r, a4)

        let reach = hypot(p3.x - p1.x, p3.y - p1.y) / (2 * r)
        let handle = r * min(v * handleSize, reach) * min(1, d / r)

        var path = Path()
        path.move(to: p1)
        path.addCurve(to: p3,
                      control1: point(p1, handle, a1 - .pi / 2),
                      control2: point(p3, handle, a3 + .pi / 2))
        path.addLine(to: p4)
        path.addCurve(to: p2,
                      control1: point(p4, handle, a4 - .pi / 2),
                      control2: point(p2, handle, a2 + .pi / 2))
        path.closeSubpath()
        return path
    }

    private static func point(_ origin: CGPoint, _ length: CGFloat, _ angle: CGFloat) -> CGPoint {
        CGPoint(x: origin.x + cos(angle) * length, y: origin.y + sin(angle) * length)
    }
}
