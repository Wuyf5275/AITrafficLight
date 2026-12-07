'use strict';

const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { AIApp, parseDate, makeUniqueKey } = require('./models');
const { SQLiteReader } = require('./sqliteReader');
const { TailFileReader } = require('./tailFileReader');
const { defaultWorkBuddyDbPath } = require('./workBuddyMonitor');
const { defaultQwenWorkDbPath } = require('./qwenWorkMonitor');
const { defaultOpenCodeBaseDirs } = require('./openCodeMonitor');
const { defaultClineRoots } = require('./clineMonitor');

function formatTokens(count) {
  const n = Math.max(0, Math.round(Number(count) || 0));
  if (n >= 1_000_000_000) return `${(n / 1_000_000_000).toFixed(2)}B`;
  if (n >= 1_000_000) {
    const val = n / 1_000_000;
    return val >= 100 ? `${Math.round(val)}M` : (val >= 10 ? `${val.toFixed(1)}M` : `${val.toFixed(2)}M`);
  }
  if (n >= 1_000) {
    const val = n / 1_000;
    return val >= 100 ? `${Math.round(val)}K` : `${val.toFixed(1)}K`;
  }
  return String(n);
}

function estimateCostUSD(input, output, cache) {
  const inCost = (Math.max(0, input) / 1_000_000) * 2.5;
  const outCost = (Math.max(0, output) / 1_000_000) * 10.0;
  const cacheCost = (Math.max(0, cache) / 1_000_000) * 0.25;
  return inCost + outCost + cacheCost;
}

function intVal(raw, fallback = 0) {
  const n = Number(raw);
  return Number.isFinite(n) && n > 0 ? Math.round(n) : fallback;
}

function optNum(raw) {
  if (raw == null || raw === '') return null;
  const n = Number(raw);
  return Number.isFinite(n) ? n : null;
}

function parseFlexibleTsSec(raw) {
  if (raw == null || raw === '') return 0;
  const n = Number(raw);
  if (Number.isFinite(n) && n > 0) return n > 1e12 ? n / 1000 : n;
  const dt = parseDate(String(raw));
  return dt ? dt.getTime() / 1000 : 0;
}

function readRecentLines(filePath, maxBytes = 2 * 1024 * 1024) {
  let stat;
  try {
    stat = fs.statSync(filePath);
  } catch {
    return null;
  }
  const size = stat.size;
  if (size <= 0) return [];
  const offset = size > maxBytes ? size - maxBytes : 0;
  const length = size - offset;
  let fd = null;
  try {
    fd = fs.openSync(filePath, 'r');
    const buf = Buffer.allocUnsafe(length);
    const bytesRead = fs.readSync(fd, buf, 0, length, offset);
    let slice = buf.subarray(0, bytesRead);
    if (offset > 0) {
      const firstNL = slice.indexOf(0x0a);
      slice = firstNL === -1 ? Buffer.alloc(0) : slice.subarray(firstNL + 1);
    }
    return slice.toString('utf8').split(/\r?\n/).filter((l) => l.length > 0);
  } catch {
    return null;
  } finally {
    if (fd !== null) {
      try { fs.closeSync(fd); } catch {}
    }
  }
}

class LocalUsageMonitor {
  constructor({
    antigravityDir = path.join(os.homedir(), '.gemini', 'antigravity'),
    claudeDir = path.join(os.homedir(), '.claude'),
    codexDir = path.join(os.homedir(), '.codex'),
    workBuddyDBPath = defaultWorkBuddyDbPath(),
    qwenWorkDBPath = defaultQwenWorkDbPath(),
    openCodeBaseDirs = defaultOpenCodeBaseDirs(),
    clineRoots = defaultClineRoots(),
    sqliteReader = new SQLiteReader(),
    tailReader = new TailFileReader(64, 8 * 1024 * 1024),
  } = {}) {
    this.antigravityDir = antigravityDir;
    this.claudeDir = claudeDir;
    this.codexDir = codexDir;
    this.workBuddyDBPath = workBuddyDBPath;
    this.qwenWorkDBPath = qwenWorkDBPath;
    this.openCodeBaseDirs = openCodeBaseDirs;
    this.clineRoots = clineRoots;
    this.sqliteReader = sqliteReader;
    this.tailReader = tailReader;
    this.fileCache = new Map();
    this.accessCounter = 0;
    this.maxCachedFiles = 96;
  }

  poll({ enabledApps = null, now = new Date() } = {}) {
    const allowed = enabledApps instanceof Set ? enabledApps : new Set(Object.values(AIApp));
    const startOfToday = new Date(now.getFullYear(), now.getMonth(), now.getDate(), 0, 0, 0, 0);
    const startOfTodaySec = startOfToday.getTime() / 1000;
    const dayKey = `${startOfToday.getFullYear()}-${startOfToday.getMonth() + 1}-${startOfToday.getDate()}`;

    const summaries = [];
    const contextByTaskKey = {};
    let codexRateLimits = null;

    if (allowed.has(AIApp.antigravity)) {
      const agy = this._scanAntigravity(startOfTodaySec, dayKey, contextByTaskKey);
      if (agy) summaries.push(agy);
    }
    if (allowed.has(AIApp.claude)) {
      const claude = this._scanClaude(startOfTodaySec, dayKey, contextByTaskKey);
      if (claude) summaries.push(claude);
    }
    if (allowed.has(AIApp.codex)) {
      const { summary, rateLimits } = this._scanCodex(startOfTodaySec, dayKey, contextByTaskKey);
      if (summary) summaries.push(summary);
      codexRateLimits = rateLimits;
    }
    if (allowed.has(AIApp.workBuddy)) {
      const wb = this._scanWorkBuddy(startOfTodaySec, contextByTaskKey);
      if (wb) summaries.push(wb);
    }
    if (allowed.has(AIApp.qwenWork)) {
      const qw = this._scanQwenWork(startOfTodaySec, contextByTaskKey);
      if (qw) summaries.push(qw);
    }
    if (allowed.has(AIApp.openCode)) {
      const oc = this._scanOpenCode(startOfTodaySec);
      if (oc) summaries.push(oc);
    }
    if (allowed.has(AIApp.cline)) {
      const cl = this._scanCline(startOfTodaySec);
      if (cl) summaries.push(cl);
    }

    summaries.sort((a, b) => b.todayTokens - a.todayTokens);

    let todayTotalTokens = 0;
    let todayInputTokens = 0;
    let todayOutputTokens = 0;
    let todayCacheTokens = 0;
    let todayEstimatedCostUSD = 0;
    for (const s of summaries) {
      todayTotalTokens += s.todayTokens;
      todayInputTokens += s.todayInputTokens;
      todayOutputTokens += s.todayOutputTokens;
      todayCacheTokens += s.todayCacheTokens;
      todayEstimatedCostUSD += s.todayCostUSD;
    }

    const highContextTaskCount = Object.values(contextByTaskKey).filter((c) => c.percent >= 70).length;

    return {
      updatedAtMs: now.getTime(),
      todayTotalTokens,
      todayInputTokens,
      todayOutputTokens,
      todayCacheTokens,
      todayEstimatedCostUSD: Number(todayEstimatedCostUSD.toFixed(4)),
      byApp: summaries,
      contextByTaskKey,
      highContextTaskCount,
      codexRateLimits,
    };
  }

  _cachedOrParse(filePath, mtimeMs, size, dayKey, parser) {
    const cached = this.fileCache.get(filePath);
    if (cached && cached.dayKey === dayKey && cached.mtimeMs === mtimeMs && cached.size === size) {
      this.accessCounter += 1;
      cached.accessTick = this.accessCounter;
      return cached;
    }
    const parsed = parser();
    this.accessCounter += 1;
    if (this.fileCache.size >= this.maxCachedFiles && !this.fileCache.has(filePath)) {
      let oldestKey = null;
      let oldestTick = Infinity;
      for (const [k, v] of this.fileCache.entries()) {
        if (v.accessTick < oldestTick) {
          oldestTick = v.accessTick;
          oldestKey = k;
        }
      }
      if (oldestKey !== null) this.fileCache.delete(oldestKey);
    }
    const entry = { dayKey, mtimeMs, size, ...parsed, accessTick: this.accessCounter };
    this.fileCache.set(filePath, entry);
    return entry;
  }

  _scanAntigravity(startOfTodaySec, dayKey, contextOut) {
    const brainDir = path.join(this.antigravityDir, 'brain');
    let folders;
    try {
      folders = fs.readdirSync(brainDir, { withFileTypes: true });
    } catch {
      return null;
    }

    const recent = [];
    for (const f of folders) {
      if (!f.isDirectory() || f.name.startsWith('.')) continue;
      const logPath = path.join(brainDir, f.name, '.system_generated', 'logs', 'transcript.jsonl');
      let st;
      try {
        st = fs.statSync(logPath);
      } catch {
        continue;
      }
      if (st.mtimeMs / 1000 < startOfTodaySec - 3600) continue;
      recent.push({ convId: f.name, filePath: logPath, mtimeMs: st.mtimeMs, size: st.size });
    }

    recent.sort((a, b) => b.mtimeMs - a.mtimeMs);
    let totalIn = 0;
    let totalOut = 0;
    let totalCache = 0;
    let sessionCount = 0;

    for (const item of recent.slice(0, 20)) {
      const u = this._cachedOrParse(item.filePath, item.mtimeMs, item.size, dayKey, () => (
        LocalUsageMonitor.parseAntigravityTranscript(item.filePath, startOfTodaySec)
      ));
      if (u.latestContext) {
        contextOut[makeUniqueKey(AIApp.antigravity, item.convId)] = u.latestContext;
      }
      const sum = u.inputTokens + u.outputTokens + u.cacheTokens;
      if (sum > 0) {
        totalIn += u.inputTokens;
        totalOut += u.outputTokens;
        totalCache += u.cacheTokens;
        sessionCount += 1;
      }
    }

    const total = totalIn + totalOut + totalCache;
    if (total <= 0) return null;
    return {
      app: AIApp.antigravity,
      todayTokens: total,
      todayInputTokens: totalIn,
      todayOutputTokens: totalOut,
      todayCacheTokens: totalCache,
      todayCostUSD: estimateCostUSD(totalIn, totalOut, totalCache),
      sessionCount,
    };
  }

  static parseAntigravityTranscript(filePath, startOfTodaySec) {
    const lines = readRecentLines(filePath);
    if (!lines) return { inputTokens: 0, outputTokens: 0, cacheTokens: 0, latestContext: null };

    let inputTokens = 0;
    let outputTokens = 0;
    let cacheTokens = 0;
    let latestContext = null;

    for (const line of lines) {
      if (!line.includes('"input_tokens"') && !line.includes('"output_tokens"')) continue;
      let obj;
      try {
        obj = JSON.parse(line);
      } catch {
        continue;
      }
      if (!obj || typeof obj !== 'object') continue;
      const inTok = intVal(obj.input_tokens);
      const outTok = intVal(obj.output_tokens);
      const cacheTok = intVal(obj.cache_read_tokens);
      if (inTok === 0 && outTok === 0 && cacheTok === 0) continue;

      const model = String(obj.model || '').toLowerCase();
      const windowTokens = model.includes('claude') && !model.includes('1m') ? 200_000 : 1_000_000;
      const usedTokens = inTok + cacheTok;
      if (usedTokens > 0) {
        const percent = Math.min(100, Math.max(0, Math.round((usedTokens / windowTokens) * 100)));
        latestContext = { percent, usedTokens, windowTokens };
      }

      const dt = parseDate(obj.created_at || obj.timestamp);
      if (dt && dt.getTime() / 1000 >= startOfTodaySec) {
        inputTokens += inTok;
        outputTokens += outTok;
        cacheTokens += cacheTok;
      }
    }
    return { inputTokens, outputTokens, cacheTokens, latestContext };
  }

  _scanClaude(startOfTodaySec, dayKey, contextOut) {
    const projectsDir = path.join(this.claudeDir, 'projects');
    let folders;
    try {
      folders = fs.readdirSync(projectsDir, { withFileTypes: true });
    } catch {
      return null;
    }

    const files = [];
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
        const fp = path.join(folderPath, item.name);
        let st;
        try {
          st = fs.statSync(fp);
        } catch {
          continue;
        }
        if (st.mtimeMs / 1000 < startOfTodaySec - 3600) continue;
        files.push({ sessionId: path.basename(item.name, '.jsonl'), filePath: fp, mtimeMs: st.mtimeMs, size: st.size });
      }
    }

    files.sort((a, b) => b.mtimeMs - a.mtimeMs);
    let totalIn = 0;
    let totalOut = 0;
    let totalCache = 0;
    let sessionCount = 0;

    for (const item of files.slice(0, 20)) {
      const u = this._cachedOrParse(item.filePath, item.mtimeMs, item.size, dayKey, () => (
        LocalUsageMonitor.parseClaudeSession(item.filePath, startOfTodaySec)
      ));
      if (u.latestContext) {
        contextOut[makeUniqueKey(AIApp.claude, item.sessionId)] = u.latestContext;
      }
      const sum = u.inputTokens + u.outputTokens + u.cacheTokens;
      if (sum > 0) {
        totalIn += u.inputTokens;
        totalOut += u.outputTokens;
        totalCache += u.cacheTokens;
        sessionCount += 1;
      }
    }

    const total = totalIn + totalOut + totalCache;
    if (total <= 0) return null;
    return {
      app: AIApp.claude,
      todayTokens: total,
      todayInputTokens: totalIn,
      todayOutputTokens: totalOut,
      todayCacheTokens: totalCache,
      todayCostUSD: estimateCostUSD(totalIn, totalOut, totalCache),
      sessionCount,
    };
  }

  static parseClaudeSession(filePath, startOfTodaySec) {
    const lines = readRecentLines(filePath);
    if (!lines) return { inputTokens: 0, outputTokens: 0, cacheTokens: 0, latestContext: null };

    const byMsgId = new Map();
    let anonIn = 0;
    let anonOut = 0;
    let anonCache = 0;
    let latestContext = null;

    for (const line of lines) {
      if (!line.includes('"usage"')) continue;
      let obj;
      try {
        obj = JSON.parse(line);
      } catch {
        continue;
      }
      const msg = obj && typeof obj.message === 'object' ? obj.message : null;
      const usage = msg && typeof msg.usage === 'object' ? msg.usage : null;
      if (!usage) continue;

      const inTok = intVal(usage.input_tokens);
      const outTok = intVal(usage.output_tokens);
      const cacheTok = intVal(usage.cache_read_input_tokens) + intVal(usage.cache_creation_input_tokens);
      if (inTok === 0 && outTok === 0 && cacheTok === 0) continue;

      const model = String(msg.model || '').toLowerCase();
      const windowTokens = model.includes('1m') ? 1_000_000 : 200_000;
      const usedTokens = inTok + cacheTok;
      if (usedTokens > 0) {
        const percent = Math.min(100, Math.max(0, Math.round((usedTokens / windowTokens) * 100)));
        latestContext = { percent, usedTokens, windowTokens };
      }

      const dt = parseDate(obj.timestamp);
      if (dt && dt.getTime() / 1000 >= startOfTodaySec) {
        if (msg.id) {
          byMsgId.set(String(msg.id), { inTok, outTok, cacheTok });
        } else {
          anonIn += inTok;
          anonOut += outTok;
          anonCache += cacheTok;
        }
      }
    }

    let inputTokens = anonIn;
    let outputTokens = anonOut;
    let cacheTokens = anonCache;
    for (const v of byMsgId.values()) {
      inputTokens += v.inTok;
      outputTokens += v.outTok;
      cacheTokens += v.cacheTok;
    }
    return { inputTokens, outputTokens, cacheTokens, latestContext };
  }

  _scanCodex(startOfTodaySec, dayKey, contextOut) {
    const dbPath = this._resolveCodexDBPath();
    if (!dbPath) return { summary: null, rateLimits: null };

    const cutoff = Math.floor(startOfTodaySec) - 3600;
    const sql = `
      SELECT id, rollout_path, tokens_used, updated_at, updated_at_ms
      FROM threads
      WHERE archived = 0
        AND (thread_source IS NULL OR thread_source != 'subagent')
        AND COALESCE(updated_at, 0) >= ${cutoff}
      ORDER BY updated_at DESC
      LIMIT 30
    `;
    const fallbackSQL = `
      SELECT id, rollout_path, tokens_used, updated_at
      FROM threads
      WHERE archived = 0
        AND COALESCE(updated_at, 0) >= ${cutoff}
      ORDER BY updated_at DESC
      LIMIT 30
    `;
    const rows = this.sqliteReader.queryOptional(dbPath, sql)
      ?? this.sqliteReader.queryOptional(dbPath, fallbackSQL);
    if (!rows) return { summary: null, rateLimits: null };

    let totalTokens = 0;
    let totalIn = 0;
    let totalOut = 0;
    let totalCache = 0;
    let sessionCount = 0;
    let latestRateLimits = null;

    for (const row of rows) {
      const id = String(row.id || '').trim();
      if (!id) continue;
      const ms = Number(row.updated_at_ms || 0);
      const sec = Number(row.updated_at || 0);
      const updatedSec = ms > 0 ? ms / 1000 : sec;
      const dbTokens = intVal(row.tokens_used);
      const rolloutPath = String(row.rollout_path || '').trim();

      let handledByRollout = false;
      if (rolloutPath) {
        let st = null;
        try { st = fs.statSync(rolloutPath); } catch {}
        if (st) {
          const parsed = this._cachedOrParse(rolloutPath, st.mtimeMs, st.size, dayKey, () => (
            LocalUsageMonitor.parseCodexRolloutUsage(rolloutPath, startOfTodaySec, this.tailReader)
          ));
          if (parsed.latestContext) {
            contextOut[makeUniqueKey(AIApp.codex, id)] = parsed.latestContext;
          }
          if (!latestRateLimits && parsed.rateLimits) {
            latestRateLimits = parsed.rateLimits;
          }
          const sum = parsed.inputTokens + parsed.outputTokens + parsed.cacheTokens;
          if (sum > 0) {
            totalIn += parsed.inputTokens;
            totalOut += parsed.outputTokens;
            totalCache += parsed.cacheTokens;
            totalTokens += sum;
            sessionCount += 1;
            handledByRollout = true;
          }
        }
      }

      if (!handledByRollout && updatedSec >= startOfTodaySec && dbTokens > 0) {
        totalTokens += dbTokens;
        totalIn += dbTokens;
        sessionCount += 1;
      }
    }

    if (totalTokens <= 0) return { summary: null, rateLimits: latestRateLimits };
    return {
      summary: {
        app: AIApp.codex,
        todayTokens: totalTokens,
        todayInputTokens: totalIn,
        todayOutputTokens: totalOut,
        todayCacheTokens: totalCache,
        todayCostUSD: estimateCostUSD(totalIn, totalOut, totalCache),
        sessionCount,
      },
      rateLimits: latestRateLimits,
    };
  }

  static parseCodexRolloutUsage(filePath, startOfTodaySec, tailReader) {
    const { lines } = tailReader.readTailLines(filePath, 512 * 1024);
    let inputTokens = 0;
    let outputTokens = 0;
    let cacheTokens = 0;
    let latestContext = null;
    let rateLimits = null;

    for (const line of lines) {
      if (!line.includes('"token_count"')) continue;
      let obj;
      try {
        obj = JSON.parse(line);
      } catch {
        continue;
      }
      const payload = obj && typeof obj.payload === 'object' ? obj.payload : null;
      if (!payload || payload.type !== 'token_count') continue;

      if (payload.info && typeof payload.info === 'object') {
        const windowTokens = intVal(payload.info.model_context_window, 256_000);
        const last = payload.info.last_token_usage;
        if (last && typeof last === 'object') {
          const inTok = intVal(last.input_tokens);
          const cacheTok = intVal(last.cached_input_tokens);
          const outTok = intVal(last.output_tokens);
          if (inTok > 0) {
            const percent = Math.min(100, Math.max(0, Math.round((inTok / windowTokens) * 100)));
            latestContext = { percent, usedTokens: inTok, windowTokens };
          }
          const dt = parseDate(obj.timestamp);
          if (dt && dt.getTime() / 1000 >= startOfTodaySec) {
            inputTokens += Math.max(0, inTok - cacheTok);
            cacheTokens += cacheTok;
            outputTokens += outTok;
          }
        }
      }

      if (payload.rate_limits && typeof payload.rate_limits === 'object') {
        const primary = payload.rate_limits.primary || {};
        const secondary = payload.rate_limits.secondary || {};
        const pPct = optNum(primary.used_percent);
        const sPct = optNum(secondary.used_percent);
        if (pPct !== null || sPct !== null) {
          rateLimits = {
            primaryUsedPercent: pPct !== null ? Math.round(pPct) : null,
            primaryResetsAt: optNum(primary.resets_at),
            secondaryUsedPercent: sPct !== null ? Math.round(sPct) : null,
            secondaryResetsAt: optNum(secondary.resets_at),
          };
        }
      }
    }
    return { inputTokens, outputTokens, cacheTokens, latestContext, rateLimits };
  }

  _resolveCodexDBPath() {
    let items;
    try {
      items = fs.readdirSync(this.codexDir);
    } catch {
      return null;
    }
    const candidates = items.filter((f) => f.startsWith('state_') && f.endsWith('.sqlite'));
    if (candidates.length === 0) return null;
    candidates.sort((a, b) => {
      const na = parseInt(a.replace('state_', '').replace('.sqlite', ''), 10) || 0;
      const nb = parseInt(b.replace('state_', '').replace('.sqlite', ''), 10) || 0;
      return nb - na;
    });
    return path.join(this.codexDir, candidates[0]);
  }

  _scanWorkBuddy(startOfTodaySec, contextOut) {
    if (!fs.existsSync(this.workBuddyDBPath)) return null;
    const rows = this.sqliteReader.queryOptional(
      this.workBuddyDBPath,
      'SELECT session_id, used, size, updated_at FROM session_usage ORDER BY updated_at DESC LIMIT 30'
    );
    if (!rows) return null;

    const startMs = startOfTodaySec * 1000;
    let todayUsed = 0;
    let sessionCount = 0;

    for (const row of rows) {
      const sid = String(row.session_id || '').trim();
      if (!sid) continue;
      const used = intVal(row.used);
      const size = intVal(row.size, 1);
      const updatedMs = Number(row.updated_at || 0);
      if (used > 0 && size > 0) {
        const percent = Math.min(100, Math.max(0, Math.round((used / size) * 100)));
        contextOut[makeUniqueKey(AIApp.workBuddy, sid)] = { percent, usedTokens: used, windowTokens: size };
      }
      if (updatedMs >= startMs && used > 0) {
        todayUsed += used;
        sessionCount += 1;
      }
    }

    if (todayUsed <= 0) return null;
    return {
      app: AIApp.workBuddy,
      todayTokens: todayUsed,
      todayInputTokens: todayUsed,
      todayOutputTokens: 0,
      todayCacheTokens: 0,
      todayCostUSD: estimateCostUSD(todayUsed, 0, 0),
      sessionCount,
    };
  }

  _scanQwenWork(startOfTodaySec, contextOut) {
    if (!fs.existsSync(this.qwenWorkDBPath)) return null;
    const cutoff = Math.floor(startOfTodaySec) - 86_400;
    const rows = this.sqliteReader.queryOptional(
      this.qwenWorkDBPath,
      `SELECT sc.chat_id, m.metadata, m.updated_at
       FROM messages m
       JOIN sub_chats sc ON sc.id = m.sub_chat_id
       WHERE m.metadata IS NOT NULL AND m.metadata != ''
         AND m.updated_at >= ${cutoff}
       ORDER BY m.updated_at DESC
       LIMIT 120`
    );
    if (!rows) return null;

    let sumIn = 0;
    let sumOut = 0;
    let sumCost = 0;
    const chatsToday = new Set();

    for (const row of rows) {
      const chatId = String(row.chat_id || '').trim();
      if (!chatId) continue;
      let meta;
      try {
        meta = JSON.parse(String(row.metadata || ''));
      } catch {
        continue;
      }
      if (!meta || typeof meta !== 'object') continue;

      const key = makeUniqueKey(AIApp.qwenWork, chatId);
      const ratio = optNum(meta.contextUsageRatio);
      if (!contextOut[key] && ratio && ratio > 0) {
        const percent = Math.min(100, Math.max(0, Math.round(ratio <= 1.0 ? ratio * 100 : ratio)));
        contextOut[key] = { percent, usedTokens: percent * 2000, windowTokens: 200_000 };
      }

      const tsSec = parseFlexibleTsSec(row.updated_at);
      if (tsSec >= startOfTodaySec) {
        const inTok = intVal(meta.inputTokens);
        const outTok = intVal(meta.outputTokens);
        const cost = optNum(meta.totalCostUsd) || 0;
        if (inTok > 0 || outTok > 0 || cost > 0) {
          sumIn += inTok;
          sumOut += outTok;
          sumCost += cost;
          chatsToday.add(chatId);
        }
      }
    }

    const total = sumIn + sumOut;
    if (total <= 0 && sumCost <= 0) return null;
    return {
      app: AIApp.qwenWork,
      todayTokens: total,
      todayInputTokens: sumIn,
      todayOutputTokens: sumOut,
      todayCacheTokens: 0,
      todayCostUSD: sumCost > 0 ? sumCost : estimateCostUSD(sumIn, sumOut, 0),
      sessionCount: Math.max(1, chatsToday.size),
    };
  }

  _scanOpenCode(startOfTodaySec) {
    let sumIn = 0;
    let sumOut = 0;
    let sumCache = 0;
    let sumCost = 0;
    const sessions = new Set();

    for (const dir of this.openCodeBaseDirs) {
      const dbPath = path.join(dir, 'opencode.db');
      if (!fs.existsSync(dbPath)) continue;
      const rows = this.sqliteReader.queryOptional(
        dbPath,
        'SELECT session_id, data, time_created FROM message ORDER BY time_created DESC LIMIT 120'
      );
      if (!rows) continue;
      for (const row of rows) {
        const tsSec = parseFlexibleTsSec(row.time_created);
        if (tsSec < startOfTodaySec) continue;
        let obj;
        try {
          obj = JSON.parse(String(row.data || ''));
        } catch {
          continue;
        }
        const tokens = obj && typeof obj.tokens === 'object' ? obj.tokens : null;
        if (!tokens) continue;
        const inTok = intVal(tokens.input);
        const outTok = intVal(tokens.output) + intVal(tokens.reasoning);
        const cacheObj = tokens.cache && typeof tokens.cache === 'object' ? tokens.cache : {};
        const cacheTok = intVal(cacheObj.read) + intVal(cacheObj.write);
        const cost = optNum(obj.cost) || 0;
        if (inTok > 0 || outTok > 0 || cacheTok > 0) {
          sumIn += inTok;
          sumOut += outTok;
          sumCache += cacheTok;
          sumCost += cost;
          if (row.session_id) sessions.add(String(row.session_id));
        }
      }
      break;
    }

    const total = sumIn + sumOut + sumCache;
    if (total <= 0) return null;
    return {
      app: AIApp.openCode,
      todayTokens: total,
      todayInputTokens: sumIn,
      todayOutputTokens: sumOut,
      todayCacheTokens: sumCache,
      todayCostUSD: sumCost > 0 ? sumCost : estimateCostUSD(sumIn, sumOut, sumCache),
      sessionCount: Math.max(1, sessions.size),
    };
  }

  _scanCline(startOfTodaySec) {
    const startMs = startOfTodaySec * 1000;
    let sumIn = 0;
    let sumOut = 0;
    let sumCache = 0;
    let sumCost = 0;
    let sessionCount = 0;

    for (const root of this.clineRoots) {
      const histPath = path.join(root.rootDir, 'state', 'taskHistory.json');
      let arr;
      try {
        arr = JSON.parse(fs.readFileSync(histPath, 'utf8'));
      } catch {
        continue;
      }
      if (!Array.isArray(arr)) continue;
      for (const item of arr) {
        if (!item || typeof item !== 'object') continue;
        const tsRaw = optNum(item.ts);
        if (!tsRaw) continue;
        const tsMs = tsRaw > 1e12 ? tsRaw : tsRaw * 1000;
        if (tsMs < startMs) continue;
        const inTok = intVal(item.tokensIn);
        const outTok = intVal(item.tokensOut);
        const cacheTok = intVal(item.cacheWrites) + intVal(item.cacheReads);
        const cost = optNum(item.totalCost) || 0;
        if (inTok > 0 || outTok > 0 || cacheTok > 0) {
          sumIn += inTok;
          sumOut += outTok;
          sumCache += cacheTok;
          sumCost += cost;
          sessionCount += 1;
        }
      }
    }

    const total = sumIn + sumOut + sumCache;
    if (total <= 0) return null;
    return {
      app: AIApp.cline,
      todayTokens: total,
      todayInputTokens: sumIn,
      todayOutputTokens: sumOut,
      todayCacheTokens: sumCache,
      todayCostUSD: sumCost > 0 ? sumCost : estimateCostUSD(sumIn, sumOut, sumCache),
      sessionCount,
    };
  }
}

module.exports = { LocalUsageMonitor, formatTokens, estimateCostUSD };
