'use strict';

const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { AIApp, cleanTitle, makeUniqueKey } = require('./models');

const MAX_RUNNING_AGE_SEC = 15 * 60;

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
  }

  poll(now = new Date()) {
    const nowSec = now.getTime() / 1000;
    const cutoffSec = nowSec - 48 * 3600;
    const candidates = [];

    for (const root of this.roots) {
      const tasksDir = path.join(root.rootDir, 'tasks');
      if (!fs.existsSync(tasksDir)) continue;

      const titleIndex = ClineMonitor.loadTaskHistoryTitles(root.rootDir);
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
          if (mtimeSec >= cutoffSec) {
            candidates.push({ root, taskId: entry.name, uiFile, mtimeSec, titleIndex });
          }
        } catch {}
      }
    }

    candidates.sort((a, b) => b.mtimeSec - a.mtimeSec);

    const results = [];
    for (const item of candidates.slice(0, 25)) {
      let messages;
      try {
        const parsed = JSON.parse(fs.readFileSync(item.uiFile, 'utf8'));
        if (!Array.isArray(parsed) || parsed.length === 0) continue;
        messages = parsed;
      } catch {
        continue;
      }

      const resolved = ClineMonitor.classifyUIMessages(messages, item.mtimeSec, nowSec);
      if (!resolved) continue;

      const firstTask = messages.find((m) => m && m.say === 'task' && typeof m.text === 'string');
      const rawTitle = item.titleIndex.get(item.taskId) || (firstTask && firstTask.text);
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

  static classifyUIMessages(messages, fileMtimeSec, nowSec = Date.now() / 1000) {
    if (!Array.isArray(messages) || messages.length === 0) return null;
    const age = nowSec - fileMtimeSec;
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

    const mType = String(last.type || '').toLowerCase();
    const ask = String(last.ask || '').toLowerCase();
    const say = String(last.say || '').toLowerCase();
    const partial = last.partial === true;
    const rawTs = Number(last.ts);
    const msgTs = Number.isFinite(rawTs) && rawTs > 0 ? (rawTs > 1e12 ? rawTs / 1000 : rawTs) : fileMtimeSec;
    const stamp = Math.max(msgTs, fileMtimeSec);

    if (partial && age <= MAX_RUNNING_AGE_SEC) {
      return { rawStatus: { type: 'running' }, subtitle: '正在执行任务' };
    }

    if ((mType === 'ask' && (ask === 'completion_result' || ask === 'resume_completed_task'))
        || (mType === 'say' && say === 'completion_result')) {
      if (age < 2.0) {
        return { rawStatus: { type: 'running' }, subtitle: '正在收尾' };
      }
      return { rawStatus: { type: 'completed', stamp }, subtitle: '已完成，待查看' };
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
        return { rawStatus: { type: 'idle', stamp }, subtitle: '' };
      }
      if (ask) {
        const reason = askReasonMap[ask] || '等待你确认操作';
        return { rawStatus: { type: 'needsInput', reason, stamp }, subtitle: reason };
      }
    }

    if (mType === 'say' && age <= MAX_RUNNING_AGE_SEC) {
      return { rawStatus: { type: 'running' }, subtitle: '正在执行任务' };
    }

    return { rawStatus: { type: 'idle', stamp }, subtitle: '' };
  }

  static loadTaskHistoryTitles(rootDir) {
    const map = new Map();
    const histPath = path.join(rootDir, 'state', 'taskHistory.json');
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
    return map;
  }
}

module.exports = { ClineMonitor, defaultClineRoots };
