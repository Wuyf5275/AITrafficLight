'use strict';

const fs = require('node:fs');
const path = require('node:path');
const { TaskLightState, STATE_PRIORITY, makeUniqueKey } = require('./models');

class StateStore {
  constructor(storagePath, initialNow = new Date()) {
    this.storagePath = storagePath;
    this.previouslyActiveKeys = new Set();
    this.state = this._loadOrInit(initialNow);
  }

  _loadOrInit(initialNow) {
    if (fs.existsSync(this.storagePath)) {
      try {
        const raw = fs.readFileSync(this.storagePath, 'utf8');
        const parsed = JSON.parse(raw);
        if (parsed && typeof parsed.baselineTimestamp === 'number') {
          return {
            baselineTimestamp: parsed.baselineTimestamp,
            acknowledgedCompletedStamps: parsed.acknowledgedCompletedStamps || {},
            dismissedRedStamps: parsed.dismissedRedStamps || {},
          };
        }
      } catch {
        // Back up corrupted state file before resetting
        try {
          fs.copyFileSync(this.storagePath, `${this.storagePath}.corrupt`);
        } catch {}
      }
    }

    const fresh = {
      baselineTimestamp: initialNow.getTime() / 1000,
      acknowledgedCompletedStamps: {},
      dismissedRedStamps: {},
    };
    this._save(fresh);
    return fresh;
  }

  reconcile(observed) {
    const byKey = new Map();

    const insertDedup = (candidate) => {
      const existing = byKey.get(candidate.uniqueKey);
      if (!existing) {
        byKey.set(candidate.uniqueKey, candidate);
        return;
      }
      const pNew = STATE_PRIORITY[candidate.state];
      const pOld = STATE_PRIORITY[existing.state];
      if (pNew < pOld || (pNew === pOld && candidate.updatedAtMs > existing.updatedAtMs)) {
        byKey.set(candidate.uniqueKey, candidate);
      }
    };

    for (const item of observed) {
      const key = makeUniqueKey(item.app, item.conversationId);
      const updatedAtMs = item.updatedAt instanceof Date
        ? item.updatedAt.getTime()
        : (typeof item.updatedAt === 'number' ? item.updatedAt : Date.now());
      const status = item.rawStatus;

      if (status.kind === 'needsInput') {
        const dismissedAt = this.state.dismissedRedStamps[key];
        if (dismissedAt == null || status.stamp > dismissedAt + 1.0) {
          this.previouslyActiveKeys.add(key);
          insertDedup({
            uniqueKey: key,
            app: item.app,
            conversationId: item.conversationId,
            title: item.title,
            subtitle: status.reason || item.subtitle || '需要你的确认',
            state: TaskLightState.red,
            stateTimestamp: status.stamp,
            updatedAtMs,
            projectName: item.projectName || null,
          });
        }
      } else if (status.kind === 'running') {
        this.previouslyActiveKeys.add(key);
        insertDedup({
          uniqueKey: key,
          app: item.app,
          conversationId: item.conversationId,
          title: item.title,
          subtitle: item.subtitle || '正在运行中',
          state: TaskLightState.yellow,
          stateTimestamp: updatedAtMs / 1000,
          updatedAtMs,
          projectName: item.projectName || null,
        });
      } else if (status.kind === 'completed') {
        const isPostBaseline = status.stamp > this.state.baselineTimestamp;
        const wasActive = this.previouslyActiveKeys.has(key);
        const ackAt = this.state.acknowledgedCompletedStamps[key];
        const notAcked = ackAt == null || status.stamp > ackAt + 1.0;

        if ((wasActive || isPostBaseline) && notAcked) {
          insertDedup({
            uniqueKey: key,
            app: item.app,
            conversationId: item.conversationId,
            title: item.title,
            subtitle: item.subtitle || '已完成，待查看',
            state: TaskLightState.green,
            stateTimestamp: status.stamp,
            updatedAtMs,
            projectName: item.projectName || null,
          });
        }
      }
    }

    const result = Array.from(byKey.values());
    result.sort((a, b) => {
      const pa = STATE_PRIORITY[a.state];
      const pb = STATE_PRIORITY[b.state];
      if (pa !== pb) return pa - pb;
      return b.updatedAtMs - a.updatedAtMs;
    });
    return result;
  }

  markRead(task, now = new Date()) {
    const ackStamp = Math.max(task.stateTimestamp || 0, now.getTime() / 1000);
    if (task.state === TaskLightState.green) {
      this.state.acknowledgedCompletedStamps[task.uniqueKey] = ackStamp;
      this.previouslyActiveKeys.delete(task.uniqueKey);
    } else if (task.state === TaskLightState.red) {
      this.state.dismissedRedStamps[task.uniqueKey] = ackStamp;
    } else {
      return;
    }
    this._pruneOld(now);
    this._save(this.state);
  }

  markAllGreenRead(currentTasks, now = new Date()) {
    let changed = false;
    const nowSec = now.getTime() / 1000;
    for (const task of currentTasks) {
      if (task.state !== TaskLightState.green) continue;
      const ackStamp = Math.max(task.stateTimestamp || 0, nowSec);
      this.state.acknowledgedCompletedStamps[task.uniqueKey] = ackStamp;
      this.previouslyActiveKeys.delete(task.uniqueKey);
      changed = true;
    }
    if (changed) {
      this._pruneOld(now);
      this._save(this.state);
    }
  }

  _pruneOld(now) {
    const cutoff = now.getTime() / 1000 - 30 * 24 * 3600;
    let prunedAny = false;
    for (const [k, v] of Object.entries(this.state.acknowledgedCompletedStamps)) {
      if (v <= cutoff) {
        delete this.state.acknowledgedCompletedStamps[k];
        prunedAny = true;
      }
    }
    for (const [k, v] of Object.entries(this.state.dismissedRedStamps)) {
      if (v <= cutoff) {
        delete this.state.dismissedRedStamps[k];
        prunedAny = true;
      }
    }
    if (prunedAny && cutoff > this.state.baselineTimestamp) {
      this.state.baselineTimestamp = cutoff;
    }
  }

  _save(stateObj) {
    try {
      const dir = path.dirname(this.storagePath);
      fs.mkdirSync(dir, { recursive: true });
      const tmp = `${this.storagePath}.tmp.${process.pid}`;
      fs.writeFileSync(tmp, JSON.stringify(stateObj, null, 2), 'utf8');
      fs.renameSync(tmp, this.storagePath);
    } catch {}
  }
}

module.exports = { StateStore };
