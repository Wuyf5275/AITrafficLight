'use strict';

const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { pathToFileURL } = require('node:url');

let DatabaseSync = null;
try {
  ({ DatabaseSync } = require('node:sqlite'));
} catch {
  DatabaseSync = null;
}

const DEFAULT_MAX_TEMP_COPY_BYTES = 32 * 1024 * 1024; // 32 MB SSD guard
const DEFAULT_TEMP_COPY_COOLDOWN_MS = 15_000;
const DEFAULT_MAX_CACHE_ENTRIES = 64;

function statSignature(filePath) {
  try {
    const st = fs.statSync(filePath, { bigint: true });
    return {
      exists: true,
      size: Number(st.size),
      sig: `${st.size}:${st.mtimeNs}:${st.ctimeNs}`,
    };
  } catch {
    return { exists: false, size: 0, sig: '0:0:0' };
  }
}

class SQLiteReader {
  constructor({
    enableCache = true,
    maxCacheEntries = DEFAULT_MAX_CACHE_ENTRIES,
    maxTempCopyBytes = DEFAULT_MAX_TEMP_COPY_BYTES,
    tempCopyCooldownMs = DEFAULT_TEMP_COPY_COOLDOWN_MS,
  } = {}) {
    this.enableCache = enableCache;
    this.maxCacheEntries = maxCacheEntries;
    this.maxTempCopyBytes = maxTempCopyBytes;
    this.tempCopyCooldownMs = tempCopyCooldownMs;
    this.queryCache = new Map();
    this.lastTempCopyAtByPath = new Map();
    this.stats = { cacheHits: 0, diskReads: 0, skippedLargeCopies: 0 };
  }

  _fileStamp(databasePath) {
    const dbStat = statSignature(databasePath);
    if (!dbStat.exists) return null;
    const walStat = statSignature(`${databasePath}-wal`);
    return {
      dbSize: dbStat.size,
      walSize: walStat.size,
      hasNonEmptyWal: walStat.exists && walStat.size > 0,
      signature: `${dbStat.sig}|${walStat.sig}`,
    };
  }

  _putCache(cacheKey, signature, rows) {
    if (!this.enableCache) return;
    if (this.queryCache.has(cacheKey)) {
      this.queryCache.delete(cacheKey);
    }
    this.queryCache.set(cacheKey, { signature, rows });
    while (this.queryCache.size > this.maxCacheEntries) {
      const oldestKey = this.queryCache.keys().next().value;
      this.queryCache.delete(oldestKey);
    }
  }

  queryOptional(databasePath, sql) {
    if (!DatabaseSync || !databasePath) {
      return null;
    }

    const stamp = this._fileStamp(databasePath);
    if (!stamp) {
      return null;
    }

    const cacheKey = `${databasePath}\0${sql}`;
    // Only serve signature cache when there is no active non-empty WAL file:
    // on Windows NTFS, an active SQLite writer holding an open WAL handle may not flush directory mtime immediately.
    if (this.enableCache && !stamp.hasNonEmptyWal) {
      const cached = this.queryCache.get(cacheKey);
      if (cached && cached.signature === stamp.signature) {
        // Refresh LRU position
        this.queryCache.delete(cacheKey);
        this.queryCache.set(cacheKey, cached);
        this.stats.cacheHits += 1;
        return cached.rows.slice();
      }
    }

    this.stats.diskReads += 1;

    // 1. Direct read-only open (preserves WAL visibility cleanly without modifying files)
    const directURI = `${pathToFileURL(databasePath).href}?mode=ro`;
    const direct = this._tryQuery(directURI, sql);
    if (direct !== null) {
      this._putCache(cacheKey, stamp.signature, direct);
      return direct.slice();
    }

    // 2. Fallback: immutable URI (handles WAL databases whose writer closed & removed -shm)
    if (!stamp.hasNonEmptyWal) {
      const immutableURI = `${pathToFileURL(databasePath).href}?immutable=1`;
      const imm = this._tryQuery(immutableURI, sql);
      if (imm !== null) {
        this._putCache(cacheKey, stamp.signature, imm);
        return imm.slice();
      }
    }

    // 3. Fallback: copy db + -wal + -shm to temp dir with large-DB & cooldown protection
    const copied = this._queryViaTempSnapshot(databasePath, sql, stamp);
    if (copied !== null) {
      this._putCache(cacheKey, stamp.signature, copied);
      return copied.slice();
    }
    return null;
  }

  _tryQuery(target, sql) {
    let db = null;
    try {
      db = new DatabaseSync(target, { readOnly: true });
      db.exec('PRAGMA busy_timeout = 250;');
      const stmt = db.prepare(sql);
      return stmt.all();
    } catch {
      return null;
    } finally {
      if (db) {
        try { db.close(); } catch {}
      }
    }
  }

  _queryViaTempSnapshot(databasePath, sql, stamp) {
    const totalBytes = (stamp ? stamp.dbSize + stamp.walSize : 0);
    if (totalBytes > this.maxTempCopyBytes) {
      this.stats.skippedLargeCopies += 1;
      return null;
    }

    const nowMs = Date.now();
    const lastAt = this.lastTempCopyAtByPath.get(databasePath) || 0;
    if (this.tempCopyCooldownMs > 0 && nowMs - lastAt < this.tempCopyCooldownMs) {
      return null;
    }
    this.lastTempCopyAtByPath.set(databasePath, nowMs);

    let tmpDir = null;
    let db = null;
    try {
      tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'ainotch-sql-'));
      const base = path.basename(databasePath);
      const dst = path.join(tmpDir, base);
      fs.copyFileSync(databasePath, dst);
      for (const suffix of ['-wal', '-shm']) {
        const srcSidecar = `${databasePath}${suffix}`;
        if (fs.existsSync(srcSidecar)) {
          try { fs.copyFileSync(srcSidecar, `${dst}${suffix}`); } catch {}
        }
      }
      db = new DatabaseSync(dst);
      const stmt = db.prepare(sql);
      return stmt.all();
    } catch {
      return null;
    } finally {
      if (db) {
        try { db.close(); } catch {}
      }
      if (tmpDir) {
        try { fs.rmSync(tmpDir, { recursive: true, force: true }); } catch {}
      }
    }
  }
}

module.exports = { SQLiteReader, DEFAULT_MAX_TEMP_COPY_BYTES };
