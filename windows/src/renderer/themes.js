'use strict';

window.ISLAND_THEMES = {
  minimalCat: {
    id: 'minimalCat',
    displayName: '多多',
    menuTitle: '多多（布偶猫皮肤）',
    avatarFile: 'duoduo_done.png',
    skinTooltip: '切换桌宠皮肤：多多（布偶猫皮肤，仅换外观不影响消息列表）',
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
    idleSub: '点我摸摸头 · 支持 8 大 AI Agent 平台监控',
    pokes: [
      '呼噜呼噜～再摸摸多多的大白围脖！',
      '盯——别偷懒，多多帮你看着进度呢！',
      '多多踩踩奶，能量补满啦～',
    ],
  },
  pixelPet: {
    id: 'pixelPet',
    displayName: '银龙娘',
    menuTitle: '银龙娘（GPT 灵感皮肤）',
    avatarFile: 'gpt_done.png',
    skinTooltip: '切换桌宠皮肤：银龙娘（GPT 灵感皮肤，仅换外观不影响消息列表）',
    chipAccent: '#e6ebf5',
    primary: '#f0f5ff',
    secondary: '#94a0b8',
    sparkleAlt: '#d1e0fa',
    headline(mood, r, y, g) {
      if (mood === 'attention') return r > 0 ? `银龙娘举牌：${r} 条对话等你拍板 🐉` : '银龙娘晃着龙尾等你确认 🐉';
      if (mood === 'working') return y > 0 ? `银龙娘敲电脑盯着 ${y} 个任务 💻` : '银龙娘展开小龙翼认真守护中 💻';
      if (mood === 'done') return g > 0 ? `银龙娘捧黑咖庆祝，${g} 个快验收 ☕` : '任务搞定，银龙娘喝黑咖休息 ✨';
      return '银龙娘盖星结毯呼呼大睡 zZz';
    },
    idleSub: '点我干杯互动 · 支持 8 大 AI Agent 平台监控',
    pokes: [
      '小龙翼扑棱一下，元气瞬间满格 🐉',
      '银龙娘递来一杯黑白星结黑咖 ☕',
      '摸摸小龙角，银龙娘随时陪你 ✨',
    ],
  },
  mochiGhost: {
    id: 'mochiGhost',
    displayName: '星狐娘',
    menuTitle: '星狐娘（Gemini 灵感皮肤）',
    avatarFile: 'gemini_done.png',
    skinTooltip: '切换桌宠皮肤：星狐娘（Gemini 灵感皮肤，仅换外观不影响消息列表）',
    chipAccent: '#8f7aff',
    primary: '#6ba3ff',
    secondary: '#b875ff',
    sparkleAlt: '#eba8ff',
    headline(mood, r, y, g) {
      if (mood === 'attention') return r > 0 ? `星狐娘举牌：${r} 条对话等你拍板 🦊` : '星狐娘竖起狐耳等你确认啦 🦊';
      if (mood === 'working') return y > 0 ? `星狐娘敲电脑盯着 ${y} 个任务 ✦` : '星狐娘异瞳闪耀全速守护中 ✦';
      if (mood === 'done') return g > 0 ? `星狐娘捧星杯欢呼，${g} 个快验收 ✨` : '任务搞定，星狐娘摇尾庆祝 ✨';
      return '星狐娘窝着大狐尾盖星毯打盹 zZz';
    },
    idleSub: '点我亮星芒 · 支持 8 大 AI Agent 平台监控',
    pokes: [
      '粉金异瞳闪一闪，灵感瞬间拉满 ✦',
      '毛茸茸大狐尾摇一摇，陪你推进度 🦊',
      '来杯星光热饮，星狐娘能量满格 💜',
    ],
  },
  appleAura: {
    id: 'appleAura',
    displayName: '焦糖妹',
    menuTitle: '焦糖妹（Claude 灵感皮肤）',
    avatarFile: 'claude_done.png',
    skinTooltip: '切换桌宠皮肤：焦糖妹（Claude 灵感皮肤，仅换外观不影响消息列表）',
    chipAccent: '#e88047',
    primary: '#ffb261',
    secondary: '#e0703d',
    sparkleAlt: '#ffd17a',
    headline(mood, r, y, g) {
      if (mood === 'attention') return r > 0 ? `焦糖妹举牌提醒：${r} 条等你拍板 🌻` : '焦糖妹举着提醒牌等你确认啦 🌻';
      if (mood === 'working') return y > 0 ? `焦糖妹敲电脑盯着 ${y} 个任务 💻` : '焦糖妹优雅陪你推进度中 💻';
      if (mood === 'done') return g > 0 ? `焦糖妹捧红茶欢呼，${g} 个快验收 ☕` : '任务搞定，焦糖妹喝暖茶小憩 ✨';
      return '焦糖妹盖着星芒毯打盹 zZz';
    },
    idleSub: '点我干杯互动 · 支持 8 大 AI Agent 平台监控',
    pokes: [
      '焦糖红茶配星芒，思路瞬间清晰 ☕',
      '黑丝带星芒发卡闪一闪，帮你盯进度 ✨',
      '焦糖妹随时陪你优雅写代码 🧡',
    ],
  },
  deepseekWhale: {
    id: 'deepseekWhale',
    displayName: '鲸鱼娘',
    menuTitle: '鲸鱼娘（DeepSeek 灵感皮肤）',
    avatarFile: 'whale_done.png',
    skinTooltip: '切换桌宠皮肤：鲸鱼娘（DeepSeek 灵感皮肤，仅换外观不影响消息列表）',
    chipAccent: '#4d70ff',
    primary: '#3ddbff',
    secondary: '#4075ff',
    sparkleAlt: '#5cf5db',
    headline(mood, r, y, g) {
      if (mood === 'attention') return r > 0 ? `鲸鱼娘端碗催单：${r} 条等你拍板 🍚` : '鲸鱼娘端着饭碗等你确认啦 🍚';
      if (mood === 'working') return y > 0 ? `鲸鱼娘敲电脑盯着 ${y} 个任务 💻` : '鲸鱼娘认真敲代码守护中 💻';
      if (mood === 'done') return g > 0 ? `鲸鱼娘完工捧咖啡，${g} 个快验收 ☕` : '任务搞定，鲸鱼娘喝咖啡摸鱼中 ☕';
      return '鲸鱼娘盖鲸鱼被呼呼大睡 zZz';
    },
    idleSub: '点我投喂互动 · 支持 8 大 AI Agent 平台监控',
    pokes: [
      '像素少了，饭量可不会少！🍚',
      '来杯鲸鱼热咖啡，元气满格 ☕',
      '鲸鱼娘随时待命陪你写代码！✨',
    ],
  },
  lxjFarmer: {
    id: 'lxjFarmer',
    displayName: '场长',
    menuTitle: '抱鸡场长（老乡鸡品牌皮肤）',
    avatarFile: 'lxj_done.png',
    skinTooltip: '切换桌宠皮肤：抱鸡场长（老乡鸡品牌皮肤，仅换外观不影响消息列表）',
    chipAccent: '#0eb860',
    primary: '#14d16e',
    secondary: '#008f44',
    sparkleAlt: '#ffd65c',
    headline(mood, r, y, g) {
      if (mood === 'attention') return r > 0 ? `场长发消息催单：${r} 条等你拍板 🐔` : '场长举着气泡等你确认啦 🐔';
      if (mood === 'working') return y > 0 ? `场长拿放大镜盯着 ${y} 个任务 🔍` : '场长戴斗笠巡店盯进度中 🔍';
      if (mood === 'done') return g > 0 ? `鸡汤炖好啦！${g} 个任务快验收 🍲` : '任务搞定，场长请你喝热鸡汤 🍲';
      return '场长捧着热鸡汤悠闲小憩中 🍲';
    },
    idleSub: '点我喝口热鸡汤 · 老乡鸡抱鸡场长限定皮肤',
    pokes: [
      '来碗肥西老母鸡汤，干活更有劲！🍲',
      '场长拿放大镜帮你把关每一个细节 🔍',
      '小鸡出巡啦，门店和代码都要稳稳的 🐔',
    ],
  },
};

window.THEME_ORDER = ['minimalCat', 'pixelPet', 'mochiGhost', 'appleAura', 'deepseekWhale', 'lxjFarmer'];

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
