import AppKit
import SwiftUI

enum DuoduoActionKey: String {
    case run = "duoduo_run"
    case lick = "duoduo_lick"
    case jump = "duoduo_jump"
    case cute = "duoduo_cute"
}

enum CompanionSpriteStore {
    static let duoduoSprites: [IslandMood: NSImage] = loadSet(prefix: "duoduo")
    static let duoduoActions: [DuoduoActionKey: NSImage] = {
        var map: [DuoduoActionKey: NSImage] = [:]
        for key in [DuoduoActionKey.run, .lick, .jump, .cute] {
            if let img = loadImage(named: key.rawValue) {
                map[key] = img
            }
        }
        return map
    }()
    static let gptSprites: [IslandMood: NSImage] = loadSet(prefix: "gpt")
    static let geminiSprites: [IslandMood: NSImage] = loadSet(prefix: "gemini")
    static let claudeSprites: [IslandMood: NSImage] = loadSet(prefix: "claude")
    static let whaleSprites: [IslandMood: NSImage] = loadSet(prefix: "whale")

    private static func loadSet(prefix: String) -> [IslandMood: NSImage] {
        var map: [IslandMood: NSImage] = [:]
        let names: [(IslandMood, String)] = [
            (.idle, "\(prefix)_idle"),
            (.working, "\(prefix)_working"),
            (.attention, "\(prefix)_attention"),
            (.done, "\(prefix)_done")
        ]
        for (mood, name) in names {
            if let img = loadImage(named: name) {
                map[mood] = img
            }
        }
        return map
    }

    private static func loadImage(named name: String) -> NSImage? {
        // 1. Installed .app bundle Resources/
        if let url = Bundle.main.url(forResource: name, withExtension: "png"),
           let img = NSImage(contentsOf: url) {
            return img
        }
        // 2. Embedded SwiftPM resource bundle inside .app/Contents/Resources/
        if let resourceURL = Bundle.main.resourceURL {
            let nested = resourceURL
                .appendingPathComponent("AINotchIsland_AINotchIsland.bundle", isDirectory: true)
                .appendingPathComponent("\(name).png")
            if let img = NSImage(contentsOf: nested) {
                return img
            }
        }
        // 3. SwiftPM Bundle.module (for swift build / CLI preview runs)
        if let url = Bundle.module.url(forResource: name, withExtension: "png"),
           let img = NSImage(contentsOf: url) {
            return img
        }
        return nil
    }
}

struct CompanionRendererView: View {
    let theme: IslandTheme
    let mood: IslandMood
    let size: CGFloat
    var stageWidth: CGFloat? = nil
    var isCompactStage: Bool = false
    var allowExcursionHandoff: Bool = false
    var pokeNonce: Int = 0
    var staticTime: Double? = nil

    @State private var lastPokeTime: TimeInterval = 0
    @State private var lastBoxArrivalTime: TimeInterval = -100
    @State private var wasUrgentRecall: Bool = false

    var body: some View {
        let effectiveWidth = stageWidth ?? size
        Group {
            if let staticTime {
                canvasView(time: staticTime, pokeAge: 99, arrivalAge: 99)
            } else {
                TimelineView(.animation(minimumInterval: mood == .idle ? 1.0 / 24.0 : 1.0 / 50.0, paused: false)) { timeline in
                    let now = timeline.date.timeIntervalSinceReferenceDate
                    let pokeAge = now - lastPokeTime
                    let arrivalAge = now - lastBoxArrivalTime
                    canvasView(time: now, pokeAge: pokeAge, arrivalAge: arrivalAge)
                }
            }
        }
        .frame(width: effectiveWidth, height: size)
        .onChange(of: pokeNonce) { _, _ in
            lastPokeTime = Date().timeIntervalSinceReferenceDate
        }
        .onChange(of: mood) { oldMood, newMood in
            // Smooth elastic pop-in + ripple splash whenever recalled urgently to box on Attention
            // or returning home from a Working excursion!
            if allowExcursionHandoff && (newMood == .attention || (oldMood == .working && newMood != .working)) {
                wasUrgentRecall = (newMood == .attention)
                lastBoxArrivalTime = Date().timeIntervalSinceReferenceDate
            }
        }
    }

    private func canvasView(time: Double, pokeAge: Double, arrivalAge: Double) -> some View {
        Canvas(opaque: false, rendersAsynchronously: false) { ctx, canvasSize in
            let s = min(canvasSize.width, canvasSize.height)
            let w = canvasSize.width
            let patrolSpan = max(0, (w - s) * 0.44)
            let pokeBoost = (pokeAge >= 0 && pokeAge < 0.95) ? (1.0 - pokeAge / 0.95) : 0.0

            let isAwayOnExcursion = allowExcursionHandoff
                && IslandExcursionClock.hidesLeftWingPet(at: time, mood: mood, theme: theme)

            // Detect either scheduled lap-return landing OR urgent mood-change recall landing!
            let clockLanding = allowExcursionHandoff
                ? IslandExcursionClock.landingBounceProgress(at: time, mood: mood)
                : nil
            let moodArrivalDur = 0.68
            let moodLanding: Double? = (allowExcursionHandoff && arrivalAge >= 0 && arrivalAge < moodArrivalDur)
                ? (arrivalAge / moodArrivalDur)
                : nil
            let landingP = moodLanding ?? clockLanding
            let isUrgentLanding = (moodLanding != nil && wasUrgentRecall)

            let patrolScale: CGFloat = allowExcursionHandoff
                ? IslandExcursionClock.leftWingPatrolScale(at: time, mood: mood)
                : 1.0
            let effectivePatrolSpan = (moodLanding != nil) ? 0 : (patrolSpan * patrolScale)

            if isAwayOnExcursion {
                drawLeftWingAwayHome(ctx: &ctx, theme: theme, w: w, s: s, t: time, mood: mood, poke: pokeBoost)
            } else if let lp = landingP {
                // Smooth elastic jelly-squash landing bounce & expanding ripple burst dead-center inside the left box!
                let damp = exp(-lp * 4.2)
                let jelly = sin(lp * .pi * 2.5) * damp
                let scaleX = 1.0 + CGFloat(jelly * 0.24)
                let scaleY = 1.0 - CGFloat(jelly * 0.22)
                let dropY = CGFloat((1.0 - min(1.0, lp * 4.0)) * -3.5) + CGFloat(max(0, jelly) * 2.0)

                // Soft glowing arrival backdrop ripple centered directly on the landed pet
                drawBoxArrivalBackdrop(ctx: &ctx, cx: w * 0.5, cy: s * 0.54, s: s, progress: lp, theme: theme, isUrgent: isUrgentLanding)

                ctx.drawLayer { landLayer in
                    landLayer.translateBy(x: w * 0.5, y: s * 0.56 + dropY)
                    landLayer.scaleBy(x: scaleX, y: scaleY)
                    landLayer.translateBy(x: -w * 0.5, y: -s * 0.56)
                    drawActiveCompanion(ctx: &landLayer, w: w, s: s, patrolSpan: effectivePatrolSpan, t: time, poke: pokeBoost)
                }

                // Foreground theme-matched sparkle / heart / pixel / splash burst!
                drawBoxArrivalParticles(ctx: &ctx, cx: w * 0.5, cy: s * 0.50, s: s, progress: lp, theme: theme, isUrgent: isUrgentLanding)
            } else {
                drawActiveCompanion(ctx: &ctx, w: w, s: s, patrolSpan: effectivePatrolSpan, t: time, poke: pokeBoost)
            }

            if pokeBoost > 0.02 {
                drawPokeParticles(ctx: &ctx, cx: w * 0.5, s: s, progress: 1.0 - pokeBoost, theme: theme)
            }
        }
    }

    private func drawActiveCompanion(ctx: inout GraphicsContext, w: CGFloat, s: CGFloat, patrolSpan: CGFloat, t: Double, poke: Double) {
        switch theme {
        case .minimalCat:
            drawMinimalCat(ctx: &ctx, w: w, s: s, patrolSpan: patrolSpan, t: t, mood: mood, poke: poke)
        case .pixelPet:
            drawPixelShiba(ctx: &ctx, w: w, s: s, patrolSpan: patrolSpan, t: t, mood: mood, poke: poke)
        case .mochiGhost:
            drawMochiGhost(ctx: &ctx, w: w, s: s, patrolSpan: patrolSpan, t: t, mood: mood, poke: poke)
        case .appleAura:
            drawAppleAura(ctx: &ctx, w: w, s: s, patrolSpan: patrolSpan, t: t, mood: mood, poke: poke)
        case .deepseekWhale:
            drawDeepSeekWhale(ctx: &ctx, w: w, s: s, patrolSpan: patrolSpan, t: t, mood: mood, poke: poke)
        }
    }

    private func arrivalColors(for theme: IslandTheme, isUrgent: Bool) -> (Color, Color) {
        if isUrgent {
            return (Color(red: 1.0, green: 0.34, blue: 0.42), Color(red: 1.0, green: 0.80, blue: 0.34))
        }
        switch theme {
        case .minimalCat: return (Color(red: 1.0, green: 0.56, blue: 0.74), Color(red: 1.0, green: 0.84, blue: 0.44))
        case .pixelPet: return (Color(red: 0.94, green: 0.96, blue: 1.0), Color(red: 0.68, green: 0.72, blue: 0.80))
        case .mochiGhost: return (Color(red: 0.36, green: 0.58, blue: 1.0), Color(red: 0.74, green: 0.48, blue: 1.0))
        case .appleAura: return (Color(red: 0.98, green: 0.62, blue: 0.34), Color(red: 1.0, green: 0.84, blue: 0.52))
        case .deepseekWhale: return (Color(red: 0.26, green: 0.86, blue: 1.0), Color(red: 0.34, green: 0.54, blue: 1.0))
        }
    }

    private func drawBoxArrivalBackdrop(ctx: inout GraphicsContext, cx: CGFloat, cy: CGFloat, s: CGFloat, progress p: Double, theme: IslandTheme, isUrgent: Bool) {
        let (c1, c2) = arrivalColors(for: theme, isUrgent: isUrgent)
        let fade = pow(1.0 - p, 1.25)

        // Warm soft landing flash bloom
        let bloomR = s * (0.36 + CGFloat(p) * 0.44)
        ctx.fill(
            Path(ellipseIn: CGRect(x: cx - bloomR * 1.25, y: cy - bloomR * 0.82, width: bloomR * 2.5, height: bloomR * 1.64)),
            with: .radialGradient(
                Gradient(colors: [c1.opacity(fade * 0.46), c2.opacity(fade * 0.18), .clear]),
                center: CGPoint(x: cx, y: cy),
                startRadius: 1,
                endRadius: bloomR * 1.25
            )
        )

        // Dual expanding glass ripple rings
        for ring in 0..<2 {
            let rp = min(1.0, max(0.0, p * 1.25 - Double(ring) * 0.18))
            guard rp > 0 else { continue }
            let r = s * (0.20 + CGFloat(rp) * 0.52)
            let ringFade = (1.0 - rp) * (ring == 0 ? 0.86 : 0.58)
            ctx.stroke(
                Path(ellipseIn: CGRect(x: cx - r * 1.18, y: cy - r * 0.72, width: r * 2.36, height: r * 1.44)),
                with: .color((ring == 0 ? c1 : c2).opacity(ringFade)),
                lineWidth: ring == 0 ? 1.5 : 1.0
            )
        }
    }

    private func drawBoxArrivalParticles(ctx: inout GraphicsContext, cx: CGFloat, cy: CGFloat, s: CGFloat, progress p: Double, theme: IslandTheme, isUrgent: Bool) {
        let (c1, c2) = arrivalColors(for: theme, isUrgent: isUrgent)
        let fade = sin(min(1.0, p) * .pi)
        guard fade > 0.04 else { return }

        for i in 0..<6 {
            let ang = Double(i) * (.pi * 2.0 / 6.0) - .pi * 0.35 + p * 0.35
            let dist = s * (0.26 + CGFloat(p) * 0.48)
            let px = cx + CGFloat(cos(ang)) * dist * 1.25
            let py = cy + CGFloat(sin(ang)) * dist * 0.75 - CGFloat(p) * 2.5
            let col = (i % 2 == 0 ? c1 : c2).opacity(fade * 0.94)

            if theme == .deepseekWhale && !isUrgent && i % 2 == 0 {
                // Shimmering ocean water-splash bubble
                let br: CGFloat = 2.0 * CGFloat(1.0 - p * 0.3)
                ctx.fill(Path(ellipseIn: CGRect(x: px - br, y: py - br, width: br * 2, height: br * 2)), with: .color(c1.opacity(fade * 0.32)))
                ctx.stroke(Path(ellipseIn: CGRect(x: px - br, y: py - br, width: br * 2, height: br * 2)), with: .color(Color.white.opacity(fade * 0.88)), lineWidth: 0.75)
            } else if theme == .minimalCat && i % 2 == 0 {
                // Cute mini heart splash
                let hs: CGFloat = 4.6 * CGFloat(1.0 - p * 0.3)
                var h = Path()
                h.move(to: CGPoint(x: px, y: py + hs * 0.45))
                h.addCurve(to: CGPoint(x: px - hs * 0.55, y: py - hs * 0.15), control1: CGPoint(x: px - hs * 0.48, y: py + hs * 0.20), control2: CGPoint(x: px - hs * 0.62, y: py - hs * 0.02))
                h.addArc(center: CGPoint(x: px - hs * 0.27, y: py - hs * 0.18), radius: hs * 0.28, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
                h.addArc(center: CGPoint(x: px + hs * 0.27, y: py - hs * 0.18), radius: hs * 0.28, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
                h.addCurve(to: CGPoint(x: px, y: py + hs * 0.45), control1: CGPoint(x: px + hs * 0.62, y: py - hs * 0.02), control2: CGPoint(x: px + hs * 0.48, y: py + hs * 0.20))
                h.closeSubpath()
                ctx.fill(h, with: .color(col))
            } else {
                // Crisp 4-point arrival star sparkle
                let sr: CGFloat = 2.8 * CGFloat(1.0 - p * 0.35)
                var star = Path()
                star.move(to: CGPoint(x: px, y: py - sr))
                star.addQuadCurve(to: CGPoint(x: px + sr, y: py), control: CGPoint(x: px, y: py))
                star.addQuadCurve(to: CGPoint(x: px, y: py + sr), control: CGPoint(x: px, y: py))
                star.addQuadCurve(to: CGPoint(x: px - sr, y: py), control: CGPoint(x: px, y: py))
                star.addQuadCurve(to: CGPoint(x: px, y: py - sr), control: CGPoint(x: px, y: py))
                star.closeSubpath()
                ctx.fill(star, with: .color(col))
            }
        }
    }

    // MARK: - Shared Lively Pet Motion Solver

    private struct PetMotion {
        let offsetX: CGFloat
        let offsetY: CGFloat
        let scaleX: CGFloat
        let scaleY: CGFloat
        let tiltRad: Double
        let facing: CGFloat
        let isSecondaryBeat: Bool
    }

    private func computePetMotion(t: Double, s: CGFloat, patrolSpan: CGFloat, mood: IslandMood, poke: Double) -> PetMotion {
        let pokeJump = -CGFloat(sin(poke * .pi)) * s * 0.14
        let pokeScale = 1.0 + CGFloat(sin(poke * .pi)) * 0.10

        switch mood {
        case .idle:
            // Cozy visible breathing + gentle rocking + periodic stretch wiggle every 5s
            let breath = CGFloat(sin(t * 2.1))
            let stretchCycle = t.truncatingRemainder(dividingBy: 5.2)
            let stretchPulse: CGFloat = (stretchCycle > 4.4) ? CGFloat(sin((stretchCycle - 4.4) / 0.8 * .pi)) : 0
            let driftX = patrolSpan > 0 ? CGFloat(sin(t * 0.75)) * min(patrolSpan * 0.25, 3.0) : 0
            return PetMotion(
                offsetX: driftX,
                offsetY: breath * s * 0.024 - stretchPulse * s * 0.04 + pokeJump,
                scaleX: (1.0 + breath * 0.05 + stretchPulse * 0.07) * pokeScale,
                scaleY: (1.0 - breath * 0.045 - stretchPulse * 0.05) * pokeScale,
                tiltRad: Double(sin(t * 1.4)) * 0.075,
                facing: 1.0,
                isSecondaryBeat: false
            )

        case .working:
            // Active bouncy patrol across the left wing with smooth direction flips!
            let walkAngle = t * 1.55
            let rawPos = CGFloat(sin(walkAngle))
            let velocity = cos(walkAngle)
            let offsetX = patrolSpan > 0 ? rawPos * patrolSpan : CGFloat(sin(t * 3.2)) * s * 0.045
            let facing: CGFloat = patrolSpan > 1.5 ? (velocity >= 0 ? 1.0 : -1.0) : 1.0

            let step = CGFloat(abs(sin(t * 9.2)))
            let hopY = -step * s * 0.135
            let sqX = 1.0 + (1.0 - step) * 0.08 - step * 0.055
            let sqY = 1.0 - (1.0 - step) * 0.07 + step * 0.085
            let tilt = Double(sin(t * 9.2)) * 0.13
            return PetMotion(
                offsetX: offsetX,
                offsetY: hopY + pokeJump,
                scaleX: sqX * pokeScale,
                scaleY: sqY * pokeScale,
                tiltRad: tilt,
                facing: facing,
                isSecondaryBeat: Int(floor(t * 4.6)) % 2 == 1
            )

        case .attention:
            // Urgent "boing-boing... shimmy..." double-hop so you can't miss it!
            let cycle = t.truncatingRemainder(dividingBy: 1.28)
            let hop: CGFloat
            let tilt: Double
            let waveBeat: Bool
            if cycle < 0.34 {
                hop = CGFloat(sin((cycle / 0.34) * .pi))
                tilt = -0.18 * Double(hop)
                waveBeat = true
            } else if cycle < 0.66 {
                hop = CGFloat(sin(((cycle - 0.34) / 0.32) * .pi)) * 0.85
                tilt = 0.18 * Double(hop)
                waveBeat = true
            } else {
                hop = 0
                tilt = sin((cycle - 0.66) * 26.0) * 0.10
                waveBeat = false
            }
            let sqX = 1.0 - hop * 0.07 + (hop == 0 ? 0.05 : 0)
            let sqY = 1.0 + hop * 0.10 - (hop == 0 ? 0.04 : 0)
            return PetMotion(
                offsetX: CGFloat(sin(t * 10.0)) * min(patrolSpan * 0.25, 2.5),
                offsetY: -hop * s * 0.175 + pokeJump,
                scaleX: sqX * pokeScale,
                scaleY: sqY * pokeScale,
                tiltRad: tilt,
                facing: 1.0,
                isSecondaryBeat: waveBeat
            )

        case .done:
            // Joyful rhythmic celebration dance with bouncy squash-and-stretch!
            let beat = CGFloat(abs(sin(t * 6.4)))
            let swayX = patrolSpan > 0 ? CGFloat(sin(t * 3.2)) * min(patrolSpan * 0.55, 6.5) : CGFloat(sin(t * 3.2)) * s * 0.03
            let sqX = 1.0 + (1.0 - beat) * 0.09 - beat * 0.05
            let sqY = 1.0 - (1.0 - beat) * 0.07 + beat * 0.095
            let tilt = Double(sin(t * 6.4)) * 0.16
            return PetMotion(
                offsetX: swayX,
                offsetY: -beat * s * 0.14 + pokeJump,
                scaleX: sqX * pokeScale,
                scaleY: sqY * pokeScale,
                tiltRad: tilt,
                facing: 1.0,
                isSecondaryBeat: Int(floor(t * 3.2)) % 2 == 1
            )
        }
    }

    // MARK: - Cozy Left-Wing Home Markers While Pet Is Out Running Laps Around the Island

    private func drawLeftWingAwayHome(ctx: inout GraphicsContext, theme: IslandTheme, w: CGFloat, s: CGFloat, t: Double, mood: IslandMood, poke: Double) {
        switch theme {
        case .minimalCat:
            drawDuoduoCozyNest(ctx: &ctx, w: w, s: s, t: t, mood: mood, poke: poke)

        case .pixelPet:
            // Authentic slowly-rotating monochrome OpenAI 6-loop hexagonal blossom knot logo
            let cx = w * 0.5
            let cy = s * 0.52
            ctx.fill(
                Path(ellipseIn: CGRect(x: cx - 12.5, y: cy - 10.5, width: 25, height: 21)),
                with: .radialGradient(Gradient(colors: [Color.white.opacity(0.24), .clear]), center: CGPoint(x: cx, y: cy), startRadius: 1, endRadius: 12.5)
            )
            let rot = t * 0.62
            let petalR: CGFloat = 3.55
            let centerDist: CGFloat = 3.55
            ctx.drawLayer { layer in
                layer.translateBy(x: cx, y: cy)
                layer.rotate(by: .radians(rot))
                for i in 0..<6 {
                    let ang = Double(i) * (.pi / 3.0)
                    layer.drawLayer { pLayer in
                        pLayer.rotate(by: .radians(ang))
                        // Rounded hexagonal interlocking loop (OpenAI blossom silhouette)
                        var loop = Path()
                        loop.move(to: CGPoint(x: -1.4, y: -2.0))
                        loop.addLine(to: CGPoint(x: 2.3, y: -2.0))
                        loop.addArc(
                            center: CGPoint(x: 2.3, y: -centerDist - 1.25),
                            radius: petalR * 0.78,
                            startAngle: .degrees(90),
                            endAngle: .degrees(-120),
                            clockwise: true
                        )
                        loop.addLine(to: CGPoint(x: -1.4, y: -2.0))
                        pLayer.stroke(
                            loop,
                            with: .color(Color.white.opacity(0.92)),
                            style: StrokeStyle(lineWidth: 1.28, lineCap: .round, lineJoin: .round)
                        )
                    }
                }
            }

        case .mochiGhost:
            // Glowing Google Gemini iridescent blue-violet curved 4-point sparkle logo
            let cx = w * 0.5
            let cy = s * 0.52
            let pulse = CGFloat(1.0 + sin(t * 2.8) * 0.08)
            ctx.fill(
                Path(ellipseIn: CGRect(x: cx - 13, y: cy - 11, width: 26, height: 22)),
                with: .radialGradient(
                    Gradient(colors: [Color(red: 0.44, green: 0.56, blue: 1.0).opacity(0.36), Color(red: 0.72, green: 0.44, blue: 1.0).opacity(0.18), .clear]),
                    center: CGPoint(x: cx, y: cy),
                    startRadius: 1,
                    endRadius: 13
                )
            )
            let r: CGFloat = 8.2 * pulse
            var gem = Path()
            gem.move(to: CGPoint(x: cx, y: cy - r))
            gem.addQuadCurve(to: CGPoint(x: cx + r, y: cy), control: CGPoint(x: cx + r * 0.14, y: cy - r * 0.14))
            gem.addQuadCurve(to: CGPoint(x: cx, y: cy + r), control: CGPoint(x: cx + r * 0.14, y: cy + r * 0.14))
            gem.addQuadCurve(to: CGPoint(x: cx - r, y: cy), control: CGPoint(x: cx - r * 0.14, y: cy + r * 0.14))
            gem.addQuadCurve(to: CGPoint(x: cx, y: cy - r), control: CGPoint(x: cx - r * 0.14, y: cy - r * 0.14))
            gem.closeSubpath()
            ctx.fill(
                gem,
                with: .linearGradient(
                    Gradient(colors: [Color(red: 0.30, green: 0.62, blue: 1.0), Color(red: 0.58, green: 0.44, blue: 1.0), Color(red: 0.86, green: 0.48, blue: 1.0)]),
                    startPoint: CGPoint(x: cx - r, y: cy - r),
                    endPoint: CGPoint(x: cx + r, y: cy + r)
                )
            )
            ctx.stroke(gem, with: .color(Color.white.opacity(0.45)), lineWidth: 0.6)
            // Satellite mini sparkle
            drawSparkleStar(ctx: &ctx, center: CGPoint(x: cx + 7.2, y: cy - 5.4), radius: 2.3, color: Color(red: 0.82, green: 0.88, blue: 1.0).opacity(0.85), t: t * 1.4)

        case .appleAura:
            // Slowly rotating Claude warm terracotta starburst emblem while she glides around the island
            let cx = w * 0.5
            let cy = s * 0.52
            ctx.fill(
                Path(ellipseIn: CGRect(x: cx - 12, y: cy - 10, width: 24, height: 20)),
                with: .radialGradient(Gradient(colors: [Color(red: 0.98, green: 0.62, blue: 0.34).opacity(0.32), .clear]), center: CGPoint(x: cx, y: cy), startRadius: 1, endRadius: 12)
            )
            let rot = t * 1.1
            for i in 0..<8 {
                let ang = rot + Double(i) * (.pi / 4.0)
                var ray = Path()
                ray.move(to: CGPoint(x: cx + CGFloat(cos(ang)) * 2.0, y: cy + CGFloat(sin(ang)) * 2.0))
                ray.addLine(to: CGPoint(x: cx + CGFloat(cos(ang)) * 6.8, y: cy + CGFloat(sin(ang)) * 6.8))
                ctx.stroke(ray, with: .color(Color(red: 1.0, green: 0.72, blue: 0.42).opacity(0.88)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
            }

        case .deepseekWhale:
            // Authentic DeepSeek smiling blue whale logo gently bobbing inside the left wing!
            let cx = w * 0.5
            let cy = s * 0.54 + CGFloat(sin(t * 2.6)) * 1.0
            let glowR: CGFloat = 13.0
            ctx.fill(
                Path(ellipseIn: CGRect(x: cx - glowR, y: cy - glowR * 0.75, width: glowR * 2, height: glowR * 1.50)),
                with: .radialGradient(
                    Gradient(colors: [Color(red: 0.28, green: 0.52, blue: 1.0).opacity(0.38), Color(red: 0.22, green: 0.82, blue: 1.0).opacity(0.16), .clear]),
                    center: CGPoint(x: cx, y: cy),
                    startRadius: 1,
                    endRadius: glowR
                )
            )
            ctx.drawLayer { wl in
                wl.translateBy(x: cx, y: cy)
                // Plump DeepSeek whale silhouette facing right with upturned twin tail fluke on the upper-left
                var body = Path()
                body.move(to: CGPoint(x: -5.2, y: 2.2))
                // Left tail stalk rising into twin fluke
                body.addCurve(to: CGPoint(x: -8.6, y: -3.2), control1: CGPoint(x: -7.4, y: 1.2), control2: CGPoint(x: -7.8, y: -1.4))
                body.addQuadCurve(to: CGPoint(x: -5.8, y: -3.8), control: CGPoint(x: -8.0, y: -5.2))
                body.addQuadCurve(to: CGPoint(x: -3.6, y: -5.4), control: CGPoint(x: -5.0, y: -5.2))
                body.addQuadCurve(to: CGPoint(x: -4.2, y: -1.2), control: CGPoint(x: -2.4, y: -3.2))
                // Smooth arched whale back & plump rounded head
                body.addCurve(to: CGPoint(x: 7.4, y: -2.2), control1: CGPoint(x: -1.4, y: -5.6), control2: CGPoint(x: 5.4, y: -6.2))
                body.addCurve(to: CGPoint(x: 8.0, y: 3.4), control1: CGPoint(x: 9.2, y: -0.2), control2: CGPoint(x: 9.2, y: 2.2))
                // Plump curved whale belly & chin
                body.addCurve(to: CGPoint(x: -5.2, y: 2.2), control1: CGPoint(x: 4.8, y: 5.8), control2: CGPoint(x: -2.2, y: 5.4))
                body.closeSubpath()

                wl.fill(
                    body,
                    with: .linearGradient(
                        Gradient(colors: [Color(red: 0.30, green: 0.45, blue: 1.0), Color(red: 0.24, green: 0.72, blue: 1.0)]),
                        startPoint: CGPoint(x: -8, y: -5),
                        endPoint: CGPoint(x: 8, y: 5)
                    )
                )
                wl.stroke(body, with: .color(Color.white.opacity(0.45)), lineWidth: 0.55)

                // Cute side pectoral fin accent
                var fin = Path()
                fin.move(to: CGPoint(x: 0.5, y: 2.2))
                fin.addQuadCurve(to: CGPoint(x: -2.6, y: 5.4), control: CGPoint(x: -0.4, y: 5.2))
                fin.addQuadCurve(to: CGPoint(x: 2.4, y: 3.4), control: CGPoint(x: 0.4, y: 4.8))
                fin.closeSubpath()
                wl.fill(fin, with: .color(Color(red: 0.20, green: 0.36, blue: 0.94)))

                // Soft white belly shine & cute whale eye
                var belly = Path()
                belly.move(to: CGPoint(x: 2.4, y: 3.4))
                belly.addQuadCurve(to: CGPoint(x: 7.2, y: 2.0), control: CGPoint(x: 5.2, y: 3.8))
                wl.stroke(belly, with: .color(Color.white.opacity(0.75)), style: StrokeStyle(lineWidth: 0.9, lineCap: .round))
                wl.fill(Path(ellipseIn: CGRect(x: 4.0, y: -0.9, width: 1.7, height: 1.7)), with: .color(.white))
            }
            // Subtle floating cyan bubble/droplet
            let dropP = CGFloat((t * 1.1).truncatingRemainder(dividingBy: 1.0))
            let dropAlpha = sin(Double(dropP) * .pi) * 0.85
            ctx.fill(
                Path(ellipseIn: CGRect(x: cx + 2.5 - 1.1, y: cy - 5.5 - dropP * 4.5, width: 2.2, height: 2.2)),
                with: .color(Color(red: 0.52, green: 0.90, blue: 1.0).opacity(dropAlpha))
            )
        }
    }

    // MARK: - 1. 多多 (Ultra-Kawaii Multi-Action Ragdoll Cat + Cozy Left-Wing Nest)

    /// Cute miniature yarn ball & glowing pink paw emblem inside the left wing while Duoduo roams the full island catwalk.
    private func drawDuoduoCozyNest(ctx: inout GraphicsContext, w: CGFloat, s: CGFloat, t: Double, mood: IslandMood, poke: Double) {
        let cx = w * 0.5
        let cy = s * 0.54
        let bob = CGFloat(sin(t * 2.4)) * 1.1 - CGFloat(sin(poke * .pi)) * 3.0
        let roll = sin(t * (mood == .working ? 3.8 : 1.8)) * 0.22

        // Soft warm sakura-cream ambient aura
        let auraColor: Color = switch mood {
        case .idle: Color(red: 1.0, green: 0.78, blue: 0.84)
        case .working: Color(red: 1.0, green: 0.82, blue: 0.46)
        case .attention: Color(red: 1.0, green: 0.36, blue: 0.42)
        case .done: Color(red: 0.36, green: 0.94, blue: 0.70)
        }
        ctx.fill(
            Path(ellipseIn: CGRect(x: cx - s * 0.65, y: cy - s * 0.45, width: s * 1.30, height: s * 0.92)),
            with: .radialGradient(
                Gradient(colors: [auraColor.opacity(mood == .idle ? 0.22 : 0.34), Color.clear]),
                center: CGPoint(x: cx, y: cy),
                startRadius: 2,
                endRadius: s * 0.68
            )
        )

        // Trailing curly yarn thread leading toward the right catwalk
        var thread = Path()
        thread.move(to: CGPoint(x: cx + 2, y: cy + 5))
        thread.addCurve(
            to: CGPoint(x: cx + 19, y: cy + 4 + CGFloat(sin(t * 3.2)) * 1.6),
            control1: CGPoint(x: cx + 8, y: cy + 9),
            control2: CGPoint(x: cx + 13, y: cy + 1)
        )
        ctx.stroke(
            thread,
            with: .color(Color(red: 1.0, green: 0.70, blue: 0.79).opacity(0.82)),
            style: StrokeStyle(lineWidth: 1.4, lineCap: .round)
        )

        // Adorable pastel-pink yarn ball gently rocking
        let yarnCenter = CGPoint(x: cx - 5, y: cy + bob)
        let r: CGFloat = s * 0.30
        ctx.drawLayer { yCtx in
            yCtx.translateBy(x: yarnCenter.x, y: yarnCenter.y)
            yCtx.rotate(by: .radians(roll))
            let ballRect = CGRect(x: -r, y: -r, width: r * 2, height: r * 2)
            let ball = Path(ellipseIn: ballRect)
            yCtx.fill(
                ball,
                with: .radialGradient(
                    Gradient(colors: [
                        Color(red: 1.0, green: 0.86, blue: 0.90),
                        Color(red: 0.98, green: 0.62, blue: 0.74),
                        Color(red: 0.88, green: 0.44, blue: 0.58)
                    ]),
                    center: CGPoint(x: -r * 0.3, y: -r * 0.35),
                    startRadius: 1,
                    endRadius: r * 1.1
                )
            )
            yCtx.clip(to: ball)
            // Crisscrossing yarn strands
            let strandColor = Color.white.opacity(0.45)
            for idx in -1...1 {
                let off = CGFloat(idx) * r * 0.46
                var s1 = Path()
                s1.move(to: CGPoint(x: -r, y: off - r * 0.3))
                s1.addQuadCurve(to: CGPoint(x: r, y: off + r * 0.35), control: CGPoint(x: 0, y: off - r * 0.45))
                yCtx.stroke(s1, with: .color(strandColor), lineWidth: 1.0)

                var s2 = Path()
                s2.move(to: CGPoint(x: off - r * 0.35, y: -r))
                s2.addQuadCurve(to: CGPoint(x: off + r * 0.35, y: r), control: CGPoint(x: off + r * 0.35, y: 0))
                yCtx.stroke(s2, with: .color(Color(red: 0.78, green: 0.32, blue: 0.46).opacity(0.42)), lineWidth: 0.9)
            }
        }
        ctx.stroke(
            Path(ellipseIn: CGRect(x: yarnCenter.x - r, y: yarnCenter.y - r, width: r * 2, height: r * 2)),
            with: .color(Color.white.opacity(0.55)),
            lineWidth: 0.75
        )

        // Tiny glowing pastel cat paw-print icon beside the yarn ball
        let pawCenter = CGPoint(x: cx + 11, y: cy - 3.5 + CGFloat(sin(t * 2.8 + 1.0)) * 1.2)
        let pawAlpha = 0.68 + 0.26 * sin(t * 3.0)
        let pawColor = Color(red: 1.0, green: 0.78, blue: 0.85).opacity(pawAlpha)
        ctx.fill(
            Path(ellipseIn: CGRect(x: pawCenter.x - 3.0, y: pawCenter.y - 1.5, width: 6.0, height: 4.5)),
            with: .color(pawColor)
        )
        for toe in [(-3.0, -3.5), (0.0, -4.6), (3.0, -3.5)] {
            ctx.fill(
                Path(ellipseIn: CGRect(x: pawCenter.x + CGFloat(toe.0) - 1.2, y: pawCenter.y + CGFloat(toe.1) - 1.2, width: 2.4, height: 2.4)),
                with: .color(pawColor)
            )
        }
    }

    private func drawMinimalCat(ctx: inout GraphicsContext, w: CGFloat, s: CGFloat, patrolSpan: CGFloat, t: Double, mood: IslandMood, poke: Double) {
        if let baseSprite = CompanionSpriteStore.duoduoSprites[mood] {
            let motion = computePetMotion(t: t, s: s, patrolSpan: patrolSpan, mood: mood, poke: poke)
            let activeSprite: NSImage
            if poke > 0.15 {
                // Joyful high jump when petted!
                activeSprite = CompanionSpriteStore.duoduoActions[.jump]
                    ?? CompanionSpriteStore.duoduoSprites[.done]
                    ?? baseSprite
            } else {
                switch mood {
                case .idle:
                    // Cozy nap punctuated by cute paw-licking and shy UwU peeks!
                    let cycle = t.truncatingRemainder(dividingBy: 9.0)
                    if cycle > 5.0 && cycle < 7.2, let lickSprite = CompanionSpriteStore.duoduoActions[.lick] {
                        activeSprite = lickSprite
                    } else if cycle >= 7.2 && cycle < 8.4, let cuteSprite = CompanionSpriteStore.duoduoActions[.cute] {
                        activeSprite = cuteSprite
                    } else {
                        activeSprite = baseSprite
                    }
                case .working:
                    // Lively multi-action cycle: running gallop -> jump -> lick -> act cute!
                    let cycle = t.truncatingRemainder(dividingBy: 8.8)
                    if cycle < 3.0 {
                        let stride = Int(floor(t * 6.0)) % 2 == 0
                        activeSprite = stride
                            ? (CompanionSpriteStore.duoduoActions[.run] ?? baseSprite)
                            : baseSprite
                    } else if cycle < 4.5, let jumpSprite = CompanionSpriteStore.duoduoActions[.jump] {
                        activeSprite = jumpSprite
                    } else if cycle < 6.6, let lickSprite = CompanionSpriteStore.duoduoActions[.lick] {
                        activeSprite = lickSprite
                    } else if let cuteSprite = CompanionSpriteStore.duoduoActions[.cute] {
                        activeSprite = cuteSprite
                    } else {
                        activeSprite = baseSprite
                    }
                case .attention:
                    // Urgent paw-waving & begging UwU cuteness to get your approval!
                    activeSprite = motion.isSecondaryBeat
                        ? baseSprite
                        : (CompanionSpriteStore.duoduoActions[.cute] ?? CompanionSpriteStore.duoduoSprites[.working] ?? baseSprite)
                case .done:
                    // Celebratory joyful jumping & adorable UwU heart pose!
                    let cheerCycle = t.truncatingRemainder(dividingBy: 3.2)
                    if cheerCycle < 1.5, let jumpSprite = CompanionSpriteStore.duoduoActions[.jump] {
                        activeSprite = jumpSprite
                    } else if cheerCycle > 2.2, let cuteSprite = CompanionSpriteStore.duoduoActions[.cute] {
                        activeSprite = cuteSprite
                    } else {
                        activeSprite = baseSprite
                    }
                }
            }
            drawRagdollSprite(ctx: &ctx, sprite: activeSprite, motion: motion, w: w, s: s, t: t, mood: mood, poke: poke)
            return
        }
        drawFallbackVectorCat(ctx: &ctx, cx: w * 0.5, s: s, t: t, mood: mood, poke: poke)
    }

    private func drawRagdollSprite(
        ctx: inout GraphicsContext,
        sprite: NSImage,
        motion m: PetMotion,
        w: CGFloat,
        s: CGFloat,
        t: Double,
        mood: IslandMood,
        poke: Double
    ) {
        let cx = w * 0.5 + m.offsetX
        let cy = s * 0.54 + m.offsetY

        // Soft warm rosy-peach / mood halo following the fluffy Ragdoll
        let glowColor: Color
        switch mood {
        case .idle: glowColor = Color(red: 1.0, green: 0.84, blue: 0.78).opacity(0.20)
        case .working: glowColor = Color(red: 1.0, green: 0.78, blue: 0.44).opacity(0.30)
        case .attention: glowColor = Color(red: 1.0, green: 0.36, blue: 0.44).opacity(0.36)
        case .done: glowColor = Color(red: 1.0, green: 0.58, blue: 0.74).opacity(0.36)
        }
        let glowR = s * 0.50
        ctx.fill(
            Path(ellipseIn: CGRect(x: cx - glowR, y: cy - glowR * 0.90, width: glowR * 2, height: glowR * 1.80)),
            with: .radialGradient(
                Gradient(colors: [glowColor, .clear]),
                center: CGPoint(x: cx, y: cy),
                startRadius: s * 0.04,
                endRadius: glowR
            )
        )

        // Attention radar ripple ring behind the paw-waving cat
        if mood == .attention {
            let rp = CGFloat(t.truncatingRemainder(dividingBy: 1.05) / 1.05)
            let rr = s * (0.28 + rp * 0.29)
            ctx.stroke(
                Path(ellipseIn: CGRect(x: cx - rr, y: cy - rr, width: rr * 2, height: rr * 2)),
                with: .color(IslandMood.attention.accentColor.opacity(Double(1.0 - rp) * 0.68)),
                lineWidth: max(0.9, s * 0.03)
            )
        }

        // Cute pink paw-print & golden sparkle trail when trotting in .working!
        if mood == .working {
            drawCatPawTrail(ctx: &ctx, cx: cx, cy: cy, s: s, facing: m.facing, t: t)
        }

        // Draw animated Ragdoll sprite with lively elastic bounce, flip & tilt
        let drawSide = s * (isCompactStage ? 0.98 : 0.96)
        ctx.drawLayer { layerCtx in
            layerCtx.translateBy(x: cx, y: cy)
            layerCtx.rotate(by: Angle(radians: m.tiltRad))
            layerCtx.scaleBy(x: m.scaleX * m.facing, y: m.scaleY)
            let resolved = layerCtx.resolve(Image(nsImage: sprite))
            let rect = CGRect(x: -drawSide * 0.5, y: -drawSide * 0.5, width: drawSide, height: drawSide)
            layerCtx.draw(resolved, in: rect)
        }

        // Expressive floating overlays anchored to the moving cat
        let pinkHeart = Color(red: 1.0, green: 0.48, blue: 0.68)
        switch mood {
        case .idle:
            let peekCycle = t.truncatingRemainder(dividingBy: 6.2)
            if peekCycle > 5.35 && peekCycle < 6.05 {
                // Cute curious sparkle when peeking open!
                drawSparkleStar(ctx: &ctx, center: CGPoint(x: cx + s * 0.34, y: cy - s * 0.30), radius: s * 0.075, color: Color(red: 1.0, green: 0.88, blue: 0.42), t: t * 1.6)
            } else {
                drawSleepingZ(ctx: &ctx, origin: CGPoint(x: cx + s * 0.30, y: cy - s * 0.28), s: s, t: t)
                drawSleepingZ(ctx: &ctx, origin: CGPoint(x: cx + s * 0.38, y: cy - s * 0.34), s: s * 0.82, t: t + 1.35)
            }

        case .working:
            if s >= 34 {
                drawStareTag(ctx: &ctx, center: CGPoint(x: cx + s * 0.34, y: cy - s * 0.26), s: s, t: t, accent: Color(red: 0.99, green: 0.82, blue: 0.34))
            }

        case .attention:
            drawAlertBadge(ctx: &ctx, center: CGPoint(x: cx + s * 0.34, y: cy - s * 0.32), radius: s * 0.125, t: t)
            if s >= 38 {
                drawStareTag(ctx: &ctx, center: CGPoint(x: cx - s * 0.34, y: cy - s * 0.26), s: s, t: t, accent: Color(red: 1.0, green: 0.48, blue: 0.50))
            }

        case .done:
            // Floating rosy pink hearts + twinkling celebration stars!
            for i in 0..<2 {
                let hp = CGFloat((t * 0.72 + Double(i) * 0.5).truncatingRemainder(dividingBy: 1.0))
                let hx = cx + (i == 0 ? s * 0.34 : -s * 0.34) + CGFloat(sin(t * 5.0 + Double(i) * 2.0)) * s * 0.03
                let hy = cy - s * 0.20 - hp * s * 0.26
                let hPath = makeHeartPath(center: CGPoint(x: hx, y: hy), width: s * (0.12 + (1.0 - hp) * 0.04), height: s * (0.105 + (1.0 - hp) * 0.035))
                ctx.fill(hPath, with: .color(pinkHeart.opacity(Double(sin(Double(hp) * .pi)) * 0.95)))
            }
            drawSparkleStar(ctx: &ctx, center: CGPoint(x: cx - s * 0.35, y: cy - s * 0.28), radius: s * 0.085, color: Color(red: 1.0, green: 0.86, blue: 0.32), t: t)
            drawSparkleStar(ctx: &ctx, center: CGPoint(x: cx + s * 0.36, y: cy - s * 0.32), radius: s * 0.080, color: Color(red: 0.34, green: 0.94, blue: 0.65), t: t + 0.9)
            drawSparkleStar(ctx: &ctx, center: CGPoint(x: cx + s * 0.04, y: cy - s * 0.44), radius: s * 0.062, color: .white.opacity(0.92), t: t + 1.7)
        }
    }

    private func drawCatPawTrail(ctx: inout GraphicsContext, cx: CGFloat, cy: CGFloat, s: CGFloat, facing: CGFloat, t: Double) {
        let pink = Color(red: 1.0, green: 0.64, blue: 0.78)
        let gold = Color(red: 1.0, green: 0.86, blue: 0.38)
        for i in 0..<3 {
            let p = CGFloat((t * 1.85 + Double(i) * 0.33).truncatingRemainder(dividingBy: 1.0))
            let tx = cx - facing * (s * 0.32 + p * s * 0.44)
            let ty = cy + s * (0.16 - p * 0.38) + CGFloat(sin(t * 6.5 + Double(i))) * s * 0.035
            let alpha = Double(sin(Double(p) * .pi)) * 0.92
            if i % 2 == 0 {
                // Tiny adorable pink paw-pad cluster
                let pr = s * 0.038
                ctx.fill(Path(ellipseIn: CGRect(x: tx - pr, y: ty - pr * 0.75, width: pr * 2, height: pr * 1.5)), with: .color(pink.opacity(alpha)))
                for dx in [-1.0, 0.0, 1.0] as [CGFloat] {
                    let tr = pr * 0.48
                    ctx.fill(Path(ellipseIn: CGRect(x: tx + dx * pr * 0.95 - tr, y: ty - pr * 1.45 - tr, width: tr * 2, height: tr * 2)), with: .color(pink.opacity(alpha)))
                }
            } else {
                drawSparkleStar(ctx: &ctx, center: CGPoint(x: tx, y: ty), radius: s * 0.062, color: gold.opacity(alpha), t: t + Double(i))
            }
        }
    }

    private func drawStareTag(ctx: inout GraphicsContext, center: CGPoint, s: CGFloat, t: Double, accent: Color) {
        let pulse = CGFloat(sin(t * 4.2)) * s * 0.015
        let tagW = s * 0.27
        let tagH = s * 0.24
        let rect = CGRect(x: center.x - tagW * 0.5, y: center.y - tagH * 0.5 + pulse, width: tagW, height: tagH)
        let pill = Path(roundedRect: rect, cornerRadius: tagH * 0.34)
        ctx.fill(pill, with: .color(Color.black.opacity(0.86)))
        ctx.stroke(pill, with: .color(accent.opacity(0.85)), lineWidth: max(0.8, s * 0.02))
        let text = ctx.resolve(
            Text("盯")
                .font(.system(size: max(8, s * 0.165), weight: .heavy, design: .rounded))
                .foregroundStyle(.white)
        )
        ctx.draw(text, at: CGPoint(x: rect.midX, y: rect.midY), anchor: .center)
    }

    private func drawFallbackVectorCat(ctx: inout GraphicsContext, cx centerX: CGFloat, s: CGFloat, t: Double, mood: IslandMood, poke: Double) {
        let bounce: CGFloat
        switch mood {
        case .idle:
            bounce = CGFloat(sin(t * 1.9)) * s * 0.022
        case .working:
            bounce = CGFloat(sin(t * 6.5)) * s * 0.028
        case .attention:
            bounce = -CGFloat(abs(sin(t * 5.2))) * s * 0.085
        case .done:
            bounce = -CGFloat(abs(sin(t * 3.8))) * s * 0.055
        }
        let pokeJump = -CGFloat(sin(poke * .pi)) * s * 0.11
        let dy = bounce + pokeJump

        let cx = centerX - s * 0.02
        let cy = s * 0.58 + dy

        // Subtle halo behind cat when active
        if mood != .idle {
            let glowR = s * 0.44
            let glowRect = CGRect(x: cx - glowR, y: cy - glowR * 0.95, width: glowR * 2, height: glowR * 1.9)
            ctx.fill(
                Path(ellipseIn: glowRect),
                with: .radialGradient(
                    Gradient(colors: [mood.accentColor.opacity(0.26), .clear]),
                    center: CGPoint(x: cx, y: cy),
                    startRadius: s * 0.05,
                    endRadius: glowR
                )
            )
        }

        // Animated tail curling on the right
        let tailWave = CGFloat(sin(t * (mood == .working ? 7.0 : (mood == .attention ? 9.0 : 2.4)))) * s * 0.055
        var tail = Path()
        tail.move(to: CGPoint(x: cx + s * 0.24, y: cy + s * 0.16))
        tail.addCurve(
            to: CGPoint(x: cx + s * 0.42, y: cy - s * 0.06 + tailWave),
            control1: CGPoint(x: cx + s * 0.39, y: cy + s * 0.18),
            control2: CGPoint(x: cx + s * 0.45, y: cy + s * 0.06 + tailWave * 0.5)
        )
        ctx.stroke(
            tail,
            with: .color(Color.white.opacity(0.92)),
            style: StrokeStyle(lineWidth: max(1.6, s * 0.065), lineCap: .round)
        )

        // Left & Right pointed ears
        let earTilt: CGFloat = (mood == .attention || poke > 0.2) ? -s * 0.03 : 0
        var leftEar = Path()
        leftEar.move(to: CGPoint(x: cx - s * 0.26, y: cy - s * 0.08))
        leftEar.addLine(to: CGPoint(x: cx - s * 0.24, y: cy - s * 0.36 + earTilt))
        leftEar.addLine(to: CGPoint(x: cx - s * 0.05, y: cy - s * 0.22))
        leftEar.closeSubpath()

        var rightEar = Path()
        rightEar.move(to: CGPoint(x: cx + s * 0.26, y: cy - s * 0.08))
        rightEar.addLine(to: CGPoint(x: cx + s * 0.24, y: cy - s * 0.36 + earTilt))
        rightEar.addLine(to: CGPoint(x: cx + s * 0.05, y: cy - s * 0.22))
        rightEar.closeSubpath()

        let furColor = Color(red: 0.97, green: 0.98, blue: 1.0)
        ctx.fill(leftEar, with: .color(furColor))
        ctx.fill(rightEar, with: .color(furColor))

        // Inner pink ears
        var leftInner = Path()
        leftInner.move(to: CGPoint(x: cx - s * 0.22, y: cy - s * 0.13))
        leftInner.addLine(to: CGPoint(x: cx - s * 0.21, y: cy - s * 0.29 + earTilt))
        leftInner.addLine(to: CGPoint(x: cx - s * 0.10, y: cy - s * 0.20))
        leftInner.closeSubpath()

        var rightInner = Path()
        rightInner.move(to: CGPoint(x: cx + s * 0.22, y: cy - s * 0.13))
        rightInner.addLine(to: CGPoint(x: cx + s * 0.21, y: cy - s * 0.29 + earTilt))
        rightInner.addLine(to: CGPoint(x: cx + s * 0.10, y: cy - s * 0.20))
        rightInner.closeSubpath()

        let earPink = Color(red: 1.0, green: 0.65, blue: 0.76).opacity(0.85)
        ctx.fill(leftInner, with: .color(earPink))
        ctx.fill(rightInner, with: .color(earPink))

        // Plump cat head
        let headRect = CGRect(x: cx - s * 0.30, y: cy - s * 0.24, width: s * 0.60, height: s * 0.48)
        ctx.fill(Path(ellipseIn: headRect), with: .color(furColor))

        // Delicate whiskers
        let whiskerStyle = StrokeStyle(lineWidth: max(0.7, s * 0.024), lineCap: .round)
        for sign: CGFloat in [-1, 1] {
            var w1 = Path()
            w1.move(to: CGPoint(x: cx + sign * s * 0.25, y: cy + s * 0.02))
            w1.addLine(to: CGPoint(x: cx + sign * s * 0.38, y: cy - s * 0.01))
            var w2 = Path()
            w2.move(to: CGPoint(x: cx + sign * s * 0.25, y: cy + s * 0.08))
            w2.addLine(to: CGPoint(x: cx + sign * s * 0.37, y: cy + s * 0.10))
            ctx.stroke(w1, with: .color(Color.white.opacity(0.65)), style: whiskerStyle)
            ctx.stroke(w2, with: .color(Color.white.opacity(0.65)), style: whiskerStyle)
        }

        // Cheeks
        let blushOpacity: Double = (mood == .done || poke > 0.2) ? 0.75 : 0.42
        let cheekW = s * 0.10
        let cheekH = s * 0.06
        ctx.fill(
            Path(ellipseIn: CGRect(x: cx - s * 0.22, y: cy + s * 0.03, width: cheekW, height: cheekH)),
            with: .color(Color(red: 1.0, green: 0.56, blue: 0.68).opacity(blushOpacity))
        )
        ctx.fill(
            Path(ellipseIn: CGRect(x: cx + s * 0.12, y: cy + s * 0.03, width: cheekW, height: cheekH)),
            with: .color(Color(red: 1.0, green: 0.56, blue: 0.68).opacity(blushOpacity))
        )

        // Eyes
        let eyeY = cy - s * 0.03
        let eyeOffset = s * 0.115
        let blinkCycle = t.truncatingRemainder(dividingBy: 3.8)
        let isBlinking = blinkCycle > 3.62
        let darkInk = Color(red: 0.11, green: 0.12, blue: 0.16)

        if mood == .idle && poke <= 0.1 {
            // Peaceful sleeping arcs ◡ ◡
            for sign: CGFloat in [-1, 1] {
                var arc = Path()
                let ex = cx + sign * eyeOffset
                arc.move(to: CGPoint(x: ex - s * 0.05, y: eyeY))
                arc.addQuadCurve(
                    to: CGPoint(x: ex + s * 0.05, y: eyeY),
                    control: CGPoint(x: ex, y: eyeY + s * 0.055)
                )
                ctx.stroke(arc, with: .color(darkInk), style: StrokeStyle(lineWidth: max(1.1, s * 0.042), lineCap: .round))
            }
            // Tiny floating z
            drawSleepingZ(ctx: &ctx, origin: CGPoint(x: cx + s * 0.28, y: cy - s * 0.30), s: s, t: t)
        } else if mood == .done || poke > 0.25 {
            // Happy smiling ^ ^ eyes
            for sign: CGFloat in [-1, 1] {
                var arc = Path()
                let ex = cx + sign * eyeOffset
                arc.move(to: CGPoint(x: ex - s * 0.052, y: eyeY + s * 0.02))
                arc.addQuadCurve(
                    to: CGPoint(x: ex + s * 0.052, y: eyeY + s * 0.02),
                    control: CGPoint(x: ex, y: eyeY - s * 0.055)
                )
                ctx.stroke(arc, with: .color(darkInk), style: StrokeStyle(lineWidth: max(1.2, s * 0.046), lineCap: .round))
            }
            if mood == .done {
                drawSparkleStar(ctx: &ctx, center: CGPoint(x: cx - s * 0.34, y: cy - s * 0.28), radius: s * 0.085, color: Color(red: 1.0, green: 0.86, blue: 0.32), t: t)
                drawSparkleStar(ctx: &ctx, center: CGPoint(x: cx + s * 0.34, y: cy - s * 0.30), radius: s * 0.075, color: Color(red: 0.35, green: 0.94, blue: 0.65), t: t + 1.1)
            }
        } else {
            // Alert / working open eyes with natural blink
            let lookX: CGFloat = mood == .working ? CGFloat(sin(t * 2.6)) * s * 0.022 : 0
            let eyeH: CGFloat = isBlinking ? s * 0.022 : (mood == .attention ? s * 0.115 : s * 0.098)
            let eyeW: CGFloat = mood == .attention ? s * 0.095 : s * 0.085
            for sign: CGFloat in [-1, 1] {
                let ex = cx + sign * eyeOffset + lookX
                let rect = CGRect(x: ex - eyeW / 2, y: eyeY - eyeH / 2, width: eyeW, height: eyeH)
                ctx.fill(Path(ellipseIn: rect), with: .color(darkInk))
                if !isBlinking {
                    let glintR = s * 0.022
                    let glintColor: Color = mood == .working ? Color(red: 0.68, green: 0.95, blue: 1.0) : .white
                    ctx.fill(
                        Path(ellipseIn: CGRect(x: ex - eyeW * 0.22, y: eyeY - eyeH * 0.30, width: glintR * 1.4, height: glintR * 1.4)),
                        with: .color(glintColor)
                    )
                }
            }

            if mood == .working {
                // Rapidly tapping tiny white paws at bottom
                let leftTap = CGFloat(max(0, sin(t * 14.0))) * s * 0.045
                let rightTap = CGFloat(max(0, sin(t * 14.0 + .pi))) * s * 0.045
                ctx.fill(
                    Path(ellipseIn: CGRect(x: cx - s * 0.17, y: cy + s * 0.19 - leftTap, width: s * 0.11, height: s * 0.075)),
                    with: .color(Color.white)
                )
                ctx.fill(
                    Path(ellipseIn: CGRect(x: cx + s * 0.06, y: cy + s * 0.19 - rightTap, width: s * 0.11, height: s * 0.075)),
                    with: .color(Color.white)
                )
            }
        }

        // Cute tiny nose & cat mouth
        let noseRect = CGRect(x: cx - s * 0.028, y: cy + s * 0.032, width: s * 0.056, height: s * 0.036)
        ctx.fill(Path(ellipseIn: noseRect), with: .color(Color(red: 1.0, green: 0.52, blue: 0.64)))

        var mouth = Path()
        mouth.move(to: CGPoint(x: cx - s * 0.055, y: cy + s * 0.088))
        mouth.addQuadCurve(to: CGPoint(x: cx, y: cy + s * 0.076), control: CGPoint(x: cx - s * 0.025, y: cy + s * 0.112))
        mouth.addQuadCurve(to: CGPoint(x: cx + s * 0.055, y: cy + s * 0.088), control: CGPoint(x: cx + s * 0.025, y: cy + s * 0.112))
        ctx.stroke(mouth, with: .color(darkInk.opacity(0.85)), style: StrokeStyle(lineWidth: max(0.85, s * 0.028), lineCap: .round))

        if mood == .attention {
            drawAlertBadge(ctx: &ctx, center: CGPoint(x: cx + s * 0.31, y: cy - s * 0.32), radius: s * 0.125, t: t)
        }
    }

    // MARK: - 2. GPT (Monochrome Black & White Storybook Blossom Girl)

    private func drawPixelShiba(ctx: inout GraphicsContext, w: CGFloat, s: CGFloat, patrolSpan: CGFloat, t: Double, mood: IslandMood, poke: Double) {
        if let baseSprite = CompanionSpriteStore.gptSprites[mood] {
            let motion = computeStorybookMotion(t: t, s: s, patrolSpan: patrolSpan, mood: mood, poke: poke)
            let activeSprite: NSImage = (poke > 0.15)
                ? (((pokeNonce % 2 == 0) ? CompanionSpriteStore.gptSprites[.done] : CompanionSpriteStore.gptSprites[.attention]) ?? baseSprite)
                : baseSprite
            drawStorybookMascotSprite(
                ctx: &ctx,
                sprite: activeSprite,
                motion: motion,
                w: w,
                s: s,
                t: t,
                mood: mood,
                primary: Color(red: 0.92, green: 0.94, blue: 0.98),
                secondary: Color(red: 0.64, green: 0.69, blue: 0.78),
                accent: Color(red: 0.80, green: 0.90, blue: 1.0)
            )
            return
        }
        drawFallbackAppleAura(ctx: &ctx, w: w, s: s, t: t, mood: mood, poke: poke)
    }

    // MARK: - 3. Gemini (Starlight Periwinkle-Violet Storybook Sparkle Girl)

    private func drawMochiGhost(ctx: inout GraphicsContext, w: CGFloat, s: CGFloat, patrolSpan: CGFloat, t: Double, mood: IslandMood, poke: Double) {
        if let baseSprite = CompanionSpriteStore.geminiSprites[mood] {
            let motion = computeStorybookMotion(t: t, s: s, patrolSpan: patrolSpan, mood: mood, poke: poke)
            let activeSprite: NSImage = (poke > 0.15)
                ? (((pokeNonce % 2 == 0) ? CompanionSpriteStore.geminiSprites[.done] : CompanionSpriteStore.geminiSprites[.attention]) ?? baseSprite)
                : baseSprite
            drawStorybookMascotSprite(
                ctx: &ctx,
                sprite: activeSprite,
                motion: motion,
                w: w,
                s: s,
                t: t,
                mood: mood,
                primary: Color(red: 0.42, green: 0.62, blue: 1.0),
                secondary: Color(red: 0.72, green: 0.48, blue: 1.0),
                accent: Color(red: 0.92, green: 0.62, blue: 1.0)
            )
            return
        }
        drawFallbackVectorChick(ctx: &ctx, w: w, s: s, patrolSpan: patrolSpan, t: t, mood: mood, poke: poke)
    }

    private func computeStorybookMotion(t: Double, s: CGFloat, patrolSpan: CGFloat, mood: IslandMood, poke: Double) -> PetMotion {
        if poke > 0.15 {
            let hop = CGFloat(sin(poke * .pi))
            return PetMotion(
                offsetX: 0,
                offsetY: -hop * s * 0.10,
                scaleX: 1.0 + hop * 0.05,
                scaleY: 1.0 + hop * 0.07,
                tiltRad: sin(poke * .pi * 2.0) * 0.075,
                facing: 1.0,
                isSecondaryBeat: false
            )
        }
        switch mood {
        case .idle:
            let breath = CGFloat(sin(t * 2.0))
            return PetMotion(offsetX: 0, offsetY: breath * s * 0.015, scaleX: 1.0 + breath * 0.022, scaleY: 1.0 - breath * 0.024, tiltRad: 0, facing: 1.0, isSecondaryBeat: false)
        case .working:
            let tap = CGFloat(abs(sin(t * 8.6)))
            let sway = sin(t * 2.8)
            return PetMotion(offsetX: CGFloat(sway) * min(patrolSpan * 0.18, s * 0.09), offsetY: -tap * s * 0.032, scaleX: 1.0 + tap * 0.022, scaleY: 1.0 - tap * 0.026, tiltRad: sway * 0.04, facing: 1.0, isSecondaryBeat: false)
        case .attention:
            let bounce = CGFloat(abs(sin(t * 5.6)))
            return PetMotion(offsetX: 0, offsetY: -bounce * s * 0.068, scaleX: 1.0 - bounce * 0.028, scaleY: 1.0 + bounce * 0.044, tiltRad: sin(t * 5.6) * 0.06, facing: 1.0, isSecondaryBeat: false)
        case .done:
            let sway = sin(t * 3.1)
            return PetMotion(offsetX: 0, offsetY: -CGFloat(abs(sin(t * 3.1))) * s * 0.04, scaleX: 1.0, scaleY: 1.0 + CGFloat(abs(sway)) * 0.024, tiltRad: sway * 0.06, facing: 1.0, isSecondaryBeat: false)
        }
    }

    private func drawStorybookMascotSprite(
        ctx: inout GraphicsContext,
        sprite: NSImage,
        motion m: PetMotion,
        w: CGFloat,
        s: CGFloat,
        t: Double,
        mood: IslandMood,
        primary: Color,
        secondary: Color,
        accent: Color
    ) {
        let cx = w * 0.5 + m.offsetX
        let cy = s * 0.54 + m.offsetY
        let neonCoral = Color(red: 1.0, green: 0.30, blue: 0.38)
        let neonMint = Color(red: 0.32, green: 0.94, blue: 0.66)

        switch mood {
        case .idle:
            let breathGlow = 0.22 + 0.08 * sin(t * 2.1)
            let glowR = s * 0.50
            ctx.fill(
                Path(ellipseIn: CGRect(x: cx - glowR, y: cy - glowR * 0.92, width: glowR * 2, height: glowR * 1.84)),
                with: .radialGradient(
                    Gradient(colors: [primary.opacity(breathGlow), secondary.opacity(breathGlow * 0.48), .clear]),
                    center: CGPoint(x: cx, y: cy),
                    startRadius: s * 0.04,
                    endRadius: glowR
                )
            )
        case .working:
            let glowR = s * 0.52
            ctx.fill(
                Path(ellipseIn: CGRect(x: cx - glowR, y: cy - glowR * 0.92, width: glowR * 2, height: glowR * 1.84)),
                with: .radialGradient(
                    Gradient(colors: [primary.opacity(0.32), secondary.opacity(0.22), .clear]),
                    center: CGPoint(x: cx, y: cy),
                    startRadius: s * 0.05,
                    endRadius: glowR
                )
            )
            let pulseR = s * (0.34 + CGFloat(sin(t * 6.0)) * 0.035)
            ctx.stroke(
                Path(ellipseIn: CGRect(x: cx - pulseR, y: cy - pulseR * 0.85, width: pulseR * 2, height: pulseR * 1.7)),
                with: .color(primary.opacity(0.34)),
                lineWidth: max(0.85, s * 0.025)
            )
            drawCyberDataTrail(ctx: &ctx, cx: cx, cy: cy, s: s, facing: m.facing, t: t, primary: primary, secondary: secondary)
        case .attention:
            let glowR = s * 0.52
            ctx.fill(
                Path(ellipseIn: CGRect(x: cx - glowR, y: cy - glowR * 0.92, width: glowR * 2, height: glowR * 1.84)),
                with: .radialGradient(
                    Gradient(colors: [neonCoral.opacity(0.34), primary.opacity(0.24), .clear]),
                    center: CGPoint(x: cx, y: cy),
                    startRadius: s * 0.05,
                    endRadius: glowR
                )
            )
            let rp1 = CGFloat(t.truncatingRemainder(dividingBy: 1.0) / 1.0)
            let rp2 = CGFloat((t + 0.5).truncatingRemainder(dividingBy: 1.0) / 1.0)
            let r1 = s * (0.26 + rp1 * 0.30)
            let r2 = s * (0.26 + rp2 * 0.30)
            ctx.stroke(Path(ellipseIn: CGRect(x: cx - r1, y: cy - r1, width: r1 * 2, height: r1 * 2)), with: .color(neonCoral.opacity(Double(1.0 - rp1) * 0.78)), lineWidth: max(1.0, s * 0.032))
            ctx.stroke(Path(ellipseIn: CGRect(x: cx - r2, y: cy - r2, width: r2 * 2, height: r2 * 2)), with: .color(primary.opacity(Double(1.0 - rp2) * 0.72)), lineWidth: max(0.9, s * 0.028))
        case .done:
            let glowR = s * 0.54
            ctx.fill(
                Path(ellipseIn: CGRect(x: cx - glowR, y: cy - glowR * 0.92, width: glowR * 2, height: glowR * 1.84)),
                with: .radialGradient(
                    Gradient(colors: [primary.opacity(0.32), accent.opacity(0.24), .clear]),
                    center: CGPoint(x: cx, y: cy),
                    startRadius: s * 0.05,
                    endRadius: glowR
                )
            )
            let auroraR = s * 0.41
            ctx.stroke(
                Path(ellipseIn: CGRect(x: cx - auroraR, y: cy - auroraR, width: auroraR * 2, height: auroraR * 2)),
                with: .conicGradient(
                    Gradient(colors: [primary, secondary, neonMint, accent, primary]),
                    center: CGPoint(x: cx, y: cy),
                    angle: Angle(radians: t * 2.8)
                ),
                style: StrokeStyle(lineWidth: max(1.2, s * 0.042), lineCap: .round)
            )
        }

        let drawSide = s * (isCompactStage ? 1.06 : 1.04)
        ctx.drawLayer { layerCtx in
            layerCtx.translateBy(x: cx, y: cy)
            layerCtx.rotate(by: Angle(radians: m.tiltRad))
            layerCtx.scaleBy(x: m.scaleX * m.facing, y: m.scaleY)
            let resolved = layerCtx.resolve(Image(nsImage: sprite))
            let rect = CGRect(x: -drawSide * 0.5, y: -drawSide * 0.5, width: drawSide, height: drawSide)
            layerCtx.draw(resolved, in: rect)
        }

        switch mood {
        case .idle:
            drawSparkleStar(ctx: &ctx, center: CGPoint(x: cx - s * 0.34, y: cy - s * 0.28), radius: s * 0.056, color: primary.opacity(0.68), t: t * 0.9)
        case .working:
            drawSparkleStar(ctx: &ctx, center: CGPoint(x: cx + s * 0.34, y: cy - s * 0.32), radius: s * 0.068, color: primary, t: t * 1.6)
        case .attention:
            drawAlertBadge(ctx: &ctx, center: CGPoint(x: cx + s * 0.36, y: cy - s * 0.33), radius: s * 0.115, t: t)
            drawSparkleStar(ctx: &ctx, center: CGPoint(x: cx + s * 0.32, y: cy + s * 0.22), radius: s * 0.062, color: accent, t: t * 2.0)
        case .done:
            drawSparkleStar(ctx: &ctx, center: CGPoint(x: cx - s * 0.36, y: cy - s * 0.28), radius: s * 0.084, color: primary, t: t)
            drawSparkleStar(ctx: &ctx, center: CGPoint(x: cx + s * 0.37, y: cy - s * 0.30), radius: s * 0.082, color: accent, t: t + 0.9)
            drawSparkleStar(ctx: &ctx, center: CGPoint(x: cx, y: cy - s * 0.45), radius: s * 0.066, color: neonMint, t: t + 1.6)
        }
    }

    private func drawHeartSparkleTrail(
        ctx: inout GraphicsContext,
        cx: CGFloat,
        cy: CGFloat,
        s: CGFloat,
        facing: CGFloat,
        t: Double,
        heartColor: Color,
        sparkColor: Color
    ) {
        for i in 0..<4 {
            let p = CGFloat((t * 2.0 + Double(i) * 0.25).truncatingRemainder(dividingBy: 1.0))
            let tx = cx - facing * (s * 0.30 + p * s * 0.48)
            let ty = cy + s * (0.14 - p * 0.42) + CGFloat(sin(t * 7.2 + Double(i) * 1.4)) * s * 0.042
            let alpha = Double(sin(Double(p) * .pi)) * 0.95
            if i % 2 == 0 {
                let hPath = makeHeartPath(center: CGPoint(x: tx, y: ty), width: s * 0.115, height: s * 0.10)
                ctx.fill(hPath, with: .color(heartColor.opacity(alpha)))
            } else {
                drawSparkleStar(ctx: &ctx, center: CGPoint(x: tx, y: ty), radius: s * 0.065, color: sparkColor.opacity(alpha), t: t + Double(i))
            }
        }
    }

    private func drawFallbackVectorChick(ctx: inout GraphicsContext, w: CGFloat, s: CGFloat, patrolSpan: CGFloat, t: Double, mood: IslandMood, poke: Double) {
        let m = computePetMotion(t: t, s: s, patrolSpan: patrolSpan, mood: mood, poke: poke)
        let cx = w * 0.50 + m.offsetX
        let cy = s * 0.55 + m.offsetY

        // Palette matched directly to the user's heart-chick reference
        let chickYellow = Color(red: 1.0, green: 0.82, blue: 0.35)
        let chickGoldLight = Color(red: 1.0, green: 0.89, blue: 0.54)
        let orangeStroke = Color(red: 0.82, green: 0.48, blue: 0.10)
        let tailOrange = Color(red: 1.0, green: 0.61, blue: 0.14)
        let heartRed = Color(red: 0.88, green: 0.19, blue: 0.12)
        let heartDarkStroke = Color(red: 0.64, green: 0.11, blue: 0.06)
        let feetBrown = Color(red: 0.48, green: 0.33, blue: 0.22)
        let feetOutline = Color(red: 0.31, green: 0.20, blue: 0.13)
        let beakOrange = Color(red: 1.0, green: 0.63, blue: 0.12)
        let darkInk = Color(red: 0.09, green: 0.08, blue: 0.08)
        let strokeW = max(0.85, s * 0.028)

        // Soft warm ambient halo following the chick
        let glowColor: Color
        switch mood {
        case .idle: glowColor = Color(red: 1.0, green: 0.78, blue: 0.30).opacity(0.18)
        case .working: glowColor = Color(red: 1.0, green: 0.72, blue: 0.22).opacity(0.32)
        case .attention: glowColor = Color(red: 1.0, green: 0.32, blue: 0.28).opacity(0.36)
        case .done: glowColor = Color(red: 1.0, green: 0.44, blue: 0.46).opacity(0.34)
        }
        let glowR = s * 0.48
        ctx.fill(
            Path(ellipseIn: CGRect(x: cx - glowR, y: cy - glowR * 0.92, width: glowR * 2, height: glowR * 1.84)),
            with: .radialGradient(Gradient(colors: [glowColor, .clear]), center: CGPoint(x: cx, y: cy), startRadius: s * 0.04, endRadius: glowR)
        )

        // Attention radar ripple ring
        if mood == .attention {
            let rp = CGFloat(t.truncatingRemainder(dividingBy: 1.05) / 1.05)
            let rr = s * (0.28 + rp * 0.28)
            ctx.stroke(
                Path(ellipseIn: CGRect(x: cx - rr, y: cy - rr, width: rr * 2, height: rr * 2)),
                with: .color(IslandMood.attention.accentColor.opacity(Double(1.0 - rp) * 0.65)),
                lineWidth: max(0.9, s * 0.03)
            )
        }

        // Trailing golden sparks / mini hearts when trotting in .working
        if mood == .working {
            drawMotionTrail(ctx: &ctx, cx: cx, cy: cy, s: s, facing: m.facing, t: t, color: Color(red: 1.0, green: 0.80, blue: 0.28), isBubbles: false)
        }

        // Secondary animated physics parameters for independent body parts!
        let heartBeatCycle = t.truncatingRemainder(dividingBy: mood == .done ? 0.85 : (mood == .working ? 1.1 : 1.55))
        let lubDub: CGFloat = (heartBeatCycle < 0.16)
            ? CGFloat(sin(heartBeatCycle / 0.16 * .pi)) * 0.12
            : ((heartBeatCycle >= 0.20 && heartBeatCycle < 0.34) ? CGFloat(sin((heartBeatCycle - 0.20) / 0.14 * .pi)) * 0.08 : 0)
        let combBounce = Double(sin(t * (mood == .working ? 10.0 : (mood == .attention ? 12.0 : 3.6)) - 0.65)) * (mood == .idle ? 0.06 : 0.16)
        let tailWag = Double(sin(t * (mood == .working ? 11.0 : (mood == .done ? 9.5 : 3.2)))) * (mood == .idle ? 0.08 : 0.20)

        let leftFootLift: CGFloat
        let rightFootLift: CGFloat
        if mood == .working {
            leftFootLift = CGFloat(max(0, sin(t * 14.0))) * s * 0.085
            rightFootLift = CGFloat(max(0, sin(t * 14.0 + .pi))) * s * 0.085
        } else if mood == .attention || mood == .done {
            let kick = CGFloat(abs(sin(t * 10.0))) * s * 0.045
            leftFootLift = kick
            rightFootLift = kick
        } else {
            leftFootLift = 0
            rightFootLift = 0
        }

        // Draw multi-part rigged chick in local space centered at (cx, cy)
        ctx.drawLayer { layerCtx in
            layerCtx.translateBy(x: cx, y: cy)
            layerCtx.rotate(by: Angle(radians: m.tiltRad * 0.85))
            layerCtx.scaleBy(x: m.scaleX * m.facing, y: m.scaleY)

            // 1. Two cute brown 3-toed feet (with alternating running kicks!)
            drawChickFoot(ctx: &layerCtx, x: -s * 0.10, y: s * 0.34 - leftFootLift, s: s, fill: feetBrown, stroke: feetOutline, lw: strokeW * 0.85)
            drawChickFoot(ctx: &layerCtx, x: s * 0.10, y: s * 0.34 - rightFootLift, s: s, fill: feetBrown, stroke: feetOutline, lw: strokeW * 0.85)

            // 2. Three fan-shaped orange tail feathers peeking out on the left (independently wagging!)
            layerCtx.drawLayer { tailCtx in
                tailCtx.translateBy(x: -s * 0.22, y: s * 0.06)
                tailCtx.rotate(by: Angle(radians: tailWag))
                let featherSpecs: [(angle: Double, length: CGFloat, width: CGFloat)] = [
                    (-1.95, s * 0.25, s * 0.105),
                    (-2.45, s * 0.23, s * 0.10),
                    (-2.98, s * 0.17, s * 0.09)
                ]
                for f in featherSpecs {
                    tailCtx.drawLayer { fCtx in
                        fCtx.rotate(by: Angle(radians: f.angle))
                        let pill = Path(roundedRect: CGRect(x: -f.width * 0.5, y: -f.length, width: f.width, height: f.length), cornerRadius: f.width * 0.5)
                        fCtx.fill(pill, with: .color(tailOrange))
                        fCtx.stroke(pill, with: .color(orangeStroke), lineWidth: strokeW * 0.9)
                    }
                }
            }

            // 3. Big tilted Red Heart-Shaped Comb on upper-left of head (secondary spring wiggle!)
            layerCtx.drawLayer { combCtx in
                combCtx.translateBy(x: -s * 0.06, y: -s * 0.28)
                combCtx.rotate(by: Angle(radians: -0.58 + combBounce))
                let combPath = makeHeartPath(center: CGPoint(x: 0, y: -s * 0.11), width: s * 0.34, height: s * 0.30)
                combCtx.fill(combPath, with: .color(heartRed))
                combCtx.stroke(combPath, with: .color(heartDarkStroke), lineWidth: strokeW * 0.95)
            }

            // 4. Plump egg-shaped golden chick body
            var body = Path()
            body.move(to: CGPoint(x: 0, y: -s * 0.31))
            body.addCurve(
                to: CGPoint(x: s * 0.29, y: s * 0.06),
                control1: CGPoint(x: s * 0.19, y: -s * 0.31),
                control2: CGPoint(x: s * 0.29, y: -s * 0.12)
            )
            body.addCurve(
                to: CGPoint(x: 0, y: s * 0.34),
                control1: CGPoint(x: s * 0.29, y: s * 0.24),
                control2: CGPoint(x: s * 0.16, y: s * 0.34)
            )
            body.addCurve(
                to: CGPoint(x: -s * 0.29, y: s * 0.06),
                control1: CGPoint(x: -s * 0.16, y: s * 0.34),
                control2: CGPoint(x: -s * 0.29, y: s * 0.24)
            )
            body.addCurve(
                to: CGPoint(x: 0, y: -s * 0.31),
                control1: CGPoint(x: -s * 0.29, y: -s * 0.12),
                control2: CGPoint(x: -s * 0.19, y: -s * 0.31)
            )
            body.closeSubpath()

            layerCtx.fill(
                body,
                with: .linearGradient(
                    Gradient(colors: [chickGoldLight, chickYellow]),
                    startPoint: CGPoint(x: 0, y: -s * 0.30),
                    endPoint: CGPoint(x: 0, y: s * 0.34)
                )
            )
            layerCtx.stroke(body, with: .color(orangeStroke), lineWidth: strokeW)

            // 5. Soft warm peach-orange blush cheeks
            let blushOpacity: Double = (mood == .done || poke > 0.2) ? 0.85 : 0.65
            for sign: CGFloat in [-1, 1] {
                let bx = sign * s * 0.145
                let by = -s * 0.10
                let br = s * 0.095
                layerCtx.fill(
                    Path(ellipseIn: CGRect(x: bx - br, y: by - br * 0.65, width: br * 2, height: br * 1.3)),
                    with: .radialGradient(
                        Gradient(colors: [Color(red: 1.0, green: 0.48, blue: 0.14).opacity(blushOpacity), .clear]),
                        center: CGPoint(x: bx, y: by),
                        startRadius: 0,
                        endRadius: br
                    )
                )
            }

            // 6. Expressive Eyes (natural blink, sleeping arcs, happy ^ ^, wide alert!)
            let eyeY = -s * 0.175
            let eyeSep = s * 0.082
            let blinkCycle = t.truncatingRemainder(dividingBy: 3.5)
            let isBlinking = (mood == .working) && blinkCycle > 3.34

            if mood == .idle && poke <= 0.1 {
                for sign: CGFloat in [-1, 1] {
                    var arc = Path()
                    let ex = sign * eyeSep
                    arc.move(to: CGPoint(x: ex - s * 0.042, y: eyeY))
                    arc.addQuadCurve(to: CGPoint(x: ex + s * 0.042, y: eyeY), control: CGPoint(x: ex, y: eyeY + s * 0.048))
                    layerCtx.stroke(arc, with: .color(darkInk), style: StrokeStyle(lineWidth: max(1.1, s * 0.040), lineCap: .round))
                }
            } else if mood == .done || poke > 0.22 {
                for sign: CGFloat in [-1, 1] {
                    var happy = Path()
                    let ex = sign * eyeSep
                    happy.move(to: CGPoint(x: ex - s * 0.044, y: eyeY + s * 0.015))
                    happy.addQuadCurve(to: CGPoint(x: ex + s * 0.044, y: eyeY + s * 0.015), control: CGPoint(x: ex, y: eyeY - s * 0.055))
                    layerCtx.stroke(happy, with: .color(darkInk), style: StrokeStyle(lineWidth: max(1.2, s * 0.044), lineCap: .round))
                }
            } else {
                let eyeW = s * 0.068
                let eyeH = isBlinking ? s * 0.018 : (mood == .attention ? s * 0.105 : s * 0.092)
                for sign: CGFloat in [-1, 1] {
                    let ex = sign * eyeSep
                    layerCtx.fill(
                        Path(ellipseIn: CGRect(x: ex - eyeW * 0.5, y: eyeY - eyeH * 0.5, width: eyeW, height: eyeH)),
                        with: .color(darkInk)
                    )
                    if !isBlinking && s >= 30 {
                        let gr = s * 0.018
                        layerCtx.fill(
                            Path(ellipseIn: CGRect(x: ex - eyeW * 0.20, y: eyeY - eyeH * 0.30, width: gr * 1.4, height: gr * 1.4)),
                            with: .color(.white.opacity(0.92))
                        )
                    }
                }
            }

            // 7. Golden-orange Diamond Beak (opens and chirps during attention!)
            let beakY = -s * 0.10
            let chirpOpen: CGFloat = (mood == .attention) ? CGFloat(abs(sin(t * 14.0))) * s * 0.032 : 0
            var beak = Path()
            beak.move(to: CGPoint(x: 0, y: beakY - s * 0.045 - chirpOpen * 0.35))
            beak.addLine(to: CGPoint(x: s * 0.058, y: beakY))
            beak.addLine(to: CGPoint(x: 0, y: beakY + s * 0.048 + chirpOpen))
            beak.addLine(to: CGPoint(x: -s * 0.058, y: beakY))
            beak.closeSubpath()
            layerCtx.fill(beak, with: .color(beakOrange))
            layerCtx.stroke(beak, with: .color(orangeStroke), lineWidth: strokeW * 0.78)
            if chirpOpen > s * 0.01 {
                layerCtx.fill(
                    Path(ellipseIn: CGRect(x: -s * 0.025, y: beakY - chirpOpen * 0.15, width: s * 0.05, height: chirpOpen * 0.9)),
                    with: .color(heartRed)
                )
            }

            // 8. Big Plump Red Heart hugged on its chest (beating with genuine lub-dub pulse!)
            let heartScale = 1.0 + lubDub + CGFloat(poke) * 0.12
            let heartCenter = CGPoint(x: 0, y: s * 0.115)
            layerCtx.drawLayer { hCtx in
                hCtx.translateBy(x: heartCenter.x, y: heartCenter.y)
                hCtx.scaleBy(x: heartScale, y: heartScale)
                let bigHeart = makeHeartPath(center: .zero, width: s * 0.46, height: s * 0.40)
                hCtx.fill(bigHeart, with: .color(heartRed))
                hCtx.stroke(bigHeart, with: .color(heartDarkStroke), lineWidth: strokeW * 0.95)
            }

            // 9. Two Chubby Yellow Wings (hugging tight in idle/done, flapping lively in working/attention!)
            let wingFlap: Double
            switch mood {
            case .idle:
                wingFlap = Double(sin(t * 2.1)) * 0.05
            case .working:
                wingFlap = Double(sin(t * 14.0)) * 0.36
            case .attention:
                wingFlap = -0.45 + Double(sin(t * 18.0)) * 0.46
            case .done:
                wingFlap = Double(sin(t * 8.0)) * 0.16 - Double(lubDub) * 0.8
            }
            let pokeFlap = -poke * 0.42

            for sign: CGFloat in [-1, 1] {
                layerCtx.drawLayer { wCtx in
                    wCtx.translateBy(x: sign * s * 0.25, y: s * 0.06)
                    wCtx.rotate(by: Angle(radians: Double(sign) * (wingFlap + pokeFlap)))
                    let wingRect = CGRect(
                        x: sign < 0 ? -s * 0.08 : -s * 0.16,
                        y: -s * 0.075,
                        width: s * 0.24,
                        height: s * 0.155
                    )
                    let wingPath = Path(roundedRect: wingRect, cornerRadius: s * 0.078)
                    wCtx.fill(wingPath, with: .color(chickYellow))
                    wCtx.stroke(wingPath, with: .color(orangeStroke), lineWidth: strokeW * 0.9)
                }
            }

            // 10. Signature twin little orange wiggle/heartbeat arcs beside the right side of the heart!
            if mood == .done || lubDub > 0.03 || poke > 0.1 {
                let arcAlpha = mood == .done ? 0.95 : Double(min(1.0, lubDub * 9.0 + poke))
                let arcStyle = StrokeStyle(lineWidth: max(0.95, s * 0.032), lineCap: .round)
                var a1 = Path()
                a1.move(to: CGPoint(x: s * 0.26, y: -s * 0.045))
                a1.addQuadCurve(to: CGPoint(x: s * 0.30, y: -s * 0.005), control: CGPoint(x: s * 0.295, y: -s * 0.035))
                var a2 = Path()
                a2.move(to: CGPoint(x: s * 0.29, y: -s * 0.08))
                a2.addQuadCurve(to: CGPoint(x: s * 0.345, y: -s * 0.025), control: CGPoint(x: s * 0.34, y: -s * 0.065))
                layerCtx.stroke(a1, with: .color(tailOrange.opacity(arcAlpha)), style: arcStyle)
                layerCtx.stroke(a2, with: .color(tailOrange.opacity(arcAlpha)), style: arcStyle)
            }
        }

        // Floating mood overlays anchored dynamically to the moving chick
        switch mood {
        case .idle:
            drawSleepingZ(ctx: &ctx, origin: CGPoint(x: cx + s * 0.32, y: cy - s * 0.28), s: s, t: t)
            drawSleepingZ(ctx: &ctx, origin: CGPoint(x: cx + s * 0.40, y: cy - s * 0.35), s: s * 0.80, t: t + 1.35)

        case .working:
            drawSparkleStar(ctx: &ctx, center: CGPoint(x: cx + m.facing * s * 0.34, y: cy - s * 0.30), radius: s * 0.065, color: Color(red: 1.0, green: 0.86, blue: 0.30), t: t * 1.3)

        case .attention:
            drawAlertBadge(ctx: &ctx, center: CGPoint(x: cx + s * 0.35, y: cy - s * 0.32), radius: s * 0.125, t: t)

        case .done:
            // Rising mini floating red hearts + golden celebration sparkles!
            let hp = CGFloat(t.truncatingRemainder(dividingBy: 1.6) / 1.6)
            let heartRise = makeHeartPath(
                center: CGPoint(x: cx + s * 0.33 + CGFloat(sin(t * 5.0)) * s * 0.03, y: cy - s * 0.22 - hp * s * 0.24),
                width: s * 0.14,
                height: s * 0.12
            )
            ctx.fill(heartRise, with: .color(heartRed.opacity(Double(sin(Double(hp) * .pi)) * 0.95)))
            drawSparkleStar(ctx: &ctx, center: CGPoint(x: cx - s * 0.35, y: cy - s * 0.26), radius: s * 0.085, color: Color(red: 1.0, green: 0.86, blue: 0.30), t: t)
            drawSparkleStar(ctx: &ctx, center: CGPoint(x: cx + s * 0.36, y: cy - s * 0.32), radius: s * 0.075, color: Color(red: 0.34, green: 0.94, blue: 0.65), t: t + 0.9)
        }
    }

    private func makeHeartPath(center: CGPoint, width: CGFloat, height: CGFloat) -> Path {
        let x = center.x
        let y = center.y
        let hw = width * 0.5
        let hh = height * 0.5
        var p = Path()
        p.move(to: CGPoint(x: x, y: y + hh))
        p.addCurve(
            to: CGPoint(x: x - hw, y: y - hh * 0.22),
            control1: CGPoint(x: x - hw * 0.95, y: y + hh * 0.45),
            control2: CGPoint(x: x - hw * 1.05, y: y - hh * 0.05)
        )
        p.addCurve(
            to: CGPoint(x: x, y: y - hh * 0.44),
            control1: CGPoint(x: x - hw * 0.95, y: y - hh * 1.05),
            control2: CGPoint(x: x - hw * 0.15, y: y - hh * 1.02)
        )
        p.addCurve(
            to: CGPoint(x: x + hw, y: y - hh * 0.22),
            control1: CGPoint(x: x + hw * 0.15, y: y - hh * 1.02),
            control2: CGPoint(x: x + hw * 0.95, y: y - hh * 1.05)
        )
        p.addCurve(
            to: CGPoint(x: x, y: y + hh),
            control1: CGPoint(x: x + hw * 1.05, y: y - hh * 0.05),
            control2: CGPoint(x: x + hw * 0.95, y: y + hh * 0.45)
        )
        p.closeSubpath()
        return p
    }

    private func drawChickFoot(ctx: inout GraphicsContext, x: CGFloat, y: CGFloat, s: CGFloat, fill: Color, stroke: Color, lw: CGFloat) {
        let stem = Path(roundedRect: CGRect(x: x - s * 0.028, y: y - s * 0.06, width: s * 0.056, height: s * 0.095), cornerRadius: s * 0.02)
        ctx.fill(stem, with: .color(fill))
        let toeBar = Path(roundedRect: CGRect(x: x - s * 0.082, y: y + s * 0.005, width: s * 0.164, height: s * 0.052), cornerRadius: s * 0.026)
        ctx.fill(toeBar, with: .color(fill))
        ctx.stroke(toeBar, with: .color(stroke), lineWidth: lw)
        let midToe = Path(ellipseIn: CGRect(x: x - s * 0.032, y: y + s * 0.022, width: s * 0.064, height: s * 0.065))
        ctx.fill(midToe, with: .color(fill))
        ctx.stroke(midToe, with: .color(stroke), lineWidth: lw)
    }

    // MARK: - 4. Claude 暖光少女 (Warm Storybook Cream & Terracotta Programmer Girl)

    private func drawAppleAura(ctx: inout GraphicsContext, w: CGFloat, s: CGFloat, patrolSpan: CGFloat, t: Double, mood: IslandMood, poke: Double) {
        if let baseSprite = CompanionSpriteStore.claudeSprites[mood] {
            let motion = computePetMotion(t: t, s: s, patrolSpan: patrolSpan, mood: mood, poke: poke)
            let activeSprite: NSImage
            var customOffsetX = motion.offsetX
            var customOffsetY = motion.offsetY
            var customScaleX = motion.scaleX
            var customScaleY = motion.scaleY
            var customTilt = motion.tiltRad
            let facing: CGFloat = 1.0 // Preserve hand-drawn zZz, starburst hairpin, laptop & "!" paddle orientation

            if poke > 0.15 {
                let pickTea = (pokeNonce % 2 == 0)
                activeSprite = (pickTea ? CompanionSpriteStore.claudeSprites[.done] : CompanionSpriteStore.claudeSprites[.attention]) ?? baseSprite
                let hop = CGFloat(sin(poke * .pi))
                customOffsetX = 0
                customOffsetY = -hop * s * 0.10
                customScaleX = 1.0 + hop * 0.05
                customScaleY = 1.0 + hop * 0.07
                customTilt = sin(poke * .pi * 2.0) * 0.075
            } else {
                activeSprite = baseSprite
                switch mood {
                case .idle:
                    // Cozy gentle breathing tucked under her terracotta starburst blanket
                    let breath = CGFloat(sin(t * 2.0))
                    customOffsetX = 0
                    customOffsetY = breath * s * 0.015
                    customScaleX = 1.0 + breath * 0.022
                    customScaleY = 1.0 - breath * 0.024
                    customTilt = 0
                case .working:
                    // Focused rhythmic laptop typing bounce + gentle warm sway
                    let tap = CGFloat(abs(sin(t * 8.6)))
                    let sway = sin(t * 2.8)
                    customOffsetX = CGFloat(sway) * min(patrolSpan * 0.18, s * 0.09)
                    customOffsetY = -tap * s * 0.032
                    customScaleX = 1.0 + tap * 0.022
                    customScaleY = 1.0 - tap * 0.026
                    customTilt = sway * 0.04
                case .attention:
                    // Cute earnest paddle-waving bounce!
                    let bounce = CGFloat(abs(sin(t * 5.6)))
                    customOffsetX = 0
                    customOffsetY = -bounce * s * 0.068
                    customScaleX = 1.0 - bounce * 0.028
                    customScaleY = 1.0 + bounce * 0.044
                    customTilt = sin(t * 5.6) * 0.06
                case .done:
                    // Joyful hot-tea celebration sway!
                    let sway = sin(t * 3.1)
                    customOffsetX = 0
                    customOffsetY = -CGFloat(abs(sin(t * 3.1))) * s * 0.04
                    customScaleX = 1.0
                    customScaleY = 1.0 + CGFloat(abs(sway)) * 0.024
                    customTilt = sway * 0.06
                }
            }

            let finalMotion = PetMotion(
                offsetX: customOffsetX,
                offsetY: customOffsetY,
                scaleX: customScaleX,
                scaleY: customScaleY,
                tiltRad: customTilt,
                facing: facing,
                isSecondaryBeat: motion.isSecondaryBeat
            )
            drawClaudeGirlSprite(ctx: &ctx, sprite: activeSprite, motion: finalMotion, w: w, s: s, t: t, mood: mood, poke: poke)
            return
        }
        drawFallbackAppleAura(ctx: &ctx, w: w, s: s, t: t, mood: mood, poke: poke)
    }

    private func drawClaudeGirlSprite(
        ctx: inout GraphicsContext,
        sprite: NSImage,
        motion m: PetMotion,
        w: CGFloat,
        s: CGFloat,
        t: Double,
        mood: IslandMood,
        poke: Double
    ) {
        let cx = w * 0.5 + m.offsetX
        let cy = s * 0.54 + m.offsetY

        let terracotta = Color(red: 0.92, green: 0.48, blue: 0.24)
        let champagne = Color(red: 1.0, green: 0.80, blue: 0.42)
        let warmPeach = Color(red: 1.0, green: 0.64, blue: 0.46)
        let neonCoral = Color(red: 1.0, green: 0.30, blue: 0.38)
        let neonMint = Color(red: 0.32, green: 0.94, blue: 0.66)

        // State-specific warm-amber cyber-neon backdrop FX (sibling to DeepSeek blue neon!)
        switch mood {
        case .idle:
            let breathGlow = 0.22 + 0.08 * sin(t * 2.1)
            let glowR = s * 0.50
            ctx.fill(
                Path(ellipseIn: CGRect(x: cx - glowR, y: cy - glowR * 0.92, width: glowR * 2, height: glowR * 1.84)),
                with: .radialGradient(
                    Gradient(colors: [terracotta.opacity(breathGlow), champagne.opacity(breathGlow * 0.48), .clear]),
                    center: CGPoint(x: cx, y: cy),
                    startRadius: s * 0.04,
                    endRadius: glowR
                )
            )

        case .working:
            let glowR = s * 0.52
            ctx.fill(
                Path(ellipseIn: CGRect(x: cx - glowR, y: cy - glowR * 0.92, width: glowR * 2, height: glowR * 1.84)),
                with: .radialGradient(
                    Gradient(colors: [champagne.opacity(0.34), terracotta.opacity(0.24), .clear]),
                    center: CGPoint(x: cx, y: cy),
                    startRadius: s * 0.05,
                    endRadius: glowR
                )
            )
            let pulseR = s * (0.34 + CGFloat(sin(t * 6.0)) * 0.035)
            ctx.stroke(
                Path(ellipseIn: CGRect(x: cx - pulseR, y: cy - pulseR * 0.85, width: pulseR * 2, height: pulseR * 1.7)),
                with: .color(champagne.opacity(0.36)),
                lineWidth: max(0.85, s * 0.025)
            )
            drawCyberDataTrail(ctx: &ctx, cx: cx, cy: cy, s: s, facing: m.facing, t: t, primary: champagne, secondary: terracotta)

        case .attention:
            let glowR = s * 0.52
            ctx.fill(
                Path(ellipseIn: CGRect(x: cx - glowR, y: cy - glowR * 0.92, width: glowR * 2, height: glowR * 1.84)),
                with: .radialGradient(
                    Gradient(colors: [neonCoral.opacity(0.34), terracotta.opacity(0.26), .clear]),
                    center: CGPoint(x: cx, y: cy),
                    startRadius: s * 0.05,
                    endRadius: glowR
                )
            )
            // Dual-ring Coral-Red & Warm Champagne-Amber cyber radar!
            let rp1 = CGFloat(t.truncatingRemainder(dividingBy: 1.0) / 1.0)
            let rp2 = CGFloat((t + 0.5).truncatingRemainder(dividingBy: 1.0) / 1.0)
            let r1 = s * (0.26 + rp1 * 0.30)
            let r2 = s * (0.26 + rp2 * 0.30)
            ctx.stroke(
                Path(ellipseIn: CGRect(x: cx - r1, y: cy - r1, width: r1 * 2, height: r1 * 2)),
                with: .color(neonCoral.opacity(Double(1.0 - rp1) * 0.78)),
                lineWidth: max(1.0, s * 0.032)
            )
            ctx.stroke(
                Path(ellipseIn: CGRect(x: cx - r2, y: cy - r2, width: r2 * 2, height: r2 * 2)),
                with: .color(champagne.opacity(Double(1.0 - rp2) * 0.74)),
                lineWidth: max(0.9, s * 0.028)
            )

        case .done:
            let glowR = s * 0.54
            ctx.fill(
                Path(ellipseIn: CGRect(x: cx - glowR, y: cy - glowR * 0.92, width: glowR * 2, height: glowR * 1.84)),
                with: .radialGradient(
                    Gradient(colors: [champagne.opacity(0.32), neonMint.opacity(0.24), .clear]),
                    center: CGPoint(x: cx, y: cy),
                    startRadius: s * 0.05,
                    endRadius: glowR
                )
            )
            let auroraR = s * 0.41
            let auroraRect = CGRect(x: cx - auroraR, y: cy - auroraR, width: auroraR * 2, height: auroraR * 2)
            ctx.stroke(
                Path(ellipseIn: auroraRect),
                with: .conicGradient(
                    Gradient(colors: [terracotta, champagne, neonMint, warmPeach, terracotta]),
                    center: CGPoint(x: cx, y: cy),
                    angle: Angle(radians: t * 2.8)
                ),
                style: StrokeStyle(lineWidth: max(1.2, s * 0.042), lineCap: .round)
            )
        }

        // Draw animated Claude storybook sprite (crisp warm paper sticker fill)
        let drawSide = s * (isCompactStage ? 1.06 : 1.04)
        ctx.drawLayer { layerCtx in
            layerCtx.translateBy(x: cx, y: cy)
            layerCtx.rotate(by: Angle(radians: m.tiltRad))
            layerCtx.scaleBy(x: m.scaleX * m.facing, y: m.scaleY)
            let resolved = layerCtx.resolve(Image(nsImage: sprite))
            let rect = CGRect(x: -drawSide * 0.5, y: -drawSide * 0.5, width: drawSide, height: drawSide)
            layerCtx.draw(resolved, in: rect)
        }

        // Foreground warm-amber overlays per mood
        switch mood {
        case .idle:
            // Storybook idle sprite already has hand-drawn zZz — add a soft warm firefly glint instead of duplicate Zzz
            drawSparkleStar(ctx: &ctx, center: CGPoint(x: cx - s * 0.34, y: cy - s * 0.28), radius: s * 0.056, color: champagne.opacity(0.68), t: t * 0.9)

        case .working:
            drawSparkleStar(ctx: &ctx, center: CGPoint(x: cx + s * 0.34, y: cy - s * 0.32), radius: s * 0.068, color: champagne, t: t * 1.6)

        case .attention:
            // Position red alert dot on upper-right so her hand-drawn "!" wooden paddle on upper-left stays 100% clear!
            drawAlertBadge(ctx: &ctx, center: CGPoint(x: cx + s * 0.36, y: cy - s * 0.33), radius: s * 0.115, t: t)
            drawSparkleStar(ctx: &ctx, center: CGPoint(x: cx + s * 0.32, y: cy + s * 0.22), radius: s * 0.062, color: champagne, t: t * 2.0)

        case .done:
            for i in 0..<2 {
                let p = CGFloat((t * 0.95 + Double(i) * 0.5).truncatingRemainder(dividingBy: 1.0))
                let dx = cx + (i == 0 ? s * 0.36 : -s * 0.36) + CGFloat(sin(t * 5.0 + Double(i) * 2.0)) * s * 0.03
                let dy = cy - s * 0.16 - p * s * 0.30
                let dr = s * (0.048 + (1.0 - p) * 0.025)
                var diamond = Path()
                diamond.move(to: CGPoint(x: dx, y: dy - dr))
                diamond.addLine(to: CGPoint(x: dx + dr * 0.75, y: dy))
                diamond.addLine(to: CGPoint(x: dx, y: dy + dr))
                diamond.addLine(to: CGPoint(x: dx - dr * 0.75, y: dy))
                diamond.closeSubpath()
                let col = i == 0 ? champagne : warmPeach
                ctx.fill(diamond, with: .color(col.opacity(Double(sin(Double(p) * .pi)) * 0.95)))
            }
            drawSparkleStar(ctx: &ctx, center: CGPoint(x: cx - s * 0.36, y: cy - s * 0.28), radius: s * 0.086, color: champagne, t: t)
            drawSparkleStar(ctx: &ctx, center: CGPoint(x: cx + s * 0.37, y: cy - s * 0.30), radius: s * 0.084, color: terracotta, t: t + 0.9)
            drawSparkleStar(ctx: &ctx, center: CGPoint(x: cx, y: cy - s * 0.45), radius: s * 0.068, color: neonMint, t: t + 1.6)
        }
    }

    private func drawFallbackAppleAura(ctx: inout GraphicsContext, w: CGFloat, s: CGFloat, t: Double, mood: IslandMood, poke: Double) {
        let center = CGPoint(x: w * 0.5, y: s * 0.5)
        let pulse = CGFloat(sin(t * (mood == .attention ? 5.2 : 2.6)))
        let pokeScale = 1.0 + CGFloat(sin(poke * .pi)) * 0.14
        let ringRadius = s * (0.34 + pulse * (mood == .idle ? 0.012 : 0.025)) * pokeScale

        let gradientColors: [Color]
        switch mood {
        case .idle:
            gradientColors = [
                Color.white.opacity(0.45),
                Color(red: 0.55, green: 0.70, blue: 1.0).opacity(0.60),
                Color(red: 0.72, green: 0.58, blue: 1.0).opacity(0.45),
                Color.white.opacity(0.45)
            ]
        case .working:
            gradientColors = [
                Color(red: 0.36, green: 0.54, blue: 1.0),
                Color(red: 0.22, green: 0.86, blue: 1.0),
                Color(red: 0.76, green: 0.46, blue: 1.0),
                Color(red: 1.0, green: 0.62, blue: 0.32),
                Color(red: 0.36, green: 0.54, blue: 1.0)
            ]
        case .attention:
            gradientColors = [
                Color(red: 1.0, green: 0.26, blue: 0.34),
                Color(red: 1.0, green: 0.52, blue: 0.24),
                Color(red: 1.0, green: 0.22, blue: 0.52),
                Color(red: 1.0, green: 0.26, blue: 0.34)
            ]
        case .done:
            gradientColors = [
                Color(red: 0.16, green: 0.88, blue: 0.56),
                Color(red: 0.26, green: 0.90, blue: 0.84),
                Color(red: 0.45, green: 0.96, blue: 0.62),
                Color(red: 0.16, green: 0.88, blue: 0.56)
            ]
        }

        // Soft outer luminous halo
        let haloR = ringRadius * 1.38
        ctx.fill(
            Path(ellipseIn: CGRect(x: center.x - haloR, y: center.y - haloR, width: haloR * 2, height: haloR * 2)),
            with: .radialGradient(
                Gradient(colors: [mood.accentColor.opacity(mood == .idle ? 0.18 : 0.36), .clear]),
                center: center,
                startRadius: ringRadius * 0.45,
                endRadius: haloR
            )
        )

        // Attention radar ripple
        if mood == .attention {
            let ripplePhase = CGFloat(t.truncatingRemainder(dividingBy: 1.2) / 1.2)
            let rr = ringRadius * (1.0 + ripplePhase * 0.42)
            ctx.stroke(
                Path(ellipseIn: CGRect(x: center.x - rr, y: center.y - rr, width: rr * 2, height: rr * 2)),
                with: .color(Color(red: 1.0, green: 0.34, blue: 0.36).opacity(Double(1.0 - ripplePhase) * 0.72)),
                lineWidth: max(1.0, s * 0.032)
            )
        }

        // Rotating iridescent ring
        let ringRect = CGRect(x: center.x - ringRadius, y: center.y - ringRadius, width: ringRadius * 2, height: ringRadius * 2)
        let angle = Angle(radians: t * (mood == .working ? 2.4 : 0.85))
        ctx.stroke(
            Path(ellipseIn: ringRect),
            with: .conicGradient(Gradient(colors: gradientColors), center: center, angle: angle),
            style: StrokeStyle(lineWidth: max(1.8, s * (mood == .idle ? 0.068 : 0.095)), lineCap: .round)
        )

        // Inner obsidian-glass core
        let coreR = ringRadius * 0.74
        ctx.fill(
            Path(ellipseIn: CGRect(x: center.x - coreR, y: center.y - coreR, width: coreR * 2, height: coreR * 2)),
            with: .color(Color(red: 0.06, green: 0.07, blue: 0.10).opacity(0.90))
        )

        // Core Live Activity symbol
        switch mood {
        case .idle:
            let dotR = s * (0.065 + pulse * 0.012)
            ctx.fill(
                Path(ellipseIn: CGRect(x: center.x - dotR, y: center.y - dotR, width: dotR * 2, height: dotR * 2)),
                with: .color(Color.white.opacity(0.76))
            )

        case .working:
            // 4 crisp animated Apple Live Activity equalizer bars
            let barW = max(1.6, s * 0.056)
            let gap = barW * 1.48
            for i in 0..<4 {
                let phase = sin(t * 7.2 + Double(i) * 1.15) * 0.5 + 0.5
                let h = s * (0.11 + CGFloat(phase) * 0.22)
                let bx = center.x + (CGFloat(i) - 1.5) * gap - barW * 0.5
                let rect = CGRect(x: bx, y: center.y - h * 0.5, width: barW, height: h)
                let barColor = i % 2 == 0 ? Color(red: 0.45, green: 0.88, blue: 1.0) : Color.white.opacity(0.95)
                ctx.fill(Path(roundedRect: rect, cornerRadius: barW * 0.5), with: .color(barColor))
            }

        case .attention:
            // Crisp glowing exclamation mark
            let barW = max(1.8, s * 0.072)
            let barH = s * 0.18
            ctx.fill(
                Path(roundedRect: CGRect(x: center.x - barW * 0.5, y: center.y - s * 0.14, width: barW, height: barH), cornerRadius: barW * 0.5),
                with: .color(Color(red: 1.0, green: 0.45, blue: 0.45))
            )
            ctx.fill(
                Path(ellipseIn: CGRect(x: center.x - barW * 0.55, y: center.y + s * 0.08, width: barW * 1.1, height: barW * 1.1)),
                with: .color(Color(red: 1.0, green: 0.45, blue: 0.45))
            )

        case .done:
            // Crisp Apple emerald checkmark
            var check = Path()
            check.move(to: CGPoint(x: center.x - s * 0.13, y: center.y + s * 0.01))
            check.addLine(to: CGPoint(x: center.x - s * 0.03, y: center.y + s * 0.11))
            check.addLine(to: CGPoint(x: center.x + s * 0.15, y: center.y - s * 0.10))
            ctx.stroke(
                check,
                with: .color(Color(red: 0.30, green: 0.95, blue: 0.64)),
                style: StrokeStyle(lineWidth: max(1.8, s * 0.078), lineCap: .round, lineJoin: .round)
            )
        }
    }

    // MARK: - 5. DeepSeek 大肥鱼 (Low-Pixel Whale Maid: Sleep / Laptop Work / Rice Bowl / Coffee)

    private func drawDeepSeekWhale(ctx: inout GraphicsContext, w: CGFloat, s: CGFloat, patrolSpan: CGFloat, t: Double, mood: IslandMood, poke: Double) {
        if let baseSprite = CompanionSpriteStore.whaleSprites[mood] {
            let motion = computePetMotion(t: t, s: s, patrolSpan: patrolSpan, mood: mood, poke: poke)
            let activeSprite: NSImage
            var customOffsetX = motion.offsetX
            var customOffsetY = motion.offsetY
            var customScaleX = motion.scaleX
            var customScaleY = motion.scaleY
            var customTilt = motion.tiltRad
            let facing: CGFloat = 1.0 // Keep pixel whale logo, Zzz, chopsticks & mug unmirrored

            if poke > 0.15 {
                // Playful toggle between rice-eating & coffee sip on poke!
                let pickEat = (pokeNonce % 2 == 0)
                activeSprite = (pickEat ? CompanionSpriteStore.whaleSprites[.attention] : CompanionSpriteStore.whaleSprites[.done]) ?? baseSprite
                let hop = CGFloat(sin(poke * .pi))
                customOffsetX = 0
                customOffsetY = -hop * s * 0.10
                customScaleX = 1.0 + hop * 0.05
                customScaleY = 1.0 + hop * 0.07
                customTilt = sin(poke * .pi * 2.0) * 0.08
            } else {
                activeSprite = baseSprite
                switch mood {
                case .idle:
                    // Cozy gentle breathing under the whale blanket (sprite already includes pixel Zzz)
                    let breath = CGFloat(sin(t * 2.1))
                    customOffsetX = 0
                    customOffsetY = breath * s * 0.014
                    customScaleX = 1.0 + breath * 0.022
                    customScaleY = 1.0 - breath * 0.024
                    customTilt = 0
                case .working:
                    // Energetic pixel typing rhythm at her laptop!
                    let tap = CGFloat(abs(sin(t * 9.5)))
                    let sway = sin(t * 3.2)
                    customOffsetX = CGFloat(sway) * min(patrolSpan * 0.20, s * 0.10)
                    customOffsetY = -tap * s * 0.036
                    customScaleX = 1.0 + tap * 0.024
                    customScaleY = 1.0 - tap * 0.028
                    customTilt = sway * 0.045
                case .attention:
                    // Eager rice-bowl bounce waiting for user confirmation!
                    let bounce = CGFloat(abs(sin(t * 5.6)))
                    customOffsetX = 0
                    customOffsetY = -bounce * s * 0.070
                    customScaleX = 1.0 - bounce * 0.03
                    customScaleY = 1.0 + bounce * 0.045
                    customTilt = sin(t * 5.6) * 0.055
                case .done:
                    // Relaxed coffee-mug sway celebrating completion!
                    let sway = sin(t * 3.0)
                    customOffsetX = 0
                    customOffsetY = -CGFloat(abs(sin(t * 3.0))) * s * 0.035
                    customScaleX = 1.0
                    customScaleY = 1.0 + CGFloat(abs(sway)) * 0.02
                    customTilt = sway * 0.055
                }
            }

            let finalMotion = PetMotion(
                offsetX: customOffsetX,
                offsetY: customOffsetY,
                scaleX: customScaleX,
                scaleY: customScaleY,
                tiltRad: customTilt,
                facing: facing,
                isSecondaryBeat: motion.isSecondaryBeat
            )

            drawWhaleMaidSprite(ctx: &ctx, sprite: activeSprite, motion: finalMotion, w: w, s: s, t: t, mood: mood, poke: poke)
            return
        }
        drawFallbackVectorWhale(ctx: &ctx, cx: w * 0.5, s: s, t: t, mood: mood, poke: poke)
    }

    private func drawWhaleMaidSprite(
        ctx: inout GraphicsContext,
        sprite: NSImage,
        motion m: PetMotion,
        w: CGFloat,
        s: CGFloat,
        t: Double,
        mood: IslandMood,
        poke: Double
    ) {
        let cx = w * 0.5 + m.offsetX
        let cy = s * 0.54 + m.offsetY

        let deepBlue = Color(red: 0.30, green: 0.44, blue: 1.0)
        let neonCyan = Color(red: 0.22, green: 0.86, blue: 1.0)
        let neonMint = Color(red: 0.24, green: 0.96, blue: 0.68)
        let neonCoral = Color(red: 1.0, green: 0.30, blue: 0.40)

        // State-specific cyber-neon backdrop FX!
        switch mood {
        case .idle:
            // Soft breathing cyan-sapphire halo behind sleeping headphones girl
            let breathGlow = 0.20 + 0.08 * sin(t * 2.1)
            let glowR = s * 0.50
            ctx.fill(
                Path(ellipseIn: CGRect(x: cx - glowR, y: cy - glowR * 0.92, width: glowR * 2, height: glowR * 1.84)),
                with: .radialGradient(
                    Gradient(colors: [deepBlue.opacity(breathGlow), neonCyan.opacity(breathGlow * 0.45), .clear]),
                    center: CGPoint(x: cx, y: cy),
                    startRadius: s * 0.04,
                    endRadius: glowR
                )
            )

        case .working:
            // Skirt look + Cyber compute neon-blue aura & holographic data-stream trail!
            let glowR = s * 0.52
            ctx.fill(
                Path(ellipseIn: CGRect(x: cx - glowR, y: cy - glowR * 0.92, width: glowR * 2, height: glowR * 1.84)),
                with: .radialGradient(
                    Gradient(colors: [neonCyan.opacity(0.34), deepBlue.opacity(0.24), .clear]),
                    center: CGPoint(x: cx, y: cy),
                    startRadius: s * 0.05,
                    endRadius: glowR
                )
            )
            // Pulsing mini cyber-ring beneath her feet/trail
            let pulseR = s * (0.34 + CGFloat(sin(t * 6.0)) * 0.035)
            ctx.stroke(
                Path(ellipseIn: CGRect(x: cx - pulseR, y: cy - pulseR * 0.85, width: pulseR * 2, height: pulseR * 1.7)),
                with: .color(neonCyan.opacity(0.32)),
                lineWidth: max(0.85, s * 0.025)
            )
            drawCyberDataTrail(ctx: &ctx, cx: cx, cy: cy, s: s, facing: m.facing, t: t, primary: neonCyan, secondary: deepBlue)

        case .attention:
            // Black stockings look + Dual-color Coral/DeepSeek-Blue cyber radar alert rings!
            let glowR = s * 0.52
            ctx.fill(
                Path(ellipseIn: CGRect(x: cx - glowR, y: cy - glowR * 0.92, width: glowR * 2, height: glowR * 1.84)),
                with: .radialGradient(
                    Gradient(colors: [neonCoral.opacity(0.34), deepBlue.opacity(0.26), .clear]),
                    center: CGPoint(x: cx, y: cy),
                    startRadius: s * 0.05,
                    endRadius: glowR
                )
            )
            // Outer electric-blue radar ring + inner coral radar ring (phase offset!)
            let rp1 = CGFloat(t.truncatingRemainder(dividingBy: 1.0) / 1.0)
            let rp2 = CGFloat((t + 0.5).truncatingRemainder(dividingBy: 1.0) / 1.0)
            let r1 = s * (0.26 + rp1 * 0.30)
            let r2 = s * (0.26 + rp2 * 0.30)
            ctx.stroke(
                Path(ellipseIn: CGRect(x: cx - r1, y: cy - r1, width: r1 * 2, height: r1 * 2)),
                with: .color(neonCoral.opacity(Double(1.0 - rp1) * 0.78)),
                lineWidth: max(1.0, s * 0.032)
            )
            ctx.stroke(
                Path(ellipseIn: CGRect(x: cx - r2, y: cy - r2, width: r2 * 2, height: r2 * 2)),
                with: .color(neonCyan.opacity(Double(1.0 - rp2) * 0.72)),
                lineWidth: max(0.9, s * 0.028)
            )

        case .done:
            // White stockings look + Rotating DeepSeek neon aurora halo & celebration glow!
            let glowR = s * 0.54
            ctx.fill(
                Path(ellipseIn: CGRect(x: cx - glowR, y: cy - glowR * 0.92, width: glowR * 2, height: glowR * 1.84)),
                with: .radialGradient(
                    Gradient(colors: [neonCyan.opacity(0.32), neonMint.opacity(0.26), .clear]),
                    center: CGPoint(x: cx, y: cy),
                    startRadius: s * 0.05,
                    endRadius: glowR
                )
            )
            let auroraR = s * 0.41
            let auroraRect = CGRect(x: cx - auroraR, y: cy - auroraR, width: auroraR * 2, height: auroraR * 2)
            ctx.stroke(
                Path(ellipseIn: auroraRect),
                with: .conicGradient(
                    Gradient(colors: [deepBlue, neonCyan, neonMint, Color(red: 0.65, green: 0.52, blue: 1.0), deepBlue]),
                    center: CGPoint(x: cx, y: cy),
                    angle: Angle(radians: t * 2.8)
                ),
                style: StrokeStyle(lineWidth: max(1.2, s * 0.042), lineCap: .round)
            )
        }

        // Draw animated pixel DeepSeek sprite (slightly larger fill for crisp pixel readability)
        let drawSide = s * (isCompactStage ? 1.06 : 1.04)
        ctx.drawLayer { layerCtx in
            layerCtx.translateBy(x: cx, y: cy)
            layerCtx.rotate(by: Angle(radians: m.tiltRad))
            layerCtx.scaleBy(x: m.scaleX * m.facing, y: m.scaleY)
            let resolved = layerCtx.resolve(Image(nsImage: sprite))
            let rect = CGRect(x: -drawSide * 0.5, y: -drawSide * 0.5, width: drawSide, height: drawSide)
            layerCtx.draw(resolved, in: rect)
        }

        // Foreground neon accent overlays per mood
        switch mood {
        case .idle:
            // Pixel sleeping sprite already carries authentic pixel Zzz — keep subtle starry dream sparkle instead of duplicate Zzz
            drawSparkleStar(ctx: &ctx, center: CGPoint(x: cx - s * 0.34, y: cy - s * 0.28), radius: s * 0.056, color: neonCyan.opacity(0.65), t: t * 0.9)

        case .working:
            // Orbiting holographic cyan sparkle
            drawSparkleStar(ctx: &ctx, center: CGPoint(x: cx + m.facing * s * 0.34, y: cy - s * 0.32), radius: s * 0.072, color: neonCyan, t: t * 1.6)

        case .attention:
            drawAlertBadge(ctx: &ctx, center: CGPoint(x: cx + s * 0.35, y: cy - s * 0.32), radius: s * 0.125, t: t)
            drawSparkleStar(ctx: &ctx, center: CGPoint(x: cx - s * 0.34, y: cy - s * 0.24), radius: s * 0.068, color: neonCyan, t: t * 2.0)

        case .done:
            // Rising neon cyber-fireworks diamonds & stars!
            for i in 0..<2 {
                let p = CGFloat((t * 0.95 + Double(i) * 0.5).truncatingRemainder(dividingBy: 1.0))
                let dx = cx + (i == 0 ? s * 0.36 : -s * 0.36) + CGFloat(sin(t * 5.0 + Double(i) * 2.0)) * s * 0.03
                let dy = cy - s * 0.16 - p * s * 0.30
                let dr = s * (0.048 + (1.0 - p) * 0.025)
                var diamond = Path()
                diamond.move(to: CGPoint(x: dx, y: dy - dr))
                diamond.addLine(to: CGPoint(x: dx + dr * 0.75, y: dy))
                diamond.addLine(to: CGPoint(x: dx, y: dy + dr))
                diamond.addLine(to: CGPoint(x: dx - dr * 0.75, y: dy))
                diamond.closeSubpath()
                let col = i == 0 ? neonCyan : neonMint
                ctx.fill(diamond, with: .color(col.opacity(Double(sin(Double(p) * .pi)) * 0.95)))
            }
            drawSparkleStar(ctx: &ctx, center: CGPoint(x: cx - s * 0.36, y: cy - s * 0.28), radius: s * 0.086, color: neonCyan, t: t)
            drawSparkleStar(ctx: &ctx, center: CGPoint(x: cx + s * 0.37, y: cy - s * 0.30), radius: s * 0.084, color: Color(red: 1.0, green: 0.88, blue: 0.34), t: t + 0.9)
            drawSparkleStar(ctx: &ctx, center: CGPoint(x: cx, y: cy - s * 0.45), radius: s * 0.068, color: neonMint, t: t + 1.6)
        }
    }

    private func drawCyberDataTrail(
        ctx: inout GraphicsContext,
        cx: CGFloat,
        cy: CGFloat,
        s: CGFloat,
        facing: CGFloat,
        t: Double,
        primary: Color,
        secondary: Color
    ) {
        for i in 0..<4 {
            let p = CGFloat((t * 2.1 + Double(i) * 0.25).truncatingRemainder(dividingBy: 1.0))
            let tx = cx - facing * (s * 0.30 + p * s * 0.48)
            let ty = cy + s * (0.14 - p * 0.42) + CGFloat(sin(t * 7.5 + Double(i) * 1.4)) * s * 0.045
            let r = s * (0.040 + (1.0 - p) * 0.025)
            let alpha = Double(sin(Double(p) * .pi)) * 0.95
            if i % 2 == 0 {
                // Glowing cyan cyber diamond
                var d = Path()
                d.move(to: CGPoint(x: tx, y: ty - r))
                d.addLine(to: CGPoint(x: tx + r * 0.8, y: ty))
                d.addLine(to: CGPoint(x: tx, y: ty + r))
                d.addLine(to: CGPoint(x: tx - r * 0.8, y: ty))
                d.closeSubpath()
                ctx.fill(d, with: .color(primary.opacity(alpha)))
            } else {
                // Mini luminous cyber pixel square
                let sq = CGRect(x: tx - r * 0.6, y: ty - r * 0.6, width: r * 1.2, height: r * 1.2)
                ctx.fill(Path(roundedRect: sq, cornerRadius: r * 0.22), with: .color(secondary.opacity(alpha)))
            }
        }
    }

    private func drawMotionTrail(
        ctx: inout GraphicsContext,
        cx: CGFloat,
        cy: CGFloat,
        s: CGFloat,
        facing: CGFloat,
        t: Double,
        color: Color,
        isBubbles: Bool
    ) {
        for i in 0..<3 {
            let p = CGFloat((t * 1.9 + Double(i) * 0.33).truncatingRemainder(dividingBy: 1.0))
            let tx = cx - facing * (s * 0.30 + p * s * 0.42)
            let ty = cy + s * (0.14 - p * 0.40) + CGFloat(sin(t * 7.0 + Double(i))) * s * 0.04
            let r = s * (0.045 + (1.0 - p) * 0.03)
            let alpha = Double(sin(Double(p) * .pi)) * 0.90
            if isBubbles {
                ctx.stroke(
                    Path(ellipseIn: CGRect(x: tx - r, y: ty - r, width: r * 2, height: r * 2)),
                    with: .color(color.opacity(alpha)),
                    lineWidth: max(0.85, s * 0.028)
                )
            } else {
                drawSparkleStar(ctx: &ctx, center: CGPoint(x: tx, y: ty), radius: r * 1.35, color: color.opacity(alpha), t: t + Double(i))
            }
        }
    }

    private func drawFallbackVectorWhale(ctx: inout GraphicsContext, cx centerX: CGFloat, s: CGFloat, t: Double, mood: IslandMood, poke: Double) {
        let bob: CGFloat
        switch mood {
        case .idle: bob = CGFloat(sin(t * 2.0)) * s * 0.035
        case .working: bob = CGFloat(sin(t * 6.0)) * s * 0.038
        case .attention: bob = -CGFloat(abs(sin(t * 5.0))) * s * 0.075
        case .done: bob = -CGFloat(abs(sin(t * 4.0))) * s * 0.06
        }
        let pokeBounce = -CGFloat(sin(poke * .pi)) * s * 0.10
        let cy = s * 0.60 + bob + pokeBounce
        let cx = centerX - s * 0.06

        // Soft oceanic blue glow behind the chubby whale
        let whaleGlow = Color(red: 0.30, green: 0.46, blue: 1.0).opacity(mood == .idle ? 0.22 : 0.38)
        ctx.fill(
            Path(ellipseIn: CGRect(x: cx - s * 0.40, y: cy - s * 0.36, width: s * 0.88, height: s * 0.72)),
            with: .radialGradient(Gradient(colors: [whaleGlow, .clear]), center: CGPoint(x: cx + s * 0.04, y: cy), startRadius: s * 0.04, endRadius: s * 0.44)
        )

        // Water spout / bubbles above blowhole (x = cx - 0.02*s, y = cy - 0.26*s)
        let blowX = cx - s * 0.01
        let blowY = cy - s * 0.26
        drawWhaleSpoutAndBubbles(ctx: &ctx, origin: CGPoint(x: blowX, y: blowY), s: s, t: t, mood: mood, poke: poke)

        // Animated tail fluke on the right
        let tailSpeed = mood == .working ? 8.0 : (mood == .attention ? 9.5 : 2.8)
        let tailWag = CGFloat(sin(t * tailSpeed)) * s * 0.065

        var tail = Path()
        // Tail stem smoothly curving out from plump rear
        tail.move(to: CGPoint(x: cx + s * 0.24, y: cy + s * 0.02))
        tail.addQuadCurve(
            to: CGPoint(x: cx + s * 0.42, y: cy - s * 0.06 + tailWag),
            control: CGPoint(x: cx + s * 0.36, y: cy + s * 0.04 + tailWag * 0.4)
        )
        // Upper fluke lobe
        tail.addCurve(
            to: CGPoint(x: cx + s * 0.48, y: cy - s * 0.21 + tailWag),
            control1: CGPoint(x: cx + s * 0.41, y: cy - s * 0.15 + tailWag),
            control2: CGPoint(x: cx + s * 0.45, y: cy - s * 0.23 + tailWag)
        )
        tail.addQuadCurve(
            to: CGPoint(x: cx + s * 0.45, y: cy - s * 0.04 + tailWag),
            control: CGPoint(x: cx + s * 0.51, y: cy - s * 0.11 + tailWag)
        )
        // Lower fluke lobe
        tail.addCurve(
            to: CGPoint(x: cx + s * 0.49, y: cy + s * 0.09 + tailWag),
            control1: CGPoint(x: cx + s * 0.51, y: cy + s * 0.01 + tailWag),
            control2: CGPoint(x: cx + s * 0.52, y: cy + s * 0.07 + tailWag)
        )
        tail.addQuadCurve(
            to: CGPoint(x: cx + s * 0.36, y: cy + s * 0.07 + tailWag * 0.4),
            control: CGPoint(x: cx + s * 0.43, y: cy + s * 0.11 + tailWag * 0.7)
        )
        tail.addLine(to: CGPoint(x: cx + s * 0.22, y: cy + s * 0.15))
        tail.closeSubpath()

        let tailGradient = Gradient(colors: [
            Color(red: 0.30, green: 0.42, blue: 1.0),
            Color(red: 0.22, green: 0.56, blue: 0.99)
        ])
        ctx.fill(tail, with: .linearGradient(tailGradient, startPoint: CGPoint(x: cx + s * 0.22, y: cy - s * 0.18), endPoint: CGPoint(x: cx + s * 0.50, y: cy + s * 0.12)))

        // Extra-plump chubby whale body ("大肥鱼" silhouette!)
        var body = Path()
        body.move(to: CGPoint(x: cx - s * 0.34, y: cy + s * 0.06))
        // Big round forehead curving up to plump dome back
        body.addCurve(
            to: CGPoint(x: cx + s * 0.06, y: cy - s * 0.27),
            control1: CGPoint(x: cx - s * 0.36, y: cy - s * 0.18),
            control2: CGPoint(x: cx - s * 0.16, y: cy - s * 0.29)
        )
        // Plump back sloping down into tail root
        body.addCurve(
            to: CGPoint(x: cx + s * 0.32, y: cy + s * 0.08),
            control1: CGPoint(x: cx + s * 0.25, y: cy - s * 0.25),
            control2: CGPoint(x: cx + s * 0.35, y: cy - s * 0.08)
        )
        // Plump rounded belly curving back to chin
        body.addCurve(
            to: CGPoint(x: cx - s * 0.34, y: cy + s * 0.06),
            control1: CGPoint(x: cx + s * 0.24, y: cy + s * 0.27),
            control2: CGPoint(x: cx - s * 0.28, y: cy + s * 0.26)
        )
        body.closeSubpath()

        let bodyGrad = Gradient(colors: [
            Color(red: 0.35, green: 0.52, blue: 1.0),
            Color(red: 0.27, green: 0.41, blue: 0.99),
            Color(red: 0.23, green: 0.62, blue: 0.98)
        ])
        ctx.fill(body, with: .linearGradient(bodyGrad, startPoint: CGPoint(x: cx - s * 0.24, y: cy - s * 0.26), endPoint: CGPoint(x: cx + s * 0.28, y: cy + s * 0.24)))

        // Soft glossy highlight on plump whale back
        var shine = Path()
        shine.addEllipse(in: CGRect(x: cx - s * 0.20, y: cy - s * 0.21, width: s * 0.24, height: s * 0.09))
        ctx.fill(shine, with: .color(Color.white.opacity(0.24)))

        // Cream-white chubby lower belly patch
        var belly = Path()
        belly.move(to: CGPoint(x: cx - s * 0.31, y: cy + s * 0.11))
        belly.addQuadCurve(
            to: CGPoint(x: cx + s * 0.10, y: cy + s * 0.13),
            control: CGPoint(x: cx - s * 0.10, y: cy + s * 0.07)
        )
        belly.addQuadCurve(
            to: CGPoint(x: cx - s * 0.31, y: cy + s * 0.11),
            control: CGPoint(x: cx - s * 0.12, y: cy + s * 0.27)
        )
        belly.closeSubpath()
        ctx.fill(belly, with: .color(Color(red: 0.91, green: 0.96, blue: 1.0)))

        // Cute subtle whale belly lines
        let grooveStyle = StrokeStyle(lineWidth: max(0.7, s * 0.020), lineCap: .round)
        for gxOffset in [-0.18, -0.10, -0.02] as [CGFloat] {
            var g = Path()
            g.move(to: CGPoint(x: cx + gxOffset * s, y: cy + s * 0.13))
            g.addLine(to: CGPoint(x: cx + (gxOffset + 0.02) * s, y: cy + s * 0.20))
            ctx.stroke(g, with: .color(Color(red: 0.52, green: 0.72, blue: 0.98).opacity(0.65)), style: grooveStyle)
        }

        // Flapping chubby side fin
        let finFlap = CGFloat(sin(t * (mood == .working ? 9.5 : 3.0))) * s * 0.035
        var fin = Path()
        fin.move(to: CGPoint(x: cx + s * 0.02, y: cy + s * 0.08))
        fin.addCurve(
            to: CGPoint(x: cx + s * 0.14, y: cy + s * 0.22 + finFlap),
            control1: CGPoint(x: cx + s * 0.14, y: cy + s * 0.08),
            control2: CGPoint(x: cx + s * 0.20, y: cy + s * 0.18 + finFlap)
        )
        fin.addQuadCurve(
            to: CGPoint(x: cx + s * 0.02, y: cy + s * 0.08),
            control: CGPoint(x: cx + s * 0.03, y: cy + s * 0.22 + finFlap * 0.5)
        )
        fin.closeSubpath()
        ctx.fill(fin, with: .color(Color(red: 0.20, green: 0.34, blue: 0.92)))

        // Expressive whale eye & rosy cheek
        let eyeX = cx - s * 0.17
        let eyeY = cy - s * 0.01
        let darkNavy = Color(red: 0.07, green: 0.10, blue: 0.24)

        // Rosy cheek below eye
        ctx.fill(
            Path(ellipseIn: CGRect(x: eyeX - s * 0.02, y: eyeY + s * 0.055, width: s * 0.10, height: s * 0.055)),
            with: .color(Color(red: 1.0, green: 0.58, blue: 0.72).opacity(0.68))
        )

        if mood == .idle && poke <= 0.1 {
            // Peaceful closed sleeping whale eye ◡
            var arc = Path()
            arc.move(to: CGPoint(x: eyeX - s * 0.055, y: eyeY))
            arc.addQuadCurve(to: CGPoint(x: eyeX + s * 0.055, y: eyeY), control: CGPoint(x: eyeX, y: eyeY + s * 0.052))
            ctx.stroke(arc, with: .color(darkNavy), style: StrokeStyle(lineWidth: max(1.2, s * 0.045), lineCap: .round))
        } else if mood == .done || poke > 0.25 {
            // Happy smiling whale eye ^
            var arc = Path()
            arc.move(to: CGPoint(x: eyeX - s * 0.058, y: eyeY + s * 0.015))
            arc.addQuadCurve(to: CGPoint(x: eyeX + s * 0.058, y: eyeY + s * 0.015), control: CGPoint(x: eyeX, y: eyeY - s * 0.06))
            ctx.stroke(arc, with: .color(darkNavy), style: StrokeStyle(lineWidth: max(1.3, s * 0.048), lineCap: .round))
        } else {
            let eyeR = mood == .attention ? s * 0.064 : s * 0.056
            ctx.fill(Path(ellipseIn: CGRect(x: eyeX - eyeR, y: eyeY - eyeR, width: eyeR * 2, height: eyeR * 2)), with: .color(darkNavy))
            ctx.fill(Path(ellipseIn: CGRect(x: eyeX - eyeR * 0.55, y: eyeY - eyeR * 0.62, width: eyeR * 0.78, height: eyeR * 0.78)), with: .color(.white))
        }

        // Cute gentle smile corner
        var smile = Path()
        smile.move(to: CGPoint(x: cx - s * 0.30, y: cy + s * 0.09))
        smile.addQuadCurve(to: CGPoint(x: cx - s * 0.17, y: cy + s * 0.085), control: CGPoint(x: cx - s * 0.23, y: cy + s * 0.125))
        ctx.stroke(smile, with: .color(darkNavy.opacity(0.75)), style: StrokeStyle(lineWidth: max(0.85, s * 0.028), lineCap: .round))

        if mood == .attention {
            drawAlertBadge(ctx: &ctx, center: CGPoint(x: cx + s * 0.34, y: blowY - s * 0.12), radius: s * 0.12, t: t)
        }
    }

    private func drawWhaleSpoutAndBubbles(
        ctx: inout GraphicsContext,
        origin: CGPoint,
        s: CGFloat,
        t: Double,
        mood: IslandMood,
        poke: Double
    ) {
        let waterColor = Color(red: 0.55, green: 0.88, blue: 1.0)
        switch mood {
        case .idle:
            // Single slow rising translucent bubble
            let p = CGFloat(t.truncatingRemainder(dividingBy: 2.6) / 2.6)
            let bx = origin.x + CGFloat(sin(Double(p) * 5.0)) * s * 0.04
            let by = origin.y - p * s * 0.24
            let r = s * (0.038 + p * 0.024)
            let alpha = Double(sin(Double(p) * .pi)) * 0.85
            ctx.stroke(
                Path(ellipseIn: CGRect(x: bx - r, y: by - r, width: r * 2, height: r * 2)),
                with: .color(waterColor.opacity(alpha)),
                lineWidth: max(0.9, s * 0.028)
            )

        case .working:
            // Stream of 3 buoyant bubbles
            for i in 0..<3 {
                let p = CGFloat((t * 1.4 + Double(i) * 0.33).truncatingRemainder(dividingBy: 1.0))
                let bx = origin.x + CGFloat(i - 1) * s * 0.055 + CGFloat(sin(t * 5.0 + Double(i))) * s * 0.02
                let by = origin.y - p * s * 0.26
                let r = s * (0.032 + (1.0 - p) * 0.026)
                ctx.fill(
                    Path(ellipseIn: CGRect(x: bx - r, y: by - r, width: r * 2, height: r * 2)),
                    with: .color(waterColor.opacity(Double(1.0 - p) * 0.90))
                )
            }

        case .attention, .done:
            // Iconic twin-arc water fountain spout!
            let spoutPulse = CGFloat(sin(t * 6.5)) * s * 0.025
            let spoutStyle = StrokeStyle(lineWidth: max(1.3, s * 0.045), lineCap: .round)
            for sign: CGFloat in [-1, 1] {
                var arc = Path()
                arc.move(to: origin)
                arc.addQuadCurve(
                    to: CGPoint(x: origin.x + sign * s * 0.14, y: origin.y - s * 0.13 + spoutPulse),
                    control: CGPoint(x: origin.x + sign * s * 0.04, y: origin.y - s * 0.24 + spoutPulse)
                )
                ctx.stroke(arc, with: .color(waterColor.opacity(0.92)), style: spoutStyle)
            }
            if mood == .done {
                drawSparkleStar(ctx: &ctx, center: CGPoint(x: origin.x - s * 0.17, y: origin.y - s * 0.18), radius: s * 0.07, color: Color(red: 1.0, green: 0.88, blue: 0.32), t: t)
                drawSparkleStar(ctx: &ctx, center: CGPoint(x: origin.x + s * 0.18, y: origin.y - s * 0.19), radius: s * 0.075, color: Color(red: 0.34, green: 0.95, blue: 0.68), t: t + 1.0)
            }
        }

        if poke > 0.15 {
            let r = s * 0.065 * CGFloat(1.0 - poke * 0.3)
            let by = origin.y - CGFloat(1.0 - poke) * s * 0.24
            ctx.stroke(
                Path(ellipseIn: CGRect(x: origin.x - r, y: by - r, width: r * 2, height: r * 2)),
                with: .color(Color.white.opacity(poke)),
                lineWidth: max(1.0, s * 0.032)
            )
        }
    }

    // MARK: - Shared Micro Effects

    private func drawAlertBadge(ctx: inout GraphicsContext, center: CGPoint, radius: CGFloat, t: Double) {
        let pulse = 1.0 + CGFloat(sin(t * 7.0)) * 0.10
        let r = radius * pulse
        ctx.fill(
            Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)),
            with: .color(Color(red: 1.0, green: 0.28, blue: 0.32))
        )
        ctx.stroke(
            Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)),
            with: .color(Color.white.opacity(0.85)),
            lineWidth: max(0.8, r * 0.18)
        )
        // White '!'
        let bw = max(1.2, r * 0.34)
        ctx.fill(
            Path(roundedRect: CGRect(x: center.x - bw * 0.5, y: center.y - r * 0.55, width: bw, height: r * 0.72), cornerRadius: bw * 0.5),
            with: .color(.white)
        )
        ctx.fill(
            Path(ellipseIn: CGRect(x: center.x - bw * 0.55, y: center.y + r * 0.28, width: bw * 1.1, height: bw * 1.1)),
            with: .color(.white)
        )
    }

    private func drawSparkleStar(ctx: inout GraphicsContext, center: CGPoint, radius: CGFloat, color: Color, t: Double) {
        let twinkle = CGFloat(0.68 + 0.32 * sin(t * 5.2))
        let r = radius * twinkle
        let inner = r * 0.28
        var star = Path()
        star.move(to: CGPoint(x: center.x, y: center.y - r))
        star.addQuadCurve(to: CGPoint(x: center.x + r, y: center.y), control: CGPoint(x: center.x + inner, y: center.y - inner))
        star.addQuadCurve(to: CGPoint(x: center.x, y: center.y + r), control: CGPoint(x: center.x + inner, y: center.y + inner))
        star.addQuadCurve(to: CGPoint(x: center.x - r, y: center.y), control: CGPoint(x: center.x - inner, y: center.y + inner))
        star.addQuadCurve(to: CGPoint(x: center.x, y: center.y - r), control: CGPoint(x: center.x - inner, y: center.y - inner))
        star.closeSubpath()
        ctx.fill(star, with: .color(color))
    }

    private func drawSleepingZ(ctx: inout GraphicsContext, origin: CGPoint, s: CGFloat, t: Double) {
        let p = CGFloat(t.truncatingRemainder(dividingBy: 2.8) / 2.8)
        let zOrigin = CGPoint(x: origin.x + p * s * 0.08, y: origin.y - p * s * 0.14)
        let zSize = s * (0.075 + p * 0.03)
        let alpha = Double(sin(Double(p) * .pi)) * 0.78
        var z = Path()
        z.move(to: CGPoint(x: zOrigin.x - zSize * 0.5, y: zOrigin.y - zSize * 0.5))
        z.addLine(to: CGPoint(x: zOrigin.x + zSize * 0.5, y: zOrigin.y - zSize * 0.5))
        z.addLine(to: CGPoint(x: zOrigin.x - zSize * 0.5, y: zOrigin.y + zSize * 0.5))
        z.addLine(to: CGPoint(x: zOrigin.x + zSize * 0.5, y: zOrigin.y + zSize * 0.5))
        ctx.stroke(
            z,
            with: .color(Color(red: 0.78, green: 0.86, blue: 1.0).opacity(alpha)),
            style: StrokeStyle(lineWidth: max(0.9, s * 0.03), lineCap: .round, lineJoin: .round)
        )
    }

    private func drawPokeParticles(ctx: inout GraphicsContext, cx: CGFloat, s: CGFloat, progress: Double, theme: IslandTheme) {
        let alpha = max(0, 1.0 - progress)
        let color: Color
        switch theme {
        case .deepseekWhale: color = Color(red: 0.45, green: 0.86, blue: 1.0)
        case .appleAura: color = Color(red: 1.0, green: 0.72, blue: 0.34)
        case .mochiGhost: color = Color(red: 0.62, green: 0.52, blue: 1.0)
        case .pixelPet: color = Color(red: 0.92, green: 0.94, blue: 1.0)
        case .minimalCat: color = Color(red: 1.0, green: 0.50, blue: 0.68)
        }
        for i in 0..<3 {
            let angle = -Double.pi * 0.75 + Double(i) * 0.45
            let dist = CGFloat(progress) * s * 0.36
            let px = cx + CGFloat(cos(angle)) * dist
            let py = s * 0.35 + CGFloat(sin(angle)) * dist - CGFloat(progress) * s * 0.08
            let r = s * 0.055 * CGFloat(1.0 - progress * 0.4)
            if theme == .deepseekWhale {
                ctx.stroke(
                    Path(ellipseIn: CGRect(x: px - r, y: py - r, width: r * 2, height: r * 2)),
                    with: .color(color.opacity(alpha)),
                    lineWidth: max(1.0, s * 0.03)
                )
            } else {
                drawSparkleStar(ctx: &ctx, center: CGPoint(x: px, y: py), radius: r * 1.4, color: color.opacity(alpha), t: progress * 4.0)
            }
        }
    }
}
