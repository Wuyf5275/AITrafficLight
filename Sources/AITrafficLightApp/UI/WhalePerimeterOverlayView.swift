import AITrafficLightCore
import AppKit
import SwiftUI

enum IslandPerimeterMetrics {
    static let sideMargin: CGFloat = 26
    static let bottomMargin: CGFloat = 40
}

// MARK: - Unified Shared Excursion Clock (Synchronizes Left-Wing Box <-> Full-Island Laps)

enum IslandExcursionPhase: Equatable {
    case atHome
    case exiting(progress: Double)
    case roaming(progress: Double, localTime: Double)
    case returning(progress: Double)

    var isOutside: Bool {
        if case .atHome = self { return false }
        return true
    }
}

enum IslandExcursionClock {
    static let cycleDuration: Double = 22.0
    static let homeDuration: Double = 4.6
    static let exitDuration: Double = 0.75
    static let roamDuration: Double = 15.3
    static let returnDuration: Double = 0.75

    /// Pure deterministic phase function shared by both CompanionRendererView (left-wing box)
    /// and WhalePerimeterOverlayView (full-island click-through layer) so handoffs are frame-locked.
    ///
    /// Rule:
    /// - `.working`: plays in left wing -> hops OUT -> runs 1-2 laps around the island -> hops BACK IN.
    /// - `.attention`: ALWAYS returns immediately inside the left-wing box in alert pose!
    /// - `.idle` / `.done`: stays cozily inside the left-wing box (napping or celebrating).
    static func phase(at t: Double, mood: IslandMood) -> IslandExcursionPhase {
        guard mood == .working else { return .atHome }
        let mod = t.truncatingRemainder(dividingBy: cycleDuration)
        let c = mod < 0 ? mod + cycleDuration : mod

        if c < homeDuration {
            return .atHome
        }
        let tExitEnd = homeDuration + exitDuration
        if c < tExitEnd {
            return .exiting(progress: (c - homeDuration) / exitDuration)
        }
        let tRoamEnd = tExitEnd + roamDuration
        if c < tRoamEnd {
            let local = c - tExitEnd
            return .roaming(progress: local / roamDuration, localTime: local)
        }
        let tReturnEnd = tRoamEnd + returnDuration
        if c < tReturnEnd {
            return .returning(progress: (c - tRoamEnd) / returnDuration)
        }
        return .atHome
    }

    /// Smooth 0...1 weight for left-wing horizontal patrol so the pet glides smoothly to dead-center
    /// just before hopping out (4.1..4.6s) and lands dead-center inside the ripple ring on return (21.4..22.05s).
    static func leftWingPatrolScale(at t: Double, mood: IslandMood) -> CGFloat {
        guard mood == .working else { return 1.0 }
        let mod = t.truncatingRemainder(dividingBy: cycleDuration)
        let c = mod < 0 ? mod + cycleDuration : mod
        let preExitStart = homeDuration - 0.55 // 4.05s -> 4.60s ease to center
        if c >= preExitStart && c < homeDuration {
            let p = (c - preExitStart) / 0.55
            return CGFloat(1.0 - (p * p * (3.0 - 2.0 * p)))
        }
        if let lp = landingBounceProgress(at: t, mood: mood) {
            // Stay dead-center inside the landing ripple during initial squash, then smoothly resume patrol
            let ramp = min(1.0, max(0.0, (lp - 0.45) / 0.55))
            return CGFloat(ramp * ramp * (3.0 - 2.0 * ramp))
        }
        return 1.0
    }

    /// Returns `0.0...1.0` during the 0.65s right after the pet finishes `.returning` into the left-wing box,
    /// driving the elastic jelly-squash landing bounce & expanding ripple sparkle burst!
    static func landingBounceProgress(at t: Double, mood: IslandMood) -> Double? {
        guard mood == .working else { return nil }
        let mod = t.truncatingRemainder(dividingBy: cycleDuration)
        let c = mod < 0 ? mod + cycleDuration : mod
        let landStart = homeDuration + exitDuration + roamDuration + returnDuration // 21.40s
        let landDur = 0.65
        if c >= landStart {
            let elapsed = c - landStart
            return elapsed <= landDur ? (elapsed / landDur) : nil
        }
        let wrapRemaining = landDur - (cycleDuration - landStart)
        if wrapRemaining > 0 && c < wrapRemaining {
            return (c + (cycleDuration - landStart)) / landDur
        }
        return nil
    }

    /// Whether the left-wing compact box should hide the main character sprite and show the cozy "away" marker
    /// instead (so there is NEVER a duplicate character while out running laps!).
    /// DeepSeek keeps its cyber girl inside the left wing while the blue whale swims out for 2 laps.
    static func hidesLeftWingPet(at t: Double, mood: IslandMood, theme: IslandTheme) -> Bool {
        guard theme != .deepseekWhale else { return false }
        return phase(at: t, mood: mood).isOutside
    }
}

/// 100% click-through transparent NSPanel hovering directly over DynamicIslandPanel
/// so all 5 skins can hop out of the left wing, run 1-2 lively laps around the entire island
/// during `.working`, and hop right back inside — without ever blocking clicks on browser tabs or menu bar icons.
final class PerimeterOverlayPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isMovableByWindowBackground = false
        ignoresMouseEvents = true
        appearance = NSAppearance(named: .darkAqua)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// MARK: - SwiftUI Overlay Container

struct WhalePerimeterOverlayView: View {
    @ObservedObject var coordinator: MonitorCoordinator
    var staticTime: Double? = nil

    @State private var lastPokeTime: TimeInterval = 0

    private var islandSize: CGSize {
        coordinator.isDrawerOpen
            ? IslandMetrics.expandedIslandSize(for: coordinator)
            : IslandMetrics.compactIslandSize(for: coordinator)
    }

    private var topEar: CGFloat {
        coordinator.isFusedToTop
            ? (coordinator.isDrawerOpen ? IslandMetrics.topEarExpanded : IslandMetrics.topEarCompact)
            : 0
    }

    private var bottomRadius: CGFloat {
        coordinator.isDrawerOpen ? 26 : (coordinator.isFusedToTop ? 11 : 18)
    }

    var body: some View {
        let size = islandSize
        let mood = coordinator.activeMood
        let fused = coordinator.isFusedToTop
        let expanded = coordinator.isDrawerOpen

        Group {
            if mood == .working {
                AnimatableIslandExcursionCanvas(
                    islandWidth: size.width,
                    islandHeight: size.height,
                    topEar: topEar,
                    bottomRadius: bottomRadius,
                    fusedToTop: fused,
                    isExpanded: expanded,
                    theme: coordinator.theme,
                    mood: mood,
                    lastPokeTime: lastPokeTime,
                    staticTime: staticTime
                )
                .animation(.spring(response: 0.36, dampingFraction: 0.80), value: coordinator.isDrawerOpen)
                .animation(.spring(response: 0.30, dampingFraction: 0.84), value: coordinator.selectedFilter)
                .animation(.spring(response: 0.32, dampingFraction: 0.84), value: coordinator.effectiveTasks.count)
            } else {
                Color.clear
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .allowsHitTesting(false)
        .onChange(of: coordinator.pokeNonce) { _, _ in
            lastPokeTime = Date().timeIntervalSinceReferenceDate
        }
    }
}

// MARK: - Animatable Geometry Wrapper

private struct AnimatableIslandExcursionCanvas: View, Animatable {
    var islandWidth: CGFloat
    var islandHeight: CGFloat
    var topEar: CGFloat
    var bottomRadius: CGFloat
    let fusedToTop: Bool
    let isExpanded: Bool
    let theme: IslandTheme
    let mood: IslandMood
    let lastPokeTime: TimeInterval
    let staticTime: Double?

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>> {
        get {
            AnimatablePair(
                AnimatablePair(islandWidth, islandHeight),
                AnimatablePair(topEar, bottomRadius)
            )
        }
        set {
            islandWidth = newValue.first.first
            islandHeight = newValue.first.second
            topEar = newValue.second.first
            bottomRadius = newValue.second.second
        }
    }

    var body: some View {
        Group {
            if let staticTime {
                renderCanvas(time: staticTime, pokeAge: 99)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 50.0, paused: false)) { timeline in
                    let now = timeline.date.timeIntervalSinceReferenceDate
                    renderCanvas(time: now, pokeAge: now - lastPokeTime)
                }
            }
        }
        .allowsHitTesting(false)
    }

    private func renderCanvas(time: Double, pokeAge: Double) -> some View {
        Canvas(opaque: false, rendersAsynchronously: false) { ctx, canvasSize in
            let phase = IslandExcursionClock.phase(at: time, mood: mood)
            guard phase.isOutside else { return }

            let originX = (canvasSize.width - islandWidth) * 0.5
            let originY: CGFloat = fusedToTop ? 0 : 8
            let islandRect = CGRect(x: originX, y: originY, width: islandWidth, height: islandHeight)

            let sampler = IslandPerimeterSampler(
                rect: islandRect,
                ear: fusedToTop ? topEar : 0,
                bottomRadius: bottomRadius,
                fusedToTop: fusedToTop,
                isExpanded: isExpanded
            )
            guard sampler.totalLength > 20 else { return }

            let pokeBoost = (pokeAge >= 0 && pokeAge < 1.1) ? (1.0 - pokeAge / 1.1) : 0.0
            let leftHomePoint = computeLeftWingHomePoint(
                islandRect: islandRect,
                ear: fusedToTop ? topEar : 0,
                isExpanded: isExpanded
            )

            switch theme {
            case .minimalCat:
                drawDuoduoExcursion(
                    ctx: &ctx,
                    sampler: sampler,
                    leftHome: leftHomePoint,
                    phase: phase,
                    t: time,
                    isExpanded: isExpanded,
                    poke: pokeBoost
                )
            case .pixelPet:
                drawPixelShibaExcursion(
                    ctx: &ctx,
                    sampler: sampler,
                    leftHome: leftHomePoint,
                    phase: phase,
                    t: time,
                    isExpanded: isExpanded,
                    poke: pokeBoost
                )
            case .mochiGhost:
                drawLaoxiangChickExcursion(
                    ctx: &ctx,
                    sampler: sampler,
                    leftHome: leftHomePoint,
                    phase: phase,
                    t: time,
                    isExpanded: isExpanded,
                    poke: pokeBoost
                )
            case .appleAura:
                drawClaudeExcursion(
                    ctx: &ctx,
                    sampler: sampler,
                    leftHome: leftHomePoint,
                    phase: phase,
                    t: time,
                    isExpanded: isExpanded,
                    poke: pokeBoost
                )
            case .deepseekWhale:
                drawWhaleExcursion(
                    ctx: &ctx,
                    sampler: sampler,
                    leftHome: leftHomePoint,
                    phase: phase,
                    t: time,
                    isExpanded: isExpanded,
                    poke: pokeBoost
                )
            }
        }
    }

    private func computeLeftWingHomePoint(islandRect: CGRect, ear: CGFloat, isExpanded: Bool) -> CGPoint {
        if isExpanded {
            return CGPoint(x: islandRect.minX + ear + 42, y: islandRect.maxY - 6)
        }
        let xLeft = islandRect.minX + ear
        // Match exact center of left-wing CompanionRendererView in Notch (98pt wing) vs Pill
        let localX: CGFloat = islandRect.width > 220 ? 50 : 38
        return CGPoint(x: xLeft + localX, y: islandRect.minY + islandRect.height * 0.5)
    }
}

// MARK: - Exact Arc-Length Island Perimeter Sampler

private struct PerimeterSample {
    let point: CGPoint
    let tangent: CGVector
    let outwardNormal: CGVector

    var forwardAngle: Double {
        atan2(Double(tangent.dy), Double(tangent.dx))
    }

    func offset(outward: CGFloat) -> CGPoint {
        CGPoint(
            x: point.x + outwardNormal.dx * outward,
            y: point.y + outwardNormal.dy * outward
        )
    }
}

private struct IslandPerimeterSampler {
    let xLeft: CGFloat
    let xRight: CGFloat
    let yBottom: CGFloat
    let yLeftTop: CGFloat
    let yRightTop: CGFloat
    let radius: CGFloat

    let lenLeftVert: CGFloat
    let lenLeftArc: CGFloat
    let lenBottom: CGFloat
    let lenRightArc: CGFloat
    let lenRightVert: CGFloat
    let totalLength: CGFloat

    init(rect: CGRect, ear: CGFloat, bottomRadius: CGFloat, fusedToTop: Bool, isExpanded: Bool) {
        let clampedEar = fusedToTop ? min(ear, rect.width * 0.16, rect.height * 0.45) : 0
        let innerW = max(10, rect.width - clampedEar * 2)
        let r = fusedToTop
            ? min(bottomRadius, innerW * 0.48, max(2, rect.height - clampedEar))
            : min(bottomRadius, min(rect.width, rect.height) * 0.5)

        self.xLeft = rect.minX + clampedEar
        self.xRight = rect.maxX - clampedEar
        self.yBottom = rect.maxY
        self.radius = r

        let arcTopY = rect.maxY - r
        if isExpanded {
            self.yLeftTop = min(arcTopY, rect.minY + rect.height * 0.52)
            self.yRightTop = min(arcTopY, rect.minY + rect.height * 0.52)
        } else if fusedToTop {
            self.yLeftTop = min(arcTopY, rect.minY + max(8, rect.height * 0.34))
            self.yRightTop = max(rect.minY + rect.height * 0.55, arcTopY - 1.5)
        } else {
            self.yLeftTop = arcTopY
            self.yRightTop = arcTopY
        }

        self.lenLeftVert = max(0, arcTopY - yLeftTop)
        self.lenLeftArc = r * (.pi * 0.5)
        self.lenBottom = max(0, (xRight - r) - (xLeft + r))
        self.lenRightArc = r * (.pi * 0.5)
        self.lenRightVert = max(0, arcTopY - yRightTop)
        self.totalLength = lenLeftVert + lenLeftArc + lenBottom + lenRightArc + lenRightVert
    }

    func sample(at distance: CGFloat) -> PerimeterSample {
        let d = min(max(0, distance), totalLength)
        let arcTopY = yBottom - radius

        if d <= lenLeftVert && lenLeftVert > 0 {
            return PerimeterSample(
                point: CGPoint(x: xLeft, y: yLeftTop + d),
                tangent: CGVector(dx: 0, dy: 1),
                outwardNormal: CGVector(dx: -1, dy: 0)
            )
        }

        let d2 = d - lenLeftVert
        if d2 <= lenLeftArc && lenLeftArc > 0 {
            let frac = d2 / lenLeftArc
            let theta = CGFloat.pi - frac * (.pi * 0.5)
            let cx = xLeft + radius
            let cy = arcTopY
            let nx = cos(theta)
            let ny = sin(theta)
            return PerimeterSample(
                point: CGPoint(x: cx + nx * radius, y: cy + ny * radius),
                tangent: CGVector(dx: sin(theta), dy: -cos(theta)),
                outwardNormal: CGVector(dx: nx, dy: ny)
            )
        }

        let d3 = d2 - lenLeftArc
        if d3 <= lenBottom {
            return PerimeterSample(
                point: CGPoint(x: xLeft + radius + d3, y: yBottom),
                tangent: CGVector(dx: 1, dy: 0),
                outwardNormal: CGVector(dx: 0, dy: 1)
            )
        }

        let d4 = d3 - lenBottom
        if d4 <= lenRightArc && lenRightArc > 0 {
            let frac = d4 / lenRightArc
            let theta = (.pi * 0.5) * (1.0 - frac)
            let cx = xRight - radius
            let cy = arcTopY
            let nx = cos(theta)
            let ny = sin(theta)
            return PerimeterSample(
                point: CGPoint(x: cx + nx * radius, y: cy + ny * radius),
                tangent: CGVector(dx: sin(theta), dy: -cos(theta)),
                outwardNormal: CGVector(dx: nx, dy: ny)
            )
        }

        let d5 = min(lenRightVert, max(0, d4 - lenRightArc))
        return PerimeterSample(
            point: CGPoint(x: xRight, y: arcTopY - d5),
            tangent: CGVector(dx: 0, dy: -1),
            outwardNormal: CGVector(dx: 1, dy: 0)
        )
    }
}

// MARK: - Shared Helpers

private func smoothStep(_ x: Double) -> Double {
    let c = min(max(x, 0.0), 1.0)
    return c * c * (3.0 - 2.0 * c)
}

/// Computes a smooth 2-lap back-and-forth patrol position (starts at left homeFrac, goes right -> left -> right -> left!).
private func sampleTwoLapPatrol(progress p: Double, homeFrac: CGFloat) -> (normX: CGFloat, facing: CGFloat, isTurnaroundHop: Bool, hopArc: CGFloat) {
    let rightEnd: CGFloat = 0.90
    if p < 0.22 {
        // Lap 1 outbound: left -> right
        let f = smoothStep(p / 0.22)
        return (homeFrac + CGFloat(f) * (rightEnd - homeFrac), 1, false, 0)
    } else if p < 0.29 {
        // Cheerful turnaround jump at right corner!
        let f = (p - 0.22) / 0.07
        return (rightEnd, 1, true, CGFloat(sin(f * .pi)))
    } else if p < 0.51 {
        // Lap 1 return: right -> left
        let f = smoothStep((p - 0.29) / 0.22)
        return (rightEnd - CGFloat(f) * (rightEnd - homeFrac), -1, false, 0)
    } else if p < 0.72 {
        // Lap 2 outbound: left -> right
        let f = smoothStep((p - 0.51) / 0.21)
        return (homeFrac + CGFloat(f) * (rightEnd - homeFrac), 1, false, 0)
    } else if p < 0.79 {
        // Lap 2 celebratory turnaround hop!
        let f = (p - 0.72) / 0.07
        return (rightEnd, -1, true, CGFloat(sin(f * .pi)))
    } else {
        // Lap 2 return straight back beneath left wing
        let f = smoothStep((p - 0.79) / 0.21)
        return (rightEnd - CGFloat(f) * (rightEnd - homeFrac), -1, false, 0)
    }
}

private func drawPortalSparklePuff(ctx: inout GraphicsContext, at pt: CGPoint, progress p: Double, color: Color, isReturnLanding: Bool = false) {
    let clamped = min(max(p, 0), 1)
    let alpha = sin(clamped * .pi) * 0.88
    guard alpha > 0.04 else { return }

    // Expanding/contracting soft home portal halo inside the left wing box so exit & return feel intentional
    let ringR: CGFloat = isReturnLanding
        ? (16.0 - CGFloat(clamped) * 7.0)   // converges softly onto the landing spot
        : (6.0 + CGFloat(clamped) * 11.0)   // blooms outward on departure
    ctx.stroke(
        Path(ellipseIn: CGRect(x: pt.x - ringR, y: pt.y - ringR * 0.78, width: ringR * 2, height: ringR * 1.56)),
        with: .color(color.opacity(alpha * 0.72)),
        lineWidth: 1.4
    )
    ctx.fill(
        Path(ellipseIn: CGRect(x: pt.x - ringR, y: pt.y - ringR * 0.78, width: ringR * 2, height: ringR * 1.56)),
        with: .radialGradient(
            Gradient(colors: [color.opacity(alpha * 0.24), .clear]),
            center: pt,
            startRadius: 1,
            endRadius: ringR
        )
    )

    for i in 0..<5 {
        let ang = Double(i) * (.pi * 2.0 / 5.0) + clamped * 1.5
        let dist = CGFloat(4.0 + clamped * 12.0)
        let sx = pt.x + CGFloat(cos(ang)) * dist
        let sy = pt.y + CGFloat(sin(ang)) * dist
        drawExcursionStar(ctx: &ctx, center: CGPoint(x: sx, y: sy), radius: 2.8 * CGFloat(1.0 - clamped * 0.4), color: color.opacity(alpha))
    }
}

private func drawBottomRimShimmer(ctx: inout GraphicsContext, sampler: IslandPerimeterSampler, cx: CGFloat, color: Color, halfSpan: CGFloat = 46) {
    let rimStart = max(sampler.xLeft + sampler.radius, cx - halfSpan)
    let rimEnd = min(sampler.xRight - sampler.radius, cx + halfSpan)
    guard rimEnd > rimStart else { return }
    var rim = Path()
    rim.move(to: CGPoint(x: rimStart, y: sampler.yBottom + 0.5))
    rim.addLine(to: CGPoint(x: rimEnd, y: sampler.yBottom + 0.5))
    ctx.stroke(
        rim,
        with: .linearGradient(
            Gradient(colors: [.clear, color.opacity(0.75), .clear]),
            startPoint: CGPoint(x: rimStart, y: sampler.yBottom),
            endPoint: CGPoint(x: rimEnd, y: sampler.yBottom)
        ),
        style: StrokeStyle(lineWidth: 2.3, lineCap: .round)
    )
}

private func drawHorizontalWakeRibbon(
    ctx: inout GraphicsContext,
    startX: CGFloat,
    y: CGFloat,
    facing: CGFloat,
    length: CGFloat,
    minX: CGFloat,
    maxX: CGFloat,
    primary: Color,
    secondary: Color
) {
    let endX = min(max(minX, startX - facing * length), maxX)
    guard abs(endX - startX) > 4 else { return }
    let steps = 16
    var upper: [CGPoint] = []
    var lower: [CGPoint] = []
    for i in 0...steps {
        let f = CGFloat(i) / CGFloat(steps)
        let x = startX + (endX - startX) * f
        let hw = 3.8 * pow(1.0 - f, 1.2)
        upper.append(CGPoint(x: x, y: y - hw))
        lower.append(CGPoint(x: x, y: y + hw))
    }
    var outer = Path()
    outer.move(to: upper[0])
    for pt in upper.dropFirst() { outer.addLine(to: pt) }
    for pt in lower.reversed() { outer.addLine(to: pt) }
    outer.closeSubpath()

    ctx.fill(
        outer,
        with: .linearGradient(
            Gradient(stops: [
                .init(color: primary.opacity(0.42), location: 0),
                .init(color: secondary.opacity(0.22), location: 0.55),
                .init(color: secondary.opacity(0.0), location: 1)
            ]),
            startPoint: CGPoint(x: startX, y: y),
            endPoint: CGPoint(x: endX, y: y)
        )
    )

    var core = Path()
    core.move(to: CGPoint(x: startX, y: y))
    core.addLine(to: CGPoint(x: endX, y: y))
    ctx.stroke(
        core,
        with: .linearGradient(
            Gradient(stops: [
                .init(color: Color.white.opacity(0.75), location: 0),
                .init(color: primary.opacity(0.80), location: 0.35),
                .init(color: primary.opacity(0.0), location: 1)
            ]),
            startPoint: CGPoint(x: startX, y: y),
            endPoint: CGPoint(x: endX, y: y)
        ),
        style: StrokeStyle(lineWidth: 1.6, lineCap: .round)
    )
}

private func drawExcursionStar(ctx: inout GraphicsContext, center: CGPoint, radius r: CGFloat, color: Color) {
    var star = Path()
    star.move(to: CGPoint(x: center.x, y: center.y - r))
    star.addQuadCurve(to: CGPoint(x: center.x + r, y: center.y), control: center)
    star.addQuadCurve(to: CGPoint(x: center.x, y: center.y + r), control: center)
    star.addQuadCurve(to: CGPoint(x: center.x - r, y: center.y), control: center)
    star.addQuadCurve(to: CGPoint(x: center.x, y: center.y - r), control: center)
    star.closeSubpath()
    ctx.fill(star, with: .color(color))
}

private func drawExcursionHeart(ctx: inout GraphicsContext, center: CGPoint, size s: CGFloat, color: Color) {
    let x = center.x
    let y = center.y
    var h = Path()
    h.move(to: CGPoint(x: x, y: y + s * 0.45))
    h.addCurve(
        to: CGPoint(x: x - s * 0.55, y: y - s * 0.15),
        control1: CGPoint(x: x - s * 0.48, y: y + s * 0.20),
        control2: CGPoint(x: x - s * 0.62, y: y - s * 0.02)
    )
    h.addArc(center: CGPoint(x: x - s * 0.27, y: y - s * 0.18), radius: s * 0.28, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
    h.addArc(center: CGPoint(x: x + s * 0.27, y: y - s * 0.18), radius: s * 0.28, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
    h.addCurve(
        to: CGPoint(x: x, y: y + s * 0.45),
        control1: CGPoint(x: x + s * 0.62, y: y - s * 0.02),
        control2: CGPoint(x: x + s * 0.48, y: y + s * 0.20)
    )
    h.closeSubpath()
    ctx.fill(h, with: .color(color))
}

// MARK: - 1. 多多 (Duoduo): Hop Out -> Run / Jump / Cute / Lick / Lap 2 -> Hop Back In

private enum DuoduoExcursionBehavior {
    case hopPortal(progress: Double, isExit: Bool)
    case run(facing: CGFloat, showButterfly: Bool, butterflyX: CGFloat, butterflyLift: CGFloat)
    case jump(progress: Double, facing: CGFloat, showButterfly: Bool, butterflyX: CGFloat, butterflyLift: CGFloat)
    case cute(progress: Double)
    case lick(progress: Double, facing: CGFloat)
}

private func drawDuoduoExcursion(
    ctx: inout GraphicsContext,
    sampler: IslandPerimeterSampler,
    leftHome: CGPoint,
    phase: IslandExcursionPhase,
    t: Double,
    isExpanded: Bool,
    poke: Double
) {
    let xMin = sampler.xLeft + max(10, sampler.radius * 0.65)
    let xMax = sampler.xRight - max(10, sampler.radius * 0.65)
    let span = max(40, xMax - xMin)
    let catSize: CGFloat = isExpanded ? 35 : 31
    let groundY = sampler.yBottom + (isExpanded ? 32.0 : 29.5)
    let restCenterY = groundY - catSize * 0.48
    let homeFrac = min(max((leftHome.x - xMin) / span, 0.06), 0.22)
    let startPt = CGPoint(x: xMin + homeFrac * span, y: restCenterY)

    var center = startPt
    var behavior: DuoduoExcursionBehavior
    var spriteSize = catSize
    var liftY: CGFloat = 0

    switch phase {
    case .atHome:
        return
    case .exiting(let p):
        let e = CGFloat(smoothStep(p))
        let arc = CGFloat(sin(p * .pi)) * 9.0
        center = CGPoint(
            x: leftHome.x + (startPt.x - leftHome.x) * e,
            y: leftHome.y + (startPt.y - leftHome.y) * e - arc
        )
        spriteSize = (isExpanded ? 30 : 27) + (catSize - (isExpanded ? 30 : 27)) * e
        behavior = .hopPortal(progress: p, isExit: true)
        drawPortalSparklePuff(ctx: &ctx, at: leftHome, progress: p, color: Color(red: 1.0, green: 0.64, blue: 0.78))

    case .returning(let p):
        let e = CGFloat(smoothStep(p))
        let arc = CGFloat(sin(p * .pi)) * 10.0
        center = CGPoint(
            x: startPt.x + (leftHome.x - startPt.x) * e,
            y: startPt.y + (leftHome.y - startPt.y) * e - arc
        )
        spriteSize = catSize - (catSize - (isExpanded ? 30 : 27)) * e
        behavior = .hopPortal(progress: p, isExit: false)
        drawPortalSparklePuff(ctx: &ctx, at: leftHome, progress: p, color: Color(red: 1.0, green: 0.78, blue: 0.46), isReturnLanding: true)

    case .roaming(let p, _):
        // 15.3s full playful excursion: Run -> Jump -> Act Cute -> Run Back -> Lick Paw -> Lap 2 Sprint & Jump -> Back!
        let rightStop: CGFloat = 0.84
        if p < 0.18 {
            let f = smoothStep(p / 0.18)
            let x = homeFrac + CGFloat(f) * (0.74 - homeFrac)
            center = CGPoint(x: xMin + x * span, y: restCenterY)
            behavior = .run(facing: 1, showButterfly: true, butterflyX: xMin + min(0.95, x + 0.11) * span, butterflyLift: 7 + CGFloat(sin(t * 8.2)) * 3.5)
        } else if p < 0.29 {
            let jp = (p - 0.18) / 0.11
            let x = 0.74 + CGFloat(smoothStep(jp)) * (rightStop - 0.74)
            center = CGPoint(x: xMin + x * span, y: restCenterY)
            behavior = .jump(progress: jp, facing: 1, showButterfly: jp < 0.52, butterflyX: xMin + (x + 0.03) * span, butterflyLift: 13 + CGFloat(jp) * 5)
        } else if p < 0.47 {
            let cp = (p - 0.29) / 0.18
            center = CGPoint(x: xMin + rightStop * span, y: restCenterY)
            behavior = .cute(progress: cp)
        } else if p < 0.66 {
            let f = smoothStep((p - 0.47) / 0.19)
            let x = rightStop - CGFloat(f) * (rightStop - homeFrac)
            center = CGPoint(x: xMin + x * span, y: restCenterY)
            behavior = .run(facing: -1, showButterfly: true, butterflyX: xMin + max(0.04, x - 0.11) * span, butterflyLift: 7 + CGFloat(sin(t * 8.2)) * 3.5)
        } else if p < 0.82 {
            let lp = (p - 0.66) / 0.16
            center = CGPoint(x: xMin + homeFrac * span, y: restCenterY)
            behavior = .lick(progress: lp, facing: 1)
        } else if p < 0.91 {
            // Quick playful Lap 2 mini-hop toward center-left
            let jp = (p - 0.82) / 0.09
            let x = homeFrac + CGFloat(sin(jp * .pi)) * 0.22
            center = CGPoint(x: xMin + x * span, y: restCenterY)
            behavior = .jump(progress: jp, facing: jp < 0.5 ? 1 : -1, showButterfly: false, butterflyX: xMin + x * span, butterflyLift: 0)
        } else {
            let f = smoothStep((p - 0.91) / 0.09)
            let x = (homeFrac + 0.04) - CGFloat(f) * 0.04
            center = CGPoint(x: xMin + x * span, y: restCenterY)
            behavior = .run(facing: -1, showButterfly: false, butterflyX: center.x, butterflyLift: 0)
        }
    }

    var sprite: NSImage?
    var scaleX: CGFloat = 1.0
    var scaleY: CGFloat = 1.0
    var tiltRad: Double = 0
    var flipX: CGFloat = 1.0

    let pokeJump = CGFloat(sin(poke * .pi)) * 10.0
    if poke > 0.12 {
        sprite = CompanionSpriteStore.duoduoActions[.jump] ?? CompanionSpriteStore.duoduoSprites[.done]
        liftY = pokeJump
        scaleX = 1.0 + CGFloat(sin(poke * .pi)) * 0.08
        scaleY = 1.0 + CGFloat(sin(poke * .pi)) * 0.10
    } else {
        switch behavior {
        case .hopPortal(let p, let isExit):
            sprite = CompanionSpriteStore.duoduoActions[.jump] ?? CompanionSpriteStore.duoduoSprites[.done]
            flipX = isExit ? 1 : -1
            let s = CGFloat(sin(p * .pi))
            scaleX = 1.0 - s * 0.06
            scaleY = 1.0 + s * 0.10
            tiltRad = (isExit ? 1.0 : -1.0) * Double(cos(p * .pi)) * 0.18

        case .run(let facing, _, _, _):
            let stridePhase = t * 6.8
            let beat = stridePhase.truncatingRemainder(dividingBy: 1.0)
            if beat < 0.64 {
                sprite = CompanionSpriteStore.duoduoActions[.run] ?? CompanionSpriteStore.duoduoSprites[.working]
                flipX = facing
            } else {
                sprite = CompanionSpriteStore.duoduoSprites[.working] ?? CompanionSpriteStore.duoduoActions[.run]
                flipX = -facing
            }
            let hop = CGFloat(abs(sin(stridePhase * .pi)))
            liftY = hop * 4.2
            scaleX = 1.0 + (1.0 - hop) * 0.07 - hop * 0.04
            scaleY = 1.0 - (1.0 - hop) * 0.06 + hop * 0.07
            tiltRad = Double(facing) * (0.04 + Double(sin(stridePhase * .pi * 2)) * 0.06)

        case .jump(let jp, let facing, _, _, _):
            if jp < 0.18 {
                let c = CGFloat(sin((jp / 0.18) * .pi * 0.5))
                sprite = CompanionSpriteStore.duoduoSprites[.working] ?? CompanionSpriteStore.duoduoActions[.jump]
                flipX = -facing
                scaleX = 1.0 + c * 0.15
                scaleY = 1.0 - c * 0.18
                liftY = -c * 1.4
            } else if jp < 0.78 {
                let a = (jp - 0.18) / 0.60
                let arc = CGFloat(sin(a * .pi))
                sprite = CompanionSpriteStore.duoduoActions[.jump] ?? CompanionSpriteStore.duoduoSprites[.done]
                flipX = facing
                liftY = arc * (isExpanded ? 11.5 : 8.5)
                scaleX = 1.0 - arc * 0.05
                scaleY = 1.0 + arc * 0.09
                tiltRad = Double(facing) * Double(cos(a * .pi)) * 0.14
            } else {
                let lp = (jp - 0.78) / 0.22
                let b = CGFloat(sin(lp * .pi))
                sprite = CompanionSpriteStore.duoduoActions[.cute] ?? CompanionSpriteStore.duoduoSprites[.done]
                flipX = 1
                scaleX = 1.0 + b * 0.14
                scaleY = 1.0 - b * 0.14
            }

        case .cute:
            sprite = CompanionSpriteStore.duoduoActions[.cute] ?? CompanionSpriteStore.duoduoSprites[.done]
            flipX = 1
            let knead = CGFloat(abs(sin(t * 5.6)))
            liftY = knead * 1.6
            scaleX = 1.0 + (1.0 - knead) * 0.04
            scaleY = 1.0 + knead * 0.045
            tiltRad = sin(t * 3.8) * 0.16

        case .lick(_, let facing):
            sprite = CompanionSpriteStore.duoduoActions[.lick] ?? CompanionSpriteStore.duoduoSprites[.idle]
            flipX = facing
            let dip = CGFloat(max(0, sin(t * 7.6)))
            scaleX = 1.0 + dip * 0.055
            scaleY = 1.0 - dip * 0.055
            tiltRad = Double(facing) * Double(dip) * 0.11
        }
    }

    drawBottomRimShimmer(ctx: &ctx, sampler: sampler, cx: center.x, color: Color(red: 1.0, green: 0.76, blue: 0.56))

    // Soft shadow on catwalk when roaming
    if case .roaming = phase {
        let shadowScale = max(0.45, 1.0 - liftY / 20.0)
        ctx.fill(
            Path(ellipseIn: CGRect(x: center.x - spriteSize * 0.30 * shadowScale, y: groundY - 1.8 * shadowScale, width: spriteSize * 0.60 * shadowScale, height: 3.6 * shadowScale)),
            with: .color(Color.black.opacity(0.24 * Double(shadowScale)))
        )
    }

    // Trailing pink paw prints + fluttering butterfly during run
    if case .run(let facing, let showB, let bx, let bLift) = behavior {
        for idx in 1...4 {
            let px = center.x - facing * CGFloat(idx) * 14.0
            guard px >= xMin - 4 && px <= xMax + 4 else { continue }
            let py = groundY - 2.0 + (idx % 2 == 0 ? 1.2 : -1.2)
            let fade = Double(1.0 - CGFloat(idx) / 5.2) * 0.85
            let pawCol = Color(red: 1.0, green: 0.62, blue: 0.74).opacity(fade)
            ctx.fill(Path(ellipseIn: CGRect(x: px - 2.2, y: py - 1.2, width: 4.4, height: 3.2)), with: .color(pawCol))
            for toe in [(-2.0, -2.5), (0.0, -3.2), (2.0, -2.5)] {
                ctx.fill(Path(ellipseIn: CGRect(x: px + CGFloat(toe.0) - 0.9, y: py + CGFloat(toe.1) - 0.9, width: 1.8, height: 1.8)), with: .color(pawCol))
            }
        }
        if showB {
            drawDuoduoButterfly(ctx: &ctx, x: bx, y: groundY - 12 - bLift, t: t)
        }
    } else if case .jump(_, _, let showB, let bx, let bLift) = behavior, showB {
        drawDuoduoButterfly(ctx: &ctx, x: bx, y: groundY - 12 - bLift, t: t)
    }

    // Render Duoduo sprite
    let drawY = center.y - liftY
    if let img = sprite {
        let resolved = ctx.resolve(Image(nsImage: img))
        ctx.drawLayer { layer in
            layer.translateBy(x: center.x, y: drawY)
            layer.rotate(by: .radians(tiltRad))
            layer.scaleBy(x: flipX * scaleX, y: scaleY)
            layer.draw(resolved, in: CGRect(x: -spriteSize * 0.5, y: -spriteSize * 0.5, width: spriteSize, height: spriteSize))
        }
    }

    // Foreground action VFX (jump stars / cute hearts / lick sparkles)
    switch behavior {
    case .jump(let jp, let facing, _, _, _) where jp >= 0.42 && jp <= 0.85:
        let bp = CGFloat((jp - 0.42) / 0.43)
        let burst = CGPoint(x: center.x + facing * 8, y: drawY - spriteSize * 0.36)
        for i in 0..<5 {
            let ang = Double(i) * (.pi * 2.0 / 5.0) + 0.3
            let d = 4.0 + bp * 11.0
            let col = i % 2 == 0 ? Color(red: 1.0, green: 0.82, blue: 0.34) : Color(red: 1.0, green: 0.56, blue: 0.76)
            drawExcursionStar(ctx: &ctx, center: CGPoint(x: burst.x + CGFloat(cos(ang)) * d, y: burst.y + CGFloat(sin(ang)) * d), radius: (1.0 - bp * 0.45) * 3.0, color: col.opacity(Double(1.0 - bp)))
        }
    case .cute:
        for i in 0..<3 {
            let ph = (t * 1.15 + Double(i) * 0.34).truncatingRemainder(dividingBy: 1.0)
            let hx = center.x + CGFloat(i - 1) * 11.0 + CGFloat(sin(ph * .pi * 2 + Double(i))) * 2.2
            let hy = drawY - spriteSize * 0.32 - CGFloat(ph) * 10.0
            let alpha = sin(ph * .pi) * 0.95
            if i == 1 {
                drawExcursionStar(ctx: &ctx, center: CGPoint(x: hx, y: hy), radius: 2.9, color: Color(red: 1.0, green: 0.86, blue: 0.42).opacity(alpha))
            } else {
                drawExcursionHeart(ctx: &ctx, center: CGPoint(x: hx, y: hy), size: 5.5, color: Color(red: 1.0, green: 0.44, blue: 0.66).opacity(alpha))
            }
        }
    case .lick(_, let facing):
        for i in 0..<3 {
            let ph = (t * 1.4 + Double(i) * 0.33).truncatingRemainder(dividingBy: 1.0)
            let sx = center.x + facing * (7 + CGFloat(i) * 3.5) + CGFloat(sin(ph * .pi * 2)) * 2.5
            let sy = drawY - 2 - CGFloat(ph) * 11
            let col = i == 1 ? Color(red: 1.0, green: 0.64, blue: 0.78) : Color(red: 1.0, green: 0.92, blue: 0.58)
            drawExcursionStar(ctx: &ctx, center: CGPoint(x: sx, y: sy), radius: 2.6, color: col.opacity(sin(ph * .pi) * 0.95))
        }
    default:
        break
    }
}

private func drawDuoduoButterfly(ctx: inout GraphicsContext, x: CGFloat, y: CGFloat, t: Double) {
    let wingW = CGFloat(2.2 + abs(sin(t * 16.0)) * 3.0)
    let bGold = Color(red: 1.0, green: 0.78, blue: 0.42)
    let bPink = Color(red: 1.0, green: 0.58, blue: 0.78)
    ctx.fill(
        Path(ellipseIn: CGRect(x: x - 7, y: y - 6, width: 14, height: 12)),
        with: .radialGradient(Gradient(colors: [bGold.opacity(0.45), .clear]), center: CGPoint(x: x, y: y), startRadius: 1, endRadius: 7)
    )
    ctx.fill(Path(ellipseIn: CGRect(x: x - wingW, y: y - 3.0, width: wingW, height: 4.2)), with: .color(bPink.opacity(0.95)))
    ctx.fill(Path(ellipseIn: CGRect(x: x, y: y - 3.0, width: wingW, height: 4.2)), with: .color(bGold.opacity(0.95)))
    ctx.fill(Path(ellipseIn: CGRect(x: x - 0.8, y: y - 2.5, width: 1.6, height: 5.0)), with: .color(.white))
}

// MARK: - 2. 像素萌宠 (Retro Pixel Shiba): Hop Out -> 2 Crisp 8-Bit Gallop Laps -> Hop Back In

private func drawPixelShibaExcursion(
    ctx: inout GraphicsContext,
    sampler: IslandPerimeterSampler,
    leftHome: CGPoint,
    phase: IslandExcursionPhase,
    t: Double,
    isExpanded: Bool,
    poke: Double
) {
    let xMin = sampler.xLeft + max(10, sampler.radius * 0.65)
    let xMax = sampler.xRight - max(10, sampler.radius * 0.65)
    let span = max(40, xMax - xMin)
    let shibaSize: CGFloat = isExpanded ? 26 : 23
    let groundY = sampler.yBottom + (isExpanded ? 26.0 : 24.0)
    let restY = groundY - shibaSize * 0.50
    let homeFrac = min(max((leftHome.x - xMin) / span, 0.06), 0.22)
    let startPt = CGPoint(x: xMin + homeFrac * span, y: restY)

    var center = startPt
    var facing: CGFloat = 1
    var liftY: CGFloat = CGFloat(sin(poke * .pi)) * 8.0
    var isRoaming = false

    switch phase {
    case .atHome:
        return
    case .exiting(let p):
        let e = CGFloat(smoothStep(p))
        center = CGPoint(x: leftHome.x + (startPt.x - leftHome.x) * e, y: leftHome.y + (startPt.y - leftHome.y) * e - CGFloat(sin(p * .pi)) * 9)
        facing = 1
        drawPortalSparklePuff(ctx: &ctx, at: leftHome, progress: p, color: Color(red: 1.0, green: 0.72, blue: 0.28))
    case .returning(let p):
        let e = CGFloat(smoothStep(p))
        center = CGPoint(x: startPt.x + (leftHome.x - startPt.x) * e, y: startPt.y + (leftHome.y - startPt.y) * e - CGFloat(sin(p * .pi)) * 9)
        facing = -1
        drawPortalSparklePuff(ctx: &ctx, at: leftHome, progress: p, color: Color(red: 1.0, green: 0.80, blue: 0.34), isReturnLanding: true)
    case .roaming(let p, _):
        isRoaming = true
        let patrol = sampleTwoLapPatrol(progress: p, homeFrac: homeFrac)
        center = CGPoint(x: xMin + patrol.normX * span, y: restY)
        facing = patrol.facing
        let runBounce = CGFloat(abs(sin(t * 10.5))) * 3.4
        liftY += patrol.isTurnaroundHop ? patrol.hopArc * 8.5 : runBounce
    }

    drawBottomRimShimmer(ctx: &ctx, sampler: sampler, cx: center.x, color: Color(red: 1.0, green: 0.72, blue: 0.26))

    if isRoaming {
        // Pixelated 8-bit gold-orange spark trail!
        for i in 1...5 {
            let px = center.x - facing * CGFloat(i) * 12.0
            guard px >= xMin - 2 && px <= xMax + 2 else { continue }
            let py = groundY - 5.0 + CGFloat(sin(t * 9.0 - Double(i))) * 2.5
            let sz: CGFloat = i % 2 == 0 ? 3.0 : 2.2
            let col = i % 2 == 0 ? Color(red: 1.0, green: 0.84, blue: 0.28) : Color(red: 1.0, green: 0.56, blue: 0.24)
            ctx.fill(Path(CGRect(x: px - sz * 0.5, y: py - sz * 0.5, width: sz, height: sz)), with: .color(col.opacity(Double(1.0 - CGFloat(i) / 6.0) * 0.9)))
        }
        let sScale = max(0.5, 1.0 - liftY / 18.0)
        ctx.fill(
            Path(ellipseIn: CGRect(x: center.x - 8 * sScale, y: groundY - 1.5, width: 16 * sScale, height: 3.0)),
            with: .color(Color.black.opacity(0.24 * Double(sScale)))
        )
    }

    // Crisp 10x10 procedural pixel-art Shiba Inu
    let u = shibaSize / 10.0
    let stepAlt = Int(floor(t * 9.5)) % 2 == 0
    let fur = Color(red: 0.96, green: 0.62, blue: 0.24)
    let furDark = Color(red: 0.78, green: 0.42, blue: 0.14)
    let cream = Color(red: 1.0, green: 0.94, blue: 0.84)
    let scarf = Color(red: 0.96, green: 0.30, blue: 0.34)
    let ink = Color(red: 0.12, green: 0.09, blue: 0.08)

    ctx.drawLayer { layer in
        layer.translateBy(x: center.x, y: center.y - liftY)
        layer.scaleBy(x: facing, y: 1)

        // Subtle crisp dark outline backdrop for light wallpaper legibility
        func px(_ gx: Int, _ gy: Int, _ gw: Int = 1, _ gh: Int = 1, _ c: Color) {
            let rect = CGRect(x: (CGFloat(gx) - 5.0) * u, y: (CGFloat(gy) - 5.0) * u, width: CGFloat(gw) * u, height: CGFloat(gh) * u)
            layer.fill(Path(rect), with: .color(c))
        }

        // White sticker glow behind pixel dog
        layer.fill(
            Path(roundedRect: CGRect(x: -5.2 * u, y: -4.4 * u, width: 10.4 * u, height: 9.2 * u), cornerRadius: 3),
            with: .color(Color.white.opacity(0.24))
        )

        // Wagging curled tail (rear = left side since facing +x)
        px(0, stepAlt ? 3 : 2, 2, 2, furDark)
        px(1, 4, 1, 2, fur)
        // Ears
        px(3, 0, 2, 2, furDark)
        px(7, 0, 2, 2, furDark)
        // Head & body
        px(2, 2, 7, 4, fur)
        px(2, 5, 6, 3, fur)
        // Cream face mask & eyebrows
        px(4, 3, 1, 1, cream)
        px(7, 3, 1, 1, cream)
        px(4, 5, 4, 2, cream)
        px(3, 6, 4, 2, cream)
        // Eyes & nose (looking forward to +x)
        px(5, 4, 1, 1, ink)
        px(8, 4, 1, 1, ink)
        px(7, 5, 1, 1, ink)
        // Red bandana collar
        px(2, 6, 6, 1, scarf)
        px(5, 6, 2, 1, Color(red: 1.0, green: 0.86, blue: 0.34))
        // Animated trotting pixel legs
        if stepAlt {
            px(2, 8, 2, 2, cream)
            px(7, 8, 2, 2, cream)
        } else {
            px(3, 8, 2, 2, cream)
            px(6, 8, 2, 2, cream)
        }
    }
}

// MARK: - 3. 老乡爱心小鸡 (Laoxiang Heart Chick): Hop Out -> 2 Red-Gold Heart Laps -> Hop Back In

private func drawLaoxiangChickExcursion(
    ctx: inout GraphicsContext,
    sampler: IslandPerimeterSampler,
    leftHome: CGPoint,
    phase: IslandExcursionPhase,
    t: Double,
    isExpanded: Bool,
    poke: Double
) {
    let xMin = sampler.xLeft + max(10, sampler.radius * 0.65)
    let xMax = sampler.xRight - max(10, sampler.radius * 0.65)
    let span = max(40, xMax - xMin)
    let chickSize: CGFloat = isExpanded ? 34 : 30
    let groundY = sampler.yBottom + (isExpanded ? 31.5 : 29.0)
    let restY = groundY - chickSize * 0.48
    let homeFrac = min(max((leftHome.x - xMin) / span, 0.06), 0.22)
    let startPt = CGPoint(x: xMin + homeFrac * span, y: restY)

    var center = startPt
    var facing: CGFloat = 1
    var liftY: CGFloat = CGFloat(sin(poke * .pi)) * 9.0
    var useDonePose = poke > 0.12
    var isRoaming = false

    switch phase {
    case .atHome:
        return
    case .exiting(let p):
        let e = CGFloat(smoothStep(p))
        center = CGPoint(x: leftHome.x + (startPt.x - leftHome.x) * e, y: leftHome.y + (startPt.y - leftHome.y) * e - CGFloat(sin(p * .pi)) * 9.5)
        useDonePose = true
        drawPortalSparklePuff(ctx: &ctx, at: leftHome, progress: p, color: Color(red: 1.0, green: 0.40, blue: 0.36))
    case .returning(let p):
        let e = CGFloat(smoothStep(p))
        center = CGPoint(x: startPt.x + (leftHome.x - startPt.x) * e, y: startPt.y + (leftHome.y - startPt.y) * e - CGFloat(sin(p * .pi)) * 9.5)
        facing = -1
        useDonePose = true
        drawPortalSparklePuff(ctx: &ctx, at: leftHome, progress: p, color: Color(red: 1.0, green: 0.80, blue: 0.30), isReturnLanding: true)
    case .roaming(let p, _):
        isRoaming = true
        let patrol = sampleTwoLapPatrol(progress: p, homeFrac: homeFrac)
        center = CGPoint(x: xMin + patrol.normX * span, y: restY)
        facing = patrol.facing
        if patrol.isTurnaroundHop {
            useDonePose = true
            liftY += patrol.hopArc * 9.5
        } else {
            liftY += CGFloat(abs(sin(t * 9.2))) * 4.2
        }
    }

    drawBottomRimShimmer(ctx: &ctx, sampler: sampler, cx: center.x, color: Color(red: 1.0, green: 0.42, blue: 0.34))

    if isRoaming {
        drawHorizontalWakeRibbon(
            ctx: &ctx,
            startX: center.x - facing * 10,
            y: groundY - 8,
            facing: facing,
            length: 76,
            minX: xMin,
            maxX: xMax,
            primary: Color(red: 1.0, green: 0.38, blue: 0.36),
            secondary: Color(red: 1.0, green: 0.78, blue: 0.26)
        )
        // Trailing mini red hearts & warm golden stars
        for i in 0..<4 {
            let ph = (t * 1.3 + Double(i) * 0.25).truncatingRemainder(dividingBy: 1.0)
            let hx = center.x - facing * (12 + CGFloat(ph) * 62)
            guard hx >= xMin && hx <= xMax else { continue }
            let hy = groundY - 9 - CGFloat(sin(ph * .pi)) * 7 + CGFloat(i % 2 == 0 ? -2 : 2)
            let alpha = sin(ph * .pi) * 0.92
            if i % 2 == 0 {
                drawExcursionHeart(ctx: &ctx, center: CGPoint(x: hx, y: hy), size: 5.2, color: Color(red: 1.0, green: 0.28, blue: 0.30).opacity(alpha))
            } else {
                drawExcursionStar(ctx: &ctx, center: CGPoint(x: hx, y: hy), radius: 2.7, color: Color(red: 1.0, green: 0.84, blue: 0.30).opacity(alpha))
            }
        }
        let sScale = max(0.45, 1.0 - liftY / 20.0)
        ctx.fill(
            Path(ellipseIn: CGRect(x: center.x - 9 * sScale, y: groundY - 1.8, width: 18 * sScale, height: 3.4)),
            with: .color(Color.black.opacity(0.24 * Double(sScale)))
        )
    }

    let sprite = useDonePose
        ? (CompanionSpriteStore.laoxiangChickSprites[.done] ?? CompanionSpriteStore.laoxiangChickSprites[.working])
        : (CompanionSpriteStore.laoxiangChickSprites[.working] ?? CompanionSpriteStore.laoxiangChickSprites[.done])

    if let img = sprite {
        let resolved = ctx.resolve(Image(nsImage: img))
        let tilt = Double(facing) * (0.05 + Double(sin(t * 9.2)) * 0.08)
        ctx.drawLayer { layer in
            layer.translateBy(x: center.x, y: center.y - liftY)
            layer.rotate(by: .radians(tilt))
            layer.scaleBy(x: facing, y: 1)
            layer.draw(resolved, in: CGRect(x: -chickSize * 0.5, y: -chickSize * 0.5, width: chickSize, height: chickSize))
        }
    }
}

// MARK: - 4. Claude 暖光少女: Hop Out -> 2 Warm Terracotta Cyber-Stream Laps -> Hop Back In

private func drawClaudeExcursion(
    ctx: inout GraphicsContext,
    sampler: IslandPerimeterSampler,
    leftHome: CGPoint,
    phase: IslandExcursionPhase,
    t: Double,
    isExpanded: Bool,
    poke: Double
) {
    let xMin = sampler.xLeft + max(10, sampler.radius * 0.65)
    let xMax = sampler.xRight - max(10, sampler.radius * 0.65)
    let span = max(40, xMax - xMin)
    let girlSize: CGFloat = isExpanded ? 34 : 30
    let groundY = sampler.yBottom + (isExpanded ? 31.5 : 29.0)
    let restY = groundY - girlSize * 0.48
    let homeFrac = min(max((leftHome.x - xMin) / span, 0.06), 0.22)
    let startPt = CGPoint(x: xMin + homeFrac * span, y: restY)

    var center = startPt
    var facing: CGFloat = 1
    var liftY: CGFloat = CGFloat(sin(poke * .pi)) * 9.0
    var useDonePose = poke > 0.12
    var isRoaming = false

    switch phase {
    case .atHome:
        return
    case .exiting(let p):
        let e = CGFloat(smoothStep(p))
        center = CGPoint(x: leftHome.x + (startPt.x - leftHome.x) * e, y: leftHome.y + (startPt.y - leftHome.y) * e - CGFloat(sin(p * .pi)) * 9.0)
        useDonePose = true
        drawPortalSparklePuff(ctx: &ctx, at: leftHome, progress: p, color: Color(red: 0.98, green: 0.62, blue: 0.34))
    case .returning(let p):
        let e = CGFloat(smoothStep(p))
        center = CGPoint(x: startPt.x + (leftHome.x - startPt.x) * e, y: startPt.y + (leftHome.y - startPt.y) * e - CGFloat(sin(p * .pi)) * 9.0)
        facing = -1
        useDonePose = true
        drawPortalSparklePuff(ctx: &ctx, at: leftHome, progress: p, color: Color(red: 1.0, green: 0.78, blue: 0.44), isReturnLanding: true)
    case .roaming(let p, _):
        isRoaming = true
        let patrol = sampleTwoLapPatrol(progress: p, homeFrac: homeFrac)
        center = CGPoint(x: xMin + patrol.normX * span, y: restY)
        facing = patrol.facing
        if patrol.isTurnaroundHop {
            useDonePose = true
            liftY += patrol.hopArc * 9.0
        } else {
            liftY += CGFloat(abs(sin(t * 8.4))) * 3.8
        }
    }

    drawBottomRimShimmer(ctx: &ctx, sampler: sampler, cx: center.x, color: Color(red: 0.98, green: 0.64, blue: 0.34))

    if isRoaming {
        drawHorizontalWakeRibbon(
            ctx: &ctx,
            startX: center.x - facing * 10,
            y: groundY - 8,
            facing: facing,
            length: 84,
            minX: xMin,
            maxX: xMax,
            primary: Color(red: 1.0, green: 0.70, blue: 0.38),
            secondary: Color(red: 0.88, green: 0.44, blue: 0.24)
        )
        // Trailing warm amber starburst sparkles
        for i in 0..<4 {
            let ph = (t * 1.4 + Double(i) * 0.25).truncatingRemainder(dividingBy: 1.0)
            let sx = center.x - facing * (12 + CGFloat(ph) * 68)
            guard sx >= xMin && sx <= xMax else { continue }
            let sy = groundY - 9 + CGFloat(sin(ph * .pi * 2 + Double(i))) * 4.5
            let col = i % 2 == 0 ? Color(red: 1.0, green: 0.82, blue: 0.48) : Color(red: 0.96, green: 0.56, blue: 0.30)
            drawExcursionStar(ctx: &ctx, center: CGPoint(x: sx, y: sy), radius: 2.9, color: col.opacity(sin(ph * .pi) * 0.94))
        }
        let sScale = max(0.45, 1.0 - liftY / 20.0)
        ctx.fill(
            Path(ellipseIn: CGRect(x: center.x - 9 * sScale, y: groundY - 1.8, width: 18 * sScale, height: 3.4)),
            with: .color(Color.black.opacity(0.24 * Double(sScale)))
        )
    }

    let sprite = useDonePose
        ? (CompanionSpriteStore.claudeSprites[.done] ?? CompanionSpriteStore.claudeSprites[.working])
        : (CompanionSpriteStore.claudeSprites[.working] ?? CompanionSpriteStore.claudeSprites[.done])

    if let img = sprite {
        let resolved = ctx.resolve(Image(nsImage: img))
        let tilt = Double(facing) * (0.05 + Double(sin(t * 8.4)) * 0.07)
        ctx.drawLayer { layer in
            layer.translateBy(x: center.x, y: center.y - liftY)
            layer.rotate(by: .radians(tilt))
            layer.scaleBy(x: facing, y: 1)
            layer.draw(resolved, in: CGRect(x: -girlSize * 0.5, y: -girlSize * 0.5, width: girlSize, height: girlSize))
        }
    }
}

// MARK: - 5. DeepSeek 大肥鱼: Cyber Girl Stays in Left Wing + Chubby Blue Whale Swims Out for 2 Laps & Dives Back In!

private func drawWhaleExcursion(
    ctx: inout GraphicsContext,
    sampler: IslandPerimeterSampler,
    leftHome: CGPoint,
    phase: IslandExcursionPhase,
    t: Double,
    isExpanded: Bool,
    poke: Double
) {
    let total = sampler.totalLength
    let baseHug: CGFloat = isExpanded ? 7.2 : 6.2
    let waveFreq = 4.8
    let waveAmp: CGFloat = 2.2
    let tailFreq = 10.8
    let trailLen = min(122, total * 0.36)
    let primaryGlow = Color(red: 0.24, green: 0.86, blue: 1.0)
    let secondaryGlow = Color(red: 0.25, green: 0.46, blue: 1.0)
    let sparkleColor = Color(red: 0.66, green: 0.96, blue: 1.0)
    let whaleLen: CGFloat = isExpanded ? 30 : 26
    let whaleHeight: CGFloat = isExpanded ? 18.5 : 16.0

    let startDist = min(total * 0.12, sampler.lenLeftVert + sampler.lenLeftArc + 28)
    let startSample = sampler.sample(at: startDist)
    let startPt = startSample.offset(outward: baseHug)

    switch phase {
    case .atHome:
        return

    case .exiting(let p):
        let e = CGFloat(smoothStep(p))
        let pt = CGPoint(
            x: leftHome.x + (startPt.x - leftHome.x) * e,
            y: leftHome.y + (startPt.y - leftHome.y) * e + CGFloat(sin(p * .pi)) * 4.0
        )
        let s = 0.45 + 0.55 * e
        drawPortalSparklePuff(ctx: &ctx, at: leftHome, progress: p, color: primaryGlow)
        drawChubbyDeepSeekWhale(
            ctx: &ctx,
            center: pt,
            angle: 0.28 * Double(1.0 - e),
            dir: 1,
            length: whaleLen * s,
            height: whaleHeight * s,
            t: t,
            tailFreq: tailFreq,
            glowColor: primaryGlow,
            poke: poke
        )

    case .returning(let p):
        let e = CGFloat(smoothStep(p))
        let pt = CGPoint(
            x: startPt.x + (leftHome.x - startPt.x) * e,
            y: startPt.y + (leftHome.y - startPt.y) * e - CGFloat(sin(p * .pi)) * 5.0
        )
        let s = 1.0 - 0.55 * e
        drawPortalSparklePuff(ctx: &ctx, at: leftHome, progress: p, color: primaryGlow, isReturnLanding: true)
        drawChubbyDeepSeekWhale(
            ctx: &ctx,
            center: pt,
            angle: -0.28 * Double(e),
            dir: -1,
            length: whaleLen * s,
            height: whaleHeight * s,
            t: t,
            tailFreq: tailFreq,
            glowColor: primaryGlow,
            poke: poke
        )

    case .roaming(let p, _):
        // Smooth 2-lap swim: 0..0.25 (left->right), 0.25..0.50 (right->left), 0.50..0.75 (left->right), 0.75..1.00 (right->left)!
        let lapAngle = p * 4.0 * .pi
        let norm = 0.5 - 0.5 * cos(lapAngle)
        let minFrac = startDist / total
        let maxFrac: CGFloat = 0.96
        let u = minFrac + CGFloat(norm) * (maxFrac - minFrac)
        let dist = u * total
        let dir: CGFloat = sin(lapAngle) >= 0 ? 1.0 : -1.0
        let swimWave = CGFloat(sin(t * waveFreq)) * waveAmp + CGFloat(sin(poke * .pi)) * 3.5

        drawWhaleRimShimmer(ctx: &ctx, sampler: sampler, whaleDist: dist, dir: dir, trailLen: trailLen, primary: primaryGlow, secondary: secondaryGlow)
        drawWhaleOceanWake(ctx: &ctx, sampler: sampler, whaleDist: dist, dir: dir, trailLen: trailLen, baseHug: baseHug, waveFreq: waveFreq, waveAmp: waveAmp, primary: primaryGlow, secondary: secondaryGlow, sparkle: sparkleColor, t: t)

        let whaleSample = sampler.sample(at: dist)
        let whaleCenter = whaleSample.offset(outward: baseHug + swimWave)
        let pitchWobble = sin(t * waveFreq - 0.6) * 0.11 * Double(dir)

        drawChubbyDeepSeekWhale(
            ctx: &ctx,
            center: whaleCenter,
            angle: whaleSample.forwardAngle + pitchWobble,
            dir: dir,
            length: whaleLen,
            height: whaleHeight,
            t: t,
            tailFreq: tailFreq,
            glowColor: primaryGlow,
            poke: poke
        )
    }
}

private func drawWhaleRimShimmer(
    ctx: inout GraphicsContext,
    sampler: IslandPerimeterSampler,
    whaleDist: CGFloat,
    dir: CGFloat,
    trailLen: CGFloat,
    primary: Color,
    secondary: Color
) {
    let steps = 32
    let leadLen: CGFloat = 20
    let startD = min(max(0, whaleDist - dir * trailLen), sampler.totalLength)
    let endD = min(max(0, whaleDist + dir * leadLen), sampler.totalLength)
    guard abs(endD - startD) > 2 else { return }

    var rimPath = Path()
    var firstPt = CGPoint.zero
    var lastPt = CGPoint.zero
    for i in 0...steps {
        let frac = CGFloat(i) / CGFloat(steps)
        let d = startD + (endD - startD) * frac
        let pt = sampler.sample(at: d).offset(outward: 0.5)
        if i == 0 {
            rimPath.move(to: pt)
            firstPt = pt
        } else {
            rimPath.addLine(to: pt)
        }
        lastPt = pt
    }

    let outerGrad = Gradient(stops: [
        .init(color: secondary.opacity(0.0), location: 0.0),
        .init(color: secondary.opacity(0.28), location: 0.45),
        .init(color: primary.opacity(0.42), location: 0.84),
        .init(color: primary.opacity(0.0), location: 1.0)
    ])
    let coreGrad = Gradient(stops: [
        .init(color: secondary.opacity(0.0), location: 0.0),
        .init(color: secondary.opacity(0.55), location: 0.50),
        .init(color: primary.opacity(0.82), location: 0.85),
        .init(color: primary.opacity(0.0), location: 1.0)
    ])

    ctx.stroke(rimPath, with: .linearGradient(outerGrad, startPoint: firstPt, endPoint: lastPt), style: StrokeStyle(lineWidth: 5.0, lineCap: .round, lineJoin: .round))
    ctx.stroke(rimPath, with: .linearGradient(coreGrad, startPoint: firstPt, endPoint: lastPt), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
}

private func drawWhaleOceanWake(
    ctx: inout GraphicsContext,
    sampler: IslandPerimeterSampler,
    whaleDist: CGFloat,
    dir: CGFloat,
    trailLen: CGFloat,
    baseHug: CGFloat,
    waveFreq: Double,
    waveAmp: CGFloat,
    primary: Color,
    secondary: Color,
    sparkle: Color,
    t: Double
) {
    let segments = 32
    let tailStartDist = whaleDist - dir * 9.0

    var spine: [(pt: CGPoint, normal: CGVector, frac: CGFloat)] = []
    spine.reserveCapacity(segments + 1)
    for i in 0...segments {
        let frac = CGFloat(i) / CGFloat(segments)
        let d = tailStartDist - dir * (trailLen * frac)
        guard d >= 0 && d <= sampler.totalLength else { break }
        let sample = sampler.sample(at: d)
        let wakeRipple = CGFloat(sin(t * waveFreq - Double(frac) * 5.2)) * (waveAmp * (1.0 - frac * 0.45))
        spine.append((sample.offset(outward: baseHug + wakeRipple), sample.outwardNormal, frac))
    }

    if spine.count >= 2, let headPt = spine.first?.pt, let endPt = spine.last?.pt {
        func taperedRibbonPath(maxHalfWidth: CGFloat) -> Path {
            var upper: [CGPoint] = []
            var lower: [CGPoint] = []
            for node in spine {
                let hw = maxHalfWidth * pow(1.0 - node.frac, 1.15)
                upper.append(CGPoint(x: node.pt.x - node.normal.dx * hw, y: node.pt.y - node.normal.dy * hw))
                lower.append(CGPoint(x: node.pt.x + node.normal.dx * hw, y: node.pt.y + node.normal.dy * hw))
            }
            var path = Path()
            path.move(to: upper[0])
            for pt in upper.dropFirst() { path.addLine(to: pt) }
            for pt in lower.reversed() { path.addLine(to: pt) }
            path.closeSubpath()
            return path
        }

        ctx.fill(
            taperedRibbonPath(maxHalfWidth: 4.4),
            with: .linearGradient(
                Gradient(stops: [
                    .init(color: primary.opacity(0.42), location: 0.0),
                    .init(color: secondary.opacity(0.25), location: 0.55),
                    .init(color: secondary.opacity(0.0), location: 1.0)
                ]),
                startPoint: headPt,
                endPoint: endPt
            )
        )
        ctx.fill(
            taperedRibbonPath(maxHalfWidth: 1.55),
            with: .linearGradient(
                Gradient(stops: [
                    .init(color: Color.white.opacity(0.72), location: 0.0),
                    .init(color: primary.opacity(0.78), location: 0.35),
                    .init(color: primary.opacity(0.0), location: 1.0)
                ]),
                startPoint: headPt,
                endPoint: endPt
            )
        )
    }

    // Floating ocean bubbles & cyber sparkles
    for i in 0..<7 {
        let cycle = (t * 1.05 + Double(i) / 7.0).truncatingRemainder(dividingBy: 1.0)
        let frac = CGFloat(cycle)
        let d = tailStartDist - dir * (trailLen * (0.08 + frac * 0.92))
        guard d >= 0 && d <= sampler.totalLength else { continue }
        let sample = sampler.sample(at: d)
        let pt = sample.offset(outward: baseHug + CGFloat(sin(Double(i) * 2.7 + t * 2.1)) * 3.8 + frac * 2.6)
        let alpha = sin(cycle * .pi) * 0.92

        if i % 3 == 0 {
            drawExcursionStar(ctx: &ctx, center: pt, radius: 2.4 + (1.0 - frac) * 1.4, color: sparkle.opacity(alpha))
        } else {
            let br: CGFloat = 1.6 + CGFloat(i % 3) * 0.65
            let rect = CGRect(x: pt.x - br, y: pt.y - br, width: br * 2, height: br * 2)
            ctx.fill(Path(ellipseIn: rect), with: .color(primary.opacity(alpha * 0.30)))
            ctx.stroke(Path(ellipseIn: rect), with: .color(Color.white.opacity(alpha * 0.82)), lineWidth: 0.7)
            ctx.fill(Path(ellipseIn: CGRect(x: pt.x - br * 0.45, y: pt.y - br * 0.45, width: br * 0.55, height: br * 0.55)), with: .color(Color.white.opacity(alpha * 0.92)))
        }
    }
}

private func drawChubbyDeepSeekWhale(
    ctx: inout GraphicsContext,
    center: CGPoint,
    angle: Double,
    dir: CGFloat,
    length: CGFloat,
    height: CGFloat,
    t: Double,
    tailFreq: Double,
    glowColor: Color,
    poke: Double
) {
    let tailSwing = CGFloat(sin(t * tailFreq)) * 0.24
    let finFlap = CGFloat(sin(t * tailFreq - 0.9)) * 0.26
    let squash = 1.0 + CGFloat(sin(t * tailFreq * 0.5)) * 0.035 + CGFloat(sin(poke * .pi)) * 0.12

    ctx.drawLayer { layer in
        layer.translateBy(x: center.x, y: center.y)
        layer.rotate(by: .radians(angle))
        layer.scaleBy(x: dir * squash, y: 1.0 / sqrt(squash))

        let w = length
        let h = height

        // Luminous outer aura
        layer.fill(
            Path(ellipseIn: CGRect(x: -w * 0.58, y: -h * 0.64, width: w * 1.18, height: h * 1.28)),
            with: .radialGradient(
                Gradient(colors: [glowColor.opacity(0.54), Color(red: 0.18, green: 0.44, blue: 1.0).opacity(0.18), Color.clear]),
                center: .zero,
                startRadius: 2,
                endRadius: w * 0.66
            )
        )

        // Swishing split whale tail
        layer.drawLayer { tailCtx in
            tailCtx.translateBy(x: -w * 0.34, y: h * 0.02)
            tailCtx.rotate(by: .radians(Double(tailSwing)))
            var tail = Path()
            tail.move(to: CGPoint(x: 0, y: -h * 0.14))
            tail.addCurve(to: CGPoint(x: -w * 0.24, y: -h * 0.42), control1: CGPoint(x: -w * 0.10, y: -h * 0.34), control2: CGPoint(x: -w * 0.18, y: -h * 0.48))
            tail.addQuadCurve(to: CGPoint(x: -w * 0.14, y: -h * 0.02), control: CGPoint(x: -w * 0.26, y: -h * 0.16))
            tail.addQuadCurve(to: CGPoint(x: -w * 0.22, y: h * 0.34), control: CGPoint(x: -w * 0.25, y: h * 0.16))
            tail.addCurve(to: CGPoint(x: 0, y: h * 0.14), control1: CGPoint(x: -w * 0.15, y: h * 0.40), control2: CGPoint(x: -w * 0.08, y: h * 0.26))
            tail.closeSubpath()
            tailCtx.fill(tail, with: .linearGradient(Gradient(colors: [Color(red: 0.38, green: 0.72, blue: 1.0), Color(red: 0.16, green: 0.40, blue: 0.94)]), startPoint: CGPoint(x: 0, y: -h * 0.4), endPoint: CGPoint(x: -w * 0.2, y: h * 0.35)))
            tailCtx.stroke(tail, with: .color(Color(red: 0.09, green: 0.20, blue: 0.56).opacity(0.75)), lineWidth: 0.85)
        }

        // Plump chubby whale body
        var body = Path()
        body.move(to: CGPoint(x: -w * 0.38, y: 0))
        body.addCurve(to: CGPoint(x: w * 0.44, y: -h * 0.04), control1: CGPoint(x: -w * 0.18, y: -h * 0.62), control2: CGPoint(x: w * 0.40, y: -h * 0.64))
        body.addCurve(to: CGPoint(x: w * 0.14, y: h * 0.44), control1: CGPoint(x: w * 0.48, y: h * 0.26), control2: CGPoint(x: w * 0.34, y: h * 0.44))
        body.addCurve(to: CGPoint(x: -w * 0.38, y: 0), control1: CGPoint(x: -w * 0.08, y: h * 0.44), control2: CGPoint(x: -w * 0.26, y: h * 0.24))
        body.closeSubpath()

        layer.fill(
            body,
            with: .linearGradient(
                Gradient(colors: [Color(red: 0.44, green: 0.78, blue: 1.0), Color(red: 0.22, green: 0.50, blue: 1.0), Color(red: 0.14, green: 0.34, blue: 0.88)]),
                startPoint: CGPoint(x: w * 0.1, y: -h * 0.52),
                endPoint: CGPoint(x: 0, y: h * 0.46)
            )
        )

        layer.drawLayer { bellyLayer in
            bellyLayer.clip(to: body)
            var belly = Path()
            belly.move(to: CGPoint(x: w * 0.46, y: h * 0.18))
            belly.addQuadCurve(to: CGPoint(x: -w * 0.18, y: h * 0.26), control: CGPoint(x: w * 0.14, y: h * 0.10))
            belly.addLine(to: CGPoint(x: -w * 0.24, y: h * 0.52))
            belly.addLine(to: CGPoint(x: w * 0.50, y: h * 0.52))
            belly.closeSubpath()
            bellyLayer.fill(belly, with: .linearGradient(Gradient(colors: [Color(red: 0.94, green: 0.98, blue: 1.0), Color(red: 0.76, green: 0.89, blue: 1.0)]), startPoint: CGPoint(x: 0, y: h * 0.12), endPoint: CGPoint(x: 0, y: h * 0.48)))
            bellyLayer.fill(Path(ellipseIn: CGRect(x: -w * 0.04, y: -h * 0.42, width: w * 0.34, height: h * 0.18)), with: .color(Color.white.opacity(0.38)))
        }

        layer.stroke(body, with: .color(Color(red: 0.08, green: 0.19, blue: 0.54).opacity(0.84)), lineWidth: 0.9)
        layer.stroke(body, with: .color(Color.white.opacity(0.32)), lineWidth: 0.45)

        // Side fin
        layer.drawLayer { finCtx in
            finCtx.translateBy(x: w * 0.04, y: h * 0.18)
            finCtx.rotate(by: .radians(Double(finFlap) + 0.22))
            let fin = Path(ellipseIn: CGRect(x: -w * 0.12, y: -h * 0.06, width: w * 0.17, height: h * 0.22))
            finCtx.fill(fin, with: .color(Color(red: 0.24, green: 0.54, blue: 1.0)))
            finCtx.stroke(fin, with: .color(Color(red: 0.08, green: 0.20, blue: 0.56).opacity(0.75)), lineWidth: 0.75)
        }

        // Cute starry eye, rosy cheek & smile
        let eyeX = w * 0.21
        let eyeY = -h * 0.03
        let er: CGFloat = 1.95
        layer.fill(Path(ellipseIn: CGRect(x: eyeX - er, y: eyeY - er, width: er * 2, height: er * 2)), with: .color(Color(red: 0.06, green: 0.10, blue: 0.26)))
        layer.fill(Path(ellipseIn: CGRect(x: eyeX - er * 0.55, y: eyeY - er * 0.65, width: er * 0.85, height: er * 0.85)), with: .color(.white))
        layer.fill(Path(ellipseIn: CGRect(x: eyeX - 2.6, y: eyeY + 2.0, width: 3.6, height: 2.0)), with: .color(Color(red: 1.0, green: 0.56, blue: 0.72).opacity(0.62)))
        var smile = Path()
        smile.move(to: CGPoint(x: w * 0.28, y: h * 0.14))
        smile.addQuadCurve(to: CGPoint(x: w * 0.40, y: h * 0.10), control: CGPoint(x: w * 0.35, y: h * 0.20))
        layer.stroke(smile, with: .color(Color(red: 0.10, green: 0.22, blue: 0.52).opacity(0.85)), style: StrokeStyle(lineWidth: 0.9, lineCap: .round))

        // Blowhole water-spout droplets
        let spoutPhase = (t * 0.95).truncatingRemainder(dividingBy: 1.0)
        if spoutPhase < 0.58 || poke > 0.1 {
            let p = CGFloat(min(1.0, spoutPhase / 0.58))
            let alpha = sin(Double(p) * .pi) * 0.94
            let baseX = w * 0.14
            let baseY = -h * 0.44
            for side in [-1.0, 1.0] {
                let sgn = CGFloat(side)
                let dx = sgn * (1.8 + p * 4.2)
                let dy = -(1.8 + p * 5.0 - p * p * 1.4)
                let dr: CGFloat = 1.65 - p * 0.55
                layer.fill(Path(ellipseIn: CGRect(x: baseX + dx - dr, y: baseY + dy - dr, width: dr * 2, height: dr * 2)), with: .color(Color(red: 0.58, green: 0.94, blue: 1.0).opacity(alpha)))
            }
        }
    }
}
