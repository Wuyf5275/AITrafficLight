'use strict';

const os = require('node:os');
const path = require('node:path');
const { AIApp, parseDate, cleanTitle } = require('./models');
const { SQLiteReader } = require('./sqliteReader');
const { TailFileReader } = require('./tailFileReader');

class AntigravityMonitor {
  constructor({
    baseDirectory = path.join(os.homedir(), '.gemini', 'antigravity'),
    sqliteReader = new SQLiteReader(),
    tailReader = new TailFileReader(),
  } = {}) {
    this.baseDirectory = baseDirectory;
    this.sqliteReader = sqliteReader;
    this.tailReader = tailReader;
    this.lastSuccessfulResults = [];
  }

  poll(now = new Date()) {
    const dbPath = path.join(this.baseDirectory, 'conversation_summaries.db');
    const sql = `
      SELECT conversation_id, title, preview, status, not_fully_idle, killed,
             last_modified_time, last_user_input_time, parent_conversation_id, step_count
      FROM conversation_summaries
      WHERE killed = 0
        AND (parent_conversation_id IS NULL OR parent_conversation_id = '')
        AND (agent_name IS NULL OR agent_name = '')
        AND (nesting_depth IS NULL OR nesting_depth = 0)
      ORDER BY CASE
                 WHEN status IN ('CASCADE_RUN_STATUS_RUNNING', 'CASCADE_RUN_STATUS_BUSY') OR not_fully_idle != 0 THEN 0
                 ELSE 1
               END,
               last_modified_time DESC
      LIMIT 40
    `;
    const fallbackSQL = `
      SELECT conversation_id, title, preview, status, not_fully_idle, killed,
             last_modified_time, last_user_input_time, parent_conversation_id, step_count
      FROM conversation_summaries
      WHERE killed = 0 AND (parent_conversation_id IS NULL OR parent_conversation_id = '')
      ORDER BY last_modified_time DESC
      LIMIT 40
    `;

    const rows = this.sqliteReader.queryOptional(dbPath, sql)
      ?? this.sqliteReader.queryOptional(dbPath, fallbackSQL);
    if (!rows) {
      return this.lastSuccessfulResults;
    }

    const nowSec = now.getTime() / 1000;
    const results = [];

    for (const row of rows) {
      const conversationId = String(row.conversation_id || '').trim();
      if (!conversationId) continue;

      const rawTitle = typeof row.title === 'string' && row.title.trim() ? row.title : row.preview;
      const title = cleanTitle(rawTitle, 'Antigravity 对话');
      const dbStatus = String(row.status || '');
      const notFullyIdle = Number(row.not_fully_idle || 0) !== 0;
      const modifiedDate = parseDate(row.last_modified_time) || now;
      const modifiedSec = modifiedDate.getTime() / 1000;
      const age = nowSec - modifiedSec;

      const isActiveInDB = dbStatus === 'CASCADE_RUN_STATUS_RUNNING'
        || dbStatus === 'CASCADE_RUN_STATUS_BUSY'
        || notFullyIdle;

      let rawStatus;
      let subtitle = '';

      if (isActiveInDB || age <= 1800) {
        const transcriptPath = path.join(
          this.baseDirectory,
          'brain',
          conversationId,
          '.system_generated',
          'logs',
          'transcript.jsonl'
        );
        const { lines, mtime } = this.tailReader.readTailLines(transcriptPath);
        const runningWindow = isActiveInDB ? 1800 : 20;
        const tState = AntigravityMonitor.detectActiveOrWaitingInTranscript(lines, mtime, now, runningWindow);

        if (tState.kind === 'needsInput') {
          const stamp = Math.max(modifiedSec, mtime || 0);
          rawStatus = { kind: 'needsInput', reason: tState.reason, stamp };
          subtitle = tState.reason;
        } else if (tState.kind === 'running') {
          rawStatus = { kind: 'running' };
          subtitle = '正在思考与执行';
        } else if (isActiveInDB) {
          rawStatus = { kind: 'running' };
          subtitle = '正在思考与执行';
        } else if (age < 3.0) {
          rawStatus = { kind: 'running' };
          subtitle = '正在收尾';
        } else {
          rawStatus = { kind: 'completed', stamp: modifiedSec };
          subtitle = '已完成，待查看';
        }
      } else if (dbStatus === 'CASCADE_RUN_STATUS_IDLE') {
        rawStatus = { kind: 'completed', stamp: modifiedSec };
        subtitle = '已完成，待查看';
      } else {
        rawStatus = { kind: 'idle', stamp: modifiedSec };
      }

      results.push({
        app: AIApp.antigravity,
        conversationId,
        title,
        subtitle,
        rawStatus,
        updatedAt: modifiedDate,
        projectName: null,
      });
    }

    this.lastSuccessfulResults = results;
    return results;
  }

  static detectActiveOrWaitingInTranscript(lines, fileMtime = null, now = new Date(), maxRunningAge = 1800) {
    if (!lines || lines.length === 0) return { kind: 'none' };
    const parsed = [];
    for (const line of lines.slice(-12)) {
      try {
        const obj = JSON.parse(line);
        if (obj && typeof obj === 'object') parsed.push(obj);
      } catch {}
    }
    if (parsed.length === 0) return { kind: 'none' };

    const last = parsed[parsed.length - 1];
    const lastStatus = String(last.status || '').toUpperCase();
    if (lastStatus.includes('WAITING') || lastStatus.includes('APPROVAL')) {
      return { kind: 'needsInput', reason: '等待你审批确认' };
    }

    const nowSec = now.getTime() / 1000;
    const freshFile = fileMtime == null ? true : (nowSec - fileMtime <= maxRunningAge);
    const lastType = String(last.type || '');

    if (lastType === 'PLANNER_RESPONSE' && Array.isArray(last.tool_calls) && last.tool_calls.length > 0) {
      for (const call of last.tool_calls) {
        const name = String(call.name || '');
        if (name === 'ask_question') {
          return { kind: 'needsInput', reason: '等待你选择/回答' };
        }
        if (AntigravityMonitor._toolCallRequestsUserFeedback(call)) {
          return { kind: 'needsInput', reason: '等待你确认计划' };
        }
      }
      if (freshFile) return { kind: 'running' };
    }

    if (lastType === 'GENERIC' && parsed.length >= 2) {
      const prev = parsed[parsed.length - 2];
      if (prev.type === 'PLANNER_RESPONSE' && Array.isArray(prev.tool_calls)) {
        for (const call of prev.tool_calls) {
          if (AntigravityMonitor._toolCallRequestsUserFeedback(call)) {
            return { kind: 'needsInput', reason: '等待你确认计划' };
          }
        }
      }
    }

    if (lastStatus === 'RUNNING' && freshFile) {
      return { kind: 'running' };
    }

    return { kind: 'none' };
  }

  static _toolCallRequestsUserFeedback(call) {
    const name = String(call.name || '');
    if (!['write_file', 'edit_file', 'notify_user'].includes(name)) return false;
    let args = call.arguments || call.args;
    if (typeof args === 'string') {
      try { args = JSON.parse(args); } catch { args = null; }
    }
    if (!args || typeof args !== 'object') return false;
    if (args.RequestFeedback === true || args.BlockedOnUser === true) return true;
    if (args.ArtifactMetadata && args.ArtifactMetadata.RequestFeedback === true) return true;
    return false;
  }
}

module.exports = { AntigravityMonitor };
