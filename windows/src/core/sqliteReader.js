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

class SQLiteReader {
  queryOptional(databasePath, sql) {
    if (!DatabaseSync || !databasePath || !fs.existsSync(databasePath)) {
      return null;
    }

    // 1. Direct read-only open (preserves WAL visibility cleanly without modifying files)
    const directURI = `${pathToFileURL(databasePath).href}?mode=ro`;
    const direct = this._tryQuery(directURI, sql);
    if (direct !== null) return direct;

    // 2. Fallback: immutable URI (handles WAL databases whose writer closed & removed -shm)
    const walPath = `${databasePath}-wal`;
    const hasNonEmptyWal = (() => {
      try {
        return fs.existsSync(walPath) && fs.statSync(walPath).size > 0;
      } catch {
        return false;
      }
    })();

    if (!hasNonEmptyWal) {
      const immutableURI = `${pathToFileURL(databasePath).href}?immutable=1`;
      const imm = this._tryQuery(immutableURI, sql);
      if (imm !== null) return imm;
    }

    // 3. Fallback: copy db + -wal + -shm to temp dir (avoids Windows file locks while keeping latest WAL frames)
    return this._queryViaTempSnapshot(databasePath, sql);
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

  _queryViaTempSnapshot(databasePath, sql) {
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

module.exports = { SQLiteReader };
