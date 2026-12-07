'use strict';

const os = require('node:os');
const path = require('node:path');
const { AntigravityMonitor } = require('../core/antigravityMonitor');
const { CodexMonitor } = require('../core/codexMonitor');
const { ClaudeMonitor } = require('../core/claudeMonitor');
const { WorkBuddyMonitor } = require('../core/workBuddyMonitor');
const { CursorMonitor } = require('../core/cursorMonitor');
const { QwenWorkMonitor } = require('../core/qwenWorkMonitor');
const { OpenCodeMonitor } = require('../core/openCodeMonitor');
const { ClineMonitor } = require('../core/clineMonitor');
const { LocalUsageMonitor, formatTokens } = require('../core/localUsageMonitor');
const { ClaudeHookManager } = require('../core/claudeHookManager');
const { StateStore } = require('../core/stateStore');

const supportDir = process.platform === 'win32'
  ? path.join(process.env.APPDATA || path.join(os.homedir(), 'AppData', 'Roaming'), 'AINotchIsland')
  : path.join(os.homedir(), 'Library', 'Application Support', 'AITrafficLight');

const hookManager = new ClaudeHookManager({ supportDirectory: supportDir });
const agy = new AntigravityMonitor();
const codex = new CodexMonitor();
const claude = new ClaudeMonitor({ hookEventsPath: hookManager.hookEventsPath });
const workBuddy = new WorkBuddyMonitor();
const cursor = new CursorMonitor();
const qwenWork = new QwenWorkMonitor();
const openCode = new OpenCodeMonitor();
const cline = new ClineMonitor();
const store = new StateStore(path.join(supportDir, 'state.json'));

const now = new Date();
const agyObs = agy.poll(now);
const codexObs = codex.poll(now);
const claudeObs = claude.poll(now);
const wbObs = workBuddy.poll(now);
const cursorObs = cursor.poll(now);
const qwObs = qwenWork.poll(now);
const ocObs = openCode.poll(now);
const clineObs = cline.poll(now);
const reconciled = store.reconcile([...agyObs, ...codexObs, ...claudeObs, ...wbObs, ...cursorObs, ...qwObs, ...ocObs, ...clineObs]);

console.log('=== Observed Raw Counts (Windows/Node Core) ===');
console.log(`Antigravity: ${agyObs.length}, Codex: ${codexObs.length}, Claude: ${claudeObs.length}, WorkBuddy: ${wbObs.length}, Cursor: ${cursorObs.length}, QwenWork: ${qwObs.length}, OpenCode: ${ocObs.length}, Cline: ${clineObs.length}`);
console.log(`=== Reconciled Island Tasks (${reconciled.length}) ===`);
for (const t of reconciled) {
  console.log(`[${t.state.toUpperCase()}] [${t.app}] ${t.title} | ${t.subtitle} | id=${t.conversationId}`);
}
const usage = new LocalUsageMonitor().poll({ now });
console.log('=== Local Usage Today (Windows/Node Core) ===');
console.log(`Total: ${formatTokens(usage.todayTotalTokens)} (in=${formatTokens(usage.todayInputTokens)}, out=${formatTokens(usage.todayOutputTokens)}, cache=${formatTokens(usage.todayCacheTokens)}, estCost=$${usage.todayEstimatedCostUSD.toFixed(2)})`);
for (const s of usage.byApp) {
  console.log(`  - ${s.app}: ${formatTokens(s.todayTokens)} (${s.sessionCount} sessions)`);
}
