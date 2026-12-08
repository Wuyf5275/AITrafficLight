'use strict';

const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { AIApp, parseDate, cleanTitle } = require('./models');
const { SQLiteReader } = require('./sqliteReader');
const { TailFileReader } = require('./tailFileReader');

class CodexMonitor {
  constructor({
    baseDirectory = path.join(os.homedir(), '.codex'),
    sqliteReader = new SQLiteReader(),
    tailReader = new TailFileReader(),
    cacheTTLMs = 30_000,
  } = {}) {
    this.baseDirectory = baseDirectory;
    this.sqliteReader = sqliteReader;
    this.tailReader = tailReader;
    this.cacheTTLMs = cacheTTLMs;
    this.lastSuccessfulResults = [];
    this.lastSuccessfulAtMs = null;
  }

  poll(now = new Date()) {
    const dbPath = this._resolveStateDatabasePath();
    if (!dbPath) return [];

    const sql = `
      SELECT id,
             coalesce(nullif(name,''), nullif(title,''), preview, first_user_message) AS display_title,
             rollout_path,
             updated_at,
             updated_at_ms,
             cwd
      FROM threads
      WHERE archived = 0
        AND (attached_thread_parent_id IS NULL OR attached_thread_parent_id = '')
        AND (thread_source IS NULL OR thread_source != 'subagent')
        AND source NOT LIKE '{"subagent"%'
      ORDER BY updated_at DESC
      LIMIT 35
    `;
    const fallbackSQL = `
      SELECT id,
             coalesce(nullif(title,''), preview, first_user_message) AS display_title,
             rollout_path,
             updated_at,
             cwd
      FROM threads
      WHERE archived = 0
        AND source NOT LIKE '{"subagent"%'
      ORDER BY updated_at DESC
      LIMIT 35
    `;

    const rows = this.sqliteReader.queryOptional(dbPath, sql)
      ?? this.sqliteReader.queryOptional(dbPath, fallbackSQL);
    if (!rows) {
      const isFresh = this.lastSuccessfulAtMs !== null && (now.getTime() - this.lastSuccessfulAtMs) <= this.cacheTTLMs;
      return isFresh ? this.lastSuccessfulResults : [];
    }

    const nowSec = now.getTime() / 1000;
    const results = [];

    for (let i = 0; i < rows.length; i += 1) {
      const row = rows[i];
      const id = String(row.id || '').trim();
      if (!id) continue;

      const title = cleanTitle(row.display_title, 'Codex 对话');
      let updatedSec;
      const ms = Number(row.updated_at_ms || 0);
      const sec = Number(row.updated_at || 0);
      if (ms > 0) {
        updatedSec = ms / 1000;
      } else if (sec > 0) {
        updatedSec = sec;
      } else {
        updatedSec = nowSec;
      }
      const updatedAt = new Date(updatedSec * 1000);
      const cwd = typeof row.cwd === 'string' && row.cwd.trim() ? row.cwd.trim() : null;
      const projectName = cwd ? path.basename(cwd) : null;
      const rolloutPath = String(row.rollout_path || '').trim();
      const isRecent = i < 20 || (nowSec - updatedSec) < 24 * 3600;

      let rawStatus = { kind: 'idle', stamp: updatedSec };
      let subtitle = '';

      if (isRecent && rolloutPath) {
        const { lines, mtime } = this.tailReader.readTailLinesUntilMatch(rolloutPath, {
          initialBytes: 65536,
          maxBytes: 16777216,
          matchAnyOf: ['"task_started"', '"task_complete"', '"turn_aborted"'],
        });
        const parsed = CodexMonitor.parseRolloutTail(lines, mtime ?? updatedSec, now, updatedSec);
        rawStatus = parsed.status;
        subtitle = parsed.subtitle;
      }

      results.push({
        app: AIApp.codex,
        conversationId: id,
        title,
        subtitle,
        rawStatus,
        updatedAt,
        projectName,
      });
    }

    this.lastSuccessfulResults = results;
    this.lastSuccessfulAtMs = now.getTime();
    return results;
  }

  _resolveStateDatabasePath() {
    let items;
    try {
      items = fs.readdirSync(this.baseDirectory);
    } catch {
      return null;
    }
    const candidates = items.filter((f) => f.startsWith('state_') && f.endsWith('.sqlite'));
    if (candidates.length === 0) {
      const fallback = path.join(this.baseDirectory, 'state_5.sqlite');
      return fs.existsSync(fallback) ? fallback : null;
    }
    candidates.sort((a, b) => {
      const na = parseInt(a.replace('state_', '').replace('.sqlite', ''), 10) || 0;
      const nb = parseInt(b.replace('state_', '').replace('.sqlite', ''), 10) || 0;
      return nb - na;
    });
    return path.join(this.baseDirectory, candidates[0]);
  }

  static parseRolloutTail(lines, fileMtime, now = new Date(), fallbackUpdatedAt = fileMtime) {
    let lastTurnLifecycle = null; // 'started' | 'complete' | 'aborted'
    let lastLifecycleTs = fallbackUpdatedAt;
    let lastWorkAfterComplete = false;
    let pendingUserInput = null; // { callId, reason, stamp, isAsync }

    for (const line of lines) {
      let obj;
      try {
        obj = JSON.parse(line);
      } catch {
        continue;
      }
      if (!obj || typeof obj !== 'object') continue;
      const lineTs = parseDate(obj.timestamp)?.getTime() / 1000 || fileMtime;
      const type = String(obj.type || '');
      const payload = obj.payload && typeof obj.payload === 'object' ? obj.payload : null;
      if (!payload) continue;

      if (type === 'event_msg') {
        const evType = String(payload.type || '');
        if (evType === 'task_started') {
          lastTurnLifecycle = 'started';
          lastLifecycleTs = lineTs;
          lastWorkAfterComplete = false;
          pendingUserInput = null;
        } else if (evType === 'task_complete') {
          lastTurnLifecycle = 'complete';
          lastLifecycleTs = lineTs;
          lastWorkAfterComplete = false;
          pendingUserInput = null;
        } else if (evType === 'turn_aborted') {
          lastTurnLifecycle = 'aborted';
          lastLifecycleTs = lineTs;
          lastWorkAfterComplete = false;
          pendingUserInput = null;
        } else if (evType === 'user_message') {
          pendingUserInput = null;
        } else if (evType.includes('approval') || evType.includes('request_user_input')) {
          pendingUserInput = { callId: null, reason: '等待你审批/输入', stamp: lineTs, isAsync: false };
        }
      } else if (type === 'response_item') {
        const itemType = String(payload.type || '');
        if (itemType === 'function_call') {
          const name = String(payload.name || '');
          const callId = payload.call_id ? String(payload.call_id) : null;
          if (name === 'request_user_input' || name === 'request_user_input_async' || name.includes('approval')) {
            pendingUserInput = {
              callId,
              reason: name.includes('approval') ? '等待权限审批' : '等待你选择/输入',
              stamp: lineTs,
              isAsync: name.includes('async'),
            };
          } else if (lastTurnLifecycle === 'complete') {
            lastWorkAfterComplete = true;
          }
        } else if (itemType === 'function_call_output') {
          const callId = payload.call_id ? String(payload.call_id) : null;
          if (pendingUserInput && callId && pendingUserInput.callId === callId) {
            const output = String(payload.output || '');
            const isAcceptedAck = pendingUserInput.isAsync && output.includes('"accepted":true');
            if (!isAcceptedAck) {
              pendingUserInput = null;
            }
          }
        } else if (itemType === 'message') {
          const role = String(payload.role || '');
          if (role === 'user') {
            pendingUserInput = null;
          } else if (role === 'assistant' && lastTurnLifecycle === 'complete') {
            const phase = String(payload.phase || '');
            if (phase === 'commentary') {
              lastWorkAfterComplete = true;
            }
          }
        }
      }
    }

    const nowSec = now.getTime() / 1000;
    const fileAge = nowSec - fileMtime;

    if (pendingUserInput && fileAge <= 1800) {
      return {
        status: { kind: 'needsInput', reason: pendingUserInput.reason, stamp: pendingUserInput.stamp },
        subtitle: pendingUserInput.reason,
      };
    }

    if (lastTurnLifecycle === 'started') {
      if (fileAge <= 1800) {
        return { status: { kind: 'running' }, subtitle: '正在执行任务' };
      }
      return { status: { kind: 'idle', stamp: lastLifecycleTs }, subtitle: '' };
    }

    if (lastTurnLifecycle === 'complete') {
      if (lastWorkAfterComplete && fileAge <= 600) {
        return { status: { kind: 'running' }, subtitle: '正在执行任务' };
      }
      const settleAge = Math.min(nowSec - lastLifecycleTs, fileAge);
      if (settleAge < 3.0) {
        return { status: { kind: 'running' }, subtitle: '正在收尾' };
      }
      return { status: { kind: 'completed', stamp: lastLifecycleTs }, subtitle: '已完成，待查看' };
    }

    if (lastTurnLifecycle === 'aborted') {
      return { status: { kind: 'idle', stamp: lastLifecycleTs }, subtitle: '' };
    }

    if (fileAge <= 45 && lines.length > 0) {
      return { status: { kind: 'running' }, subtitle: '正在执行任务' };
    }

    return { status: { kind: 'idle', stamp: fallbackUpdatedAt }, subtitle: '' };
  }
}

module.exports = { CodexMonitor };
