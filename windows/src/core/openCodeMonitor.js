'use strict';

const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { SQLiteReader } = require('./sqliteReader');
const { AIApp, cleanTitle, makeUniqueKey, parseDate } = require('./models');

const MAX_RUNNING_AGE_SEC = 15 * 60;

function defaultOpenCodeBaseDirs() {
  const dirs = [];
  if (process.env.XDG_DATA_HOME) {
    dirs.push(path.join(process.env.XDG_DATA_HOME, 'opencode'));
  }
  dirs.push(path.join(os.homedir(), '.local', 'share', 'opencode'));
  if (process.platform === 'win32' && process.env.LOCALAPPDATA) {
    dirs.push(path.join(process.env.LOCALAPPDATA, 'opencode'));
  }
  return Array.from(new Set(dirs));
}

function normalizeTs(raw) {
  if (raw == null) return null;
  const n = Number(raw);
  if (Number.isFinite(n) && n > 0) {
    return n > 1e12 ? n / 1000 : n;
  }
  const parsed = parseDate(raw);
  return parsed ? parsed.getTime() / 1000 : null;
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

function isSafeToken(s) {
  return /^[A-Za-z0-9_.-]+$/.test(s);
}

class OpenCodeMonitor {
  constructor({ baseDirs = defaultOpenCodeBaseDirs(), sqliteReader = new SQLiteReader() } = {}) {
    this.baseDirs = Array.isArray(baseDirs) ? baseDirs : [baseDirs];
    this.sqliteReader = sqliteReader;
    this.lastResults = [];
    this.lastSuccessfulAtMs = 0;
    this.cacheTTLMs = 30_000;
  }

  poll(now = new Date()) {
    for (const dir of this.baseDirs) {
      const dbPath = path.join(dir, 'opencode.db');
      if (fs.existsSync(dbPath)) {
        return this._pollSQLite(dbPath, now);
      }
      const storageDir = path.join(dir, 'storage');
      if (fs.existsSync(storageDir)) {
        return this._pollLegacyStorage(storageDir, now);
      }
    }
    return [];
  }

  _pollSQLite(dbPath, now) {
    const sessionSQL = `
      SELECT id, title, directory, time_created, time_updated, parent_id
      FROM session
      WHERE parent_id IS NULL OR parent_id = ''
      ORDER BY time_updated DESC
      LIMIT 30
    `;
    const rows = this.sqliteReader.queryOptional(dbPath, sessionSQL);
    if (!rows) {
      return (now.getTime() - this.lastSuccessfulAtMs <= this.cacheTTLMs) ? this.lastResults : [];
    }

    const nowSec = now.getTime() / 1000;
    const cutoffSec = nowSec - 48 * 3600;
    const results = [];

    for (const row of rows) {
      const sid = String(row.id || '').trim();
      if (!sid || !isSafeToken(sid)) continue;
      const updatedTs = normalizeTs(row.time_updated ?? row.time_created);
      if (!updatedTs || updatedTs < cutoffSec) continue;

      const msgRows = this.sqliteReader.queryOptional(
        dbPath,
        `SELECT id, data, time_created, time_updated FROM message WHERE session_id = '${sid}' ORDER BY time_created DESC LIMIT 2`
      ) || [];
      if (msgRows.length === 0) continue;

      const latestMsg = msgRows[0];
      const msgData = parseJSONObject(latestMsg.data);
      let parts = [];
      const mid = String(latestMsg.id || '').trim();
      if (mid && isSafeToken(mid)) {
        const partRows = this.sqliteReader.queryOptional(
          dbPath,
          `SELECT data FROM part WHERE message_id = '${mid}' ORDER BY time_created DESC LIMIT 8`
        ) || [];
        parts = partRows.map((p) => parseJSONObject(p.data));
      }

      const msgTs = normalizeTs(latestMsg.time_updated ?? latestMsg.time_created) || 0;
      const effectiveTs = Math.max(updatedTs, msgTs);
      const resolved = OpenCodeMonitor.classifyMessage(msgData, parts, effectiveTs, nowSec);
      if (!resolved) continue;

      const projectName = row.directory ? path.basename(String(row.directory)) : null;
      const title = cleanTitle(row.title, projectName || 'OpenCode 对话');

      results.push({
        uniqueKey: makeUniqueKey(AIApp.openCode, sid),
        app: AIApp.openCode,
        conversationId: sid,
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

  _pollLegacyStorage(storageDir, now) {
    const sessionRoot = path.join(storageDir, 'session');
    if (!fs.existsSync(sessionRoot)) return [];

    const nowSec = now.getTime() / 1000;
    const cutoffSec = nowSec - 48 * 3600;
    const sessionFiles = [];

    try {
      for (const proj of fs.readdirSync(sessionRoot, { withFileTypes: true })) {
        if (!proj.isDirectory()) continue;
        const projPath = path.join(sessionRoot, proj.name);
        for (const f of fs.readdirSync(projPath, { withFileTypes: true })) {
          if (!f.isFile() || !f.name.endsWith('.json')) continue;
          const fp = path.join(projPath, f.name);
          try {
            const st = fs.statSync(fp);
            const mtimeSec = st.mtimeMs / 1000;
            if (mtimeSec >= cutoffSec) sessionFiles.push({ fp, mtimeSec });
          } catch {}
        }
      }
    } catch {
      return [];
    }

    sessionFiles.sort((a, b) => b.mtimeSec - a.mtimeSec);
    const results = [];

    for (const item of sessionFiles.slice(0, 20)) {
      let ses;
      try {
        ses = JSON.parse(fs.readFileSync(item.fp, 'utf8'));
      } catch {
        continue;
      }
      if (!ses || !ses.id || ses.parentID) continue;
      const msgDir = path.join(storageDir, 'message', String(ses.id));
      if (!fs.existsSync(msgDir)) continue;

      let latestMsg = null;
      let latestMtime = 0;
      try {
        for (const mf of fs.readdirSync(msgDir)) {
          if (!mf.endsWith('.json')) continue;
          const mfp = path.join(msgDir, mf);
          const st = fs.statSync(mfp);
          if (st.mtimeMs / 1000 > latestMtime) {
            latestMtime = st.mtimeMs / 1000;
            latestMsg = mfp;
          }
        }
      } catch {
        continue;
      }
      if (!latestMsg) continue;

      let msgObj;
      try {
        msgObj = JSON.parse(fs.readFileSync(latestMsg, 'utf8'));
      } catch {
        continue;
      }

      const effectiveTs = Math.max(item.mtimeSec, latestMtime);
      const resolved = OpenCodeMonitor.classifyMessage(msgObj, [], effectiveTs, nowSec);
      if (!resolved) continue;

      const projectName = ses.directory ? path.basename(String(ses.directory)) : null;
      const title = cleanTitle(ses.title, projectName || 'OpenCode 对话');

      results.push({
        uniqueKey: makeUniqueKey(AIApp.openCode, String(ses.id)),
        app: AIApp.openCode,
        conversationId: String(ses.id),
        title,
        subtitle: resolved.subtitle,
        rawStatus: resolved.rawStatus,
        updatedAt: new Date(effectiveTs * 1000),
        projectName,
      });
    }
    return results;
  }

  static classifyMessage(messageData, parts, updatedSec, nowSec = Date.now() / 1000) {
    const age = nowSec - updatedSec;
    const role = String(messageData.role || '').toLowerCase();
    const finish = String(messageData.finish || '').toLowerCase();
    const hasCompletedTime = Boolean(messageData.time && messageData.time.completed != null);
    const hasError = messageData.error != null;

    let waitingReason = null;
    let hasPendingTool = false;

    for (const part of parts || []) {
      if (!part || typeof part !== 'object') continue;
      const pType = String(part.type || '').toLowerCase();
      const tool = String(part.tool || '').toLowerCase();
      const status = String((part.state && part.state.status) || part.status || '').toLowerCase();

      if (['waiting', 'approval', 'permission', 'needs_input', 'awaiting_approval'].includes(status)) {
        waitingReason = '等待你审批操作';
        break;
      }
      if ((tool === 'question' || tool.includes('ask_user') || tool.includes('ask_question'))
          && ['pending', 'running'].includes(status)) {
        waitingReason = '等待你选择/回答';
        break;
      }
      if (pType === 'tool' && ['pending', 'running'].includes(status)) {
        hasPendingTool = true;
      }
    }

    if (waitingReason) {
      return { rawStatus: { kind: 'needsInput', reason: waitingReason, stamp: updatedSec }, subtitle: waitingReason };
    }

    if (role === 'user' && age <= MAX_RUNNING_AGE_SEC) {
      return { rawStatus: { kind: 'running' }, subtitle: '正在生成回复' };
    }

    if (role === 'assistant') {
      const isToolCallFinish = ['tool-calls', 'tool_calls', 'function_call'].includes(finish);
      if ((hasPendingTool || isToolCallFinish) && age <= MAX_RUNNING_AGE_SEC) {
        return { rawStatus: { kind: 'running' }, subtitle: '正在执行工具' };
      }
      if (!hasCompletedTime && !finish && !hasError && age <= MAX_RUNNING_AGE_SEC) {
        return { rawStatus: { kind: 'running' }, subtitle: '正在思考与执行' };
      }
      if (hasError) {
        return { rawStatus: { kind: 'idle', stamp: updatedSec }, subtitle: '' };
      }
      if (!isToolCallFinish && (hasCompletedTime || finish)) {
        if (age < 3.0) {
          return { rawStatus: { kind: 'running' }, subtitle: '正在收尾' };
        }
        return { rawStatus: { kind: 'completed', stamp: updatedSec }, subtitle: '已完成，待查看' };
      }
    }

    return null;
  }
}

module.exports = { OpenCodeMonitor, defaultOpenCodeBaseDirs };
