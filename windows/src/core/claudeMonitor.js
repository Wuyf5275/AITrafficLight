'use strict';

const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { AIApp, parseDate, cleanTitle } = require('./models');
const { TailFileReader } = require('./tailFileReader');

class ClaudeMonitor {
  constructor({
    claudeDirectory = path.join(os.homedir(), '.claude'),
    hookEventsPath,
    tailReader = new TailFileReader(),
  } = {}) {
    this.claudeDirectory = claudeDirectory;
    this.hookEventsPath = hookEventsPath || path.join(os.tmpdir(), 'ainotchisland-claude-hooks.jsonl');
    this.tailReader = tailReader;
  }

  poll(now = new Date()) {
    const hookMap = this._loadLatestHookEvents(now);
    const jsonlFiles = this._findRecentSessionFiles(30);
    const seenIds = new Set();
    const results = [];

    for (const file of jsonlFiles) {
      const sessionId = path.basename(file.filePath, '.jsonl');
      if (seenIds.has(sessionId)) continue;
      seenIds.add(sessionId);

      const { lines, mtime } = this.tailReader.readTailLines(file.filePath);
      const effectiveMtime = mtime ?? file.mtime;
      const parsed = ClaudeMonitor.parseSessionTail(lines, effectiveMtime, now);

      const fallbackProject = ClaudeMonitor.prettyProjectName(file.projectFolderName);
      let title = parsed.title;
      if (!title) {
        const headLines = this.tailReader.readHeadLines(file.filePath);
        title = ClaudeMonitor.extractTitleFromLines(headLines);
      }
      const displayTitle = cleanTitle(title, fallbackProject || 'Claude Code 对话');

      let finalStatus = parsed.status;
      let finalSubtitle = parsed.subtitle;
      let finalUpdatedSec = effectiveMtime;

      const hook = hookMap.get(sessionId);
      if (hook && hook.ts >= effectiveMtime - 2.0) {
        const hookResolved = ClaudeMonitor.statusFromHookEvent(hook, now);
        finalStatus = hookResolved.status;
        finalSubtitle = hookResolved.subtitle;
        finalUpdatedSec = Math.max(effectiveMtime, hook.ts);
      }

      results.push({
        app: AIApp.claude,
        conversationId: sessionId,
        title: displayTitle,
        subtitle: finalSubtitle,
        rawStatus: finalStatus,
        updatedAt: new Date(finalUpdatedSec * 1000),
        projectName: fallbackProject,
      });
    }

    for (const [sessionId, hook] of hookMap.entries()) {
      if (seenIds.has(sessionId)) continue;
      const resolved = ClaudeMonitor.statusFromHookEvent(hook, now);
      const project = hook.cwd ? path.basename(hook.cwd) : null;
      results.push({
        app: AIApp.claude,
        conversationId: sessionId,
        title: project || 'Claude Code 对话',
        subtitle: resolved.subtitle,
        rawStatus: resolved.status,
        updatedAt: new Date(hook.ts * 1000),
        projectName: project,
      });
    }

    return results;
  }

  _findRecentSessionFiles(limit) {
    const projectsDir = path.join(this.claudeDirectory, 'projects');
    let folders;
    try {
      folders = fs.readdirSync(projectsDir, { withFileTypes: true });
    } catch {
      return [];
    }

    const entries = [];
    for (const folder of folders) {
      if (!folder.isDirectory() || folder.name.startsWith('.')) continue;
      const folderPath = path.join(projectsDir, folder.name);
      let items;
      try {
        items = fs.readdirSync(folderPath, { withFileTypes: true });
      } catch {
        continue;
      }
      for (const item of items) {
        if (!item.isFile() || !item.name.endsWith('.jsonl') || item.name.startsWith('.')) continue;
        const full = path.join(folderPath, item.name);
        try {
          const st = fs.statSync(full);
          entries.push({
            filePath: full,
            projectFolderName: folder.name,
            mtime: st.mtimeMs / 1000,
          });
        } catch {}
      }
    }

    entries.sort((a, b) => b.mtime - a.mtime);
    return entries.slice(0, limit);
  }

  _loadLatestHookEvents(now) {
    const map = new Map();
    if (!this.hookEventsPath) return map;
    const { lines } = this.tailReader.readTailLines(this.hookEventsPath, 131072);
    if (lines.length === 0) return map;

    const cutoff = now.getTime() / 1000 - 24 * 3600;
    for (const line of lines) {
      let ev;
      try {
        ev = JSON.parse(line);
      } catch {
        continue;
      }
      if (!ev || typeof ev !== 'object') continue;
      const sid = String(ev.session_id || ev.sessionId || '').trim();
      const ts = Number(ev.ts || 0);
      if (!sid || ts < cutoff) continue;
      const normalized = {
        ts,
        event: String(ev.event || ''),
        sessionId: sid,
        cwd: ev.cwd ? String(ev.cwd) : '',
        notificationType: ev.notification_type || ev.notificationType || '',
        toolName: ev.tool_name || ev.toolName || '',
      };
      // Ignore idle_prompt and generic non-actionable Notifications so they never
      // overwrite a completed Stop event or falsely raise a Red alert.
      if (normalized.event === 'Notification') {
        if (normalized.notificationType !== 'permission_prompt' && normalized.notificationType !== 'elicitation_dialog') {
          continue;
        }
      }
      const existing = map.get(sid);
      if (!existing || normalized.ts >= existing.ts) {
        map.set(sid, normalized);
      }
    }
    return map;
  }

  static statusFromHookEvent(hook, now = new Date()) {
    const age = now.getTime() / 1000 - hook.ts;
    switch (hook.event) {
      case 'PermissionRequest': {
        const tool = hook.toolName ? ` (${hook.toolName})` : '';
        const reason = `等待权限审批${tool}`;
        return { status: { kind: 'needsInput', reason, stamp: hook.ts }, subtitle: reason };
      }
      case 'Notification': {
        const nType = hook.notificationType || '';
        if (nType === 'permission_prompt' || nType === 'elicitation_dialog') {
          const reason = nType === 'permission_prompt'
            ? '等待权限审批'
            : '等待你选择/输入';
          return { status: { kind: 'needsInput', reason, stamp: hook.ts }, subtitle: reason };
        }
        return { status: { kind: 'idle', stamp: hook.ts }, subtitle: '' };
      }
      case 'UserPromptSubmit':
      case 'PreToolUse':
      case 'PostToolUse':
        if (age <= 600) {
          return { status: { kind: 'running' }, subtitle: '正在运行中' };
        }
        return { status: { kind: 'idle', stamp: hook.ts }, subtitle: '' };
      case 'Stop':
        return { status: { kind: 'completed', stamp: hook.ts }, subtitle: '已完成，待查看' };
      case 'SessionEnd':
      default:
        return { status: { kind: 'idle', stamp: hook.ts }, subtitle: '' };
    }
  }

  static parseSessionTail(lines, fileMtime, now = new Date()) {
    let title = ClaudeMonitor.extractTitleFromLines(lines);
    let lastMeaningfulType = null;
    let lastSubtype = null;
    let lastStopReason = null;
    let lastToolNames = [];
    let lastTs = fileMtime;

    for (const line of lines) {
      let obj;
      try {
        obj = JSON.parse(line);
      } catch {
        continue;
      }
      if (!obj || typeof obj !== 'object') continue;
      const type = String(obj.type || '');
      const subtype = obj.subtype ? String(obj.subtype) : null;
      const parsedDate = parseDate(obj.timestamp);
      if (parsedDate) lastTs = parsedDate.getTime() / 1000;

      if (!title && type === 'last-prompt' && typeof obj.lastPrompt === 'string' && obj.lastPrompt.trim()) {
        title = obj.lastPrompt;
      }

      if (type === 'user' || type === 'assistant' || type === 'system') {
        lastMeaningfulType = type;
        lastSubtype = subtype;
        if (type === 'assistant' && obj.message && typeof obj.message === 'object') {
          lastStopReason = obj.message.stop_reason || null;
          const names = [];
          if (Array.isArray(obj.message.content)) {
            for (const block of obj.message.content) {
              if (block && block.type === 'tool_use' && block.name) {
                names.push(String(block.name));
              }
            }
          }
          lastToolNames = names;
        } else {
          lastStopReason = null;
          lastToolNames = [];
        }
      }
    }

    const nowSec = now.getTime() / 1000;

    if (lastMeaningfulType === 'assistant') {
      if (lastToolNames.some((n) => n === 'AskUserQuestion' || n === 'ExitPlanMode')) {
        const reason = lastToolNames.includes('ExitPlanMode') ? '等待你审批计划' : '等待你选择/回答';
        return { status: { kind: 'needsInput', reason, stamp: lastTs }, subtitle: reason, title };
      }
      if (lastStopReason === 'end_turn' || lastStopReason === 'stop_sequence') {
        return { status: { kind: 'completed', stamp: lastTs }, subtitle: '已完成，待查看', title };
      }
      if (lastStopReason === 'tool_use' || lastStopReason == null) {
        if (nowSec - fileMtime <= 600) {
          return { status: { kind: 'running' }, subtitle: '正在执行工具', title };
        }
        return { status: { kind: 'idle', stamp: lastTs }, subtitle: '', title };
      }
    }

    if (lastMeaningfulType === 'system' && lastSubtype === 'stop_hook_summary') {
      return { status: { kind: 'completed', stamp: lastTs }, subtitle: '已完成，待查看', title };
    }

    if (lastMeaningfulType === 'user') {
      if (nowSec - fileMtime <= 600) {
        return { status: { kind: 'running' }, subtitle: '正在思考回复', title };
      }
      return { status: { kind: 'idle', stamp: lastTs }, subtitle: '', title };
    }

    return { status: { kind: 'idle', stamp: lastTs }, subtitle: '', title };
  }

  static extractTitleFromLines(lines) {
    let customTitle = null;
    let firstPrompt = null;
    for (const line of lines) {
      let obj;
      try {
        obj = JSON.parse(line);
      } catch {
        continue;
      }
      if (!obj || typeof obj !== 'object') continue;
      if (obj.type === 'custom-title' && typeof obj.customTitle === 'string' && obj.customTitle.trim()) {
        customTitle = obj.customTitle.trim();
      }
      if (!firstPrompt && obj.type === 'user' && obj.message) {
        const content = obj.message.content;
        if (typeof content === 'string' && content.trim() && !content.startsWith('<')) {
          firstPrompt = content.trim();
        } else if (Array.isArray(content)) {
          for (const block of content) {
            if (block && block.type === 'text' && typeof block.text === 'string' && block.text.trim() && !block.text.startsWith('<')) {
              firstPrompt = block.text.trim();
              break;
            }
          }
        }
      }
    }
    return customTitle || firstPrompt;
  }

  static prettyProjectName(folderName) {
    if (!folderName) return null;
    const parts = folderName.split('-').filter(Boolean);
    return parts.length > 0 ? parts[parts.length - 1] : folderName;
  }
}

module.exports = { ClaudeMonitor };
