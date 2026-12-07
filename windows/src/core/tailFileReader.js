'use strict';

const fs = require('node:fs');

class TailFileReader {
  constructor(maxCachedFiles = 128, maxCachedBytes = 24 * 1024 * 1024) {
    this.cache = new Map();
    this.maxCachedFiles = Math.max(1, maxCachedFiles);
    this.maxCachedBytes = Math.max(1024, maxCachedBytes);
    this.totalCachedBytes = 0;
    this.accessCounter = 0;
  }

  get currentCachedBytes() {
    return this.totalCachedBytes;
  }

  _getCache(key) {
    const entry = this.cache.get(key);
    if (!entry) return null;
    this.accessCounter += 1;
    entry.lastAccessTick = this.accessCounter;
    return entry.lines;
  }

  _setCache(key, lines, estimatedBytes) {
    const entryBytes = Math.max(0, Number(estimatedBytes) || 0);
    if (entryBytes > Math.floor(this.maxCachedBytes / 2)) {
      return;
    }

    const existing = this.cache.get(key);
    if (existing) {
      this.totalCachedBytes = Math.max(0, this.totalCachedBytes - existing.estimatedBytes);
      this.cache.delete(key);
    }

    while (
      (this.totalCachedBytes + entryBytes > this.maxCachedBytes || this.cache.size >= this.maxCachedFiles)
      && this.cache.size > 0
    ) {
      let victimKey = null;
      let victimTick = Infinity;
      let victimBytes = 0;
      for (const [k, v] of this.cache.entries()) {
        if (v.lastAccessTick < victimTick) {
          victimTick = v.lastAccessTick;
          victimKey = k;
          victimBytes = v.estimatedBytes;
        }
      }
      if (victimKey === null) break;
      this.totalCachedBytes = Math.max(0, this.totalCachedBytes - victimBytes);
      this.cache.delete(victimKey);
    }

    this.accessCounter += 1;
    this.cache.set(key, {
      lines,
      estimatedBytes: entryBytes,
      lastAccessTick: this.accessCounter,
    });
    this.totalCachedBytes += entryBytes;
  }

  readTailLines(filePath, maxBytes = 65536) {
    let stat;
    try {
      stat = fs.statSync(filePath);
    } catch {
      return { lines: [], mtime: null };
    }
    const mtime = stat.mtimeMs / 1000;
    const size = stat.size;
    return this._readTailWithStat(filePath, mtime, size, maxBytes);
  }

  readTailLinesUntilMatch(filePath, {
    initialBytes = 65536,
    maxBytes = 16777216,
    matchAnyOf = [],
  } = {}) {
    let stat;
    try {
      stat = fs.statSync(filePath);
    } catch {
      return { lines: [], mtime: null };
    }
    const mtime = stat.mtimeMs / 1000;
    const size = stat.size;

    let windowSize = initialBytes;
    while (true) {
      const capped = Math.min(windowSize, maxBytes);
      const result = this._readTailWithStat(filePath, mtime, size, capped);
      if (size <= capped || capped >= maxBytes || matchAnyOf.length === 0) {
        return result;
      }
      const matched = result.lines.some((line) => matchAnyOf.some((m) => line.includes(m)));
      if (matched) return result;
      windowSize = capped * 4;
    }
  }

  _readTailWithStat(filePath, mtime, size, maxBytes) {
    const effectiveMax = Math.min(maxBytes, Math.max(size, 1));
    const key = `T|${filePath}|${mtime}|${size}|${effectiveMax}`;
    const cached = this._getCache(key);
    if (cached) return { lines: cached, mtime };

    const offset = size > maxBytes ? size - maxBytes : 0;
    const length = size - offset;
    if (length <= 0) {
      this._setCache(key, [], 0);
      return { lines: [], mtime };
    }

    let buf;
    let fd = null;
    try {
      fd = fs.openSync(filePath, 'r');
      buf = Buffer.allocUnsafe(length);
      const bytesRead = fs.readSync(fd, buf, 0, length, offset);
      buf = buf.subarray(0, bytesRead);
    } catch {
      return { lines: [], mtime };
    } finally {
      if (fd !== null) {
        try { fs.closeSync(fd); } catch {}
      }
    }

    // Drop potentially truncated partial first line BEFORE UTF-8 decoding
    // so mid-multibyte Chinese characters never corrupt the rest of the chunk.
    let slice = buf;
    if (offset > 0) {
      const firstNL = buf.indexOf(0x0a);
      if (firstNL === -1) {
        slice = Buffer.alloc(0);
      } else {
        slice = buf.subarray(firstNL + 1);
      }
    }

    const text = slice.toString('utf8');
    const lines = text.split(/\r?\n/).filter((l) => l.length > 0);
    this._setCache(key, lines, slice.length);
    return { lines, mtime };
  }

  readHeadLines(filePath, maxBytes = 16384) {
    let stat;
    try {
      stat = fs.statSync(filePath);
    } catch {
      return [];
    }
    const mtime = stat.mtimeMs / 1000;
    const size = stat.size;
    const cap = Math.max(1, maxBytes);
    const key = `H|${filePath}|${mtime}|${size}|${Math.min(cap, Math.max(size, 1))}`;
    const cached = this._getCache(key);
    if (cached) return cached;

    const length = Math.min(size, cap);
    if (length <= 0) {
      this._setCache(key, [], 0);
      return [];
    }

    let buf;
    let fd = null;
    try {
      fd = fs.openSync(filePath, 'r');
      buf = Buffer.allocUnsafe(length);
      const bytesRead = fs.readSync(fd, buf, 0, length, 0);
      buf = buf.subarray(0, bytesRead);
    } catch {
      return [];
    } finally {
      if (fd !== null) {
        try { fs.closeSync(fd); } catch {}
      }
    }

    let slice = buf;
    if (size > cap) {
      const lastNL = buf.lastIndexOf(0x0a);
      if (lastNL !== -1) {
        slice = buf.subarray(0, lastNL);
      } else {
        slice = Buffer.alloc(0);
      }
    }

    const text = slice.toString('utf8');
    const lines = text.split(/\r?\n/).filter((l) => l.length > 0);
    this._setCache(key, lines, slice.length);
    return lines;
  }
}

module.exports = { TailFileReader };
