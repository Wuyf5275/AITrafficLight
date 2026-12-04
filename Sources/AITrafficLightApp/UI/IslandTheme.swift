import AITrafficLightCore
import SwiftUI

public enum IslandMood: String, CaseIterable, Sendable {
    case idle
    case working
    case done
    case attention

    public static func resolve(red: Int, yellow: Int, green: Int) -> IslandMood {
        if red > 0 { return .attention }
        if yellow > 0 { return .working }
        if green > 0 { return .done }
        return .idle
    }

    public var displayName: String {
        switch self {
        case .idle: return "空闲"
        case .working: return "进行中"
        case .done: return "已完成"
        case .attention: return "待处理"
        }
    }

    public var accentColor: Color {
        switch self {
        case .idle: return Color.white.opacity(0.65)
        case .working: return Color(red: 0.99, green: 0.76, blue: 0.24)
        case .done: return Color(red: 0.22, green: 0.87, blue: 0.56)
        case .attention: return Color(red: 1.0, green: 0.36, blue: 0.38)
        }
    }

    public var ambientGlow: Color {
        switch self {
        case .idle: return Color.white.opacity(0.10)
        case .working: return Color(red: 0.35, green: 0.72, blue: 1.0).opacity(0.28)
        case .done: return Color(red: 0.22, green: 0.88, blue: 0.56).opacity(0.32)
        case .attention: return Color(red: 1.0, green: 0.34, blue: 0.36).opacity(0.38)
        }
    }
}

public enum IslandTheme: String, Codable, CaseIterable, Identifiable, Sendable {
    case minimalCat
    case pixelPet
    case mochiGhost
    case appleAura
    case deepseekWhale

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .minimalCat: return "多多"
        case .pixelPet: return "像素萌宠"
        case .mochiGhost: return "老乡爱心小鸡"
        case .appleAura: return "Claude"
        case .deepseekWhale: return "大肥鱼"
        }
    }

    public var menuTitle: String {
        switch self {
        case .minimalCat: return "多多"
        case .pixelPet: return "复古像素柴犬"
        case .mochiGhost: return "老乡爱心小鸡"
        case .appleAura: return "Claude 暖光少女"
        case .deepseekWhale: return "DeepSeek 大肥鱼"
        }
    }

    public var symbolName: String {
        switch self {
        case .minimalCat: return "cat.fill"
        case .pixelPet: return "pawprint.fill"
        case .mochiGhost: return "bird.fill"
        case .appleAura: return "sun.max.fill"
        case .deepseekWhale: return "water.waves"
        }
    }

    public var chipAccent: Color {
        switch self {
        case .minimalCat: return Color(red: 0.92, green: 0.78, blue: 0.64)
        case .pixelPet: return Color(red: 0.96, green: 0.66, blue: 0.28)
        case .mochiGhost: return Color(red: 1.0, green: 0.34, blue: 0.28)
        case .appleAura: return Color(red: 0.91, green: 0.50, blue: 0.28)
        case .deepseekWhale: return Color(red: 0.30, green: 0.44, blue: 1.0)
        }
    }

    public func headline(mood: IslandMood, red: Int, yellow: Int, green: Int) -> String {
        switch (self, mood) {
        case (.minimalCat, .attention):
            return red > 0 ? "多多盯——！有 \(red) 个对话等你拍板" : "多多盯——！有对话在等你确认"
        case (.minimalCat, .working):
            return yellow > 0 ? "多多正在「盯」着 \(yellow) 个任务" : "多多正在认真「盯」屏幕"
        case (.minimalCat, .done):
            return green > 0 ? "喵～\(green) 个任务做完啦，快夸多多" : "喵～任务顺利做完啦"
        case (.minimalCat, .idle):
            return "多多揣手打盹中 zZz"

        case (.pixelPet, .attention):
            return red > 0 ? "汪！\(red) 条审批等你点一下" : "汪！有任务卡住等你确认"
        case (.pixelPet, .working):
            return yellow > 0 ? "像素柴犬正陪跑 \(yellow) 个任务" : "像素柴犬撒欢奔跑搬砖中"
        case (.pixelPet, .done):
            return green > 0 ? "汪汪！\(green) 个任务通关啦 ★" : "汪汪！任务通关啦 ★"
        case (.pixelPet, .idle):
            return "像素柴犬蹲在刘海边发呆"

        case (.mochiGhost, .attention):
            return red > 0 ? "老乡爱心小鸡提醒：\(red) 条等你拍板" : "老乡爱心小鸡急着找你啦"
        case (.mochiGhost, .working):
            return yellow > 0 ? "老乡爱心小鸡小跑推 \(yellow) 个任务" : "老乡爱心小鸡抱紧爱心努力干活中"
        case (.mochiGhost, .done):
            return green > 0 ? "耶～\(green) 个已完工，送你大爱心 ♥" : "耶～任务做完啦，送你大爱心 ♥"
        case (.mochiGhost, .idle):
            return "老乡爱心小鸡抱着大爱心打盹中 zZz"

        case (.appleAura, .attention):
            return red > 0 ? "轻敲！Claude 提醒：\(red) 条等你拍板" : "轻敲！Claude 等你确认方案啦"
        case (.appleAura, .working):
            return yellow > 0 ? "Claude 正深度思考推 \(yellow) 个任务" : "Claude 戴着暖光耳机深度思考中"
        case (.appleAura, .done):
            return green > 0 ? "Claude 写完啦，\(green) 个成果待查收 ✨" : "Claude 整理完成，快来看看 ✨"
        case (.appleAura, .idle):
            return "Claude 戴着暖光耳机小憩中 zZz"

        case (.deepseekWhale, .attention):
            return red > 0 ? "嘀嘀！大肥鱼招手：\(red) 条等你拍板" : "嘀嘀！大肥鱼拉响蓝红警报啦"
        case (.deepseekWhale, .working):
            return yellow > 0 ? "大肥鱼算力全开推 \(yellow) 个任务" : "大肥鱼戴耳机全速算力中"
        case (.deepseekWhale, .done):
            return green > 0 ? "大肥鱼满载完工，\(green) 个快验收 ✨" : "大肥鱼满载完工，快来看看 ✨"
        case (.deepseekWhale, .idle):
            return "大肥鱼戴着发光耳机小憩中 zZz"
        }
    }

    public func subtitle(mood: IslandMood, red: Int, yellow: Int, green: Int) -> String {
        var parts: [String] = []
        if red > 0 { parts.append("\(red) 待处理") }
        if yellow > 0 { parts.append("\(yellow) 进行中") }
        if green > 0 { parts.append("\(green) 已完成未读") }
        if !parts.isEmpty {
            return parts.joined(separator: " · ")
        }
        switch self {
        case .minimalCat: return "点我摸摸头 · 支持 Gemini / Codex / Claude"
        case .pixelPet: return "点我丢飞盘 · 支持 Gemini / Codex / Claude"
        case .mochiGhost: return "点我收爱心 · 支持 Gemini / Codex / Claude"
        case .appleAura: return "点我亮暖橘光环 · 支持 Gemini / Codex / Claude"
        case .deepseekWhale: return "点我触发霓虹光环 · 支持 Gemini / Codex / Claude"
        }
    }

    public func pokeMessage(count: Int) -> String {
        let pool: [String]
        switch self {
        case .minimalCat:
            pool = ["呼噜呼噜～再摸摸多多的大白围脖！", "盯——别偷懒，多多帮你看着进度呢！", "多多踩踩奶，能量补满啦～"]
        case .pixelPet:
            pool = ["摇尾巴！心情值 +10 ★", "汪！随时准备帮你提醒！", "转了个圈圈，状态满格！"]
        case .mochiGhost:
            pool = ["啾啾～老乡爱心小鸡送你大爱心 ♥", "鸡冠晃一晃，元气补满啦！", "咯咯～老乡爱心小鸡正帮你盯进度呢！"]
        case .appleAura:
            pool = ["思路理顺啦，正帮你盯着进度 ✨", "暖橘星芒光环充能完毕！", "Claude 随时准备陪你一起写～"]
        case .deepseekWhale:
            pool = ["耳机开降噪，专心帮你盯进度 ✨", "蓝鲸光环充能完毕，元气满格！", "DeepSeek 大肥鱼随时待命！"]
        }
        return pool[abs(count) % pool.count]
    }
}
