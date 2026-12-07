'use strict';

const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { AIApp, cleanTitle, makeUniqueKey } = require('./models');

const MAX_RUNNING_AGE_SEC = 15 * 60;
const MAX_CACHED_TASKS = 64;

function defaultClineRoots() {
  const baseAppSupport = process.platform === 'win32'
    ? (process.env.APPDATA || path.join(os.homedir(), 'AppData', 'Roaming'))
    : path.join(os.homedir(), 'Library', 'Application Support');

  const hosts = [
    { hostId: 'code', dir: 'Code' },
    { hostId: 'cursor', dir: 'Cursor' },
    { hostId: 'code-insiders', dir: 'Code - Insiders' },
  ];
  const flavors = [
    { extId: 'saoudrizwan.claude-dev', flavorName: 'Cline' },
    { extId: 'rooveterinaryinc.roo-cline', flavorName: 'Roo Code' },
  ];

  const roots = [];
  for (const h of hosts) {
    const gs = path.join(baseAppSupport, h.dir, 'User', 'globalStorage');
    for (const f of flavors) {
      roots.push({
        hostId: h.hostId,
        flavorName: f.flavorName,
        rootDir: path.join(gs, f.extId),
      });
    }
  }
  return roots;
}

class ClineMonitor {
  constructor({ roots = defaultClineRoots() } = {}) {
    this.roots = roots;
    this.messageCache = new Map(); // path -> { mtimeMs, size, summary, accessTick }
    this.titleIndexCache = new Map(); // path -> { mtimeMs, size, map }
    this.accessCounter = 0;
  }

  poll(now = new Date()) {
    const nowSec = now.getTime() / 1000;
    const cutoffSec = nowSec - 48 * 3600;
    const candidates = [];

    for (const root of this.roots) {
      const tasksDir = path.join(root.rootDir, 'tasks');
      if (!fs.existsSync(tasksDir)) continue;

      const titleIndex = this._loadCachedTaskHistoryTitles(root.rootDir);
      let entries;
      try {
        entries = fs.readdirSync(tasksDir, { withFileTypes: true });
      } catch {
        continue;
      }

      for (const entry of entries) {
        if (!entry.isDirectory()) continue;
        const uiFile = path.join(tasksDir, entry.name, 'ui_messages.json');
        try {
          const st = fs.statSync(uiFile);
          const mtimeSec = st.mtimeMs / 1000;
          if (mtimeSec >= cutoffSec && st.size > 0) {
            candidates.push({ root, taskId: entry.name, uiFile, mtimeMs: st.mtimeMs, mtimeSec, size: st.size, titleIndex });
          }
        } catch {}
      }
    }

    candidates.sort((a, b) => b.mtimeSec - a.mtimeSec);

    const results = [];
    for (const item of candidates.slice(0, 25)) {
      const summary = this._loadCachedSummary(item.uiFile, item.mtimeMs, item.size);
      if (!summary) continue;

      const resolved = ClineMonitor.classifySummary(summary, item.mtimeSec, nowSec);
      if (!resolved) continue;

      const rawTitle = item.titleIndex.get(item.taskId) || summary.firstTaskText;
      const title = cleanTitle(rawTitle, `${item.root.flavorName} 任务`);

      const hostSuffix = item.root.hostId === 'cursor' ? ' · Cursor' : '';
      const projectName = `${item.root.flavorName}${hostSuffix}`;
      const flavorSlug = item.root.flavorName.toLowerCase().replace(/\s+/g, '');
      const convId = `${item.root.hostId}:${flavorSlug}:${item.taskId}`;

      results.push({
        uniqueKey: makeUniqueKey(AIApp.cline, convId),
        app: AIApp.cline,
        conversationId: convId,
        title,
        subtitle: resolved.subtitle,
        rawStatus: resolved.rawStatus,
        updatedAt: new Date(item.mtimeSec * 1000),
        projectName,
      });
    }

    return results;
  }

  _loadCachedSummary(uiFile, mtimeMs, size) {
    const existing = this.messageCache.get(uiFile);
    if (existing && existing.mtimeMs === mtimeMs && existing.size === size) {
      this.accessCounter += 1;
      existing.accessTick = this.accessCounter;
      return existing.summary;
    }

    let messages;
    try {
      const parsed = JSON.parse(fs.readFileSync(uiFile, 'utf8'));
      if (!Array.isArray(parsed) || parsed.length === 0) return null;
      messages = parsed;
    } catch {
      return null;
    }

    const summary = ClineMonitor.extractSummary(messages);
    if (!summary) return null;

    this.accessCounter += 1;
    if (this.messageCache.size >= MAX_CACHED_TASKS) {
      let oldestKey = null;
      let oldestTick = Infinity;
      for (const [k, v] of this.messageCache.entries()) {
        if (v.accessTick < oldestTick) {
          oldestTick = v.accessTick;
          oldestKey = k;
        }
      }
      if (oldestKey !== null) this.messageCache.delete(oldestKey);
    }
    this.messageCache.set(uiFile, { mtimeMs, size, summary, accessTick: this.accessCounter });
    return summary;
  }

  _loadCachedTaskHistoryTitles(rootDir) {
    const histPath = path.join(rootDir, 'state', 'taskHistory.json');
    let st;
    try {
      st = fs.statSync(histPath);
    } catch {
      return new Map();
    }
    const cached = this.titleIndexCache.get(histPath);
    if (cached && cached.mtimeMs === st.mtimeMs && cached.size === st.size) {
      return cached.map;
    }

    const map = new Map();
    try {
      const arr = JSON.parse(fs.readFileSync(histPath, 'utf8'));
      if (Array.isArray(arr)) {
        for (const item of arr) {
          if (item && item.id && item.task) {
            map.set(String(item.id), String(item.task));
          }
        }
      }
    } catch {}
    this.titleIndexCache.set(histPath, { mtimeMs: st.mtimeMs, size: st.size, map });
    return map;
  }

  static extractSummary(messages) {
    if (!Array.isArray(messages) || messages.length === 0) return null;
    const ignoredSays = new Set(['checkpoint_saved', 'api_req_finished', 'deleted_api_reqs']);
    let last = null;
    for (let i = messages.length - 1; i >= 0; i -= 1) {
      const m = messages[i];
      if (!m || typeof m !== 'object') continue;
      const mType = String(m.type || '').toLowerCase();
      const say = String(m.say || '').toLowerCase();
      if (mType === 'say' && ignoredSays.has(say)) continue;
      last = m;
      break;
    }
    if (!last) return null;

    const firstTask = messages.find((m) => m && m.say === 'task' && typeof m.text === 'string');
    const rawTs = Number(last.ts);
    const msgTs = Number.isFinite(rawTs) && rawTs > 0 ? (rawTs > 1e12 ? rawTs / 1000 : rawTs) : null;
    return {
      firstTaskText: firstTask ? firstTask.text : null,
      mType: String(last.type || '').toLowerCase(),
      ask: String(last.ask || '').toLowerCase(),
      say: String(last.say || '').toLowerCase(),
      partial: last.partial === true,
      msgTs,
    };
  }

  static classifyUIMessages(messages, fileMtimeSec, nowSec = Date.now() / 1000) {
    const summary = ClineMonitor.extractSummary(messages);
    if (!summary) return null;
    return ClineMonitor.classifySummary(summary, fileMtimeSec, nowSec);
  }

  static classifySummary(summary, fileMtimeSec, nowSec = Date.now() / 1000) {
    const age = nowSec - fileMtimeSec;
    const stamp = Math.max(summary.msgTs || fileMtimeSec, fileMtimeSec);
    const { mType, ask, say, partial } = summary;

    if (partial && age <= MAX_RUNNING_AGE_SEC) {
      return { rawStatus: { kind: 'running' }, subtitle: '正在执行任务' };
    }

    if ((mType === 'ask' && (ask === 'completion_result' || ask === 'resume_completed_task'))
        || (mType === 'say' && say === 'completion_result')) {
      if (age < 2.0) {
        return { rawStatus: { kind: 'running' }, subtitle: '正在收尾' };
      }
      return { rawStatus: { kind: 'completed', stamp }, subtitle: '已完成，待查看' };
    }

    if (mType === 'ask') {
      const askReasonMap = {
        tool: '等待你审批工具操作',
        command: '等待你审批命令执行',
        command_output: '等待你审批命令执行',
        followup: '等待你回答问题',
        plan_mode_respond: '等待你确认计划',
        use_mcp_server: '等待你审批 MCP 调用',
        browser_action_launch: '等待你审批浏览器操作',
        api_req_failed: '执行中断，等你处理',
        mistake_limit_reached: '执行中断，等你处理',
        auto_approval_max_req_reached: '执行中断，等你处理',
      };
      if (ask === 'resume_task') {
        return { rawStatus: { kind: 'idle', stamp }, subtitle: '' };
      }
      if (ask) {
        const reason = askReasonMap[ask] || '等待你确认操作';
        return { rawStatus: { kind: 'needsInput', reason, stamp }, subtitle: reason };
      }
    }

    if (mType === 'say' && age <= MAX_RUNNING_AGE_SEC) {
      return { rawStatus: { kind: 'running' }, subtitle: '正在执行任务' };
    }

    return { rawStatus: { kind: 'idle', stamp }, subtitle: '' };
  }
}

module.exports = { ClineMonitor, defaultClineRoots };
