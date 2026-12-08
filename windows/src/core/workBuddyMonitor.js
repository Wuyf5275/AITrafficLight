'use strict';

const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { SQLiteReader } = require('./sqliteReader');
const { AIApp, cleanTitle, makeUniqueKey } = require('./models');

const MAX_IN_FLIGHT_AGE_MS = 30 * 60 * 1000;

function defaultWorkBuddyDbPath() {
  return path.join(os.homedir(), '.workbuddy', 'workbuddy.db');
}

class WorkBuddyMonitor {
  constructor({ databasePath = defaultWorkBuddyDbPath(), sqliteReader = new SQLiteReader() } = {}) {
    this.databasePath = databasePath;
    this.sqliteReader = sqliteReader;
    this.lastRows = [];
    this.lastSuccessfulAtMs = 0;
    this.cacheTTLMs = 30_000;
  }

  poll(now = new Date()) {
    if (!fs.existsSync(this.databasePath)) return [];

    const nowMs = now.getTime();
    // Bucket SQL cutoff to 60s so SQLiteReader's (db, sql) signature cache hits between polls;
    // exact MAX_IN_FLIGHT_AGE_MS filtering still runs in JS below.
    const oldestInFlightBucket = Math.floor((nowMs - MAX_IN_FLIGHT_AGE_MS) / 60_000) * 60_000;
    const sql = `
      SELECT id, cwd, title, custom_title, status, created_at, updated_at, last_activity_at
      FROM sessions
      WHERE deleted_at IS NULL
        AND COALESCE(is_background_automation, 0) = 0
        AND COALESCE(transport, 'local') = 'local'
        AND lower(status) IN ('pending', 'planning', 'working', 'completed')
        AND (lower(status) <> 'pending' OR last_activity_at > created_at)
        AND (lower(status) NOT IN ('planning', 'working') OR updated_at >= ${oldestInFlightBucket})
      ORDER BY lower(status) = 'completed', COALESCE(last_activity_at, updated_at) DESC
      LIMIT 50
    `;

    const rows = this.sqliteReader.queryOptional(this.databasePath, sql);
    let activeRows;
    if (rows) {
      this.lastRows = rows;
      this.lastSuccessfulAtMs = nowMs;
      activeRows = rows;
    } else if (nowMs - this.lastSuccessfulAtMs <= this.cacheTTLMs) {
      activeRows = this.lastRows;
    } else {
      return [];
    }

    const results = [];
    for (const row of activeRows) {
      const id = row.id ? String(row.id).trim() : '';
      const updatedMs = Number(row.updated_at);
      if (!id || !Number.isFinite(updatedMs) || updatedMs <= 0) continue;

      const activityMsRaw = Number(row.last_activity_at);
      const activityMs = (Number.isFinite(activityMsRaw) && activityMsRaw > 0) ? activityMsRaw : null;
      const createdMsRaw = Number(row.created_at);
      const createdMs = (Number.isFinite(createdMsRaw) && createdMsRaw > 0) ? createdMsRaw : null;
      const eventMs = activityMs ?? updatedMs;
      const stamp = eventMs / 1000;
      const statusLower = String(row.status || '').toLowerCase();

      let rawStatus;
      let subtitle;
      if (statusLower === 'pending') {
        if (!activityMs || !createdMs || activityMs <= createdMs) continue;
        subtitle = '等待你确认、选择或输入';
        rawStatus = { kind: 'needsInput', reason: subtitle, stamp };
      } else if (statusLower === 'planning' || statusLower === 'working') {
        if (nowMs - updatedMs > MAX_IN_FLIGHT_AGE_MS) continue;
        subtitle = '正在运行中';
        rawStatus = { kind: 'running' };
      } else if (statusLower === 'completed') {
        subtitle = '已完成，待查看';
        rawStatus = { kind: 'completed', stamp };
      } else {
        continue;
      }

      const customTitle = row.custom_title ? String(row.custom_title).trim() : '';
      const title = cleanTitle(customTitle || row.title, 'WorkBuddy 对话');
      const projectName = row.cwd ? path.basename(String(row.cwd)) : null;

      results.push({
        uniqueKey: makeUniqueKey(AIApp.workBuddy, id),
        app: AIApp.workBuddy,
        conversationId: id,
        title,
        subtitle,
        rawStatus,
        updatedAt: new Date(statusLower === 'planning' || statusLower === 'working' ? updatedMs : eventMs),
        projectName,
      });
    }
    return results;
  }
}

module.exports = { WorkBuddyMonitor, defaultWorkBuddyDbPath };
