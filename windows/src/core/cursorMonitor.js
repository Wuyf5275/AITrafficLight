'use strict';

const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { SQLiteReader } = require('./sqliteReader');
const { AIApp, cleanTitle, makeUniqueKey } = require('./models');

const MAX_RUNNING_AGE_SEC = 15 * 60;

function defaultCursorStateDbPath() {
  if (process.platform === 'win32') {
    const appData = process.env.APPDATA || path.join(os.homedir(), 'AppData', 'Roaming');
    return path.join(appData, 'Cursor', 'User', 'globalStorage', 'state.vscdb');
  }
  return path.join(os.homedir(), 'Library', 'Application Support', 'Cursor', 'User', 'globalStorage', 'state.vscdb');
}

function parseJSONObject(raw) {
  if (!raw) return {};
  try {
    const text = Buffer.isBuffer(raw) ? raw.toString('utf8') : String(raw);
    const parsed = JSON.parse(text);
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

function isSafeToken(s) {
  return /^[A-Za-z0-9_.:-]+$/.test(s);
}

class CursorMonitor {
  constructor({ stateDatabasePath = defaultCursorStateDbPath(), sqliteReader = new SQLiteReader() } = {}) {
    this.stateDatabasePath = stateDatabasePath;
    this.sqliteReader = sqliteReader;
    this.lastResults = [];
    this.lastSuccessfulAtMs = 0;
    this.cacheTTLMs = 30_000;
  }

  poll(now = new Date()) {
    if (!fs.existsSync(this.stateDatabasePath)) return [];

    const headerSQL = `
      SELECT composerId, workspaceId, createdAt, lastUpdatedAt, isArchived, isSubagent, value
      FROM composerHeaders
      WHERE COALESCE(isArchived, 0) = 0
        AND COALESCE(isSubagent, 0) = 0
        AND COALESCE(lastUpdatedAt, createdAt) IS NOT NULL
      ORDER BY COALESCE(lastUpdatedAt, createdAt) DESC
      LIMIT 35
    `;
    const rows = this.sqliteReader.queryOptional(this.stateDatabasePath, headerSQL);
    if (!rows) {
      return (now.getTime() - this.lastSuccessfulAtMs <= this.cacheTTLMs) ? this.lastResults : [];
    }

    const nowSec = now.getTime() / 1000;
    const cutoffSec = nowSec - 48 * 3600;
    const candidates = [];
    const safeIds = [];

    for (const row of rows) {
      const cid = nonEmpty(row.composerId);
      if (!cid || cid === 'empty-state-draft') continue;
      const header = parseJSONObject(row.value);
      if (header.isDraft || header.isArchived || header.isSubagent || header.isBestOfNSubcomposer) continue;

      const rawList = [row.lastUpdatedAt, header.lastUpdatedAt, row.createdAt, header.createdAt];
      const tsList = rawList
        .map((v) => Number(v))
        .filter((n) => Number.isFinite(n) && n > 0)
        .map((n) => (n > 1e12 ? n / 1000 : n));
      if (tsList.length === 0) continue;
      const baseTs = Math.max(...tsList);
      if (baseTs < cutoffSec) continue;

      candidates.push({ id: cid, baseTs, header });
      if (isSafeToken(cid)) safeIds.push(cid);
    }

    const diskById = new Map();
    if (safeIds.length > 0) {
      const quoted = safeIds.slice(0, 35).map((id) => `'composerData:${id}'`).join(',');
      const kvRows = this.sqliteReader.queryOptional(
        this.stateDatabasePath,
        `SELECT key, value FROM cursorDiskKV WHERE key IN (${quoted})`
      );
      if (kvRows) {
        for (const kv of kvRows) {
          const k = String(kv.key || '');
          if (!k.startsWith('composerData:')) continue;
          const cid = k.slice('composerData:'.length);
          diskById.set(cid, parseJSONObject(kv.value));
        }
      }
    }

    const results = [];
    for (const item of candidates) {
      const disk = diskById.get(item.id) || {};
      const diskUpd = Number(disk.lastUpdatedAt);
      const diskTs = (Number.isFinite(diskUpd) && diskUpd > 0) ? (diskUpd > 1e12 ? diskUpd / 1000 : diskUpd) : 0;
      const effectiveTs = Math.max(item.baseTs, diskTs);
      const resolved = CursorMonitor.classifyComposer(item.header, disk, effectiveTs, nowSec);
      if (!resolved) continue;

      const rawTitle = nonEmpty(item.header.name)
        || nonEmpty(disk.name)
        || nonEmpty(item.header.subtitle)
        || nonEmpty(disk.subtitle);
      const title = cleanTitle(rawTitle, 'Cursor Agent 对话');
      const projectName = CursorMonitor.extractProjectName(item.header, disk);

      results.push({
        uniqueKey: makeUniqueKey(AIApp.cursor, item.id),
        app: AIApp.cursor,
        conversationId: item.id,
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

  static classifyComposer(header, disk, updatedSec, nowSec = Date.now() / 1000) {
    const age = nowSec - updatedSec;
    const hasBlocking = Boolean(header.hasBlockingPendingActions || disk.hasBlockingPendingActions);
    const hasPendingPlan = Boolean(header.hasPendingPlan || disk.hasPendingPlan);
    const hasUnread = Boolean(header.hasUnreadMessages || disk.hasUnreadMessages);
    const statusStr = String(nonEmpty(disk.status) || nonEmpty(header.status) || '').toLowerCase();
    const generatingIds = Array.isArray(disk.generatingBubbleIds) ? disk.generatingBubbleIds : [];

    if (hasBlocking) {
      return { rawStatus: { kind: 'needsInput', reason: '等待你审批操作', stamp: updatedSec }, subtitle: '等待你审批操作' };
    }
    if (hasPendingPlan) {
      return { rawStatus: { kind: 'needsInput', reason: '等待你确认计划', stamp: updatedSec }, subtitle: '等待你确认计划' };
    }
    if (['waiting', 'waiting_for_approval', 'needs_input', 'paused_for_approval', 'awaiting_approval'].includes(statusStr)) {
      return { rawStatus: { kind: 'needsInput', reason: '等待你确认操作', stamp: updatedSec }, subtitle: '等待你确认操作' };
    }

    const activeStatuses = new Set(['running', 'generating', 'streaming', 'in_progress', 'pending']);
    if ((generatingIds.length > 0 || activeStatuses.has(statusStr)) && age <= MAX_RUNNING_AGE_SEC) {
      return { rawStatus: { kind: 'running' }, subtitle: '正在执行任务' };
    }

    if (['aborted', 'cancelled', 'canceled'].includes(statusStr)) {
      return { rawStatus: { kind: 'idle', stamp: updatedSec }, subtitle: '' };
    }

    const hasActivity = hasUnread
      || ['completed', 'done', 'success'].includes(statusStr)
      || Boolean(nonEmpty(header.name) || nonEmpty(disk.name))
      || Boolean(header.hasBeenInSidebar)
      || Number(header.totalLinesAdded || 0) > 0;

    if (hasActivity) {
      if (age < 3.0) {
        return { rawStatus: { kind: 'running' }, subtitle: '正在收尾' };
      }
      return { rawStatus: { kind: 'completed', stamp: updatedSec }, subtitle: '已完成，待查看' };
    }
    return null;
  }

  static extractProjectName(header, disk) {
    const repos = header.trackedGitRepos || disk.trackedGitRepos;
    if (Array.isArray(repos) && repos[0]) {
      return path.basename(String(repos[0]));
    }
    const ws = header.workspaceIdentifier || disk.workspaceIdentifier;
    if (ws && typeof ws === 'object' && ws.uri) {
      return path.basename(String(ws.uri));
    }
    return null;
  }
}

module.exports = { CursorMonitor, defaultCursorStateDbPath };
