'use strict';

const fs = require('node:fs');
const path = require('node:path');

const DEFAULT_PREFS = Object.freeze({
  theme: 'minimalCat',
  dockMode: 'topIsland', // 'topIsland' | 'floating'
  hoverToExpand: true,
  autoReadGreen: true,
  disabledApps: [], // empty = all supported platforms enabled (全量)
  floatingTopCenter: null, // { x, y }
});

class PreferencesStore {
  constructor(filePath) {
    this.filePath = filePath;
    this.data = this._load();
  }

  _load() {
    try {
      if (fs.existsSync(this.filePath)) {
        const parsed = JSON.parse(fs.readFileSync(this.filePath, 'utf8'));
        if (parsed && typeof parsed === 'object') {
          return { ...DEFAULT_PREFS, ...parsed };
        }
      }
    } catch {}
    return { ...DEFAULT_PREFS };
  }

  getAll() {
    return { ...this.data };
  }

  update(patch) {
    this.data = { ...this.data, ...patch };
    try {
      fs.mkdirSync(path.dirname(this.filePath), { recursive: true });
      const tmp = `${this.filePath}.tmp.${process.pid}`;
      fs.writeFileSync(tmp, JSON.stringify(this.data, null, 2), 'utf8');
      fs.renameSync(tmp, this.filePath);
    } catch {}
    return this.getAll();
  }
}

module.exports = { PreferencesStore, DEFAULT_PREFS };
