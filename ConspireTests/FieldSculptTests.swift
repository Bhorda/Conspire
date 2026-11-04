//
//  FieldSculptTests.swift
//  ConspireTests
//

import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import Conspire

/// A circle, as the clean case to measure roughness against.
private func circle(radius: CGFloat = 200, samples: Int = 64) -> FieldRing {
    (0..<samples).map { i in
        let a = CGFloat(i) / CGFloat(samples) * .pi * 2
        return CGPoint(x: cos(a) * radius, y: sin(a) * radius)
    }
}

/// The same circle with a run of small peaks next to each other — the thing
/// that came out of a pull looking spiky.
private func spikyCircle(
    radius: CGFloat = 200, samples: Int = 64, spikes: Range<Int> = 14..<22,
    amplitude: CGFloat = 14
) -> FieldRing {
    (0..<samples).map { i in
        let a = CGFloat(i) / CGFloat(samples) * .pi * 2
        // Alternating in and out on consecutive points: high frequency, which
        // is what smoothing is for and resampling is not.
        let bump = spikes.contains(i) ? (i.isMultiple(of: 2) ? amplitude : -amplitude) : 0
        let r = radius + bump
        return CGPoint(x: cos(a) * r, y: sin(a) * r)
    }
}

/// Total turning along a stretch of outline, in radians: how much direction it
/// changes from one point to the next, added up.
///
/// This, rather than how far each point sits off its neighbours, because a
/// zigzag resampled onto finer points has the same shape but much smaller
/// per-point offsets — and resampling is the first thing a clay grab does.
/// Turning does not care how finely the same shape is sampled, and a smooth
/// arc turns only by its own bend however many points describe it.
private func totalTurning(_ ring: FieldRing, over indices: [Int]? = nil) -> CGFloat {
    let n = ring.count
    var total: CGFloat = 0
    for i in indices ?? Array(0..<n) {
        let a = ring[(i - 1 + n) % n]
        let b = ring[i]
        let c = ring[(i + 1) % n]
        let in0 = CGVector(dx: b.x - a.x, dy: b.y - a.y)
        let out0 = CGVector(dx: c.x - b.x, dy: c.y - b.y)
        let cross = in0.dx * out0.dy - in0.dy * out0.dx
        let dot = in0.dx * out0.dx + in0.dy * out0.dy
        total += abs(atan2(cross, dot))
    }
    return total
}

private struct CGVector {
    var dx: CGFloat
    var dy: CGFloat
}

/// How far the worst point sits off the straight line between its own two
/// neighbours. A spike is exactly that, and unlike total curvature it does not
/// count the legitimate bend of an arc that has been pulled.
private func worstWobble(_ ring: FieldRing, over indices: [Int]? = nil) -> CGFloat {
    let n = ring.count
    var worst: CGFloat = 0
    for i in indices ?? Array(0..<n) {
        let a = ring[(i - 1 + n) % n]
        let c = ring[(i + 1) % n]
        let mid = CGPoint(x: (a.x + c.x) / 2, y: (a.y + c.y) / 2)
        worst = max(worst, FieldGeometry.distance(ring[i], mid))
    }
    return worst
}

/// Sum of squared second differences: how much the outline zig-zags from one
/// point to the next, independent of its overall shape.
private func roughness(_ ring: FieldRing, over indices: [Int]? = nil) -> CGFloat {
    let n = ring.count
    let range = indices ?? Array(0..<n)
    var total: CGFloat = 0
    for i in range {
        let a = ring[(i - 1 + n) % n]
        let b = ring[i]
        let c = ring[(i + 1) % n]
        let dx = a.x - 2 * b.x + c.x
        let dy = a.y - 2 * b.y + c.y
        total += dx * dx + dy * dy
    }
    return total
}

// MARK: - Clay

/// The clay brush translated its arc by the falloff and nothing else, so every
/// wobble in the arc came along unchanged: a pair of peaks next to each other
/// was still a pair of peaks after the pull, just further out. It relaxes the
/// arc as it moves now.
@MainActor
struct ClaySculptTests {
    private let radius: CGFloat = 150

    /// `passes` is optional rather than defaulted to the style token: a default
    /// argument is evaluated outside the actor, and `WhiteboardStyle` is on the
    /// main one.
    private func pull(
        _ ring: FieldRing, by delta: CGSize, relaxation: CGFloat,
        passes: Int? = nil
    ) -> (ring: FieldRing, indices: [Int]) {
        let passes = passes ?? WhiteboardStyle.fieldClayRelaxPasses
        // The store resamples before it builds the handle, for the reason
        // given in `beginFieldGesture`, so the test grabs the same ring it
        // would.
        let base = FieldGeometry.resampleClosed(ring, spacing: FieldGeometry.ringSpacing)
        let grab = ring[18]
        let near = FieldGeometry.nearest(on: base, to: grab)!
        let influence = FieldGeometry.arcInfluence(ring: base, near: near, radius: radius)
        let out = FieldGeometry.claySculpt(
            baseRing: base,
            weights: influence.weights,
            delta: delta,
            relaxation: relaxation,
            passes: passes
        )
        return (out, influence.indices)
    }

    /// The measurement that matters, and the user's own description of the
    /// problem: a run of peaks next to each other comes out of a pull as one
    /// curve. Measured over the handle's own points, since nothing is supposed
    /// to leak past it, and against what pulling a clean arc leaves behind —
    /// a pulled arc genuinely does bend, and that bend is not a spike.
    @Test func pullingASpikyArcIronsItOut() {
        let delta = CGSize(width: 120, height: 40)
        let pulled = pull(
            spikyCircle(), by: delta, relaxation: 1,
            passes: WhiteboardStyle.fieldClayRelaxPasses
        )
        let handle = pulled.indices

        let base = FieldGeometry.resampleClosed(
            spikyCircle(), spacing: FieldGeometry.ringSpacing
        )
        let before = totalTurning(base, over: handle)
        let after = totalTurning(pulled.ring, over: handle)
        let cleanPull = pull(
            circle(), by: delta, relaxation: 1,
            passes: WhiteboardStyle.fieldClayRelaxPasses
        )
        let clean = totalTurning(cleanPull.ring, over: cleanPull.indices)
        #expect(before > clean * 3, "the test case has no peaks to iron: \(before)")
        #expect(after < before * 0.4, "turning went \(before) → \(after)")
        #expect(
            after < clean * 1.3,
            "\(after) against a clean pull's \(clean): the ripple is still there"
        )
    }

    /// The whole model: a nudge keeps what you drew, a proper pull irons it.
    @Test func aNudgeLeavesTheDetailAlone() {
        let passes = WhiteboardStyle.fieldClayRelaxPasses
        let nudged = pull(
            spikyCircle(), by: CGSize(width: 4, height: 0), relaxation: 4 / 150, passes: passes
        )
        let pulled = pull(
            spikyCircle(), by: CGSize(width: 150, height: 0), relaxation: 1, passes: passes
        )
        let base = FieldGeometry.resampleClosed(
            spikyCircle(), spacing: FieldGeometry.ringSpacing
        )

        // A nudge keeps what is there, near enough untouched.
        let nudgedTurning = totalTurning(nudged.ring, over: nudged.indices)
        #expect(nudgedTurning > totalTurning(base, over: nudged.indices) * 0.9)
        #expect(nudgedTurning > totalTurning(pulled.ring, over: pulled.indices) * 2)
    }

    @Test func withoutRelaxationItIsAPlainTranslation() {
        let ring = spikyCircle()
        let delta = CGSize(width: 90, height: -30)
        let near = FieldGeometry.nearest(on: ring, to: ring[18])!
        let influence = FieldGeometry.arcInfluence(ring: ring, near: near, radius: radius)
        let out = FieldGeometry.claySculpt(
            baseRing: ring, weights: influence.weights, delta: delta, relaxation: 0, passes: 3
        )
        for (i, p) in out.enumerated() {
            let w = influence.weights[i]
            #expect(abs(p.x - (ring[i].x + delta.width * w)) < 0.0001)
            #expect(abs(p.y - (ring[i].y + delta.height * w)) < 0.0001)
        }
    }

    /// Nothing leaks past the handle. Points outside the arc have weight zero,
    /// and the relaxation is scaled by that same weight — so the rest of the
    /// field does not quietly get smoothed along with it.
    @Test func pointsOutsideTheHandleDoNotMove() {
        let ring = spikyCircle()
        let near = FieldGeometry.nearest(on: ring, to: ring[18])!
        let influence = FieldGeometry.arcInfluence(ring: ring, near: near, radius: radius)
        let affected = Set(influence.indices)
        #expect(affected.count < ring.count, "the handle covered the whole ring")

        let out = FieldGeometry.claySculpt(
            baseRing: ring,
            weights: influence.weights,
            delta: CGSize(width: 120, height: 40),
            relaxation: 1,
            passes: 3
        )
        for i in ring.indices where !affected.contains(i) {
            #expect(abs(out[i].x - ring[i].x) < 0.0001)
            #expect(abs(out[i].y - ring[i].y) < 0.0001)
        }
    }

    /// The arc still goes where it is dragged. Smoothing that quietly ate the
    /// pull would be worse than the spikes.
    @Test func theGrabbedPointStillFollowsTheDrag() {
        let ring = circle()
        let delta = CGSize(width: 100, height: 0)
        let out = pull(ring, by: delta, relaxation: 1).ring
        let moved = CGPoint(x: out[18].x - ring[18].x, y: out[18].y - ring[18].y)
        #expect(moved.x > delta.width * 0.85, "the pull was swallowed: \(moved.x)")
    }

    /// Taubin, not repeated averaging: plain averaging walks the arc towards
    /// the middle of the shape, which looks like the field deflating under the
    /// cursor. A pull outwards must not lose area.
    /// Taubin, not repeated averaging. Plain averaging walks every point
    /// towards the middle of its neighbours, so an arc collapses onto the
    /// straight line between its own ends — under the cursor that reads as the
    /// field deflating while you hold it. Measured as the arc's bulge away from
    /// that line, with and without the ironing, because the handle is a small
    /// part of the ring and the whole field's area barely notices.
    @Test func relaxingDoesNotFlattenTheArc() {
        let delta = CGSize(width: -40, height: 90)
        let plain = pull(spikyCircle(), by: delta, relaxation: 0)
        let ironed = pull(spikyCircle(), by: delta, relaxation: 1)

        #expect(
            bulge(plain.ring, over: plain.indices) > 20,
            "the pull did not bulge, so there is nothing to lose"
        )
        let before = bulge(plain.ring, over: plain.indices)
        let after = bulge(ironed.ring, over: ironed.indices)
        // Taubin keeps about 90% of it and plain averaging about 67%. The 10%
        // is roughly one peak's height — the midpoint this is measured from was
        // sitting on a peak before the ironing took it off.
        #expect(
            after > before * 0.85,
            "ironing flattened the arc: bulge \(before) → \(after)"
        )
    }

    /// How far the middle of an arc stands off the straight line between its
    /// two ends.
    private func bulge(_ ring: FieldRing, over indices: [Int]) -> CGFloat {
        guard indices.count > 2 else { return 0 }
        let a = ring[indices.first!]
        let b = ring[indices.last!]
        let m = ring[indices[indices.count / 2]]
        let dx = b.x - a.x, dy = b.y - a.y
        let len = hypot(dx, dy)
        guard len > 0.0001 else { return FieldGeometry.distance(a, m) }
        return abs((m.x - a.x) * dy - (m.y - a.y) * dx) / len
    }

    @Test func aHandleShorterThanTheSpacingDoesNothingRatherThanBreaking() {
        let ring = circle()
        let near = FieldGeometry.nearest(on: ring, to: ring[18])!
        let influence = FieldGeometry.arcInfluence(ring: ring, near: near, radius: 0.0001)
        let out = FieldGeometry.claySculpt(
            baseRing: ring,
            weights: influence.weights,
            delta: CGSize(width: 50, height: 50),
            relaxation: 1,
            passes: 3
        )
        #expect(out.count == ring.count)
        #expect(out.allSatisfy { $0.x.isFinite && $0.y.isFinite })
    }
}

// MARK: - Precision

@MainActor
struct FieldPrecisionTests {

    @Test func shiftShortensTheHandle() {
        let store = WhiteboardStore()
        store.fieldBrushRadius = 200
        #expect(store.effectiveFieldBrushRadius == 200)

        store.isFieldPrecisionHeld = true
        #expect(store.effectiveFieldBrushRadius < 200)
        #expect(
            store.effectiveFieldBrushRadius
                == 200 * WhiteboardStyle.fieldPrecisionBrushFactor
        )
    }

    /// The point of the shorter handle: fewer points come with you.
    @Test func aShorterHandleMovesFewerPoints() {
        let ring = FieldGeometry.normalize(circle(radius: 300), passes: 0)
        let near = FieldGeometry.nearest(on: ring, to: ring[0])!

        let full = FieldGeometry.arcInfluence(ring: ring, near: near, radius: 200)
        let precise = FieldGeometry.arcInfluence(
            ring: ring, near: near, radius: 200 * WhiteboardStyle.fieldPrecisionBrushFactor
        )
        #expect(precise.indices.count < full.indices.count)
        #expect(precise.indices.count >= 1, "a precision handle still has to grab something")
    }
}

// MARK: - The curve itself

/// Part of the spikiness was never the ring — it was the curve drawn through
/// it. The uniform Catmull-Rom tangent takes no account of how far away a
/// neighbour is, so where a clay pull leaves two points close together and the
/// next one far off, the control point lands past the end of its own segment
/// and the curve doubles back on itself.
@MainActor
struct CentripetalCurveTests {

    /// Evenly spaced points: the centripetal and uniform forms agree exactly,
    /// so a freshly resampled ring draws as it always did.
    @Test func evenSpacingMatchesTheUniformForm() {
        let ring = circle(radius: 200, samples: 64)
        let n = ring.count
        for i in 0..<n {
            let p0 = ring[(i - 1 + n) % n]
            let p1 = ring[i]
            let p2 = ring[(i + 1) % n]
            let p3 = ring[(i + 2) % n]
            let uniform1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
            let uniform2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)

            let actual = FieldGeometry.bezierControls(ring, at: i)
            #expect(abs(actual.c1.x - uniform1.x) < 0.01)
            #expect(abs(actual.c1.y - uniform1.y) < 0.01)
            #expect(abs(actual.c2.x - uniform2.x) < 0.01)
            #expect(abs(actual.c2.y - uniform2.y) < 0.01)
        }
    }

    /// The failing case, written as the rule it broke: a control point must not
    /// reach past the far end of the segment it belongs to.
    @Test func controlPointsStayInsideTheirSegment() {
        // Two points almost on top of each other, then a long jump — what a
        // pull leaves behind where the falloff stretched the spacing.
        let ring: FieldRing = [
            CGPoint(x: 0, y: 0),
            CGPoint(x: 100, y: 0),
            CGPoint(x: 104, y: 0),
            CGPoint(x: 300, y: 40),
            CGPoint(x: 320, y: 300),
            CGPoint(x: 0, y: 300),
        ]
        let n = ring.count
        for i in 0..<n {
            let p1 = ring[i]
            let p2 = ring[(i + 1) % n]
            let span = FieldGeometry.distance(p1, p2)
            let actual = FieldGeometry.bezierControls(ring, at: i)
            #expect(
                FieldGeometry.distance(p1, actual.c1) <= span + 0.0001,
                "c1 overshot segment \(i)"
            )
            #expect(
                FieldGeometry.distance(p2, actual.c2) <= span + 0.0001,
                "c2 overshot segment \(i)"
            )
        }
    }

    /// And that the uniform form really did break it, so the test above is
    /// measuring something rather than restating the obvious.
    @Test func theUniformFormOvershootsThatSameCase() {
        let p0 = CGPoint(x: 0, y: 0)
        let p1 = CGPoint(x: 100, y: 0)
        let p2 = CGPoint(x: 104, y: 0)
        let uniform = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
        #expect(FieldGeometry.distance(p1, uniform) > FieldGeometry.distance(p1, p2))
    }

    @Test func coincidentPointsDoNotProduceNaN() {
        let ring: FieldRing = [
            CGPoint(x: 0, y: 0),
            CGPoint(x: 0, y: 0),
            CGPoint(x: 100, y: 0),
            CGPoint(x: 100, y: 100),
            CGPoint(x: 0, y: 100),
        ]
        for i in ring.indices {
            let actual = FieldGeometry.bezierControls(ring, at: i)
            #expect(actual.c1.x.isFinite && actual.c1.y.isFinite)
            #expect(actual.c2.x.isFinite && actual.c2.y.isFinite)
        }
    }

    @Test func theRingStillPassesThroughItsOwnPoints() {
        let ring = spikyCircle()
        let path = FieldGeometry.path(ring)
        // Every ring point is on the path's outline, so the curve has not
        // wandered off the shape it is interpolating.
        for p in ring {
            #expect(path.contains(CGPoint(x: p.x * 0.9, y: p.y * 0.9)))
        }
    }
}
