'use strict';

const crypto = require('node:crypto');
const { APP_META } = require('./models');

const PUSH_CHANNELS = Object.freeze([
  {
    id: 'bark',
    displayName: 'Bark',
    shortName: 'Bark',
    isLiveActivity: false,
    urlPlaceholder: 'https://api.day.app/你的Key/',
    supportsSecret: false,
    hint: 'iPhone / Apple Watch 推荐：安装免费开源 Bark App，复制 GET 推送链接粘贴即可',
  },
  {
    id: 'dingtalk',
    displayName: '钉钉机器人',
    shortName: '钉钉',
    isLiveActivity: false,
    urlPlaceholder: 'https://oapi.dingtalk.com/robot/send?access_token=...',
    supportsSecret: true,
    hint: '全品牌手机/手表通用：电脑端钉钉群设置 → 机器人 → 自定义（关键词填「灵动岛」或大写「AI」）',
  },
  {
    id: 'feishu',
    displayName: '飞书机器人',
    shortName: '飞书',
    isLiveActivity: false,
    urlPlaceholder: 'https://open.feishu.cn/open-apis/bot/v2/hook/...',
    supportsSecret: true,
    hint: '全品牌手机/手表通用：建飞书群 → 添加自定义机器人 → 复制 Webhook 地址',
  },
  {
    id: 'wecom',
    displayName: '企业微信',
    shortName: '企微',
    isLiveActivity: false,
    urlPlaceholder: 'https://qyapi.weixin.qq.com/cgi-bin/webhook/send?key=...',
    supportsSecret: false,
    hint: '微信/全品牌手表通用：企业微信群 → 添加群机器人 → 复制 Webhook 地址',
  },
  {
    id: 'activitysmith',
    displayName: 'ActivitySmith 岛',
    shortName: 'iPhone岛',
    isLiveActivity: true,
    urlPlaceholder: '粘贴 ActivitySmith API Key (ask_...)',
    supportsSecret: false,
    hint: 'iPhone 顶部真·灵动岛同步：粘贴 Dashboard 的 API Key（ask_...），电脑红黄绿数字实时上岛',
  },
  {
    id: 'pushward',
    displayName: 'PushWard 岛',
    shortName: 'PushWard',
    isLiveActivity: true,
    urlPlaceholder: '粘贴 PushWard Integration Key (hlk_...)',
    supportsSecret: false,
    hint: 'iPhone 顶部真·灵动岛同步（永久免费 250 次/月）：粘贴 PushWard 的 Integration Key（hlk_...）',
  },
  {
    id: 'ntfy',
    displayName: 'ntfy',
    shortName: 'ntfy',
    isLiveActivity: false,
    urlPlaceholder: 'https://ntfy.sh/你的专属主题名',
    supportsSecret: false,
    hint: '安卓/iOS 免注册通用：手机装 ntfy App 订阅同一个主题名即可接收震动通知',
  },
  {
    id: 'webhook',
    displayName: 'Webhook',
    shortName: 'Webhook',
    isLiveActivity: false,
    urlPlaceholder: 'https://your-server.com/webhook',
    supportsSecret: false,
    hint: '通用 JSON POST：将任务状态、应用名、标题与时间戳推送到你的自定义接口',
  },
]);

const LIVE_ACTIVITY_CHANNELS = new Set(['activitysmith', 'pushward']);
const DEFAULT_LIVE_STREAM_KEY = 'ai-notch-island';

const VALID_CHANNEL_IDS = new Set(PUSH_CHANNELS.map((c) => c.id));

const DEFAULT_PUSH_CONFIG = Object.freeze({
  enabled: false,
  channel: 'bark',
  endpointURL: '',
  secret: '',
  channelConfigs: {},
  notifyRed: true,
  notifyGreen: true,
  onlyWhenIdle: false,
  idleThresholdSeconds: 60,
  pendingDelaySeconds: 0,
  minDurationForGreenSeconds: 0,
});

function sanitizeChannelConfigs(rawMap, primaryChannel, primaryURL, primarySecret) {
  const out = {};
  const srcMap = (rawMap && typeof rawMap === 'object' && !Array.isArray(rawMap)) ? rawMap : {};
  for (const ch of PUSH_CHANNELS) {
    const entry = srcMap[ch.id];
    if (entry && typeof entry === 'object') {
      const url = typeof entry.endpointURL === 'string' ? entry.endpointURL.trim() : '';
      const sec = typeof entry.secret === 'string' ? entry.secret.trim() : '';
      const en = entry.enabled !== undefined ? Boolean(entry.enabled) : Boolean(url);
      if (url || sec) {
        out[ch.id] = { endpointURL: url, secret: sec, enabled: en };
      }
    }
  }
  // Keep primary channel synced with top-level endpointURL / secret for full backward compatibility
  if (primaryURL) {
    const existing = out[primaryChannel];
    out[primaryChannel] = {
      endpointURL: primaryURL,
      secret: primarySecret,
      enabled: existing ? Boolean(existing.enabled) : true,
    };
  } else if (out[primaryChannel] && !primaryURL && rawMap === undefined) {
    // Legacy single-field caller cleared endpointURL
    delete out[primaryChannel];
  }
  return out;
}

function sanitizePushConfig(raw) {
  const src = (raw && typeof raw === 'object') ? raw : {};
  const channel = VALID_CHANNEL_IDS.has(src.channel) ? src.channel : 'bark';
  const rawPrimaryURL = typeof src.endpointURL === 'string' ? src.endpointURL.trim() : '';
  const rawPrimarySecret = typeof src.secret === 'string' ? src.secret.trim() : '';
  const channelConfigs = sanitizeChannelConfigs(src.channelConfigs, channel, rawPrimaryURL, rawPrimarySecret);
  const primaryEntry = channelConfigs[channel];
  return {
    enabled: Boolean(src.enabled),
    channel,
    endpointURL: primaryEntry ? primaryEntry.endpointURL : rawPrimaryURL,
    secret: primaryEntry ? primaryEntry.secret : rawPrimarySecret,
    channelConfigs,
    notifyRed: src.notifyRed !== undefined ? Boolean(src.notifyRed) : true,
    notifyGreen: src.notifyGreen !== undefined ? Boolean(src.notifyGreen) : true,
    onlyWhenIdle: Boolean(src.onlyWhenIdle),
    idleThresholdSeconds: Number.isFinite(Number(src.idleThresholdSeconds)) && Number(src.idleThresholdSeconds) >= 5
      ? Math.round(Number(src.idleThresholdSeconds))
      : 60,
    pendingDelaySeconds: Number.isFinite(Number(src.pendingDelaySeconds)) && Number(src.pendingDelaySeconds) >= 0
      ? Math.round(Number(src.pendingDelaySeconds))
      : 0,
    minDurationForGreenSeconds: Number.isFinite(Number(src.minDurationForGreenSeconds)) && Number(src.minDurationForGreenSeconds) >= 0
      ? Math.round(Number(src.minDurationForGreenSeconds))
      : 0,
  };
}

/**
 * Returns every enabled target (channel + URL + secret) that should receive pushes.
 * Supports simultaneous multi-channel push (e.g. Bark + DingTalk) while staying 100%
 * compatible with legacy single-channel configs.
 */
function getActiveTargets(rawConfig) {
  const config = sanitizePushConfig(rawConfig);
  const targets = [];
  for (const ch of PUSH_CHANNELS) {
    const entry = config.channelConfigs[ch.id];
    if (entry && entry.enabled && entry.endpointURL) {
      targets.push({
        channel: ch.id,
        endpointURL: entry.endpointURL,
        secret: entry.secret || '',
      });
    }
  }
  if (targets.length === 0 && Object.keys(config.channelConfigs).length === 0 && config.endpointURL) {
    targets.push({
      channel: config.channel,
      endpointURL: config.endpointURL,
      secret: config.secret || '',
    });
  }
  return targets;
}

function isLiveActivityChannel(channelId) {
  return LIVE_ACTIVITY_CHANNELS.has(channelId);
}

function getActiveAlertTargets(rawConfig) {
  return getActiveTargets(rawConfig).filter((t) => !isLiveActivityChannel(t.channel));
}

function getActiveLiveActivityTargets(rawConfig) {
  return getActiveTargets(rawConfig).filter((t) => isLiveActivityChannel(t.channel));
}

function normalizeAPIKey(raw) {
  let s = String(raw || '').trim();
  if (s.toLowerCase().startsWith('bearer ')) {
    s = s.slice(7).trim();
  }
  return s;
}

function buildLiveIslandSnapshot(tasks = []) {
  const reds = [];
  const yellows = [];
  const greens = [];
  for (const t of tasks) {
    if (t.state === 'red') reds.push(t);
    else if (t.state === 'yellow') yellows.push(t);
    else if (t.state === 'green') greens.push(t);
  }
  const lead = reds[0] || greens[0] || yellows[0] || null;
  const meta = lead ? APP_META[lead.app] : null;
  const leadAppLabel = lead ? (meta ? meta.displayName : String(lead.app || '')) : '';
  const rawTitle = lead ? String(lead.title || '').trim() : '';
  const leadTitle = rawTitle.length > 26 ? `${rawTitle.slice(0, 25)}…` : rawTitle;
  const leadSubtitle = lead ? String(lead.subtitle || '').trim() : '';
  const redCount = reds.length;
  const yellowCount = yellows.length;
  const greenCount = greens.length;
  const totalCount = redCount + yellowCount + greenCount;
  const mood = redCount > 0 ? 'attention' : (greenCount > 0 ? 'done' : (yellowCount > 0 ? 'working' : 'idle'));
  const trafficValue = `🔴${redCount} 🟡${yellowCount} 🟢${greenCount}`;
  const countSignature = `${mood}|${redCount}|${yellowCount}|${greenCount}`;
  const fullSignature = `${countSignature}|${leadAppLabel}|${leadTitle}`;
  return {
    redCount,
    yellowCount,
    greenCount,
    totalCount,
    mood,
    leadAppLabel,
    leadTitle,
    leadSubtitle,
    trafficValue,
    countSignature,
    fullSignature,
  };
}

function prepareLiveActivityRequest(channel, rawKey, snapshot, action = 'upsert', sound = null, streamKey = DEFAULT_LIVE_STREAM_KEY) {
  const key = normalizeAPIKey(rawKey);
  const shortName = channel === 'activitysmith' ? 'ActivitySmith' : 'PushWard';
  if (!key) {
    return { error: `请先粘贴 ${shortName} API Key` };
  }
  if (/^https?:\/\//i.test(key)) {
    const expected = channel === 'activitysmith' ? 'ask_...' : 'hlk_...';
    return { error: `这里请粘贴 API Key（以 ${expected} 开头），不要填网址` };
  }

  let colorName = 'green';
  let hexColor = '#38DE8F';
  let sfSymbol = 'checkmark.circle.fill';
  let badgeTitle = '空闲';
  let progressVal = 1.0;
  if (snapshot.mood === 'attention') {
    colorName = 'red';
    hexColor = '#FF4D57';
    sfSymbol = 'exclamationmark.triangle.fill';
    badgeTitle = '待审批';
    progressVal = 1.0;
  } else if (snapshot.mood === 'done') {
    colorName = 'green';
    hexColor = '#38DE8F';
    sfSymbol = 'checkmark.circle.fill';
    badgeTitle = '已完成';
    progressVal = 1.0;
  } else if (snapshot.mood === 'working') {
    colorName = 'yellow';
    hexColor = '#FCC23D';
    sfSymbol = 'sparkles';
    badgeTitle = '进行中';
    progressVal = 0.65;
  }

  const titleText = snapshot.leadAppLabel ? `AI 灵动岛 · ${snapshot.leadAppLabel}` : 'AI 灵动岛';
  const subtitleText = snapshot.leadTitle || snapshot.leadSubtitle || (action === 'end' ? '全部任务已处理' : '桌面实时同步中');

  if (channel === 'activitysmith') {
    const contentState = {
      title: action === 'end' ? 'AI 灵动岛' : titleText,
      subtitle: action === 'end' ? '全部任务已处理' : subtitleText,
      type: 'value',
      value: snapshot.trafficValue,
      color: colorName,
      icon: { symbol: sfSymbol, color: colorName },
      badge: { title: badgeTitle, color: action === 'end' ? 'gray' : colorName },
    };
    if (action === 'end') {
      contentState.auto_dismiss_minutes = 0;
    }
    const payload = { content_state: contentState };
    if (sound) payload.sound = sound;
    return {
      method: action === 'end' ? 'DELETE' : 'PUT',
      url: `https://activitysmith.com/api/live-activity/stream/${encodeURIComponent(streamKey)}`,
      headers: {
        Authorization: `Bearer ${key}`,
        'Content-Type': 'application/json; charset=utf-8',
      },
      body: JSON.stringify(payload),
    };
  }

  if (channel === 'pushward') {
    const content = {
      template: 'generic',
      state: `${snapshot.trafficValue} · ${badgeTitle}`,
      subtitle: action === 'end' ? '全部任务已处理' : (snapshot.leadAppLabel ? `${snapshot.leadAppLabel} · ${subtitleText}` : subtitleText),
      progress: progressVal,
      icon: sfSymbol,
      accent_color: hexColor,
    };
    if (action === 'end') {
      content.live_progress = false;
    }
    return {
      method: 'PATCH',
      url: `https://api.pushward.app/activities/${encodeURIComponent(streamKey)}`,
      headers: {
        Authorization: `Bearer ${key}`,
        'Content-Type': 'application/merge-patch+json',
      },
      body: JSON.stringify({
        state: action === 'end' ? 'ended' : 'ongoing',
        content,
      }),
    };
  }

  return { error: '该渠道不支持 iPhone 实时灵动岛' };
}

function normalizeBarkURL(rawURL) {
  const trimmed = String(rawURL || '').trim();
  let parsed;
  try {
    parsed = new URL(trimmed);
  } catch {
    return null;
  }
  if (parsed.protocol !== 'http:' && parsed.protocol !== 'https:') return null;
  const parts = parsed.pathname.split('/').filter(Boolean);
  if (parsed.hostname.toLowerCase() === 'api.day.app' && parts.length >= 1) {
    parsed.pathname = `/${parts[0]}`;
    parsed.search = '';
    parsed.hash = '';
    return parsed.toString();
  }
  if (parts.length >= 2 && (parts[1].includes('推送') || parts[1].includes('内容') || (parts[1].toLowerCase() === 'push' && parts.length > 2))) {
    parsed.pathname = `/${parts[0]}`;
  } else if (parts.length > 0) {
    parsed.pathname = `/${parts.join('/')}`;
  }
  return parsed.toString();
}

function dingTalkSign(timestampMs, secret) {
  const str = `${timestampMs}\n${secret}`;
  return crypto.createHmac('sha256', secret).update(str, 'utf8').digest('base64');
}

function feishuSign(timestampSec, secret) {
  const str = `${timestampSec}\n${secret}`;
  return crypto.createHmac('sha256', str).update('', 'utf8').digest('base64');
}

function formatMessageText(msg) {
  const headline = msg.event === 'needs_input'
    ? `🔴 待审批 · ${msg.appLabel}`
    : (msg.event === 'completed' ? `🟢 已完成 · ${msg.appLabel}` : '🧪 测试推送 · AI 灵动岛');
  const lines = [];
  if (msg.title) lines.push(msg.title);
  if (msg.subtitle && msg.subtitle !== msg.title) lines.push(msg.subtitle);
  if (msg.projectName) lines.push(`项目：${msg.projectName}`);
  const plainBody = lines.join('\n');
  const fullText = `${headline}\n${plainBody}\n（来自 AI 灵动岛）`;
  return { headline, plainBody, fullText };
}

function prepareRequest(rawConfig, message, now = new Date()) {
  const config = sanitizePushConfig(rawConfig);
  if (!config.endpointURL) {
    return { error: '请先填写推送链接' };
  }

  let baseURLStr;
  if (config.channel === 'bark') {
    baseURLStr = normalizeBarkURL(config.endpointURL);
  } else {
    try {
      const u = new URL(config.endpointURL);
      if (u.protocol === 'http:' || u.protocol === 'https:') baseURLStr = u.toString();
    } catch {
      baseURLStr = null;
    }
  }
  if (!baseURLStr) {
    return { error: '推送链接格式无效，需要以 http:// 或 https:// 开头' };
  }

  const { headline, plainBody, fullText } = formatMessageText(message);

  if (config.channel === 'bark') {
    return {
      url: baseURLStr,
      headers: { 'Content-Type': 'application/json; charset=utf-8' },
      body: JSON.stringify({
        title: headline,
        body: plainBody,
        group: 'AINotchIsland',
        level: message.isUrgent ? 'timeSensitive' : 'active',
      }),
    };
  }

  if (config.channel === 'dingtalk') {
    let targetURL = baseURLStr;
    if (config.secret) {
      const tsMs = String(now.getTime());
      const sign = dingTalkSign(tsMs, config.secret);
      const u = new URL(baseURLStr);
      u.searchParams.set('timestamp', tsMs);
      u.searchParams.set('sign', sign);
      targetURL = u.toString();
    }
    return {
      url: targetURL,
      headers: { 'Content-Type': 'application/json; charset=utf-8' },
      body: JSON.stringify({
        msgtype: 'text',
        text: { content: fullText },
      }),
    };
  }

  if (config.channel === 'feishu') {
    const payload = {
      msg_type: 'text',
      content: { text: fullText },
    };
    if (config.secret) {
      const tsSec = String(Math.floor(now.getTime() / 1000));
      payload.timestamp = tsSec;
      payload.sign = feishuSign(tsSec, config.secret);
    }
    return {
      url: baseURLStr,
      headers: { 'Content-Type': 'application/json; charset=utf-8' },
      body: JSON.stringify(payload),
    };
  }

  if (config.channel === 'wecom') {
    return {
      url: baseURLStr,
      headers: { 'Content-Type': 'application/json; charset=utf-8' },
      body: JSON.stringify({
        msgtype: 'text',
        text: { content: fullText },
      }),
    };
  }

  if (config.channel === 'ntfy') {
    return {
      url: baseURLStr,
      headers: {
        'Content-Type': 'text/plain; charset=utf-8',
        Title: message.isUrgent ? 'AINotchIsland - Approval Needed' : 'AINotchIsland - Task Update',
        Priority: message.isUrgent ? 'high' : 'default',
        Tags: message.isUrgent ? 'rotating_light' : 'white_check_mark',
      },
      body: fullText,
    };
  }

  return {
    url: baseURLStr,
    headers: { 'Content-Type': 'application/json; charset=utf-8' },
    body: JSON.stringify({
      source: 'AINotchIsland',
      event: message.event,
      app: message.app,
      appLabel: message.appLabel,
      title: message.title,
      subtitle: message.subtitle,
      projectName: message.projectName || '',
      message: fullText,
      timestamp: Math.floor(message.timestamp || now.getTime() / 1000),
    }),
  };
}

function formatMinutes(seconds) {
  const mins = Math.max(1, Math.floor(seconds / 60));
  return `${mins} 分钟`;
}

class RemotePushNotifier {
  constructor({ fetchImpl = globalThis.fetch } = {}) {
    this.fetchImpl = fetchImpl;
    this.didSeedInitial = false;
    this.pushedSignatures = new Map();
    this.runningStartedAt = new Map();
    this.pendingAlerts = new Map();
    this.liveTracks = new Map();
  }

  resetTracking() {
    this.didSeedInitial = false;
    this.pushedSignatures.clear();
    this.runningStartedAt.clear();
    this.pendingAlerts.clear();
  }

  extractMessagesToPush(tasks, rawConfig, systemIdleSeconds = 0, now = new Date()) {
    const config = sanitizePushConfig(rawConfig);
    const nowSec = now.getTime() / 1000;
    const currentKeys = new Set(tasks.map((t) => t.uniqueKey));

    if (this.pushedSignatures.size > 200) {
      for (const k of Array.from(this.pushedSignatures.keys())) {
        if (!currentKeys.has(k)) this.pushedSignatures.delete(k);
      }
    }
    for (const k of Array.from(this.pendingAlerts.keys())) {
      if (!currentKeys.has(k)) this.pendingAlerts.delete(k);
    }
    // Keep runningStartedAt for a 90s grace window so brief 1-poll monitor flickers never reset 5-min run duration
    for (const [k, info] of Array.from(this.runningStartedAt.entries())) {
      if (!currentKeys.has(k) && (nowSec - info.lastSeenAt > 90)) {
        this.runningStartedAt.delete(k);
      }
    }
    if (this.runningStartedAt.size > 200) {
      for (const k of Array.from(this.runningStartedAt.keys())) {
        if (!currentKeys.has(k)) this.runningStartedAt.delete(k);
      }
    }

    if (!this.didSeedInitial) {
      this.didSeedInitial = true;
      for (const t of tasks) {
        if (t.state === 'yellow') {
          this.runningStartedAt.set(t.uniqueKey, { startedAt: nowSec, lastSeenAt: nowSec });
        } else if (t.state === 'red' || t.state === 'green') {
          this.pushedSignatures.set(t.uniqueKey, { state: t.state, stamp: t.stateTimestamp || 0 });
        }
      }
      return [];
    }

    const activeTargets = getActiveAlertTargets(config);
    if (!config.enabled || activeTargets.length === 0) {
      for (const t of tasks) {
        if (t.state === 'yellow') {
          const existingRun = this.runningStartedAt.get(t.uniqueKey);
          this.runningStartedAt.set(t.uniqueKey, {
            startedAt: existingRun ? existingRun.startedAt : nowSec,
            lastSeenAt: nowSec,
          });
          this.pendingAlerts.delete(t.uniqueKey);
        } else if (t.state === 'red' || t.state === 'green') {
          this.pushedSignatures.set(t.uniqueKey, { state: t.state, stamp: t.stateTimestamp || 0 });
          this.pendingAlerts.delete(t.uniqueKey);
          if (t.state === 'green') this.runningStartedAt.delete(t.uniqueKey);
        }
      }
      return [];
    }

    const idlePassed = !config.onlyWhenIdle || systemIdleSeconds >= config.idleThresholdSeconds;
    const delayThreshold = Math.max(0, Number(config.pendingDelaySeconds) || 0);
    const minGreenDuration = Math.max(0, Number(config.minDurationForGreenSeconds) || 0);
    const out = [];

    for (const task of tasks) {
      if (task.state === 'yellow') {
        this.pendingAlerts.delete(task.uniqueKey);
        const existingRun = this.runningStartedAt.get(task.uniqueKey);
        this.runningStartedAt.set(task.uniqueKey, {
          startedAt: existingRun ? existingRun.startedAt : nowSec,
          lastSeenAt: nowSec,
        });
        continue;
      }

      if (task.state !== 'red' && task.state !== 'green') continue;
      const stamp = Number(task.stateTimestamp || 0);
      const prev = this.pushedSignatures.get(task.uniqueKey);
      const isNew = !prev || prev.state !== task.state || stamp > prev.stamp + 2.0;
      if (!isNew) continue;

      const wants = (task.state === 'red' && config.notifyRed) || (task.state === 'green' && config.notifyGreen);
      if (!wants) {
        this.pushedSignatures.set(task.uniqueKey, { state: task.state, stamp });
        this.pendingAlerts.delete(task.uniqueKey);
        if (task.state === 'green') this.runningStartedAt.delete(task.uniqueKey);
        continue;
      }

      let entry = this.pendingAlerts.get(task.uniqueKey);
      if (!entry || entry.state !== task.state || stamp > entry.stamp + 2.0) {
        const started = this.runningStartedAt.get(task.uniqueKey);
        const runDur = started != null ? Math.max(0, nowSec - started.startedAt) : 0;
        if (task.state === 'green') this.runningStartedAt.delete(task.uniqueKey);
        entry = {
          state: task.state,
          stamp,
          firstSeenAt: nowSec,
          runDurationAtEntry: runDur,
        };
        this.pendingAlerts.set(task.uniqueKey, entry);
      } else if (task.state === 'red') {
        const existingRun = this.runningStartedAt.get(task.uniqueKey);
        if (existingRun) existingRun.lastSeenAt = nowSec;
      }

      // Gate 1: Long-task filter for completed (green) alerts
      if (task.state === 'green' && minGreenDuration > 0 && entry.runDurationAtEntry < minGreenDuration) {
        this.pushedSignatures.set(task.uniqueKey, { state: task.state, stamp });
        this.pendingAlerts.delete(task.uniqueKey);
        continue;
      }

      // Gate 2: Unhandled pending delay (wait until alert remains unhandled >= pendingDelaySeconds)
      const elapsedPending = Math.max(0, nowSec - entry.firstSeenAt);
      if (delayThreshold > 0 && elapsedPending < delayThreshold) {
        continue;
      }

      // Gate 3: Optional desk-idle filter
      if (!idlePassed) {
        if (delayThreshold > 0) {
          // Keep waiting while pending-delay mode is active: if user steps away later without handling, still notify
          continue;
        }
        this.pushedSignatures.set(task.uniqueKey, { state: task.state, stamp });
        this.pendingAlerts.delete(task.uniqueKey);
        continue;
      }

      this.pushedSignatures.set(task.uniqueKey, { state: task.state, stamp });
      this.pendingAlerts.delete(task.uniqueKey);

      const subtitleParts = [];
      if (task.subtitle) subtitleParts.push(task.subtitle);
      if (task.state === 'green' && entry.runDurationAtEntry >= 60) {
        subtitleParts.push(`耗时 ${formatMinutes(entry.runDurationAtEntry)}`);
      }
      if (elapsedPending >= 60) {
        subtitleParts.push(`已挂起 ${formatMinutes(elapsedPending)}未处理`);
      }

      const meta = APP_META[task.app];
      out.push({
        event: task.state === 'red' ? 'needs_input' : 'completed',
        app: task.app,
        appLabel: meta ? meta.displayName : task.app,
        title: task.title || '',
        subtitle: subtitleParts.join(' · '),
        projectName: task.projectName || '',
        isUrgent: task.state === 'red',
        timestamp: stamp || nowSec,
      });
    }

    return out;
  }

  async send(rawConfig, message) {
    const prepared = prepareRequest(rawConfig, message);
    if (prepared.error) {
      return { ok: false, message: prepared.error };
    }
    if (typeof this.fetchImpl !== 'function') {
      return { ok: false, message: '当前运行环境不支持 HTTP 推送' };
    }
    try {
      const res = await this.fetchImpl(prepared.url, {
        method: 'POST',
        headers: prepared.headers,
        body: prepared.body,
        signal: typeof AbortSignal !== 'undefined' && AbortSignal.timeout ? AbortSignal.timeout(6000) : undefined,
      });
      if (!res.ok) {
        return { ok: false, message: `推送失败 (HTTP ${res.status})` };
      }
      try {
        const text = await res.text();
        if (text && text.trim().startsWith('{')) {
          const obj = JSON.parse(text);
          if (typeof obj.errcode === 'number' && obj.errcode !== 0) {
            return { ok: false, message: `接口拒绝：${obj.errmsg || `errcode ${obj.errcode}`}` };
          }
          if (typeof obj.code === 'number' && obj.code !== 0 && obj.code !== 200) {
            return { ok: false, message: `接口拒绝：${obj.message || obj.msg || `code ${obj.code}`}` };
          }
        }
      } catch {}
      return { ok: true, message: '推送成功，请查看手机/手表！' };
    } catch (err) {
      return { ok: false, message: `网络错误：${err.message || String(err)}` };
    }
  }

  async sendAll(rawConfig, message) {
    const targets = getActiveAlertTargets(rawConfig);
    if (targets.length === 0) {
      return [];
    }
    return Promise.all(
      targets.map(async (target) => {
        const result = await this.send(
          {
            enabled: true,
            channel: target.channel,
            endpointURL: target.endpointURL,
            secret: target.secret,
          },
          message
        );
        return { channel: target.channel, ...result };
      })
    );
  }

  extractLiveIslandActions(tasks, rawConfig, now = new Date()) {
    const config = sanitizePushConfig(rawConfig);
    const nowSec = now.getTime() / 1000;
    const snapshot = buildLiveIslandSnapshot(tasks);
    const activeMap = new Map();
    if (config.enabled) {
      for (const t of getActiveLiveActivityTargets(config)) {
        activeMap.set(t.channel, t.endpointURL);
      }
    }

    const actions = [];

    // 1. Dismiss any previously active Live Activity channel that was just turned off
    for (const [ch, track] of this.liveTracks.entries()) {
      if (track.isLiveActive && !activeMap.has(ch)) {
        const keyToUse = track.lastAPIKey || '';
        track.isLiveActive = false;
        track.lastFullSignature = '';
        track.lastCountSignature = '';
        track.lastMood = 'idle';
        track.idleSince = null;
        if (keyToUse) {
          actions.push({
            channel: ch,
            apiKey: keyToUse,
            snapshot: buildLiveIslandSnapshot([]),
            action: 'end',
            sound: 'none',
          });
        }
      }
    }

    // 2. Sync each enabled Live Activity channel
    for (const [ch, rawKey] of activeMap.entries()) {
      let track = this.liveTracks.get(ch);
      if (!track) {
        track = {
          isLiveActive: false,
          lastFullSignature: '',
          lastCountSignature: '',
          lastMood: 'idle',
          lastSentAt: 0,
          idleSince: null,
          lastAPIKey: rawKey,
          pushWardCreated: false,
        };
        this.liveTracks.set(ch, track);
      }
      track.lastAPIKey = rawKey;

      if (snapshot.totalCount === 0) {
        if (track.isLiveActive) {
          if (track.idleSince != null) {
            if (nowSec - track.idleSince >= 5.0) {
              track.isLiveActive = false;
              track.lastFullSignature = '';
              track.lastCountSignature = '';
              track.lastMood = 'idle';
              track.idleSince = null;
              track.lastSentAt = nowSec;
              actions.push({ channel: ch, apiKey: rawKey, snapshot, action: 'end', sound: 'none' });
            }
          } else {
            track.idleSince = nowSec;
          }
        }
        continue;
      }

      track.idleSince = null;
      if (track.isLiveActive && track.lastFullSignature === snapshot.fullSignature) {
        continue;
      }

      const countsOrMoodChanged = !track.isLiveActive || track.lastCountSignature !== snapshot.countSignature;
      if (!countsOrMoodChanged && (nowSec - track.lastSentAt < 8.0)) {
        continue;
      }

      let sound = 'none';
      if (snapshot.mood === 'attention' && track.lastMood !== 'attention') sound = 'callout';
      else if (snapshot.mood === 'done' && track.lastMood !== 'done') sound = 'chime';

      track.isLiveActive = true;
      track.lastFullSignature = snapshot.fullSignature;
      track.lastCountSignature = snapshot.countSignature;
      track.lastMood = snapshot.mood;
      track.lastSentAt = nowSec;
      actions.push({ channel: ch, apiKey: rawKey, snapshot, action: 'upsert', sound });
    }

    return actions;
  }

  async _ensurePushWardActivity(rawKey) {
    if (typeof this.fetchImpl !== 'function') return;
    const track = this.liveTracks.get('pushward') || {
      isLiveActive: false,
      lastFullSignature: '',
      lastCountSignature: '',
      lastMood: 'idle',
      lastSentAt: 0,
      idleSince: null,
      lastAPIKey: rawKey,
      pushWardCreated: false,
    };
    this.liveTracks.set('pushward', track);
    if (track.pushWardCreated) return;
    try {
      const res = await this.fetchImpl('https://api.pushward.app/activities', {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${normalizeAPIKey(rawKey)}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({ slug: DEFAULT_LIVE_STREAM_KEY, name: 'AI 灵动岛' }),
        signal: typeof AbortSignal !== 'undefined' && AbortSignal.timeout ? AbortSignal.timeout(6000) : undefined,
      });
      if (res && (res.ok || res.status === 409)) {
        track.pushWardCreated = true;
      }
    } catch {}
  }

  async executeLiveActivityAction({ channel, apiKey, snapshot, action, sound }) {
    const prepared = prepareLiveActivityRequest(channel, apiKey, snapshot, action, sound);
    if (prepared.error) {
      return { ok: false, message: prepared.error };
    }
    if (typeof this.fetchImpl !== 'function') {
      return { ok: false, message: '当前运行环境不支持 HTTP 同步' };
    }
    if (channel === 'pushward' && action === 'upsert') {
      await this._ensurePushWardActivity(apiKey);
    }
    try {
      const res = await this.fetchImpl(prepared.url, {
        method: prepared.method,
        headers: prepared.headers,
        body: prepared.body,
        signal: typeof AbortSignal !== 'undefined' && AbortSignal.timeout ? AbortSignal.timeout(6000) : undefined,
      });
      if (action === 'end' && res.status === 404) {
        return { ok: true, message: '手机灵动岛已是收起状态' };
      }
      if (!res.ok) {
        let detail = `HTTP ${res.status}`;
        try {
          const text = await res.text();
          if (text && text.trim().startsWith('{')) {
            const obj = JSON.parse(text);
            if (obj.message || obj.error) detail = String(obj.message || obj.error);
          }
        } catch {}
        if (res.status === 401 || res.status === 403) {
          return { ok: false, message: `API Key 无效或无权限（${detail}）` };
        }
        return { ok: false, message: `同步失败：${detail}` };
      }
      return { ok: true, message: action === 'end' ? '已收起手机灵动岛！' : '已同步到 iPhone 顶部灵动岛！' };
    } catch (err) {
      return { ok: false, message: `网络错误：${err.message || String(err)}` };
    }
  }

  async syncLiveIsland(tasks, rawConfig, now = new Date()) {
    const actions = this.extractLiveIslandActions(tasks, rawConfig, now);
    if (actions.length === 0) return [];
    return Promise.all(actions.map((item) => this.executeLiveActivityAction(item)));
  }

  async sendLiveIslandTest(channel, rawKey, tasks = []) {
    const realSnap = buildLiveIslandSnapshot(tasks);
    const snap = realSnap.totalCount > 0
      ? realSnap
      : {
          redCount: 0,
          yellowCount: 1,
          greenCount: 0,
          totalCount: 1,
          mood: 'working',
          leadAppLabel: '实时同步',
          leadTitle: '已连通，电脑红黄绿数字将自动上岛',
          leadSubtitle: '测试成功',
          trafficValue: '🔴0 🟡1 🟢0',
          countSignature: 'working|0|1|0',
          fullSignature: 'working|0|1|0|实时同步|已连通，电脑红黄绿数字将自动上岛',
        };
    const res = await this.executeLiveActivityAction({ channel, apiKey: rawKey, snapshot: snap, action: 'upsert', sound: 'chime' });
    if (res.ok) {
      const track = this.liveTracks.get(channel) || { pushWardCreated: false };
      this.liveTracks.set(channel, {
        ...track,
        isLiveActive: true,
        lastAPIKey: rawKey,
        lastFullSignature: snap.fullSignature,
        lastCountSignature: snap.countSignature,
        lastMood: snap.mood,
        lastSentAt: Date.now() / 1000,
        idleSince: null,
      });
    }
    return res;
  }

  async dismissLiveIsland(channel, rawKey) {
    const track = this.liveTracks.get(channel);
    if (track) {
      track.isLiveActive = false;
      track.lastFullSignature = '';
      track.lastCountSignature = '';
      track.lastMood = 'idle';
      track.idleSince = null;
    }
    return this.executeLiveActivityAction({
      channel,
      apiKey: rawKey,
      snapshot: buildLiveIslandSnapshot([]),
      action: 'end',
      sound: 'none',
    });
  }
}

module.exports = {
  PUSH_CHANNELS,
  DEFAULT_PUSH_CONFIG,
  DEFAULT_LIVE_STREAM_KEY,
  isLiveActivityChannel,
  sanitizePushConfig,
  getActiveTargets,
  getActiveAlertTargets,
  getActiveLiveActivityTargets,
  normalizeAPIKey,
  buildLiveIslandSnapshot,
  prepareLiveActivityRequest,
  normalizeBarkURL,
  dingTalkSign,
  feishuSign,
  prepareRequest,
  RemotePushNotifier,
};
