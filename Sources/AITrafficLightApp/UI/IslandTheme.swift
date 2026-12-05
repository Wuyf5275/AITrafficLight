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
        case .pixelPet: return "GPT"
        case .mochiGhost: return "Gemini"
        case .appleAura: return "Claude"
        case .deepseekWhale: return "DeepSeek"
        }
    }

    public var menuTitle: String {
        switch self {
        case .minimalCat: return "多多"
        case .pixelPet: return "GPT 银白小龙娘"
        case .mochiGhost: return "Gemini 异瞳星狐娘"
        case .appleAura: return "Claude 焦糖星芒大小姐"
        case .deepseekWhale: return "DeepSeek 蓝色鲸鱼娘"
        }
    }

    public var symbolName: String {
        switch self {
        case .minimalCat: return "cat.fill"
        case .pixelPet: return "hexagon.fill"
        case .mochiGhost: return "sparkles"
        case .appleAura: return "sun.max.fill"
        case .deepseekWhale: return "water.waves"
        }
    }

    public var chipAccent: Color {
        switch self {
        case .minimalCat: return Color(red: 0.92, green: 0.78, blue: 0.64)
        case .pixelPet: return Color(red: 0.90, green: 0.92, blue: 0.96)
        case .mochiGhost: return Color(red: 0.56, green: 0.48, blue: 1.0)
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
            return red > 0 ? "GPT 白龙娘举牌：\(red) 条等你拍板 🐉" : "GPT 白龙娘晃着龙尾等你确认 🐉"
        case (.pixelPet, .working):
            return yellow > 0 ? "GPT 白龙娘敲电脑推 \(yellow) 个任务 💻" : "GPT 白龙娘展开小龙翼思考中 💻"
        case (.pixelPet, .done):
            return green > 0 ? "GPT 完工捧黑咖，\(green) 个快验收 ☕" : "任务搞定，白龙娘喝黑咖休息 ✨"
        case (.pixelPet, .idle):
            return "GPT 白龙娘盖星结毯呼呼大睡 zZz"

        case (.mochiGhost, .attention):
            return red > 0 ? "Gemini 狐娘举牌：\(red) 条等你拍板 🦊" : "Gemini 竖起狐耳等你确认啦 🦊"
        case (.mochiGhost, .working):
            return yellow > 0 ? "Gemini 狐娘敲电脑推 \(yellow) 个任务 ✦" : "Gemini 异瞳闪耀全速推理中 ✦"
        case (.mochiGhost, .done):
            return green > 0 ? "Gemini 捧星杯欢呼，\(green) 个快验收 ✨" : "任务搞定，星狐娘摇尾庆祝 ✨"
        case (.mochiGhost, .idle):
            return "Gemini 窝着大狐尾盖星毯打盹 zZz"

        case (.appleAura, .attention):
            return red > 0 ? "Claude 举牌提醒：\(red) 条等你拍板 🌻" : "Claude 举着提醒牌等你确认啦 🌻"
        case (.appleAura, .working):
            return yellow > 0 ? "Claude 敲电脑推 \(yellow) 个任务 💻" : "Claude 优雅敲代码思考中 💻"
        case (.appleAura, .done):
            return green > 0 ? "Claude 捧红茶欢呼，\(green) 个快验收 ☕" : "任务搞定，Claude 喝暖茶小憩 ✨"
        case (.appleAura, .idle):
            return "Claude 盖着焦糖星芒毯打盹 zZz"

        case (.deepseekWhale, .attention):
            return red > 0 ? "DeepSeek 端碗催单：\(red) 条等你拍板 🍚" : "DeepSeek 端着饭碗等你确认啦 🍚"
        case (.deepseekWhale, .working):
            return yellow > 0 ? "DeepSeek 敲电脑推 \(yellow) 个任务 💻" : "DeepSeek 认真敲代码中 💻"
        case (.deepseekWhale, .done):
            return green > 0 ? "DeepSeek 完工捧咖啡，\(green) 个快验收 ☕" : "任务搞定，DeepSeek 喝咖啡摸鱼中 ☕"
        case (.deepseekWhale, .idle):
            return "DeepSeek 盖鲸鱼被呼呼大睡 zZz"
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
        case .pixelPet: return "点我干杯互动 · 支持 Gemini / Codex / Claude"
        case .mochiGhost: return "点我亮星芒 · 支持 Gemini / Codex / Claude"
        case .appleAura: return "点我干杯互动 · 支持 Gemini / Codex / Claude"
        case .deepseekWhale: return "点我投喂互动 · 支持 Gemini / Codex / Claude"
        }
    }

    public func pokeMessage(count: Int) -> String {
        let pool: [String]
        switch self {
        case .minimalCat:
            pool = ["呼噜呼噜～再摸摸多多的大白围脖！", "盯——别偷懒，多多帮你看着进度呢！", "多多踩踩奶，能量补满啦～"]
        case .pixelPet:
            pool = ["小龙翼扑棱一下，推理算力满格 🐉", "白龙娘递来一杯黑白星结黑咖 ☕", "摸摸小龙角，GPT 随时待命 ✨"]
        case .mochiGhost:
            pool = ["粉金异瞳闪一闪，灵感瞬间拉满 ✦", "毛茸茸大狐尾摇一摇，陪你推进度 🦊", "来杯星光热饮，Gemini 能量满格 💜"]
        case .appleAura:
            pool = ["焦糖红茶配星芒，思路瞬间清晰 ☕", "黑丝带星芒发卡闪一闪，帮你盯进度 ✨", "Claude 大小姐随时陪你优雅写代码 🧡"]
        case .deepseekWhale:
            pool = ["像素少了，饭量可不会少！🍚", "来杯鲸鱼热咖啡，算力满格 ☕", "DeepSeek 随时待命！✨"]
        }
        return pool[abs(count) % pool.count]
    }
}
