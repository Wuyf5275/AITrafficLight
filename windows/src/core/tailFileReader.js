'use strict';

const fs = require('node:fs');

class TailFileReader {
  constructor(maxCachedFiles = 200) {
    this.cache = new Map();
    this.maxCachedFiles = maxCachedFiles;
  }

  _setCache(key, value) {
    if (this.cache.size >= this.maxCachedFiles) {
      this.cache.clear();
    }
    this.cache.set(key, value);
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
    const cached = this.cache.get(key);
    if (cached) return { lines: cached, mtime };

    const offset = size > maxBytes ? size - maxBytes : 0;
    const length = size - offset;
    if (length <= 0) {
      this._setCache(key, []);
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
    this._setCache(key, lines);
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
    const cached = this.cache.get(key);
    if (cached) return cached;

    const length = Math.min(size, cap);
    if (length <= 0) {
      this._setCache(key, []);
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
      }
    }

    const text = slice.toString('utf8');
    const lines = text.split(/\r?\n/).filter((l) => l.length > 0);
    this._setCache(key, lines);
    return lines;
  }
}

module.exports = { TailFileReader };
