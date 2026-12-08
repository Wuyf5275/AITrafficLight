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
    cacheTTLMs = 30_000,
  } = {}) {
    this.baseDirectory = baseDirectory;
    this.sqliteReader = sqliteReader;
    this.tailReader = tailReader;
    this.cacheTTLMs = cacheTTLMs;
    this.lastSuccessfulResults = [];
    this.lastSuccessfulAtMs = null;
    this.lastSubagentWaitingByRoot = new Map();
    this.lastSubagentQueryAtMs = null;
  }

  poll(now = new Date()) {
    const dbPath = path.join(this.baseDirectory, 'conversation_summaries.db');
    const nowMs = now.getTime();
    const sql = `
      SELECT conversation_id, title, preview, status, not_fully_idle, killed,
             last_modified_time, last_user_input_time, parent_conversation_id, step_count,
             raw_summary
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
    const fallbackSQLWithAgentFilter = `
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
    const fallbackSQLWithRawSummary = `
      SELECT conversation_id, title, preview, status, not_fully_idle, killed,
             last_modified_time, last_user_input_time, parent_conversation_id, step_count,
             raw_summary
      FROM conversation_summaries
      WHERE killed = 0 AND (parent_conversation_id IS NULL OR parent_conversation_id = '')
      ORDER BY CASE
                 WHEN status IN ('CASCADE_RUN_STATUS_RUNNING', 'CASCADE_RUN_STATUS_BUSY') OR not_fully_idle != 0 THEN 0
                 ELSE 1
               END,
               last_modified_time DESC
      LIMIT 40
    `;
    const minimalFallbackSQL = `
      SELECT conversation_id, title, preview, status, not_fully_idle, killed,
             last_modified_time, last_user_input_time, parent_conversation_id, step_count
      FROM conversation_summaries
      WHERE killed = 0 AND (parent_conversation_id IS NULL OR parent_conversation_id = '')
      ORDER BY last_modified_time DESC
      LIMIT 40
    `;

    const rows = this.sqliteReader.queryOptional(dbPath, sql)
      ?? this.sqliteReader.queryOptional(dbPath, fallbackSQLWithAgentFilter)
      ?? this.sqliteReader.queryOptional(dbPath, fallbackSQLWithRawSummary)
      ?? this.sqliteReader.queryOptional(dbPath, minimalFallbackSQL);
    if (!rows) {
      const isFresh = this.lastSuccessfulAtMs !== null && (nowMs - this.lastSuccessfulAtMs) <= this.cacheTTLMs;
      return isFresh ? this.lastSuccessfulResults : [];
    }

    const subagentSQL = `
      SELECT conversation_id, parent_conversation_id, last_modified_time, raw_summary
      FROM conversation_summaries
      WHERE killed = 0
        AND parent_conversation_id IS NOT NULL
        AND parent_conversation_id != ''
        AND (status IN ('CASCADE_RUN_STATUS_RUNNING', 'CASCADE_RUN_STATUS_BUSY') OR not_fully_idle != 0)
      ORDER BY last_modified_time DESC
      LIMIT 50
    `;
    let subagentWaitingByRoot = new Map();
    const subagentRows = this.sqliteReader.queryOptional(dbPath, subagentSQL);
    if (subagentRows) {
      const parentByChild = new Map();
      for (const subRow of subagentRows) {
        const childId = String(subRow.conversation_id || '').trim();
        const parentId = String(subRow.parent_conversation_id || '').trim();
        if (childId && parentId) {
          parentByChild.set(childId, parentId);
        }
      }
      for (const subRow of subagentRows) {
        const parentId = String(subRow.parent_conversation_id || '').trim();
        if (!parentId) continue;
        const reason = AntigravityMonitor.waitingReasonFromRawSummary(subRow.raw_summary);
        if (!reason) continue;

        let rootId = parentId;
        for (let hop = 0; hop < 8; hop += 1) {
          const nextParent = parentByChild.get(rootId);
          if (nextParent && nextParent !== rootId) {
            rootId = nextParent;
          } else {
            break;
          }
        }

        const subDate = parseDate(subRow.last_modified_time) || now;
        const subStamp = subDate.getTime() / 1000;
        const existing = subagentWaitingByRoot.get(rootId);
        if (!existing || subStamp > existing.stamp) {
          subagentWaitingByRoot.set(rootId, { reason, stamp: subStamp });
        }
      }
      this.lastSubagentWaitingByRoot = subagentWaitingByRoot;
      this.lastSubagentQueryAtMs = nowMs;
    } else if (this.lastSubagentQueryAtMs !== null && (nowMs - this.lastSubagentQueryAtMs) <= this.cacheTTLMs) {
      subagentWaitingByRoot = this.lastSubagentWaitingByRoot;
    }

    const nowSec = nowMs / 1000;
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

      const directWaitingReason = AntigravityMonitor.waitingReasonFromRawSummary(row.raw_summary);
      const subWaiting = !directWaitingReason ? subagentWaitingByRoot.get(conversationId) : null;

      if (directWaitingReason) {
        rawStatus = { kind: 'needsInput', reason: directWaitingReason, stamp: modifiedSec };
        subtitle = directWaitingReason;
      } else if (subWaiting) {
        rawStatus = { kind: 'needsInput', reason: subWaiting.reason, stamp: Math.max(modifiedSec, subWaiting.stamp) };
        subtitle = subWaiting.reason;
      } else if (isActiveInDB || age <= 1800) {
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
    this.lastSuccessfulAtMs = nowMs;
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
  /**
   * Extracts raw payloads for `CascadeTrajectorySummary.waiting_steps` (protobuf field 8, wire type 2).
   */
  static extractWaitingStepPayloads(rawSummary) {
    if (!rawSummary) return [];
    let bytes;
    if (Buffer.isBuffer(rawSummary)) {
      bytes = rawSummary;
    } else if (rawSummary instanceof Uint8Array) {
      bytes = Buffer.from(rawSummary.buffer, rawSummary.byteOffset, rawSummary.byteLength);
    } else if (rawSummary instanceof ArrayBuffer) {
      bytes = Buffer.from(rawSummary);
    } else {
      return [];
    }

    const payloads = [];
    let offset = 0;
    const count = bytes.length;

    const readVarint = () => {
      let value = 0n;
      let shift = 0n;
      while (offset < count) {
        const b = bytes[offset];
        offset += 1;
        if (shift >= 64n) return null;
        value |= BigInt(b & 0x7f) << shift;
        if ((b & 0x80) === 0) return value;
        shift += 7n;
      }
      return null;
    };

    while (offset < count) {
      const tag = readVarint();
      if (tag === null) break;
      const fieldNumber = Number(tag >> 3n);
      const wireType = Number(tag & 0x07n);
      if (!Number.isFinite(fieldNumber) || fieldNumber <= 0) break;

      if (wireType === 0) {
        if (readVarint() === null) return payloads;
      } else if (wireType === 1) {
        if (offset + 8 > count) return payloads;
        offset += 8;
      } else if (wireType === 2) {
        const lenBig = readVarint();
        if (lenBig === null || lenBig > BigInt(count - offset)) return payloads;
        const len = Number(lenBig);
        const slice = bytes.subarray(offset, offset + len);
        offset += len;
        if (fieldNumber === 8 && slice.length > 0) {
          payloads.push(slice);
        }
      } else if (wireType === 5) {
        if (offset + 4 > count) return payloads;
        offset += 4;
      } else {
        return payloads;
      }
    }
    return payloads;
  }

  /**
   * Returns a localized waiting reason when `raw_summary` contains pending `waiting_steps` (field 8).
   */
  static waitingReasonFromRawSummary(rawSummary) {
    const payloads = AntigravityMonitor.extractWaitingStepPayloads(rawSummary);
    if (payloads.length === 0) return null;

    const combined = payloads
      .map((buf) => buf.toString('utf8'))
      .join(' ')
      .toLowerCase();

    if (combined.includes('webview_browser') || combined.includes('browser_')) {
      return '等待你审批浏览器操作';
    }
    if (combined.includes('run_command')) {
      return '等待你审批命令执行';
    }
    if (combined.includes('ask_question')) {
      return '等待你选择/回答';
    }
    if (combined.includes('write_file') || combined.includes('edit_file') || combined.includes('replace_file')) {
      return '等待你审批文件修改';
    }
    return '等待你审批操作';
  }
}

module.exports = { AntigravityMonitor };
