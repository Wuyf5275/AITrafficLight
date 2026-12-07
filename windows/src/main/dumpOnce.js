'use strict';

const os = require('node:os');
const path = require('node:path');
const { AntigravityMonitor } = require('../core/antigravityMonitor');
const { CodexMonitor } = require('../core/codexMonitor');
const { ClaudeMonitor } = require('../core/claudeMonitor');
const { ClaudeHookManager } = require('../core/claudeHookManager');
const { StateStore } = require('../core/stateStore');

const supportDir = process.platform === 'win32'
  ? path.join(process.env.APPDATA || path.join(os.homedir(), 'AppData', 'Roaming'), 'AINotchIsland')
  : path.join(os.homedir(), 'Library', 'Application Support', 'AITrafficLight');

const hookManager = new ClaudeHookManager({ supportDirectory: supportDir });
const agy = new AntigravityMonitor();
const codex = new CodexMonitor();
const claude = new ClaudeMonitor({ hookEventsPath: hookManager.hookEventsPath });
const store = new StateStore(path.join(supportDir, 'state.json'));

const now = new Date();
const agyObs = agy.poll(now);
const codexObs = codex.poll(now);
const claudeObs = claude.poll(now);
const reconciled = store.reconcile([...agyObs, ...codexObs, ...claudeObs]);

console.log('=== Observed Raw Counts (Windows/Node Core) ===');
console.log(`Antigravity: ${agyObs.length}, Codex: ${codexObs.length}, Claude: ${claudeObs.length}`);
console.log(`=== Reconciled Island Tasks (${reconciled.length}) ===`);
for (const t of reconciled) {
  console.log(`[${t.state.toUpperCase()}] [${t.app}] ${t.title} | ${t.subtitle} | id=${t.conversationId}`);
}
