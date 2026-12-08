'use strict';

const fs = require('node:fs');
const path = require('node:path');

const DEFAULT_PREFS = Object.freeze({
  theme: 'minimalCat',
  dockMode: 'topEdge', // 'topEdge' | 'leftEdge' | 'rightEdge' | 'floating' (legacy 'topIsland' normalized)
  topAnchorRatio: 0.5, // 0 = top-left, 0.5 = top-center, 1 = top-right
  sideAnchorRatio: 0.32, // vertical anchor along left/right screen edge
  dockDisplayId: null, // remembered display id for multi-monitor setups
  hoverToExpand: false, // Windows default: click to open, press & drag to dock (avoids fighting 4-edge drag)
  autoReadGreen: true,
  hideOnFullscreen: true, // auto-hide compact island during fullscreen video/games/presentations
  soundAlerts: false, // subtle local chime on new red/green task
  globalShortcutEnabled: true, // Alt+Shift+I quick toggle
  disabledApps: [], // empty = all supported platforms enabled (全量)
  dailyTokenBudget: 0, // 0 = display usage only (no budget alert)
  remotePush: {
    enabled: false,
    channel: 'bark',
    endpointURL: '',
    secret: '',
    channelConfigs: {},
    notifyRed: true,
    notifyGreen: true,
    onlyWhenIdle: false,
    idleThresholdSeconds: 60,
    pendingDelaySeconds: 0,
    minDurationForGreenSeconds: 0,
  },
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
