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
    case lxjFarmer

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .minimalCat: return "多多"
        case .pixelPet: return "银龙娘"
        case .mochiGhost: return "星狐娘"
        case .appleAura: return "焦糖妹"
        case .deepseekWhale: return "鲸鱼娘"
        case .lxjFarmer: return "场长"
        }
    }

    public var menuTitle: String {
        switch self {
        case .minimalCat: return "多多（布偶猫皮肤）"
        case .pixelPet: return "银龙娘（GPT 灵感皮肤）"
        case .mochiGhost: return "星狐娘（Gemini 灵感皮肤）"
        case .appleAura: return "焦糖妹（Claude 灵感皮肤）"
        case .deepseekWhale: return "鲸鱼娘（DeepSeek 灵感皮肤）"
        case .lxjFarmer: return "抱鸡场长（老乡鸡品牌皮肤）"
        }
    }

    public var skinTooltip: String {
        "切换桌宠皮肤：\(menuTitle)（仅改变灵动岛外观，不影响下方消息列表）"
    }

    public var symbolName: String {
        switch self {
        case .minimalCat: return "cat.fill"
        case .pixelPet: return "hexagon.fill"
        case .mochiGhost: return "sparkles"
        case .appleAura: return "sun.max.fill"
        case .deepseekWhale: return "water.waves"
        case .lxjFarmer: return "leaf.fill"
        }
    }

    public var chipAccent: Color {
        switch self {
        case .minimalCat: return Color(red: 0.92, green: 0.78, blue: 0.64)
        case .pixelPet: return Color(red: 0.90, green: 0.92, blue: 0.96)
        case .mochiGhost: return Color(red: 0.56, green: 0.48, blue: 1.0)
        case .appleAura: return Color(red: 0.91, green: 0.50, blue: 0.28)
        case .deepseekWhale: return Color(red: 0.30, green: 0.44, blue: 1.0)
        case .lxjFarmer: return Color(red: 0.05, green: 0.72, blue: 0.38)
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
            return red > 0 ? "银龙娘举牌：\(red) 条对话等你拍板 🐉" : "银龙娘晃着龙尾等你确认 🐉"
        case (.pixelPet, .working):
            return yellow > 0 ? "银龙娘敲电脑盯着 \(yellow) 个任务 💻" : "银龙娘展开小龙翼认真守护中 💻"
        case (.pixelPet, .done):
            return green > 0 ? "银龙娘捧黑咖庆祝，\(green) 个快验收 ☕" : "任务搞定，银龙娘喝黑咖休息 ✨"
        case (.pixelPet, .idle):
            return "银龙娘盖星结毯呼呼大睡 zZz"

        case (.mochiGhost, .attention):
            return red > 0 ? "星狐娘举牌：\(red) 条对话等你拍板 🦊" : "星狐娘竖起狐耳等你确认啦 🦊"
        case (.mochiGhost, .working):
            return yellow > 0 ? "星狐娘敲电脑盯着 \(yellow) 个任务 ✦" : "星狐娘异瞳闪耀全速守护中 ✦"
        case (.mochiGhost, .done):
            return green > 0 ? "星狐娘捧星杯欢呼，\(green) 个快验收 ✨" : "任务搞定，星狐娘摇尾庆祝 ✨"
        case (.mochiGhost, .idle):
            return "星狐娘窝着大狐尾盖星毯打盹 zZz"

        case (.appleAura, .attention):
            return red > 0 ? "焦糖妹举牌提醒：\(red) 条等你拍板 🌻" : "焦糖妹举着提醒牌等你确认啦 🌻"
        case (.appleAura, .working):
            return yellow > 0 ? "焦糖妹敲电脑盯着 \(yellow) 个任务 💻" : "焦糖妹优雅陪你推进度中 💻"
        case (.appleAura, .done):
            return green > 0 ? "焦糖妹捧红茶欢呼，\(green) 个快验收 ☕" : "任务搞定，焦糖妹喝暖茶小憩 ✨"
        case (.appleAura, .idle):
            return "焦糖妹盖着星芒毯打盹 zZz"

        case (.deepseekWhale, .attention):
            return red > 0 ? "鲸鱼娘端碗催单：\(red) 条等你拍板 🍚" : "鲸鱼娘端着饭碗等你确认啦 🍚"
        case (.deepseekWhale, .working):
            return yellow > 0 ? "鲸鱼娘敲电脑盯着 \(yellow) 个任务 💻" : "鲸鱼娘认真敲代码守护中 💻"
        case (.deepseekWhale, .done):
            return green > 0 ? "鲸鱼娘完工捧咖啡，\(green) 个快验收 ☕" : "任务搞定，鲸鱼娘喝咖啡摸鱼中 ☕"
        case (.deepseekWhale, .idle):
            return "鲸鱼娘盖鲸鱼被呼呼大睡 zZz"

        case (.lxjFarmer, .attention):
            return red > 0 ? "场长发消息催单：\(red) 条等你拍板 🐔" : "场长举着气泡等你确认啦 🐔"
        case (.lxjFarmer, .working):
            return yellow > 0 ? "场长拿放大镜盯着 \(yellow) 个任务 🔍" : "场长戴斗笠巡店盯进度中 🔍"
        case (.lxjFarmer, .done):
            return green > 0 ? "鸡汤炖好啦！\(green) 个任务快验收 🍲" : "任务搞定，场长请你喝热鸡汤 🍲"
        case (.lxjFarmer, .idle):
            return "场长捧着热鸡汤悠闲小憩中 🍲"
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
        case .minimalCat: return "点我摸摸头 · 支持 8 大 AI Agent 平台监控"
        case .pixelPet: return "点我干杯互动 · 支持 8 大 AI Agent 平台监控"
        case .mochiGhost: return "点我亮星芒 · 支持 8 大 AI Agent 平台监控"
        case .appleAura: return "点我干杯互动 · 支持 8 大 AI Agent 平台监控"
        case .deepseekWhale: return "点我投喂互动 · 支持 8 大 AI Agent 平台监控"
        case .lxjFarmer: return "点我喝口热鸡汤 · 老乡鸡抱鸡场长限定皮肤"
        }
    }

    public func pokeMessage(count: Int) -> String {
        let pool: [String]
        switch self {
        case .minimalCat:
            pool = ["呼噜呼噜～再摸摸多多的大白围脖！", "盯——别偷懒，多多帮你看着进度呢！", "多多踩踩奶，能量补满啦～"]
        case .pixelPet:
            pool = ["小龙翼扑棱一下，元气瞬间满格 🐉", "银龙娘递来一杯黑白星结黑咖 ☕", "摸摸小龙角，银龙娘随时陪你 ✨"]
        case .mochiGhost:
            pool = ["粉金异瞳闪一闪，灵感瞬间拉满 ✦", "毛茸茸大狐尾摇一摇，陪你推进度 🦊", "来杯星光热饮，星狐娘能量满格 💜"]
        case .appleAura:
            pool = ["焦糖红茶配星芒，思路瞬间清晰 ☕", "黑丝带星芒发卡闪一闪，帮你盯进度 ✨", "焦糖妹随时陪你优雅写代码 🧡"]
        case .deepseekWhale:
            pool = ["像素少了，饭量可不会少！🍚", "来杯鲸鱼热咖啡，元气满格 ☕", "鲸鱼娘随时待命陪你写代码！✨"]
        case .lxjFarmer:
            pool = ["来碗肥西老母鸡汤，干活更有劲！🍲", "场长拿放大镜帮你把关每一个细节 🔍", "小鸡出巡啦，门店和代码都要稳稳的 🐔"]
        }
        return pool[abs(count) % pool.count]
    }
}
