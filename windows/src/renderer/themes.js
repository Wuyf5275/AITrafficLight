'use strict';

window.ISLAND_THEMES = {
  minimalCat: {
    id: 'minimalCat',
    displayName: '多多',
    menuTitle: '多多',
    chipAccent: '#ebc7a3',
    primary: '#ff8fbe',
    secondary: '#ffd670',
    sparkleAlt: '#ffe0f0',
    headline(mood, r, y, g) {
      if (mood === 'attention') return r > 0 ? `多多盯——！有 ${r} 个对话等你拍板` : '多多盯——！有对话在等你确认';
      if (mood === 'working') return y > 0 ? `多多正在「盯」着 ${y} 个任务` : '多多正在认真「盯」屏幕';
      if (mood === 'done') return g > 0 ? `喵～${g} 个任务做完啦，快夸多多` : '喵～任务顺利做完啦';
      return '多多揣手打盹中 zZz';
    },
    idleSub: '点我摸摸头 · 支持 Gemini / Codex / Claude',
    pokes: [
      '呼噜呼噜～再摸摸多多的大白围脖！',
      '盯——别偷懒，多多帮你看着进度呢！',
      '多多踩踩奶，能量补满啦～',
    ],
  },
  pixelPet: {
    id: 'pixelPet',
    displayName: 'GPT',
    menuTitle: 'GPT 银白小龙娘',
    chipAccent: '#e6ebf5',
    primary: '#f0f5ff',
    secondary: '#94a0b8',
    sparkleAlt: '#d1e0fa',
    headline(mood, r, y, g) {
      if (mood === 'attention') return r > 0 ? `GPT 白龙娘举牌：${r} 条等你拍板 🐉` : 'GPT 白龙娘晃着龙尾等你确认 🐉';
      if (mood === 'working') return y > 0 ? `GPT 白龙娘敲电脑推 ${y} 个任务 💻` : 'GPT 白龙娘展开小龙翼思考中 💻';
      if (mood === 'done') return g > 0 ? `GPT 完工捧黑咖，${g} 个快验收 ☕` : '任务搞定，白龙娘喝黑咖休息 ✨';
      return 'GPT 白龙娘盖星结毯呼呼大睡 zZz';
    },
    idleSub: '点我干杯互动 · 支持 Gemini / Codex / Claude',
    pokes: [
      '小龙翼扑棱一下，推理算力满格 🐉',
      '白龙娘递来一杯黑白星结黑咖 ☕',
      '摸摸小龙角，GPT 随时待命 ✨',
    ],
  },
  mochiGhost: {
    id: 'mochiGhost',
    displayName: 'Gemini',
    menuTitle: 'Gemini 异瞳星狐娘',
    chipAccent: '#8f7aff',
    primary: '#6ba3ff',
    secondary: '#b875ff',
    sparkleAlt: '#eba8ff',
    headline(mood, r, y, g) {
      if (mood === 'attention') return r > 0 ? `Gemini 狐娘举牌：${r} 条等你拍板 🦊` : 'Gemini 竖起狐耳等你确认啦 🦊';
      if (mood === 'working') return y > 0 ? `Gemini 狐娘敲电脑推 ${y} 个任务 ✦` : 'Gemini 异瞳闪耀全速推理中 ✦';
      if (mood === 'done') return g > 0 ? `Gemini 捧星杯欢呼，${g} 个快验收 ✨` : '任务搞定，星狐娘摇尾庆祝 ✨';
      return 'Gemini 窝着大狐尾盖星毯打盹 zZz';
    },
    idleSub: '点我亮星芒 · 支持 Gemini / Codex / Claude',
    pokes: [
      '粉金异瞳闪一闪，灵感瞬间拉满 ✦',
      '毛茸茸大狐尾摇一摇，陪你推进度 🦊',
      '来杯星光热饮，Gemini 能量满格 💜',
    ],
  },
  appleAura: {
    id: 'appleAura',
    displayName: 'Claude',
    menuTitle: 'Claude 焦糖星芒大小姐',
    chipAccent: '#e88047',
    primary: '#ffb261',
    secondary: '#e0703d',
    sparkleAlt: '#ffd17a',
    headline(mood, r, y, g) {
      if (mood === 'attention') return r > 0 ? `Claude 举牌提醒：${r} 条等你拍板 🌻` : 'Claude 举着提醒牌等你确认啦 🌻';
      if (mood === 'working') return y > 0 ? `Claude 敲电脑推 ${y} 个任务 💻` : 'Claude 优雅敲代码思考中 💻';
      if (mood === 'done') return g > 0 ? `Claude 捧红茶欢呼，${g} 个快验收 ☕` : '任务搞定，Claude 喝暖茶小憩 ✨';
      return 'Claude 盖着焦糖星芒毯打盹 zZz';
    },
    idleSub: '点我干杯互动 · 支持 Gemini / Codex / Claude',
    pokes: [
      '焦糖红茶配星芒，思路瞬间清晰 ☕',
      '黑丝带星芒发卡闪一闪，帮你盯进度 ✨',
      'Claude 大小姐随时陪你优雅写代码 🧡',
    ],
  },
  deepseekWhale: {
    id: 'deepseekWhale',
    displayName: 'DeepSeek',
    menuTitle: 'DeepSeek 蓝色鲸鱼娘',
    chipAccent: '#4d70ff',
    primary: '#3ddbff',
    secondary: '#4075ff',
    sparkleAlt: '#5cf5db',
    headline(mood, r, y, g) {
      if (mood === 'attention') return r > 0 ? `DeepSeek 端碗催单：${r} 条等你拍板 🍚` : 'DeepSeek 端着饭碗等你确认啦 🍚';
      if (mood === 'working') return y > 0 ? `DeepSeek 敲电脑推 ${y} 个任务 💻` : 'DeepSeek 认真敲代码中 💻';
      if (mood === 'done') return g > 0 ? `DeepSeek 完工捧咖啡，${g} 个快验收 ☕` : '任务搞定，DeepSeek 喝咖啡摸鱼中 ☕';
      return 'DeepSeek 盖鲸鱼被呼呼大睡 zZz';
    },
    idleSub: '点我投喂互动 · 支持 Gemini / Codex / Claude',
    pokes: [
      '像素少了，饭量可不会少！🍚',
      '来杯鲸鱼热咖啡，算力满格 ☕',
      'DeepSeek 随时待命！✨',
    ],
  },
};

window.THEME_ORDER = ['minimalCat', 'pixelPet', 'mochiGhost', 'appleAura', 'deepseekWhale'];

window.MOOD_COLORS = {
  idle: 'rgba(255, 255, 255, 0.55)',
  working: '#fcc23d',
  done: '#38de8f',
  attention: '#ff5c61',
};

window.resolveIslandMood = function resolveIslandMood(red, yellow, green) {
  if (red > 0) return 'attention';
  if (yellow > 0) return 'working';
  if (green > 0) return 'done';
  return 'idle';
};
