'use strict';

const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { SQLiteReader } = require('./sqliteReader');
const { AIApp, cleanTitle, makeUniqueKey } = require('./models');

const MAX_RUNNING_AGE_SEC = 15 * 60;

function defaultQwenWorkDbPath() {
  if (process.platform === 'win32') {
    const appData = process.env.APPDATA || path.join(os.homedir(), 'AppData', 'Roaming');
    return path.join(appData, 'QwenWorkCN', 'data', 'agents.db');
  }
  return path.join(os.homedir(), 'Library', 'Application Support', 'QwenWorkCN', 'data', 'agents.db');
}

function normalizeTs(raw) {
  const n = Number(raw);
  if (!Number.isFinite(n) || n <= 0) return null;
  return n > 1e12 ? n / 1000 : n;
}

function parseJSONArray(raw) {
  if (!raw) return [];
  try {
    const parsed = JSON.parse(String(raw));
    return Array.isArray(parsed) ? parsed : [];
  } catch {
    return [];
  }
}

function parseJSONObject(raw) {
  if (!raw) return {};
  try {
    const parsed = JSON.parse(String(raw));
    return parsed && typeof parsed === 'object' && !Array.isArray(parsed) ? parsed : {};
  } catch {
    return {};
  }
}

function nonEmpty(v) {
  if (typeof v !== 'string') return null;
  const s = v.trim();
  return s ? s : null;
}

class QwenWorkMonitor {
  constructor({ databasePath = defaultQwenWorkDbPath(), sqliteReader = new SQLiteReader() } = {}) {
    this.databasePath = databasePath;
    this.sqliteReader = sqliteReader;
    this.lastResults = [];
    this.lastSuccessfulAtMs = 0;
    this.cacheTTLMs = 30_000;
  }

  poll(now = new Date()) {
    if (!fs.existsSync(this.databasePath)) return [];

    const sql = `
      SELECT
        sc.id AS sub_chat_id,
        sc.chat_id AS chat_id,
        sc.name AS sub_name,
        c.name AS chat_name,
        sc.stream_id AS stream_id,
        sc.messages AS inline_messages,
        COALESCE(sc.updated_at, c.updated_at, sc.created_at, c.created_at) AS updated_at,
        c.worktree_path AS worktree_path
      FROM sub_chats sc
      LEFT JOIN chats c ON sc.chat_id = c.id
      WHERE c.deleted_at IS NULL
        AND c.archived_at IS NULL
      ORDER BY updated_at DESC
      LIMIT 35
    `;
    const rows = this.sqliteReader.queryOptional(this.databasePath, sql);
    if (!rows) {
      return (now.getTime() - this.lastSuccessfulAtMs <= this.cacheTTLMs) ? this.lastResults : [];
    }

    const latestMsgBySub = new Map();
    const msgRows = this.sqliteReader.queryOptional(
      this.databasePath,
      `SELECT m.sub_chat_id, m.role, m.parts, m.metadata, m.updated_at
       FROM messages m
       INNER JOIN (SELECT sub_chat_id, MAX(sequence) AS max_seq FROM messages GROUP BY sub_chat_id) l
         ON m.sub_chat_id = l.sub_chat_id AND m.sequence = l.max_seq
       LIMIT 80`
    );
    if (msgRows) {
      for (const r of msgRows) {
        const subId = nonEmpty(r.sub_chat_id);
        if (!subId) continue;
        latestMsgBySub.set(subId, {
          role: String(r.role || '').toLowerCase(),
          parts: r.parts,
          metadata: r.metadata,
          updatedAt: normalizeTs(r.updated_at),
        });
      }
    }

    const nowSec = now.getTime() / 1000;
    const runningSubIds = new Set();
    const runningChatIds = new Set();
    const runRows = this.sqliteReader.queryOptional(
      this.databasePath,
      `SELECT chat_id, sub_chat_id, run_at
       FROM task_run_logs
       WHERE lower(COALESCE(status, '')) IN ('running', 'in_progress', 'pending')
       ORDER BY run_at DESC
       LIMIT 30`
    );
    if (runRows) {
      for (const r of runRows) {
        const runTs = normalizeTs(r.run_at);
        if (runTs && nowSec - runTs <= MAX_RUNNING_AGE_SEC) {
          if (r.sub_chat_id) runningSubIds.add(String(r.sub_chat_id));
          if (r.chat_id) runningChatIds.add(String(r.chat_id));
        }
      }
    }

    const cutoffSec = nowSec - 48 * 3600;
    // Deduplicate multiple sub_chats per chat_id keeping only the most recently active one
    const latestByChatId = new Map();
    for (const row of rows) {
      const subId = nonEmpty(row.sub_chat_id);
      if (!subId) continue;
      const chatId = nonEmpty(row.chat_id) || subId;
      const baseTs = normalizeTs(row.updated_at) || 0;
      const msgEntry = latestMsgBySub.get(subId) || null;
      const effectiveTs = Math.max(baseTs, msgEntry?.updatedAt || 0);
      if (effectiveTs <= 0 || effectiveTs < cutoffSec) continue;

      const prev = latestByChatId.get(chatId);
      if (prev && prev.effectiveTs >= effectiveTs) continue;
      latestByChatId.set(chatId, { row, subId, chatId, msgEntry, effectiveTs });
    }

    const deduped = Array.from(latestByChatId.values()).sort((a, b) => b.effectiveTs - a.effectiveTs);
    const results = [];

    for (const item of deduped) {
      const { row, subId, chatId, msgEntry, effectiveTs } = item;
      const streamId = nonEmpty(row.stream_id) || '';
      const isRunLogActive = runningSubIds.has(subId) || runningChatIds.has(chatId);
      const resolved = QwenWorkMonitor.classifySession({
        streamId,
        isRunLogActive,
        inlineMessagesJSON: row.inline_messages,
        latestNormalizedMessage: msgEntry,
        updatedSec: effectiveTs,
        nowSec,
      });
      if (!resolved) continue;

      const rawTitle = nonEmpty(row.chat_name) || nonEmpty(row.sub_name);
      const title = cleanTitle(rawTitle, '千问办公对话');
      const wt = nonEmpty(row.worktree_path);
      const projectName = wt ? path.basename(wt) : null;

      results.push({
        uniqueKey: makeUniqueKey(AIApp.qwenWork, chatId),
        app: AIApp.qwenWork,
        conversationId: chatId,
        title,
        subtitle: resolved.subtitle,
        rawStatus: resolved.rawStatus,
        updatedAt: new Date(effectiveTs * 1000),
        projectName,
      });
    }

    this.lastResults = results;
    this.lastSuccessfulAtMs = now.getTime();
    return results;
  }

  static classifySession({ streamId, isRunLogActive, inlineMessagesJSON, latestNormalizedMessage, updatedSec, nowSec = Date.now() / 1000 }) {
    const age = nowSec - updatedSec;
    let lastRole = '';
    let lastParts = [];
    let lastMetadata = {};

    if (latestNormalizedMessage && latestNormalizedMessage.role) {
      lastRole = String(latestNormalizedMessage.role).toLowerCase();
      lastParts = parseJSONArray(latestNormalizedMessage.parts);
      lastMetadata = parseJSONObject(latestNormalizedMessage.metadata);
    } else {
      const arr = parseJSONArray(inlineMessagesJSON);
      const last = arr[arr.length - 1];
      if (last && typeof last === 'object') {
        lastRole = String(last.role || '').toLowerCase();
        lastParts = Array.isArray(last.parts) ? last.parts : [];
        lastMetadata = (last.metadata && typeof last.metadata === 'object') ? last.metadata : {};
      }
    }

    const finishedStates = new Set(['result', 'output-available', 'completed', 'done', 'error', 'output-error', 'cancelled']);
    const waitingStates = new Set(['approval-requested', 'waiting_approval', 'pending_approval', 'needs_input', 'waiting']);

    let waitingReason = null;
    let hasPendingTool = false;

    for (const part of lastParts) {
      if (!part || typeof part !== 'object') continue;
      const pType = String(part.type || '').toLowerCase();
      const toolName = String(part.toolName || '').toLowerCase();
      const state = String(part.state || '').toLowerCase();
      const isTool = pType.startsWith('tool-') || pType === 'tool-invocation' || Boolean(toolName);
      if (!isTool) continue;

      const isUnfinished = Boolean(state) && !finishedStates.has(state);
      const isQuestionOrApproval = toolName.includes('askuserquestion')
        || toolName.includes('ask_question')
        || toolName.includes('exitplanmode')
        || toolName.includes('approval')
        || toolName.includes('permission')
        || pType.includes('askuserquestion')
        || pType.includes('exitplanmode');

      if (waitingStates.has(state) || (isUnfinished && isQuestionOrApproval)) {
        waitingReason = toolName.includes('plan') ? '等待你确认计划' : '等待你审批/回答';
        break;
      }
      if (isUnfinished) hasPendingTool = true;
    }

    if (waitingReason) {
      return { rawStatus: { kind: 'needsInput', reason: waitingReason, stamp: updatedSec }, subtitle: waitingReason };
    }

    if ((streamId || isRunLogActive || hasPendingTool || lastRole === 'user') && age <= MAX_RUNNING_AGE_SEC) {
      return { rawStatus: { kind: 'running' }, subtitle: '正在执行任务' };
    }

    if (lastRole === 'assistant') {
      const subtype = String(lastMetadata.resultSubtype || '').toLowerCase();
      if (subtype.includes('abort') || subtype.includes('cancel')) {
        return { rawStatus: { kind: 'idle', stamp: updatedSec }, subtitle: '' };
      }
      if (age < 3.0) {
        return { rawStatus: { kind: 'running' }, subtitle: '正在收尾' };
      }
      return { rawStatus: { kind: 'completed', stamp: updatedSec }, subtitle: '已完成，待查看' };
    }

    return null;
  }
}

module.exports = { QwenWorkMonitor, defaultQwenWorkDbPath };
