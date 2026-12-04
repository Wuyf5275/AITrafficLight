import AITrafficLightCore
import AppKit
import SwiftUI

enum IslandPerimeterMetrics {
    static let sideMargin: CGFloat = 26
    static let bottomMargin: CGFloat = 40
}

/// 100% click-through transparent NSPanel hovering directly over DynamicIslandPanel
/// so the DeepSeek chubby blue whale ("大肥鱼") can swim along the outer rim of the entire island
/// without ever blocking clicks on browser tabs below the notch or menu bar icons beside it.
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
            if coordinator.theme == .deepseekWhale || coordinator.theme == .minimalCat {
                AnimatableWhalePerimeterCanvas(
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

private struct AnimatableWhalePerimeterCanvas: View, Animatable {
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
                TimelineView(.animation(minimumInterval: mood == .idle ? 1.0 / 30.0 : 1.0 / 50.0, paused: false)) { timeline in
                    let now = timeline.date.timeIntervalSinceReferenceDate
                    renderCanvas(time: now, pokeAge: now - lastPokeTime)
                }
            }
        }
        .allowsHitTesting(false)
    }

    private func renderCanvas(time: Double, pokeAge: Double) -> some View {
        Canvas(opaque: false, rendersAsynchronously: false) { ctx, canvasSize in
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
            switch theme {
            case .deepseekWhale:
                drawWhalePerimeterScene(
                    ctx: &ctx,
                    sampler: sampler,
                    t: time,
                    mood: mood,
                    isExpanded: isExpanded,
                    poke: pokeBoost
                )
            case .minimalCat:
                drawDuoduoCatwalkScene(
                    ctx: &ctx,
                    sampler: sampler,
                    islandRect: islandRect,
                    t: time,
                    mood: mood,
                    isExpanded: isExpanded,
                    poke: pokeBoost
                )
            default:
                break
            }
        }
    }
}

// MARK: - Exact Arc-Length Island Perimeter Sampler

private struct PerimeterSample {
    let point: CGPoint
    /// Forward unit tangent (left side down -> bottom left-to-right -> right side up)
    let tangent: CGVector
    /// Outward unit normal pointing away from the island interior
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
            // Expanded card: generously cruise lower 48% of both sides and the entire bottom edge
            self.yLeftTop = min(arcTopY, rect.minY + rect.height * 0.52)
            self.yRightTop = min(arcTopY, rect.minY + rect.height * 0.52)
        } else if fusedToTop {
            // Compact notch / top island:
            // Left side climbs gracefully down the open left ear; right side stops cleanly near the
            // bottom-right corner curve so the whale never overlaps right-side menu bar icons.
            self.yLeftTop = min(arcTopY, rect.minY + max(8, rect.height * 0.34))
            self.yRightTop = max(rect.minY + rect.height * 0.55, arcTopY - 1.5)
        } else {
            // Free-floating pill: symmetric around lower half of left & right caps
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

        // 1. Left vertical edge (going down)
        if d <= lenLeftVert && lenLeftVert > 0 {
            return PerimeterSample(
                point: CGPoint(x: xLeft, y: yLeftTop + d),
                tangent: CGVector(dx: 0, dy: 1),
                outwardNormal: CGVector(dx: -1, dy: 0)
            )
        }

        // 2. Bottom-left quarter arc (angle: pi -> pi/2)
        let d2 = d - lenLeftVert
        if d2 <= lenLeftArc && lenLeftArc > 0 {
            let frac = d2 / lenLeftArc
            let theta = CGFloat.pi - frac * (.pi * 0.5)
            let cx = xLeft + radius
            let cy = arcTopY
            let nx = cos(theta)
            let ny = sin(theta)
            // Tangent as theta decreases: (sin theta, -cos theta)
            return PerimeterSample(
                point: CGPoint(x: cx + nx * radius, y: cy + ny * radius),
                tangent: CGVector(dx: sin(theta), dy: -cos(theta)),
                outwardNormal: CGVector(dx: nx, dy: ny)
            )
        }

        // 3. Bottom horizontal edge (left -> right)
        let d3 = d2 - lenLeftArc
        if d3 <= lenBottom {
            return PerimeterSample(
                point: CGPoint(x: xLeft + radius + d3, y: yBottom),
                tangent: CGVector(dx: 1, dy: 0),
                outwardNormal: CGVector(dx: 0, dy: 1)
            )
        }

        // 4. Bottom-right quarter arc (angle: pi/2 -> 0)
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

        // 5. Right vertical edge (going up)
        let d5 = min(lenRightVert, max(0, d4 - lenRightArc))
        return PerimeterSample(
            point: CGPoint(x: xRight, y: arcTopY - d5),
            tangent: CGVector(dx: 0, dy: -1),
            outwardNormal: CGVector(dx: 1, dy: 0)
        )
    }
}

// MARK: - Full-Island DeepSeek Whale Choreography & Rendering

private func drawWhalePerimeterScene(
    ctx: inout GraphicsContext,
    sampler: IslandPerimeterSampler,
    t: Double,
    mood: IslandMood,
    isExpanded: Bool,
    poke: Double
) {
    let total = sampler.totalLength

    // Mood-calibrated cruise cadence, wake length & wave liveliness
    let speed: Double
    let trailLen: CGFloat
    let waveFreq: Double
    let waveAmp: CGFloat
    let tailFreq: Double
    switch mood {
    case .idle:
        speed = 0.42
        trailLen = min(72, total * 0.24)
        waveFreq = 2.4
        waveAmp = 1.6
        tailFreq = 5.2
    case .working:
        speed = 0.86
        trailLen = min(118, total * 0.36)
        waveFreq = 4.6
        waveAmp = 2.2
        tailFreq = 10.5
    case .attention:
        speed = 1.18
        trailLen = min(108, total * 0.34)
        waveFreq = 6.2
        waveAmp = 2.4
        tailFreq = 13.0
    case .done:
        speed = 0.92
        trailLen = min(132, total * 0.40)
        waveFreq = 5.2
        waveAmp = 3.0
        tailFreq = 11.8
    }

    // Smooth turnaround patrol along the entire island perimeter
    let phase = t * speed
    let cosVal = cos(phase)
    let sinVal = sin(phase)
    // Softly ease in/out at both ends of the island so turns look organic and unhurried
    let normalized = 0.5 - 0.5 * cosVal
    let minFrac: CGFloat = 0.03
    let maxFrac: CGFloat = 0.96
    let u = minFrac + CGFloat(normalized) * (maxFrac - minFrac)
    let dist = u * total
    let dir: CGFloat = sinVal >= 0 ? 1.0 : -1.0 // +1 = left->right, -1 = right->left

    // Base hug distance from the glass border
    let baseHug: CGFloat = isExpanded ? 7.2 : 6.0
    let pokeDip = CGFloat(sin(poke * .pi)) * 3.5
    let swimWave = CGFloat(sin(t * waveFreq)) * waveAmp + pokeDip

    // Colors per mood (DeepSeek electric blue core + mood accents)
    let primaryGlow: Color
    let secondaryGlow: Color
    let sparkleColor: Color
    switch mood {
    case .idle:
        primaryGlow = Color(red: 0.42, green: 0.72, blue: 1.0)
        secondaryGlow = Color(red: 0.24, green: 0.48, blue: 0.96)
        sparkleColor = Color(red: 0.78, green: 0.93, blue: 1.0)
    case .working:
        primaryGlow = Color(red: 0.24, green: 0.86, blue: 1.0)
        secondaryGlow = Color(red: 0.25, green: 0.46, blue: 1.0)
        sparkleColor = Color(red: 0.66, green: 0.96, blue: 1.0)
    case .attention:
        let blink = sin(t * 7.5) > 0
        primaryGlow = blink ? Color(red: 1.0, green: 0.36, blue: 0.44) : Color(red: 0.26, green: 0.84, blue: 1.0)
        secondaryGlow = Color(red: 0.26, green: 0.52, blue: 1.0)
        sparkleColor = Color(red: 1.0, green: 0.68, blue: 0.72)
    case .done:
        primaryGlow = Color(red: 0.24, green: 0.94, blue: 0.76)
        secondaryGlow = Color(red: 0.34, green: 0.64, blue: 1.0)
        sparkleColor = Color(red: 0.80, green: 1.0, blue: 0.92)
    }

    // 1. Subtle luminous glass-edge shimmer riding right on the island rim behind & ahead of the whale
    drawPerimeterRimShimmer(
        ctx: &ctx,
        sampler: sampler,
        whaleDist: dist,
        dir: dir,
        trailLen: trailLen,
        primary: primaryGlow,
        secondary: secondaryGlow,
        mood: mood,
        t: t
    )

    // 2. Silky tapered ocean wake ribbon + floating bubbles + cyber sparkles following the whale's tail
    drawWhaleOceanWake(
        ctx: &ctx,
        sampler: sampler,
        whaleDist: dist,
        dir: dir,
        trailLen: trailLen,
        baseHug: baseHug,
        waveFreq: waveFreq,
        waveAmp: waveAmp,
        primary: primaryGlow,
        secondary: secondaryGlow,
        sparkle: sparkleColor,
        mood: mood,
        t: t
    )

    // 3. Attention mood sonar pulses OR Done mood celebratory aurora sparkles around whale
    let whaleSample = sampler.sample(at: dist)
    let whaleCenter = whaleSample.offset(outward: baseHug + swimWave)

    if mood == .attention {
        for ring in 0..<2 {
            let p = CGFloat((t * 1.65 + Double(ring) * 0.5).truncatingRemainder(dividingBy: 1.0))
            let r = 8 + p * 14
            let ringColor = ring == 0
                ? Color(red: 1.0, green: 0.36, blue: 0.42)
                : Color(red: 0.28, green: 0.84, blue: 1.0)
            ctx.stroke(
                Path(ellipseIn: CGRect(x: whaleCenter.x - r, y: whaleCenter.y - r * 0.78, width: r * 2, height: r * 1.56)),
                with: .color(ringColor.opacity(Double(1.0 - p) * 0.72)),
                lineWidth: 1.35
            )
        }
    } else if poke > 0.05 {
        let p = CGFloat(1.0 - poke)
        let r = 9 + p * 15
        ctx.stroke(
            Path(ellipseIn: CGRect(x: whaleCenter.x - r, y: whaleCenter.y - r * 0.8, width: r * 2, height: r * 1.6)),
            with: .color(Color(red: 0.35, green: 0.90, blue: 1.0).opacity(poke * 0.78)),
            lineWidth: 1.4
        )
    }

    // 4. The adorable chubby DeepSeek Blue Whale ("大肥鱼")
    let whaleLen: CGFloat = isExpanded ? 30 : 26
    let whaleHeight: CGFloat = isExpanded ? 18.5 : 16.0
    let pitchWobble = sin(t * waveFreq - 0.6) * 0.11 * Double(dir)
    let headingAngle = whaleSample.forwardAngle + pitchWobble

    drawChubbyDeepSeekWhale(
        ctx: &ctx,
        center: whaleCenter,
        angle: headingAngle,
        dir: dir,
        length: whaleLen,
        height: whaleHeight,
        mood: mood,
        t: t,
        tailFreq: tailFreq,
        glowColor: primaryGlow,
        poke: poke
    )
}

private func drawPerimeterRimShimmer(
    ctx: inout GraphicsContext,
    sampler: IslandPerimeterSampler,
    whaleDist: CGFloat,
    dir: CGFloat,
    trailLen: CGFloat,
    primary: Color,
    secondary: Color,
    mood: IslandMood,
    t: Double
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

    let alphaBase: Double = (mood == .idle) ? 0.42 : 0.78
    let outerGrad = Gradient(stops: [
        .init(color: secondary.opacity(0.0), location: 0.0),
        .init(color: secondary.opacity(alphaBase * 0.34), location: 0.45),
        .init(color: primary.opacity(alphaBase * 0.52), location: 0.84),
        .init(color: primary.opacity(0.0), location: 1.0)
    ])
    let coreGrad = Gradient(stops: [
        .init(color: secondary.opacity(0.0), location: 0.0),
        .init(color: secondary.opacity(alphaBase * 0.65), location: 0.50),
        .init(color: primary.opacity(alphaBase), location: 0.85),
        .init(color: primary.opacity(0.0), location: 1.0)
    ])

    ctx.stroke(
        rimPath,
        with: .linearGradient(outerGrad, startPoint: firstPt, endPoint: lastPt),
        style: StrokeStyle(lineWidth: 5.0, lineCap: .round, lineJoin: .round)
    )
    ctx.stroke(
        rimPath,
        with: .linearGradient(coreGrad, startPoint: firstPt, endPoint: lastPt),
        style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round)
    )

    // In Done mode, also trace a subtle full-island aurora gleam along the whole bottom contour
    if mood == .done {
        let fullSteps = 28
        var fullPath = Path()
        for i in 0...fullSteps {
            let d = sampler.totalLength * CGFloat(i) / CGFloat(fullSteps)
            let pt = sampler.sample(at: d).offset(outward: 0.6)
            if i == 0 { fullPath.move(to: pt) } else { fullPath.addLine(to: pt) }
        }
        let shimmer = 0.22 + 0.14 * sin(t * 3.6)
        ctx.stroke(
            fullPath,
            with: .linearGradient(
                Gradient(colors: [
                    Color(red: 0.30, green: 0.62, blue: 1.0).opacity(shimmer),
                    Color(red: 0.22, green: 0.94, blue: 0.80).opacity(shimmer * 1.3),
                    Color(red: 0.56, green: 0.52, blue: 1.0).opacity(shimmer)
                ]),
                startPoint: CGPoint(x: sampler.xLeft, y: sampler.yBottom),
                endPoint: CGPoint(x: sampler.xRight, y: sampler.yBottom)
            ),
            style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round)
        )
    }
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
    mood: IslandMood,
    t: Double
) {
    let segments = 32
    let tailStartDist = whaleDist - dir * 9.0

    var spine: [(pt: CGPoint, normal: CGVector, frac: CGFloat)] = []
    spine.reserveCapacity(segments + 1)
    for i in 0...segments {
        let frac = CGFloat(i) / CGFloat(segments) // 0 = right behind tail, 1 = end of wake
        let d = tailStartDist - dir * (trailLen * frac)
        guard d >= 0 && d <= sampler.totalLength else { break }
        let sample = sampler.sample(at: d)
        let wakeRipple = CGFloat(sin(t * waveFreq - Double(frac) * 5.2)) * (waveAmp * (1.0 - frac * 0.45))
        spine.append((sample.offset(outward: baseHug + wakeRipple), sample.outwardNormal, frac))
    }

    // Build two seamless tapered ribbon polygons (outer neon halo + crisp luminous core) with ZERO bead seams!
    if spine.count >= 2, let headPt = spine.first?.pt, let endPt = spine.last?.pt {
        let opacityScale: Double = (mood == .idle) ? 0.54 : 0.88

        func taperedRibbonPath(maxHalfWidth: CGFloat) -> Path {
            var upper: [CGPoint] = []
            var lower: [CGPoint] = []
            upper.reserveCapacity(spine.count)
            lower.reserveCapacity(spine.count)
            for node in spine {
                let hw = maxHalfWidth * pow(1.0 - node.frac, 1.15)
                upper.append(CGPoint(
                    x: node.pt.x - node.normal.dx * hw,
                    y: node.pt.y - node.normal.dy * hw
                ))
                lower.append(CGPoint(
                    x: node.pt.x + node.normal.dx * hw,
                    y: node.pt.y + node.normal.dy * hw
                ))
            }
            var path = Path()
            path.move(to: upper[0])
            for pt in upper.dropFirst() { path.addLine(to: pt) }
            for pt in lower.reversed() { path.addLine(to: pt) }
            path.closeSubpath()
            return path
        }

        // Outer soft neon ocean wake
        ctx.fill(
            taperedRibbonPath(maxHalfWidth: 4.4),
            with: .linearGradient(
                Gradient(stops: [
                    .init(color: primary.opacity(0.46 * opacityScale), location: 0.0),
                    .init(color: secondary.opacity(0.28 * opacityScale), location: 0.55),
                    .init(color: secondary.opacity(0.0), location: 1.0)
                ]),
                startPoint: headPt,
                endPoint: endPt
            )
        )

        // Bright silky cyan core ribbon
        ctx.fill(
            taperedRibbonPath(maxHalfWidth: 1.55),
            with: .linearGradient(
                Gradient(stops: [
                    .init(color: Color.white.opacity(0.75 * opacityScale), location: 0.0),
                    .init(color: primary.opacity(0.84 * opacityScale), location: 0.35),
                    .init(color: primary.opacity(0.0), location: 1.0)
                ]),
                startPoint: headPt,
                endPoint: endPt
            )
        )
    }

    // Floating translucent bubbles & mini cyber sparkles trailing along the wake
    let bubbleCount = (mood == .idle) ? 4 : 7
    for i in 0..<bubbleCount {
        let cycle = (t * (mood == .idle ? 0.55 : 1.05) + Double(i) * (1.0 / Double(bubbleCount)))
            .truncatingRemainder(dividingBy: 1.0)
        let frac = CGFloat(cycle)
        let d = tailStartDist - dir * (trailLen * (0.08 + frac * 0.92))
        guard d >= 0 && d <= sampler.totalLength else { continue }

        let sample = sampler.sample(at: d)
        let sideScatter = CGFloat(sin(Double(i) * 2.7 + t * 2.1)) * 3.8
        let driftOut = baseHug + sideScatter + frac * 2.6
        let pt = sample.offset(outward: driftOut)
        let alpha = sin(cycle * .pi) * (mood == .idle ? 0.65 : 0.92)

        if i % 3 == 0 && mood != .idle {
            // Crisp 4-point cyber sparkle star
            let sr: CGFloat = 2.4 + (1.0 - frac) * 1.4
            var star = Path()
            star.move(to: CGPoint(x: pt.x, y: pt.y - sr))
            star.addQuadCurve(to: CGPoint(x: pt.x + sr, y: pt.y), control: pt)
            star.addQuadCurve(to: CGPoint(x: pt.x, y: pt.y + sr), control: pt)
            star.addQuadCurve(to: CGPoint(x: pt.x - sr, y: pt.y), control: pt)
            star.addQuadCurve(to: CGPoint(x: pt.x, y: pt.y - sr), control: pt)
            star.closeSubpath()
            ctx.fill(star, with: .color(sparkle.opacity(alpha)))
        } else {
            // Glossy translucent ocean bubble
            let br: CGFloat = 1.6 + CGFloat(i % 3) * 0.65
            let rect = CGRect(x: pt.x - br, y: pt.y - br, width: br * 2, height: br * 2)
            ctx.fill(Path(ellipseIn: rect), with: .color(primary.opacity(alpha * 0.30)))
            ctx.stroke(Path(ellipseIn: rect), with: .color(Color.white.opacity(alpha * 0.82)), lineWidth: 0.7)
            ctx.fill(
                Path(ellipseIn: CGRect(x: pt.x - br * 0.45, y: pt.y - br * 0.45, width: br * 0.55, height: br * 0.55)),
                with: .color(Color.white.opacity(alpha * 0.92))
            )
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
    mood: IslandMood,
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
        // Mirror horizontally when swimming right->left so back ALWAYS hugs the island rim!
        layer.scaleBy(x: dir * squash, y: 1.0 / sqrt(squash))

        let w = length
        let h = height

        // 1. Soft neon blue-cyan outer aura so the whale stays luminous on both light & dark desktops
        let auraRect = CGRect(x: -w * 0.58, y: -h * 0.64, width: w * 1.18, height: h * 1.28)
        layer.fill(
            Path(ellipseIn: auraRect),
            with: .radialGradient(
                Gradient(colors: [
                    glowColor.opacity(mood == .idle ? 0.34 : 0.56),
                    Color(red: 0.18, green: 0.44, blue: 1.0).opacity(0.18),
                    Color.clear
                ]),
                center: .zero,
                startRadius: 2,
                endRadius: w * 0.66
            )
        )

        // 2. Animated split whale tail fluke (at left/rear: x = -w * 0.45)
        layer.drawLayer { tailCtx in
            tailCtx.translateBy(x: -w * 0.34, y: h * 0.02)
            tailCtx.rotate(by: .radians(Double(tailSwing)))

            var tail = Path()
            tail.move(to: CGPoint(x: 0, y: -h * 0.14))
            // Upper fluke
            tail.addCurve(
                to: CGPoint(x: -w * 0.24, y: -h * 0.42),
                control1: CGPoint(x: -w * 0.10, y: -h * 0.34),
                control2: CGPoint(x: -w * 0.18, y: -h * 0.48)
            )
            tail.addQuadCurve(
                to: CGPoint(x: -w * 0.14, y: -h * 0.02),
                control: CGPoint(x: -w * 0.26, y: -h * 0.16)
            )
            // Lower fluke
            tail.addQuadCurve(
                to: CGPoint(x: -w * 0.22, y: h * 0.34),
                control: CGPoint(x: -w * 0.25, y: h * 0.16)
            )
            tail.addCurve(
                to: CGPoint(x: 0, y: h * 0.14),
                control1: CGPoint(x: -w * 0.15, y: h * 0.40),
                control2: CGPoint(x: -w * 0.08, y: h * 0.26)
            )
            tail.closeSubpath()

            tailCtx.fill(
                tail,
                with: .linearGradient(
                    Gradient(colors: [
                        Color(red: 0.38, green: 0.72, blue: 1.0),
                        Color(red: 0.16, green: 0.40, blue: 0.94)
                    ]),
                    startPoint: CGPoint(x: 0, y: -h * 0.4),
                    endPoint: CGPoint(x: -w * 0.2, y: h * 0.35)
                )
            )
            tailCtx.stroke(tail, with: .color(Color(red: 0.09, green: 0.20, blue: 0.56).opacity(0.75)), lineWidth: 0.85)
        }

        // 3. Plump chubby DeepSeek Whale body (round dome head at +x, tapering rear at -x)
        var body = Path()
        body.move(to: CGPoint(x: -w * 0.38, y: 0))
        // Smooth round dorsal arch up to cute high whale forehead
        body.addCurve(
            to: CGPoint(x: w * 0.44, y: -h * 0.04),
            control1: CGPoint(x: -w * 0.18, y: -h * 0.62),
            control2: CGPoint(x: w * 0.40, y: -h * 0.64)
        )
        // Snout & chubby rounded chin
        body.addCurve(
            to: CGPoint(x: w * 0.14, y: h * 0.44),
            control1: CGPoint(x: w * 0.48, y: h * 0.26),
            control2: CGPoint(x: w * 0.34, y: h * 0.44)
        )
        // Taper smoothly back toward tail stock
        body.addCurve(
            to: CGPoint(x: -w * 0.38, y: 0),
            control1: CGPoint(x: -w * 0.08, y: h * 0.44),
            control2: CGPoint(x: -w * 0.26, y: h * 0.24)
        )
        body.closeSubpath()

        layer.fill(
            body,
            with: .linearGradient(
                Gradient(colors: [
                    Color(red: 0.44, green: 0.78, blue: 1.0),
                    Color(red: 0.22, green: 0.50, blue: 1.0),
                    Color(red: 0.14, green: 0.34, blue: 0.88)
                ]),
                startPoint: CGPoint(x: w * 0.1, y: -h * 0.52),
                endPoint: CGPoint(x: w * 0.0, y: h * 0.46)
            )
        )

        // 4. Creamy-white rounded belly patch (clipped inside body silhouette)
        layer.drawLayer { bellyLayer in
            bellyLayer.clip(to: body)
            var belly = Path()
            belly.move(to: CGPoint(x: w * 0.46, y: h * 0.18))
            belly.addQuadCurve(
                to: CGPoint(x: -w * 0.18, y: h * 0.26),
                control: CGPoint(x: w * 0.14, y: h * 0.10)
            )
            belly.addLine(to: CGPoint(x: -w * 0.24, y: h * 0.52))
            belly.addLine(to: CGPoint(x: w * 0.50, y: h * 0.52))
            belly.closeSubpath()

            bellyLayer.fill(
                belly,
                with: .linearGradient(
                    Gradient(colors: [
                        Color(red: 0.94, green: 0.98, blue: 1.0),
                        Color(red: 0.76, green: 0.89, blue: 1.0)
                    ]),
                    startPoint: CGPoint(x: 0, y: h * 0.12),
                    endPoint: CGPoint(x: 0, y: h * 0.48)
                )
            )

            // Glossy forehead rim specular highlight
            bellyLayer.fill(
                Path(ellipseIn: CGRect(x: -w * 0.04, y: -h * 0.42, width: w * 0.34, height: h * 0.18)),
                with: .color(Color.white.opacity(0.38))
            )
        }

        // Crisp dark-blue + inner rim outline so silhouette pops on light or dark backgrounds
        layer.stroke(body, with: .color(Color(red: 0.08, green: 0.19, blue: 0.54).opacity(0.84)), lineWidth: 0.9)
        layer.stroke(body, with: .color(Color.white.opacity(0.32)), lineWidth: 0.45)

        // 5. Animated pectoral side fin
        layer.drawLayer { finCtx in
            finCtx.translateBy(x: w * 0.04, y: h * 0.18)
            finCtx.rotate(by: .radians(Double(finFlap) + 0.22))
            let finRect = CGRect(x: -w * 0.12, y: -h * 0.06, width: w * 0.17, height: h * 0.22)
            let fin = Path(ellipseIn: finRect)
            finCtx.fill(fin, with: .color(Color(red: 0.24, green: 0.54, blue: 1.0)))
            finCtx.stroke(fin, with: .color(Color(red: 0.08, green: 0.20, blue: 0.56).opacity(0.75)), lineWidth: 0.75)
        }

        // 6. Cute expressive face (eye + rosy cheek + gentle smile)
        let eyeX = w * 0.21
        let eyeY = -h * 0.03
        switch mood {
        case .idle:
            // Peaceful sleeping closed arc
            var eye = Path()
            eye.move(to: CGPoint(x: eyeX - 2.0, y: eyeY))
            eye.addQuadCurve(to: CGPoint(x: eyeX + 2.0, y: eyeY), control: CGPoint(x: eyeX, y: eyeY + 1.8))
            layer.stroke(eye, with: .color(Color(red: 0.08, green: 0.14, blue: 0.34)), style: StrokeStyle(lineWidth: 1.25, lineCap: .round))
        case .done:
            // Joyful happy laughing ^ eye
            var eye = Path()
            eye.move(to: CGPoint(x: eyeX - 2.1, y: eyeY + 0.6))
            eye.addQuadCurve(to: CGPoint(x: eyeX + 2.1, y: eyeY + 0.6), control: CGPoint(x: eyeX, y: eyeY - 2.1))
            layer.stroke(eye, with: .color(Color(red: 0.07, green: 0.13, blue: 0.32)), style: StrokeStyle(lineWidth: 1.35, lineCap: .round))
        case .working, .attention:
            // Bright glossy dark anime eye with starlight catchlight
            let er: CGFloat = (mood == .attention) ? 2.15 : 1.9
            layer.fill(
                Path(ellipseIn: CGRect(x: eyeX - er, y: eyeY - er, width: er * 2, height: er * 2)),
                with: .color(Color(red: 0.06, green: 0.10, blue: 0.26))
            )
            layer.fill(
                Path(ellipseIn: CGRect(x: eyeX - er * 0.55, y: eyeY - er * 0.65, width: er * 0.85, height: er * 0.85)),
                with: .color(.white)
            )
        }

        // Rosy cheek blush
        layer.fill(
            Path(ellipseIn: CGRect(x: eyeX - 2.6, y: eyeY + 2.0, width: 3.6, height: 2.0)),
            with: .color(Color(red: 1.0, green: 0.56, blue: 0.72).opacity(0.62))
        )

        // Tiny cute whale smile
        var smile = Path()
        smile.move(to: CGPoint(x: w * 0.28, y: h * 0.14))
        smile.addQuadCurve(to: CGPoint(x: w * 0.40, y: h * 0.10), control: CGPoint(x: w * 0.35, y: h * 0.20))
        layer.stroke(smile, with: .color(Color(red: 0.10, green: 0.22, blue: 0.52).opacity(0.85)), style: StrokeStyle(lineWidth: 0.9, lineCap: .round))

        // 7. Adorable animated water-spout droplets puffing upward from the real blowhole on top of its forehead!
        let spoutPhase = (t * (mood == .done ? 1.55 : 0.80)).truncatingRemainder(dividingBy: 1.0)
        let shouldSpout = (mood == .done) || (mood == .working && spoutPhase < 0.55) || (poke > 0.1) || (mood == .idle && spoutPhase < 0.30)
        if shouldSpout {
            let p = CGFloat(min(1.0, spoutPhase / (mood == .done ? 1.0 : 0.55)))
            let spoutAlpha = sin(Double(p) * .pi) * 0.94
            let baseX = w * 0.14
            let baseY = -h * 0.44
            for side in [-1.0, 1.0] {
                let sgn = CGFloat(side)
                let dx = sgn * (1.8 + p * 4.2)
                let dy = -(1.8 + p * 5.0 - p * p * 1.4)
                let dr: CGFloat = 1.65 - p * 0.55
                let dropRect = CGRect(x: baseX + dx - dr, y: baseY + dy - dr, width: dr * 2, height: dr * 2)
                layer.fill(
                    Path(ellipseIn: dropRect),
                    with: .color((mood == .done ? Color(red: 0.46, green: 1.0, blue: 0.86) : Color(red: 0.58, green: 0.94, blue: 1.0)).opacity(spoutAlpha))
                )
            }
        }

        // Tiny glowing coral alert dot above forehead in Attention mood
        if mood == .attention {
            let pulse = 0.65 + 0.35 * sin(t * 9.0)
            let dotR: CGFloat = 2.0
            let dotCenter = CGPoint(x: w * 0.34, y: -h * 0.48)
            layer.fill(
                Path(ellipseIn: CGRect(x: dotCenter.x - dotR * 1.6, y: dotCenter.y - dotR * 1.6, width: dotR * 3.2, height: dotR * 3.2)),
                with: .color(Color(red: 1.0, green: 0.30, blue: 0.36).opacity(pulse * 0.45))
            )
            layer.fill(
                Path(ellipseIn: CGRect(x: dotCenter.x - dotR, y: dotCenter.y - dotR, width: dotR * 2, height: dotR * 2)),
                with: .color(Color(red: 1.0, green: 0.34, blue: 0.38).opacity(pulse))
            )
        }
    }
}


// MARK: - Full-Island Duoduo ("多多") Playful Catwalk Choreography (Run / Lick / Jump / Cute)

private enum DuoduoCatwalkState {
    case run(progress: Double)      // 2-frame gallop + pink paw prints + chasing fluttering butterfly
    case jump(progress: Double)     // anticipation crouch -> high parabolic pounce -> sparkle burst -> elastic land
    case lick(progress: Double)     // seated paw-grooming bob + cleanliness sparkles
    case cute(progress: Double)     // head-tilted UwU begging + floating pink hearts & golden stars
    case nap(progress: Double)      // cozy curled loaf nap + floating zZz (idle only)
    case alert(progress: Double)    // urgent jump-wave begging + "盯" + glowing red "!" (attention only)
}

private struct DuoduoCatwalkFrame {
    let normX: CGFloat          // 0...1 along bottom catwalk
    let facing: CGFloat         // +1 right, -1 left
    let state: DuoduoCatwalkState
    let showButterfly: Bool
    let butterflyNormX: CGFloat
    let butterflyLift: CGFloat
}

private func smoothStep(_ x: Double) -> Double {
    let c = min(max(x, 0.0), 1.0)
    return c * c * (3.0 - 2.0 * c)
}

private func sampleDuoduoCatwalk(t: Double, mood: IslandMood) -> DuoduoCatwalkFrame {
    switch mood {
    case .attention:
        // Urgent energetic dash & excited double-jump + begging cuteness so you notice immediately!
        let cycle = t.truncatingRemainder(dividingBy: 5.6)
        if cycle < 1.2 {
            let p = cycle / 1.2
            let x = 0.24 + CGFloat(smoothStep(p)) * 0.52
            return DuoduoCatwalkFrame(normX: x, facing: 1, state: .run(progress: p), showButterfly: false, butterflyNormX: x, butterflyLift: 0)
        } else if cycle < 2.8 {
            let p = (cycle - 1.2) / 1.6
            return DuoduoCatwalkFrame(normX: 0.76, facing: 1, state: .alert(progress: p), showButterfly: false, butterflyNormX: 0.76, butterflyLift: 0)
        } else if cycle < 4.0 {
            let p = (cycle - 2.8) / 1.2
            let x = 0.76 - CGFloat(smoothStep(p)) * 0.52
            return DuoduoCatwalkFrame(normX: x, facing: -1, state: .run(progress: p), showButterfly: false, butterflyNormX: x, butterflyLift: 0)
        } else {
            let p = (cycle - 4.0) / 1.6
            return DuoduoCatwalkFrame(normX: 0.24, facing: -1, state: .alert(progress: p), showButterfly: false, butterflyNormX: 0.24, butterflyLift: 0)
        }

    case .idle:
        // Relaxed, super cute 20s cycle: cozy nap -> wake & lick paw -> playful stroll & mini jump -> act cute -> stroll back!
        let cycle = t.truncatingRemainder(dividingBy: 20.0)
        if cycle < 3.6 {
            return DuoduoCatwalkFrame(normX: 0.16, facing: 1, state: .nap(progress: cycle / 3.6), showButterfly: false, butterflyNormX: 0.25, butterflyLift: 0)
        } else if cycle < 6.4 {
            return DuoduoCatwalkFrame(normX: 0.16, facing: 1, state: .lick(progress: (cycle - 3.6) / 2.8), showButterfly: false, butterflyNormX: 0.25, butterflyLift: 0)
        } else if cycle < 9.4 {
            let p = (cycle - 6.4) / 3.0
            let x = 0.16 + CGFloat(smoothStep(p)) * 0.56
            return DuoduoCatwalkFrame(normX: x, facing: 1, state: .run(progress: p), showButterfly: true, butterflyNormX: min(0.92, x + 0.11), butterflyLift: 6 + CGFloat(sin(t * 7.0)) * 3.5)
        } else if cycle < 11.1 {
            let p = (cycle - 9.4) / 1.7
            let x = 0.72 + CGFloat(smoothStep(p)) * 0.08
            return DuoduoCatwalkFrame(normX: x, facing: 1, state: .jump(progress: p), showButterfly: p < 0.52, butterflyNormX: x + 0.03, butterflyLift: 13 + CGFloat(p) * 6)
        } else if cycle < 14.3 {
            return DuoduoCatwalkFrame(normX: 0.80, facing: 1, state: .cute(progress: (cycle - 11.1) / 3.2), showButterfly: false, butterflyNormX: 0.80, butterflyLift: 0)
        } else if cycle < 17.5 {
            let p = (cycle - 14.3) / 3.2
            let x = 0.80 - CGFloat(smoothStep(p)) * 0.64
            return DuoduoCatwalkFrame(normX: x, facing: -1, state: .run(progress: p), showButterfly: true, butterflyNormX: max(0.06, x - 0.11), butterflyLift: 6 + CGFloat(sin(t * 7.2)) * 3.5)
        } else {
            return DuoduoCatwalkFrame(normX: 0.16, facing: 1, state: .cute(progress: (cycle - 17.5) / 2.5), showButterfly: false, butterflyNormX: 0.16, butterflyLift: 0)
        }

    case .working, .done:
        // Energetic full 16.8s desktop-pet show cycling smoothly across Run -> Jump -> Cute -> Run Back -> Lick -> Jump -> Cute!
        let speedScale = (mood == .done) ? 1.12 : 1.0
        let cycle = (t * speedScale).truncatingRemainder(dividingBy: 16.8)
        if cycle < 2.8 {
            // 1. Joyful gallop left -> right chasing a fluttering golden-pink butterfly
            let p = cycle / 2.8
            let x = 0.10 + CGFloat(smoothStep(p)) * 0.62
            return DuoduoCatwalkFrame(normX: x, facing: 1, state: .run(progress: p), showButterfly: true, butterflyNormX: min(0.94, x + 0.11), butterflyLift: 7 + CGFloat(sin(t * 8.2)) * 3.8)
        } else if cycle < 4.5 {
            // 2. High parabolic pounce jump to bat the butterfly into sparkles!
            let p = (cycle - 2.8) / 1.7
            let x = 0.72 + CGFloat(smoothStep(p)) * 0.10
            return DuoduoCatwalkFrame(normX: x, facing: 1, state: .jump(progress: p), showButterfly: p < 0.52, butterflyNormX: x + 0.02, butterflyLift: 13 + CGFloat(p) * 5)
        } else if cycle < 7.5 {
            // 3. Irresistible head-tilted UwU begging (卖萌) with rising pink hearts!
            let p = (cycle - 4.5) / 3.0
            return DuoduoCatwalkFrame(normX: 0.82, facing: 1, state: .cute(progress: p), showButterfly: false, butterflyNormX: 0.82, butterflyLift: 0)
        } else if cycle < 10.5 {
            // 4. Turn around & gallop right -> left across the entire island!
            let p = (cycle - 7.5) / 3.0
            let x = 0.82 - CGFloat(smoothStep(p)) * 0.68
            return DuoduoCatwalkFrame(normX: x, facing: -1, state: .run(progress: p), showButterfly: true, butterflyNormX: max(0.05, x - 0.11), butterflyLift: 7 + CGFloat(sin(t * 8.2)) * 3.8)
        } else if cycle < 13.5 {
            // 5. Sit down happily & groom/lick her fluffy white paw (舔毛)!
            let p = (cycle - 10.5) / 3.0
            return DuoduoCatwalkFrame(normX: 0.14, facing: -1, state: .lick(progress: p), showButterfly: false, butterflyNormX: 0.14, butterflyLift: 0)
        } else if cycle < 15.1 {
            // 6. Playful celebratory spring jump near left-center!
            let p = (cycle - 13.5) / 1.6
            let x = 0.14 + CGFloat(smoothStep(p)) * 0.14
            return DuoduoCatwalkFrame(normX: x, facing: 1, state: .jump(progress: p), showButterfly: p < 0.52, butterflyNormX: x + 0.04, butterflyLift: 12 + CGFloat(p) * 5)
        } else {
            // 7. Quick sweet dash back to start seamlessly
            let p = (cycle - 15.1) / 1.7
            let x = 0.28 - CGFloat(smoothStep(p)) * 0.18
            return DuoduoCatwalkFrame(normX: x, facing: -1, state: .run(progress: p), showButterfly: false, butterflyNormX: x, butterflyLift: 0)
        }
    }
}

private func drawDuoduoCatwalkScene(
    ctx: inout GraphicsContext,
    sampler: IslandPerimeterSampler,
    islandRect: CGRect,
    t: Double,
    mood: IslandMood,
    isExpanded: Bool,
    poke: Double
) {
    let xMin = sampler.xLeft + max(10, sampler.radius * 0.65)
    let xMax = sampler.xRight - max(10, sampler.radius * 0.65)
    let span = max(40, xMax - xMin)
    let catSize: CGFloat = isExpanded ? 35 : 31
    // Keep Duoduo's ears kissing the bottom rim of the physical notch (yBottom) so 100% of her face & ears stay visible!
    let groundY = sampler.yBottom + (isExpanded ? 32.0 : 29.5)

    let frame = sampleDuoduoCatwalk(t: t, mood: mood)
    let cx = xMin + frame.normX * span

    // Determine exact sprite, jump lift, squash/stretch, tilt, and facing flip
    let sprite: NSImage?
    var liftY: CGFloat = 0
    var scaleX: CGFloat = 1.0
    var scaleY: CGFloat = 1.0
    var tiltRad: Double = 0
    var spriteFlipX: CGFloat = 1.0

    let pokeJump = CGFloat(sin(poke * .pi)) * 10.5
    if poke > 0.12 {
        sprite = CompanionSpriteStore.duoduoActions[.jump] ?? CompanionSpriteStore.duoduoSprites[.done]
        liftY = pokeJump
        scaleX = 1.0 + CGFloat(sin(poke * .pi)) * 0.08
        scaleY = 1.0 + CGFloat(sin(poke * .pi)) * 0.10
        tiltRad = sin(poke * .pi * 2) * 0.12
        spriteFlipX = frame.facing
    } else {
        switch frame.state {
        case .run:
            // True 2-frame fluffy gallop alternating outstretched run & tucked stride!
            let stridePhase = t * 6.8
            let strideBeat = stridePhase.truncatingRemainder(dividingBy: 1.0)
            let useRunPose = strideBeat < 0.64
            if useRunPose {
                sprite = CompanionSpriteStore.duoduoActions[.run] ?? CompanionSpriteStore.duoduoSprites[.working]
                // duoduo_run naturally faces RIGHT (+1)
                spriteFlipX = frame.facing
            } else {
                sprite = CompanionSpriteStore.duoduoSprites[.working] ?? CompanionSpriteStore.duoduoActions[.run]
                // duoduo_working naturally faces slightly LEFT (-1), so invert to match travel direction
                spriteFlipX = -frame.facing
            }
            let hop = CGFloat(abs(sin(stridePhase * .pi)))
            liftY = hop * 4.2
            scaleX = 1.0 + (1.0 - hop) * 0.07 - hop * 0.04
            scaleY = 1.0 - (1.0 - hop) * 0.06 + hop * 0.07
            tiltRad = Double(frame.facing) * (0.04 + Double(sin(stridePhase * .pi * 2)) * 0.06)

        case .jump(let p):
            if p < 0.18 {
                // Anticipation crouch before leaping!
                let c = CGFloat(sin((p / 0.18) * .pi * 0.5))
                sprite = CompanionSpriteStore.duoduoSprites[.working] ?? CompanionSpriteStore.duoduoActions[.jump]
                spriteFlipX = -frame.facing
                scaleX = 1.0 + c * 0.15
                scaleY = 1.0 - c * 0.18
                liftY = -c * 1.4
            } else if p < 0.78 {
                // Joyful mid-air parabolic spring jump!
                let jp = (p - 0.18) / 0.60
                let arc = CGFloat(sin(jp * .pi))
                sprite = CompanionSpriteStore.duoduoActions[.jump] ?? CompanionSpriteStore.duoduoSprites[.done]
                spriteFlipX = frame.facing
                liftY = arc * (isExpanded ? 11.5 : 8.5)
                scaleX = 1.0 - arc * 0.05
                scaleY = 1.0 + arc * 0.09
                tiltRad = Double(frame.facing) * Double(cos(jp * .pi)) * 0.14
            } else {
                // Soft bouncy landing squash
                let lp = (p - 0.78) / 0.22
                let bounce = CGFloat(sin(lp * .pi))
                sprite = CompanionSpriteStore.duoduoActions[.cute] ?? CompanionSpriteStore.duoduoSprites[.done]
                spriteFlipX = 1.0
                scaleX = 1.0 + bounce * 0.14
                scaleY = 1.0 - bounce * 0.14
                liftY = -bounce * 1.0
            }

        case .lick:
            // Seated cozy paw-grooming with cute rhythmic head-dip licking motion!
            sprite = CompanionSpriteStore.duoduoActions[.lick] ?? CompanionSpriteStore.duoduoSprites[.idle]
            spriteFlipX = frame.facing
            let lickCycle = sin(t * 7.6)
            let dip = CGFloat(max(0, lickCycle))
            scaleX = 1.0 + dip * 0.055
            scaleY = 1.0 - dip * 0.055
            tiltRad = Double(frame.facing) * Double(dip) * 0.11

        case .cute:
            // Maximum kawaiiness: front-facing paws-under-chin with adorable rhythmic head-tilt!
            sprite = CompanionSpriteStore.duoduoActions[.cute] ?? CompanionSpriteStore.duoduoSprites[.done]
            spriteFlipX = 1.0
            let sway = sin(t * 3.8)
            let knead = CGFloat(abs(sin(t * 5.6)))
            liftY = knead * 1.6
            scaleX = 1.0 + (1.0 - knead) * 0.04
            scaleY = 1.0 + knead * 0.045
            tiltRad = sway * 0.16

        case .nap:
            sprite = CompanionSpriteStore.duoduoSprites[.idle]
            spriteFlipX = 1.0
            let breath = CGFloat(sin(t * 2.1))
            scaleX = 1.0 + breath * 0.05
            scaleY = 1.0 - breath * 0.045
            tiltRad = sin(t * 1.2) * 0.04

        case .alert(let p):
            // Urgent playful double-jump + eager UwU begging paw-wave!
            let beat = (p * 4.0).truncatingRemainder(dividingBy: 1.0)
            let isJumping = Int(floor(p * 4.0)) % 2 == 0
            if isJumping {
                sprite = CompanionSpriteStore.duoduoActions[.jump] ?? CompanionSpriteStore.duoduoSprites[.attention]
                let arc = CGFloat(sin(beat * .pi))
                liftY = arc * 7.5
                scaleX = 1.0 - arc * 0.04
                scaleY = 1.0 + arc * 0.08
                tiltRad = sin(beat * .pi * 2) * 0.10
                spriteFlipX = frame.facing
            } else {
                sprite = (beat < 0.5)
                    ? (CompanionSpriteStore.duoduoSprites[.attention] ?? CompanionSpriteStore.duoduoActions[.cute])
                    : (CompanionSpriteStore.duoduoActions[.cute] ?? CompanionSpriteStore.duoduoSprites[.attention])
                liftY = CGFloat(abs(sin(beat * .pi * 2))) * 2.5
                tiltRad = sin(beat * .pi * 4) * 0.12
                spriteFlipX = 1.0
            }
        }
    }

    // 1. Subtle warm sakura-gold rim shimmer along the bottom edge right above Duoduo
    let shimmerColor: Color = switch mood {
    case .idle: Color(red: 1.0, green: 0.78, blue: 0.85)
    case .working: Color(red: 1.0, green: 0.82, blue: 0.52)
    case .attention: Color(red: 1.0, green: 0.36, blue: 0.44)
    case .done: Color(red: 0.42, green: 0.96, blue: 0.74)
    }
    let rimStart = max(sampler.xLeft + sampler.radius, cx - 44)
    let rimEnd = min(sampler.xRight - sampler.radius, cx + 44)
    if rimEnd > rimStart {
        var rim = Path()
        rim.move(to: CGPoint(x: rimStart, y: sampler.yBottom + 0.5))
        rim.addLine(to: CGPoint(x: rimEnd, y: sampler.yBottom + 0.5))
        ctx.stroke(
            rim,
            with: .linearGradient(
                Gradient(colors: [.clear, shimmerColor.opacity(0.68), .clear]),
                startPoint: CGPoint(x: rimStart, y: sampler.yBottom),
                endPoint: CGPoint(x: rimEnd, y: sampler.yBottom)
            ),
            style: StrokeStyle(lineWidth: 2.2, lineCap: .round)
        )
    }

    // 2. Soft grounding paw shadow directly below Duoduo (shrinks slightly when she jumps!)
    let shadowScale = max(0.45, 1.0 - liftY / 20.0)
    let shadowW = catSize * 0.62 * shadowScale
    let shadowH = 3.6 * shadowScale
    ctx.fill(
        Path(ellipseIn: CGRect(x: cx - shadowW * 0.5, y: groundY - shadowH * 0.5, width: shadowW, height: shadowH)),
        with: .color(Color.black.opacity(0.26 * Double(shadowScale)))
    )

    // 3. Trailing tiny pastel pink paw prints & dust puffs while running!
    if case .run = frame.state {
        for idx in 1...4 {
            let lag = CGFloat(idx) * 14.0
            let px = cx - frame.facing * lag
            guard px >= xMin - 4 && px <= xMax + 4 else { continue }
            let py = groundY - 2.0 + (idx % 2 == 0 ? 1.2 : -1.2)
            let fade = Double(1.0 - CGFloat(idx) / 5.2) * 0.85
            let pawCol = Color(red: 1.0, green: 0.62, blue: 0.74).opacity(fade)
            ctx.fill(Path(ellipseIn: CGRect(x: px - 2.2, y: py - 1.2, width: 4.4, height: 3.2)), with: .color(pawCol))
            for toe in [(-2.0, -2.5), (0.0, -3.2), (2.0, -2.5)] {
                ctx.fill(
                    Path(ellipseIn: CGRect(x: px + CGFloat(toe.0) - 0.9, y: py + CGFloat(toe.1) - 0.9, width: 1.8, height: 1.8)),
                    with: .color(pawCol)
                )
            }
        }
        // Soft miniature white dust puffs behind hind paws
        for dIdx in 0..<2 {
            let phase = (t * 4.5 + Double(dIdx) * 0.5).truncatingRemainder(dividingBy: 1.0)
            let dx = cx - frame.facing * (10 + CGFloat(phase) * 14)
            let dy = groundY - 3 - CGFloat(phase) * 5
            let dr = 2.0 + CGFloat(phase) * 2.2
            ctx.fill(
                Path(ellipseIn: CGRect(x: dx - dr, y: dy - dr, width: dr * 2, height: dr * 2)),
                with: .color(Color.white.opacity((1.0 - phase) * 0.62))
            )
        }
    }

    // 4. Fluttering pastel butterfly / golden sparkle Duoduo chases during Run & Jump!
    if frame.showButterfly {
        let bx = xMin + frame.butterflyNormX * span
        let by = groundY - 12 - frame.butterflyLift
        let wingBeat = abs(sin(t * 16.0))
        let wingW = CGFloat(2.2 + wingBeat * 3.0)
        let bColor = Color(red: 1.0, green: 0.78, blue: 0.42)
        let bPink = Color(red: 1.0, green: 0.58, blue: 0.78)
        // Soft glow
        ctx.fill(
            Path(ellipseIn: CGRect(x: bx - 7, y: by - 6, width: 14, height: 12)),
            with: .radialGradient(
                Gradient(colors: [bColor.opacity(0.45), .clear]),
                center: CGPoint(x: bx, y: by),
                startRadius: 1,
                endRadius: 7
            )
        )
        // Twin fluttering butterfly wings
        ctx.fill(Path(ellipseIn: CGRect(x: bx - wingW, y: by - 3.0, width: wingW, height: 4.2)), with: .color(bPink.opacity(0.95)))
        ctx.fill(Path(ellipseIn: CGRect(x: bx, y: by - 3.0, width: wingW, height: 4.2)), with: .color(bColor.opacity(0.95)))
        ctx.fill(Path(ellipseIn: CGRect(x: bx - 0.8, y: by - 2.5, width: 1.6, height: 5.0)), with: .color(.white))
    }

    // 5. Render Duoduo crisp die-cut sprite!
    let spriteCenterY = groundY - catSize * 0.48 - liftY
    if let img = sprite {
        let resolved = ctx.resolve(Image(nsImage: img))
        ctx.drawLayer { layer in
            layer.translateBy(x: cx, y: spriteCenterY)
            layer.rotate(by: .radians(tiltRad))
            layer.scaleBy(x: spriteFlipX * scaleX, y: scaleY)
            layer.draw(resolved, in: CGRect(x: -catSize * 0.5, y: -catSize * 0.5, width: catSize, height: catSize))
        }
    }

    // 6. Action-specific adorable foreground VFX!
    switch frame.state {
    case .jump(let p) where p >= 0.42 && p <= 0.85:
        // Golden & pink star burst right where Duoduo bats the butterfly!
        let bp = CGFloat((p - 0.42) / 0.43)
        let burstCenter = CGPoint(x: cx + frame.facing * 8, y: spriteCenterY - catSize * 0.36)
        for i in 0..<5 {
            let ang = Double(i) * (.pi * 2.0 / 5.0) + 0.3
            let dist = 4.0 + bp * 11.0
            let sx = burstCenter.x + CGFloat(cos(ang)) * dist
            let sy = burstCenter.y + CGFloat(sin(ang)) * dist
            let sr: CGFloat = (1.0 - bp * 0.45) * 3.0
            let col = i % 2 == 0 ? Color(red: 1.0, green: 0.82, blue: 0.34) : Color(red: 1.0, green: 0.56, blue: 0.76)
            drawMiniCatSparkle(ctx: &ctx, center: CGPoint(x: sx, y: sy), radius: sr, color: col.opacity(Double(1.0 - bp)))
        }

    case .lick:
        // Twinkling cleanliness sparkles popping gently near her raised paw!
        for i in 0..<3 {
            let phase = (t * 1.4 + Double(i) * 0.33).truncatingRemainder(dividingBy: 1.0)
            let sx = cx + frame.facing * (7 + CGFloat(i) * 3.5) + CGFloat(sin(phase * .pi * 2)) * 2.5
            let sy = spriteCenterY - 2 - CGFloat(phase) * 11
            let alpha = sin(phase * .pi) * 0.95
            let col = i == 1 ? Color(red: 1.0, green: 0.64, blue: 0.78) : Color(red: 1.0, green: 0.92, blue: 0.58)
            drawMiniCatSparkle(ctx: &ctx, center: CGPoint(x: sx, y: sy), radius: 2.6, color: col.opacity(alpha))
        }

    case .cute:
        // Floating pastel-pink hearts & sparkles rising around her tilted head!
        for i in 0..<3 {
            let phase = (t * 1.15 + Double(i) * 0.34).truncatingRemainder(dividingBy: 1.0)
            let offsetX = CGFloat(i - 1) * 11.0 + CGFloat(sin(phase * .pi * 2 + Double(i))) * 2.2
            let hx = cx + offsetX
            let hy = spriteCenterY - catSize * 0.32 - CGFloat(phase) * 10.0
            let alpha = sin(phase * .pi) * 0.95
            if i == 1 {
                drawMiniCatSparkle(ctx: &ctx, center: CGPoint(x: hx, y: hy), radius: 2.9, color: Color(red: 1.0, green: 0.86, blue: 0.42).opacity(alpha))
            } else {
                drawMiniPinkHeart(ctx: &ctx, center: CGPoint(x: hx, y: hy), size: 5.5, color: Color(red: 1.0, green: 0.44, blue: 0.66).opacity(alpha))
            }
        }

    case .nap:
        // Soft floating zZz above napping Duoduo
        for i in 0..<2 {
            let phase = (t * 0.55 + Double(i) * 0.5).truncatingRemainder(dividingBy: 1.0)
            let zx = cx + 11 + CGFloat(phase) * 7
            let zy = spriteCenterY - 4 - CGFloat(phase) * 10
            let zText = Text("z")
                .font(.system(size: 7.5 + CGFloat(i) * 1.6, weight: .bold, design: .rounded))
                .foregroundStyle(Color(red: 0.86, green: 0.90, blue: 1.0).opacity(sin(phase * .pi) * 0.88))
            ctx.draw(zText, at: CGPoint(x: zx, y: zy))
        }

    case .alert:
        // Pulsing coral attention ring + Duoduo's signature "盯" & red "!" badge!
        let p = CGFloat((t * 1.8).truncatingRemainder(dividingBy: 1.0))
        let r = 11 + p * 12
        ctx.stroke(
            Path(ellipseIn: CGRect(x: cx - r, y: spriteCenterY - r * 0.8, width: r * 2, height: r * 1.6)),
            with: .color(Color(red: 1.0, green: 0.34, blue: 0.42).opacity(Double(1.0 - p) * 0.72)),
            lineWidth: 1.35
        )
        // Red "!" badge at top-right of her ear
        let bx = cx + catSize * 0.44
        let by = spriteCenterY - catSize * 0.34
        let br: CGFloat = 5.2
        ctx.fill(Path(ellipseIn: CGRect(x: bx - br, y: by - br, width: br * 2, height: br * 2)), with: .color(Color(red: 1.0, green: 0.28, blue: 0.34)))
        ctx.stroke(Path(ellipseIn: CGRect(x: bx - br, y: by - br, width: br * 2, height: br * 2)), with: .color(.white), lineWidth: 1.0)
        ctx.draw(
            Text("!").font(.system(size: 7.5, weight: .black, design: .rounded)).foregroundStyle(.white),
            at: CGPoint(x: bx, y: by)
        )

    default:
        break
    }

    // Extra celebratory hearts when Done or Poked!
    if mood == .done || poke > 0.08 {
        let count = poke > 0.08 ? 4 : 2
        for i in 0..<count {
            let phase = (t * 1.45 + Double(i) * (1.0 / Double(count))).truncatingRemainder(dividingBy: 1.0)
            let hx = cx + CGFloat(sin(Double(i) * 2.1 + t * 2.0)) * 13.0
            let hy = spriteCenterY - catSize * 0.25 - CGFloat(phase) * 12.0
            drawMiniPinkHeart(
                ctx: &ctx,
                center: CGPoint(x: hx, y: hy),
                size: 5.2,
                color: Color(red: 1.0, green: 0.46, blue: 0.68).opacity(sin(phase * .pi) * 0.90)
            )
        }
    }
    _ = islandRect
}

private func drawMiniCatSparkle(ctx: inout GraphicsContext, center: CGPoint, radius r: CGFloat, color: Color) {
    var star = Path()
    star.move(to: CGPoint(x: center.x, y: center.y - r))
    star.addQuadCurve(to: CGPoint(x: center.x + r, y: center.y), control: center)
    star.addQuadCurve(to: CGPoint(x: center.x, y: center.y + r), control: center)
    star.addQuadCurve(to: CGPoint(x: center.x - r, y: center.y), control: center)
    star.addQuadCurve(to: CGPoint(x: center.x, y: center.y - r), control: center)
    star.closeSubpath()
    ctx.fill(star, with: .color(color))
}

private func drawMiniPinkHeart(ctx: inout GraphicsContext, center: CGPoint, size s: CGFloat, color: Color) {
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
