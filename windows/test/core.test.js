'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { DatabaseSync } = require('node:sqlite');

const { TailFileReader } = require('../src/core/tailFileReader');
const { SQLiteReader } = require('../src/core/sqliteReader');
const { StateStore } = require('../src/core/stateStore');
const { AntigravityMonitor } = require('../src/core/antigravityMonitor');
const { CodexMonitor } = require('../src/core/codexMonitor');
const { ClaudeMonitor } = require('../src/core/claudeMonitor');
const { WorkBuddyMonitor } = require('../src/core/workBuddyMonitor');
const { CursorMonitor } = require('../src/core/cursorMonitor');
const { QwenWorkMonitor } = require('../src/core/qwenWorkMonitor');
const { OpenCodeMonitor } = require('../src/core/openCodeMonitor');
const { ClineMonitor } = require('../src/core/clineMonitor');
const { LocalUsageMonitor, formatTokens } = require('../src/core/localUsageMonitor');
const {
  normalizeBarkURL,
  dingTalkSign,
  feishuSign,
  prepareRequest,
  prepareLiveActivityRequest,
  buildLiveIslandSnapshot,
  getActiveTargets,
  getActiveAlertTargets,
  getActiveLiveActivityTargets,
  sanitizePushConfig,
  RemotePushNotifier,
} = require('../src/core/remotePushNotifier');
const { shouldTreatAsFullscreen } = require('../src/core/win32Helper');
const { ClaudeHookManager } = require('../src/core/claudeHookManager');
const {
  COMPACT_H_WIN,
  COMPACT_SIDE_WIN,
  EXPANDED_WIN,
  normalizeDockMode,
  computeDockBounds,
  resolveSnapFromPoint,
  getActiveDockPresetId,
  presetToDockPatch,
} = require('../src/core/dockLayout');
const { deepLinkURL } = require('../src/core/appJumper');
const { classifyFrontmost, isClaudeDesktopSessionId, tasksMatchingWindowTitle } = require('../src/core/autoReadWatcher');

function makeTempDir() {
  return fs.mkdtempSync(path.join(os.tmpdir(), 'ainotch-win-test-'));
}

test('TailFileReader preserves multi-byte Chinese UTF-8 across awkward byte boundaries', () => {
  const dir = makeTempDir();
  try {
    const filePath = path.join(dir, 'cn.jsonl');
    const chunk = '中文对话标题测试'.repeat(40);
    let content = '';
    for (let i = 0; i < 25; i += 1) {
      content += JSON.stringify({ idx: i, text: chunk }) + '\n';
    }
    fs.writeFileSync(filePath, content, 'utf8');

    const reader = new TailFileReader();
    const { lines: tail } = reader.readTailLines(filePath, 1001);
    assert.ok(tail.length > 0);
    assert.ok(tail[tail.length - 1].includes('中文对话标题测试'));

    const head = reader.readHeadLines(filePath, 1001);
    assert.ok(head.length > 0);
    assert.ok(head[0].includes('中文对话标题测试'));
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test('SQLiteReader reads WAL DB even after -wal/-shm removed', () => {
  const dir = makeTempDir();
  try {
    const dbPath = path.join(dir, 'wal.db');
    const db = new DatabaseSync(dbPath);
    db.exec(`
      PRAGMA journal_mode = WAL;
      CREATE TABLE t (id TEXT);
      INSERT INTO t VALUES ('ok');
      PRAGMA wal_checkpoint(TRUNCATE);
    `);
    db.close();

    for (const suffix of ['-wal', '-shm']) {
      if (fs.existsSync(dbPath + suffix)) fs.unlinkSync(dbPath + suffix);
    }

    const rows = new SQLiteReader().queryOptional(dbPath, 'SELECT id FROM t');
    assert.equal(rows.length, 1);
    assert.equal(rows[0].id, 'ok');
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test('StateStore baseline, markRead, dedup and corrupt backup', () => {
  const dir = makeTempDir();
  try {
    const storePath = path.join(dir, 'state.json');
    const t0 = new Date(1700000000 * 1000);
    const store = new StateStore(storePath, t0);

    // Pre-baseline completed should not flood green
    assert.equal(
      store.reconcile([
        { app: 'codex', conversationId: 'old', title: 'Old', subtitle: '', rawStatus: { kind: 'completed', stamp: t0.getTime() / 1000 - 60 }, updatedAt: t0 },
      ]).length,
      0
    );

    // Running -> completed -> green -> markRead -> cleared
    const t1 = new Date(t0.getTime() + 15000);
    const green = store.reconcile([
      { app: 'antigravity', conversationId: 'c1', title: 'Task 1', subtitle: '', rawStatus: { kind: 'completed', stamp: t1.getTime() / 1000 }, updatedAt: t1 },
    ]);
    assert.equal(green.length, 1);
    assert.equal(green[0].state, 'green');

    store.markRead(green[0], new Date(t1.getTime() + 5000));
    assert.equal(
      store.reconcile([
        { app: 'antigravity', conversationId: 'c1', title: 'Task 1', subtitle: '', rawStatus: { kind: 'completed', stamp: t1.getTime() / 1000 }, updatedAt: t1 },
      ]).length,
      0
    );

    // Dedup keeps red over yellow
    const dedup = store.reconcile([
      { app: 'codex', conversationId: 'dup', title: 'Dup', subtitle: '', rawStatus: { kind: 'running' }, updatedAt: t1 },
      { app: 'codex', conversationId: 'dup', title: 'Dup', subtitle: 'Need input', rawStatus: { kind: 'needsInput', reason: 'Need input', stamp: t1.getTime() / 1000 + 2 }, updatedAt: t1 },
    ]);
    assert.equal(dedup.length, 1);
    assert.equal(dedup[0].state, 'red');
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test('AntigravityMonitor filters run_workflow subagents and limits IDLE transcript grace window', () => {
  const dir = makeTempDir();
  try {
    const dbPath = path.join(dir, 'conversation_summaries.db');
    const db = new DatabaseSync(dbPath);
    db.exec(`
      CREATE TABLE conversation_summaries (
        conversation_id TEXT PRIMARY KEY,
        title TEXT NOT NULL DEFAULT '',
        preview TEXT NOT NULL DEFAULT '',
        step_count INTEGER NOT NULL DEFAULT 0,
        last_modified_time DATETIME NOT NULL,
        status TEXT NOT NULL DEFAULT '',
        agent_name TEXT NOT NULL DEFAULT '',
        parent_conversation_id TEXT NOT NULL DEFAULT '',
        nesting_depth INTEGER NOT NULL DEFAULT 0,
        not_fully_idle NUMERIC NOT NULL DEFAULT 0,
        killed NUMERIC NOT NULL DEFAULT 0,
        last_user_input_time DATETIME NOT NULL DEFAULT ''
      );
      INSERT INTO conversation_summaries VALUES
        ('main-1', 'libtv 插件', '', 10, '2026-12-06 11:24:29+00:00', 'CASCADE_RUN_STATUS_IDLE', '', '', 0, 1, 0, ''),
        ('wf-sub', '', 'workflow worker', 5, '2026-12-06 11:25:28+00:00', 'CASCADE_RUN_STATUS_RUNNING', 'self', '', 0, 1, 0, ''),
        ('child-1', '', 'browser worker', 3, '2026-12-06 11:25:30+00:00', 'CASCADE_RUN_STATUS_RUNNING', 'browser', 'main-1', 1, 1, 0, '');
    `);
    db.close();

    const mon = new AntigravityMonitor({ baseDirectory: dir });
    const now = new Date('2026-12-06T11:26:00Z');
    const observed = mon.poll(now);
    assert.equal(observed.length, 1);
    assert.equal(observed[0].conversationId, 'main-1');
    assert.equal(observed[0].rawStatus.kind, 'running');

    // Aborted tool_call > 20s old does NOT lock IDLE conversation yellow
    const pendingTool = [JSON.stringify({ step_index: 1, type: 'PLANNER_RESPONSE', status: 'DONE', tool_calls: [{ name: 'run_command' }] })];
    const oldMtime = now.getTime() / 1000 - 60;
    assert.equal(AntigravityMonitor.detectActiveOrWaitingInTranscript(pendingTool, oldMtime, now, 20).kind, 'none');
    assert.equal(AntigravityMonitor.detectActiveOrWaitingInTranscript(pendingTool, oldMtime, now, 1800).kind, 'running');
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test('CodexMonitor parses running, async needsInput, settle window and complete', () => {
  const now = new Date('2026-12-06T06:00:20Z');
  const mtime = now.getTime() / 1000 - 2;
  const asyncLines = [
    JSON.stringify({ timestamp: '2026-12-06T06:00:00Z', type: 'event_msg', payload: { type: 'task_started' } }),
    JSON.stringify({ timestamp: '2026-12-06T06:00:02Z', type: 'response_item', payload: { type: 'function_call', name: 'request_user_input_async', call_id: 'c1' } }),
    JSON.stringify({ timestamp: '2026-12-06T06:00:02Z', type: 'response_item', payload: { type: 'function_call_output', call_id: 'c1', output: '{"accepted":true}' } }),
  ];
  assert.equal(CodexMonitor.parseRolloutTail(asyncLines, mtime, now, mtime).status.kind, 'needsInput');

  const replied = [...asyncLines, JSON.stringify({ timestamp: '2026-12-06T06:00:12Z', type: 'response_item', payload: { type: 'message', role: 'user' } })];
  assert.equal(CodexMonitor.parseRolloutTail(replied, mtime, now, mtime).status.kind, 'running');

  const done = [...replied, JSON.stringify({ timestamp: '2026-12-06T06:00:14Z', type: 'event_msg', payload: { type: 'task_complete' } })];
  assert.equal(CodexMonitor.parseRolloutTail(done, now.getTime() / 1000 - 5, now, mtime).status.kind, 'completed');
});

test('ClaudeMonitor expires stale running hook and ClaudeHookManager protects invalid settings.json on Windows', () => {
  const now = new Date(2000000000 * 1000);
  const stale = { ts: now.getTime() / 1000 - 900, event: 'PreToolUse', sessionId: 's1', cwd: 'C:\\proj', toolName: 'Bash' };
  assert.equal(ClaudeMonitor.statusFromHookEvent(stale, now).status.kind, 'idle');

  const fresh = { ts: now.getTime() / 1000 - 30, event: 'PreToolUse', sessionId: 's1', cwd: 'C:\\proj', toolName: 'Bash' };
  assert.equal(ClaudeMonitor.statusFromHookEvent(fresh, now).status.kind, 'running');

  const dir = makeTempDir();
  try {
    const brokenPath = path.join(dir, 'broken.json');
    fs.writeFileSync(brokenPath, '{ "env": broken', 'utf8');
    const mgrBroken = new ClaudeHookManager({ settingsPath: brokenPath, supportDirectory: path.join(dir, 'sup'), platform: 'win32' });
    assert.throws(() => mgrBroken.install());
    assert.equal(fs.readFileSync(brokenPath, 'utf8'), '{ "env": broken');

    const validPath = path.join(dir, 'settings.json');
    fs.writeFileSync(validPath, JSON.stringify({ env: { KEEP: '1' } }), 'utf8');
    const mgr = new ClaudeHookManager({ settingsPath: validPath, supportDirectory: path.join(dir, 'sup2'), platform: 'win32' });
    assert.equal(mgr.isInstalled(), false);
    mgr.install();
    assert.equal(mgr.isInstalled(), true);
    assert.ok(fs.existsSync(mgr.reporterScriptPath));
    assert.ok(mgr.reporterScriptPath.endsWith('.ps1'));
    const afterInstall = JSON.parse(fs.readFileSync(validPath, 'utf8'));
    assert.equal(afterInstall.env.KEEP, '1');

    mgr.uninstall();
    assert.equal(mgr.isInstalled(), false);
    const afterUninstall = JSON.parse(fs.readFileSync(validPath, 'utf8'));
    assert.equal(afterUninstall.env.KEEP, '1');
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test('AppJumper and AutoReadWatcher routing on Windows', () => {
  assert.equal(deepLinkURL({ app: 'codex', conversationId: 't-123', state: 'green' }), 'codex://threads/t-123');
  assert.equal(deepLinkURL({ app: 'workbuddy', conversationId: 'wb-9', state: 'green' }), 'workbuddy://chat/wb-9');
  assert.equal(
    deepLinkURL({ app: 'claude', conversationId: 'local_abc-1', state: 'red' }),
    'claude://code/needs-input?session=local_abc-1&source=desktop_action'
  );
  assert.equal(classifyFrontmost('WindowsTerminal', 'claude — AINotchIsland').target, 'claudeTerminal');
  assert.equal(classifyFrontmost('Claude', 'Claude').target, 'claudeDesktop');
  assert.equal(classifyFrontmost('Antigravity', 'Antigravity').target, 'antigravity');
  assert.equal(classifyFrontmost('WorkBuddy', 'WorkBuddy').target, 'workBuddy');
  assert.equal(classifyFrontmost('Cursor', 'Cursor').target, 'cursor');
  assert.equal(classifyFrontmost('QwenWorkCN', '千问办公').target, 'qwenWork');
  assert.equal(classifyFrontmost('Code', 'Visual Studio Code').target, 'vscode');
  assert.equal(isClaudeDesktopSessionId('local_123'), true);
  assert.equal(isClaudeDesktopSessionId('5db9a090-a7fb-46b9-9afe-500f2ac5e42b'), false);
  assert.equal(
    tasksMatchingWindowTitle([{ title: 'Fix Auth Flow', projectName: 'AINotchIsland' }], 'PowerShell - AINotchIsland').length,
    1
  );
});

test('CursorMonitor detects blocking approval, running generation, completed unread, and skips subagents', () => {
  const dir = makeTempDir();
  try {
    const dbPath = path.join(dir, 'state.vscdb');
    const db = new DatabaseSync(dbPath);
    const nowMs = Date.UTC(2026, 11, 7, 12, 0, 0);
    db.exec(`
      CREATE TABLE composerHeaders (
        composerId TEXT PRIMARY KEY,
        workspaceId TEXT,
        createdAt INTEGER,
        lastUpdatedAt INTEGER,
        isArchived INTEGER,
        isSubagent INTEGER,
        value TEXT
      );
      CREATE TABLE cursorDiskKV (key TEXT PRIMARY KEY, value TEXT);
    `);
    const insH = db.prepare('INSERT INTO composerHeaders VALUES (?, ?, ?, ?, ?, ?, ?)');
    const insKV = db.prepare('INSERT INTO cursorDiskKV VALUES (?, ?)');

    insH.run('c-red', 'ws1', nowMs - 60000, nowMs - 10000, 0, 0, JSON.stringify({ name: 'Refactor DB', hasBlockingPendingActions: true }));
    insH.run('c-run', 'ws1', nowMs - 60000, nowMs - 5000, 0, 0, JSON.stringify({ name: 'Build UI' }));
    insKV.run('composerData:c-run', JSON.stringify({ status: 'running', generatingBubbleIds: ['b1'] }));
    insH.run('c-done', 'ws1', nowMs - 60000, nowMs - 20000, 0, 0, JSON.stringify({ name: 'Fix tests', hasUnreadMessages: true }));
    // Real Cursor DBs often store NULL lastUpdatedAt while createdAt is populated
    insH.run('c-null-upd', 'ws1', nowMs - 15000, null, 0, 0, JSON.stringify({ name: 'Null lastUpdatedAt row', hasUnreadMessages: true }));
    insH.run('c-sub', 'ws1', nowMs - 60000, nowMs - 5000, 0, 1, JSON.stringify({ name: 'Subagent', hasBlockingPendingActions: true }));
    db.close();

    const monitor = new CursorMonitor({ stateDatabasePath: dbPath });
    const observed = monitor.poll(new Date(nowMs));
    assert.equal(observed.length, 4);
    assert.equal(observed.find((o) => o.conversationId === 'c-red').rawStatus.kind, 'needsInput');
    assert.equal(observed.find((o) => o.conversationId === 'c-run').rawStatus.kind, 'running');
    assert.equal(observed.find((o) => o.conversationId === 'c-done').rawStatus.kind, 'completed');
    assert.equal(observed.find((o) => o.conversationId === 'c-null-upd').rawStatus.kind, 'completed');

    // End-to-end StateStore reconciliation verifies rawStatus.kind contract
    const store = new StateStore(path.join(dir, 'state.json'), new Date(nowMs - 30000));
    const tasks = store.reconcile(observed);
    assert.equal(tasks.find((t) => t.conversationId === 'c-red').state, 'red');
    assert.equal(tasks.find((t) => t.conversationId === 'c-run').state, 'yellow');
    assert.equal(tasks.find((t) => t.conversationId === 'c-done').state, 'green');
    assert.equal(tasks.find((t) => t.conversationId === 'c-null-upd').state, 'green');
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test('QwenWorkMonitor reads chats/sub_chats/messages and deduplicates multi-sub_chat sessions by newest activity', () => {
  const dir = makeTempDir();
  try {
    const dbPath = path.join(dir, 'agents.db');
    const db = new DatabaseSync(dbPath);
    const nowSec = Math.floor(Date.UTC(2026, 11, 7, 12, 0, 0) / 1000);
    db.exec(`
      CREATE TABLE chats (id TEXT PRIMARY KEY, name TEXT, created_at INTEGER, updated_at INTEGER, archived_at INTEGER, deleted_at INTEGER, worktree_path TEXT);
      CREATE TABLE sub_chats (id TEXT PRIMARY KEY, chat_id TEXT, name TEXT, stream_id TEXT, messages TEXT, created_at INTEGER, updated_at INTEGER);
      CREATE TABLE messages (id TEXT PRIMARY KEY, sub_chat_id TEXT, sequence INTEGER, role TEXT, parts TEXT, metadata TEXT, updated_at INTEGER);
      CREATE TABLE task_run_logs (id TEXT PRIMARY KEY, chat_id TEXT, sub_chat_id TEXT, run_at INTEGER, status TEXT);
    `);
    db.prepare('INSERT INTO chats VALUES (?, ?, ?, ?, NULL, NULL, ?)').run('chat-1', '季度总结PPT', nowSec - 60, nowSec - 10, '/tmp/office');
    db.prepare('INSERT INTO sub_chats VALUES (?, ?, ?, ?, ?, ?, ?)').run('sc-1', 'chat-1', 'sub', '', '[]', nowSec - 60, nowSec - 10);
    db.prepare('INSERT INTO messages VALUES (?, ?, ?, ?, ?, ?, ?)').run(
      'm-1', 'sc-1', 1, 'assistant',
      JSON.stringify([{ type: 'tool-AskUserQuestion', toolName: 'AskUserQuestion', state: 'call' }]),
      '{}', nowSec - 10
    );

    // Multi-sub_chat under chat-2: older completed sub_chat MUST NOT override newer running sub_chat
    db.prepare('INSERT INTO chats VALUES (?, ?, ?, ?, NULL, NULL, ?)').run('chat-2', '周报整理', nowSec - 120, nowSec - 8, null);
    db.prepare('INSERT INTO sub_chats VALUES (?, ?, ?, ?, ?, ?, ?)').run('sc-2-old', 'chat-2', 'old', '', '[]', nowSec - 120, nowSec - 40);
    db.prepare('INSERT INTO messages VALUES (?, ?, ?, ?, ?, ?, ?)').run(
      'm-2-old', 'sc-2-old', 1, 'assistant',
      JSON.stringify([{ type: 'text', text: '旧回合已完成' }]),
      JSON.stringify({ resultSubtype: 'success' }), nowSec - 40
    );
    db.prepare('INSERT INTO sub_chats VALUES (?, ?, ?, ?, ?, ?, ?)').run('sc-2-new', 'chat-2', 'new', 'stream-xyz', '[]', nowSec - 15, nowSec - 8);

    db.prepare('INSERT INTO chats VALUES (?, ?, ?, ?, NULL, NULL, ?)').run('chat-3', '合同审阅', nowSec - 120, nowSec - 30, null);
    db.prepare('INSERT INTO sub_chats VALUES (?, ?, ?, ?, ?, ?, ?)').run('sc-3', 'chat-3', 'sub', '', '[]', nowSec - 120, nowSec - 30);
    db.prepare('INSERT INTO messages VALUES (?, ?, ?, ?, ?, ?, ?)').run(
      'm-3', 'sc-3', 1, 'assistant',
      JSON.stringify([{ type: 'text', text: '已审阅完成' }]),
      JSON.stringify({ resultSubtype: 'success' }), nowSec - 30
    );
    db.close();

    const monitor = new QwenWorkMonitor({ databasePath: dbPath });
    const observed = monitor.poll(new Date(nowSec * 1000));
    assert.equal(observed.length, 3);
    assert.equal(observed.find((o) => o.conversationId === 'chat-1').rawStatus.kind, 'needsInput');
    assert.equal(observed.find((o) => o.conversationId === 'chat-2').rawStatus.kind, 'running');
    assert.equal(observed.find((o) => o.conversationId === 'chat-3').rawStatus.kind, 'completed');

    const store = new StateStore(path.join(dir, 'state.json'), new Date((nowSec - 60) * 1000));
    const tasks = store.reconcile(observed);
    assert.equal(tasks.find((t) => t.conversationId === 'chat-1').state, 'red');
    assert.equal(tasks.find((t) => t.conversationId === 'chat-2').state, 'yellow');
    assert.equal(tasks.find((t) => t.conversationId === 'chat-3').state, 'green');
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test('OpenCodeMonitor reads opencode.db sessions, keeps tool-calls running, and supports ISO timestamps', () => {
  const dir = makeTempDir();
  try {
    const dbPath = path.join(dir, 'opencode.db');
    const db = new DatabaseSync(dbPath);
    const nowMs = Date.UTC(2026, 11, 7, 12, 0, 0);
    db.exec(`
      CREATE TABLE session (id TEXT PRIMARY KEY, title TEXT, directory TEXT, time_created TEXT, time_updated TEXT, parent_id TEXT);
      CREATE TABLE message (id TEXT PRIMARY KEY, session_id TEXT, data TEXT, time_created TEXT, time_updated TEXT);
      CREATE TABLE part (id TEXT PRIMARY KEY, message_id TEXT, data TEXT, time_created TEXT);
    `);
    db.prepare('INSERT INTO session VALUES (?, ?, ?, ?, ?, ?)').run('ses_wait', 'Ask user', '/tmp/proj', String(nowMs - 20000), String(nowMs - 5000), null);
    db.prepare('INSERT INTO message VALUES (?, ?, ?, ?, ?)').run('msg_1', 'ses_wait', JSON.stringify({ role: 'assistant' }), String(nowMs - 5000), String(nowMs - 5000));
    db.prepare('INSERT INTO part VALUES (?, ?, ?, ?)').run('part_1', 'msg_1', JSON.stringify({ type: 'tool', tool: 'question', state: { status: 'running' } }), String(nowMs - 5000));

    db.prepare('INSERT INTO session VALUES (?, ?, ?, ?, ?, ?)').run('ses_done', 'Refactor API', '/tmp/proj', String(nowMs - 40000), String(nowMs - 15000), '');
    db.prepare('INSERT INTO message VALUES (?, ?, ?, ?, ?)').run('msg_2', 'ses_done', JSON.stringify({ role: 'assistant', finish: 'stop', time: { completed: nowMs - 15000 } }), String(nowMs - 15000), String(nowMs - 15000));

    // tool-calls finish with ISO-8601 timestamp MUST stay running (not completed)
    const isoRecent = new Date(nowMs - 8000).toISOString();
    db.prepare('INSERT INTO session VALUES (?, ?, ?, ?, ?, ?)').run('ses_tools', 'Running tools', '/tmp/proj', isoRecent, isoRecent, '');
    db.prepare('INSERT INTO message VALUES (?, ?, ?, ?, ?)').run('msg_3', 'ses_tools', JSON.stringify({ role: 'assistant', finish: 'tool-calls', time: { completed: nowMs - 8000 } }), isoRecent, isoRecent);

    db.prepare('INSERT INTO session VALUES (?, ?, ?, ?, ?, ?)').run('ses_child', 'Subagent', '/tmp/proj', String(nowMs - 10000), String(nowMs - 2000), 'ses_wait');
    db.close();

    const monitor = new OpenCodeMonitor({ baseDirs: [dir] });
    const observed = monitor.poll(new Date(nowMs));
    assert.equal(observed.length, 3);
    assert.equal(observed.find((o) => o.conversationId === 'ses_wait').rawStatus.kind, 'needsInput');
    assert.equal(observed.find((o) => o.conversationId === 'ses_done').rawStatus.kind, 'completed');
    assert.equal(observed.find((o) => o.conversationId === 'ses_tools').rawStatus.kind, 'running');

    const store = new StateStore(path.join(dir, 'state.json'), new Date(nowMs - 30000));
    const tasks = store.reconcile(observed);
    assert.equal(tasks.find((t) => t.conversationId === 'ses_wait').state, 'red');
    assert.equal(tasks.find((t) => t.conversationId === 'ses_tools').state, 'yellow');
    assert.equal(tasks.find((t) => t.conversationId === 'ses_done').state, 'green');
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test('ClineMonitor classifies red/yellow/green and caches unchanged ui_messages.json with invalidation on write', () => {
  const dir = makeTempDir();
  try {
    const clineRoot = path.join(dir, 'saoudrizwan.claude-dev');
    const t1 = path.join(clineRoot, 'tasks', '1001');
    const t2 = path.join(clineRoot, 'tasks', '1002');
    const t3 = path.join(clineRoot, 'tasks', '1003');
    fs.mkdirSync(t1, { recursive: true });
    fs.mkdirSync(t2, { recursive: true });
    fs.mkdirSync(t3, { recursive: true });

    const nowMs = Date.now();
    fs.writeFileSync(path.join(t1, 'ui_messages.json'), JSON.stringify([
      { ts: nowMs - 15000, type: 'say', say: 'task', text: 'Write unit tests' },
      { ts: nowMs - 5000, type: 'ask', ask: 'command', text: 'npm test' },
    ]));
    const t2File = path.join(t2, 'ui_messages.json');
    fs.writeFileSync(t2File, JSON.stringify([
      { ts: nowMs - 12000, type: 'say', say: 'task', text: 'Refactor router' },
      { ts: nowMs - 2000, type: 'say', say: 'text', text: 'Working...', partial: true },
    ]));
    fs.writeFileSync(path.join(t3, 'ui_messages.json'), JSON.stringify([
      { ts: nowMs - 30000, type: 'say', say: 'task', text: 'Fix CSS' },
      { ts: nowMs - 10000, type: 'ask', ask: 'completion_result', text: 'All done!' },
    ]));
    const past = new Date(nowMs - 10000);
    fs.utimesSync(path.join(t3, 'ui_messages.json'), past, past);

    const monitor = new ClineMonitor({
      roots: [{ hostId: 'code', flavorName: 'Cline', rootDir: clineRoot }],
    });
    const observed = monitor.poll(new Date(nowMs));
    assert.equal(observed.length, 3);
    assert.equal(observed.find((o) => o.conversationId.endsWith(':1001')).rawStatus.kind, 'needsInput');
    assert.equal(observed.find((o) => o.conversationId.endsWith(':1002')).rawStatus.kind, 'running');
    assert.equal(observed.find((o) => o.conversationId.endsWith(':1003')).rawStatus.kind, 'completed');
    assert.equal(monitor.messageCache.size, 3);

    // Second poll hits cache without changing entry identity
    const cachedSummaryBefore = monitor.messageCache.get(t2File).summary;
    const observed2 = monitor.poll(new Date(nowMs));
    assert.equal(observed2.length, 3);
    assert.strictEqual(monitor.messageCache.get(t2File).summary, cachedSummaryBefore);

    // Updating t2 invalidates cache and transitions running -> completed
    fs.writeFileSync(t2File, JSON.stringify([
      { ts: nowMs - 12000, type: 'say', say: 'task', text: 'Refactor router' },
      { ts: nowMs - 5000, type: 'ask', ask: 'completion_result', text: 'Router refactored cleanly!' },
    ]));
    const past2 = new Date(nowMs - 5000);
    fs.utimesSync(t2File, past2, past2);
    const observed3 = monitor.poll(new Date(nowMs));
    assert.equal(observed3.find((o) => o.conversationId.endsWith(':1002')).rawStatus.kind, 'completed');
    assert.notStrictEqual(monitor.messageCache.get(t2File).summary, cachedSummaryBefore);

    const store = new StateStore(path.join(dir, 'state.json'), new Date(nowMs - 30000));
    const tasks = store.reconcile(observed3);
    assert.equal(tasks.find((t) => t.conversationId.endsWith(':1001')).state, 'red');
    assert.equal(tasks.find((t) => t.conversationId.endsWith(':1002')).state, 'green');
    assert.equal(tasks.find((t) => t.conversationId.endsWith(':1003')).state, 'green');
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test('WorkBuddyMonitor reads sessions, skips untouched pending, and reconciles red/yellow/green', () => {
  const dir = makeTempDir();
  try {
    const dbPath = path.join(dir, 'workbuddy.db');
    const db = new DatabaseSync(dbPath);
    const nowMs = Date.UTC(2026, 11, 7, 12, 0, 0);
    db.exec(`
      CREATE TABLE sessions (
        id TEXT PRIMARY KEY,
        cwd TEXT,
        title TEXT,
        custom_title TEXT,
        status TEXT,
        created_at INTEGER,
        updated_at INTEGER,
        last_activity_at INTEGER,
        deleted_at INTEGER,
        is_background_automation INTEGER,
        transport TEXT
      );
    `);
    const ins = db.prepare('INSERT INTO sessions VALUES (?, ?, ?, ?, ?, ?, ?, ?, NULL, 0, ?)');
    ins.run('wb-red', '/tmp/proj', '确认方案', '', 'pending', nowMs - 60000, nowMs - 10000, nowMs - 10000, 'local');
    ins.run('wb-untouched', '/tmp/proj', '空新对话', '', 'pending', nowMs - 60000, nowMs - 60000, nowMs - 60000, 'local');
    ins.run('wb-run', '/tmp/proj', '写脚本', '自定义标题', 'working', nowMs - 60000, nowMs - 5000, nowMs - 5000, 'local');
    ins.run('wb-done', '/tmp/proj', '导出表格', '', 'completed', nowMs - 60000, nowMs - 15000, nowMs - 15000, 'local');
    db.close();

    const monitor = new WorkBuddyMonitor({ databasePath: dbPath });
    const observed = monitor.poll(new Date(nowMs));
    assert.equal(observed.length, 3);
    assert.equal(observed.find((o) => o.conversationId === 'wb-untouched'), undefined);
    assert.equal(observed.find((o) => o.conversationId === 'wb-red').rawStatus.kind, 'needsInput');
    assert.equal(observed.find((o) => o.conversationId === 'wb-run').rawStatus.kind, 'running');
    assert.equal(observed.find((o) => o.conversationId === 'wb-run').title, '自定义标题');
    assert.equal(observed.find((o) => o.conversationId === 'wb-done').rawStatus.kind, 'completed');

    const store = new StateStore(path.join(dir, 'state.json'), new Date(nowMs - 30000));
    const tasks = store.reconcile(observed);
    assert.equal(tasks.find((t) => t.conversationId === 'wb-red').state, 'red');
    assert.equal(tasks.find((t) => t.conversationId === 'wb-run').state, 'yellow');
    assert.equal(tasks.find((t) => t.conversationId === 'wb-done').state, 'green');
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test('dockLayout supports top-left/center/right, left/right side edges, floating, magnetic snap, and multi-monitor', () => {
  const wa = { x: 0, y: 0, width: 1920, height: 1040 };
  const wa2 = { x: 1920, y: 0, width: 1920, height: 1040 };

  assert.equal(normalizeDockMode('topIsland'), 'topEdge');
  assert.equal(normalizeDockMode('leftEdge'), 'leftEdge');
  assert.equal(normalizeDockMode('rightEdge'), 'rightEdge');

  // Top-left / center / right bounds
  const topLeftCompact = computeDockBounds({ dockMode: 'topEdge', expanded: false, workArea: wa, topAnchorRatio: 0 });
  assert.equal(topLeftCompact.x, 0);
  assert.equal(topLeftCompact.y, 0);
  assert.equal(topLeftCompact.width, COMPACT_H_WIN.width);

  const topRightExpanded = computeDockBounds({ dockMode: 'topEdge', expanded: true, workArea: wa, topAnchorRatio: 1 });
  assert.equal(topRightExpanded.x, wa.width - EXPANDED_WIN.width);
  assert.equal(topRightExpanded.y, 0);

  // Left edge pixel-flush compact & expanded share the exact same y (no vertical jump)
  const leftCompact = computeDockBounds({ dockMode: 'leftEdge', expanded: false, workArea: wa, sideAnchorRatio: 0.32 });
  const leftExpanded = computeDockBounds({ dockMode: 'leftEdge', expanded: true, workArea: wa, sideAnchorRatio: 0.32 });
  assert.equal(leftCompact.x, 0);
  assert.equal(leftCompact.width, COMPACT_SIDE_WIN.width);
  assert.equal(leftExpanded.x, 0);
  assert.equal(leftExpanded.y, leftCompact.y);

  // Right edge pixel-flush on secondary monitor
  const rightCompact = computeDockBounds({ dockMode: 'rightEdge', expanded: false, workArea: wa2, sideAnchorRatio: 0.32 });
  const rightExpanded = computeDockBounds({ dockMode: 'rightEdge', expanded: true, workArea: wa2, sideAnchorRatio: 0.32 });
  assert.equal(rightCompact.x, wa2.x + wa2.width - COMPACT_SIDE_WIN.width);
  assert.equal(rightExpanded.x, wa2.x + wa2.width - EXPANDED_WIN.width);
  assert.equal(rightExpanded.y, rightCompact.y);

  // Magnetic snap tests
  const snapTopCenter = resolveSnapFromPoint({ centerX: 970, centerY: 22, workArea: wa });
  assert.equal(snapTopCenter.dockMode, 'topEdge');
  assert.equal(snapTopCenter.topAnchorRatio, 0.5);

  const snapTopLeft = resolveSnapFromPoint({ centerX: 120, centerY: 18, workArea: wa });
  assert.equal(snapTopLeft.dockMode, 'topEdge');
  assert.equal(snapTopLeft.topAnchorRatio, 0);

  const snapLeft = resolveSnapFromPoint({ centerX: 30, centerY: 420, workArea: wa });
  assert.equal(snapLeft.dockMode, 'leftEdge');

  const snapRight = resolveSnapFromPoint({ centerX: 1895, centerY: 500, workArea: wa });
  assert.equal(snapRight.dockMode, 'rightEdge');

  const snapFloat = resolveSnapFromPoint({ centerX: 900, centerY: 420, workArea: wa });
  assert.equal(snapFloat.dockMode, 'floating');

  // Preset round-trip
  for (const presetId of ['topLeft', 'topCenter', 'topRight', 'leftEdge', 'rightEdge', 'floating']) {
    const patch = presetToDockPatch(presetId, wa);
    assert.equal(getActiveDockPresetId(patch), presetId);
  }
});

test('Windows hardening: Antigravity raw_summary subagent bubbling & 30s cache TTL', () => {
  const makeProto = (field8Text) => {
    const chunks = [Buffer.from([0x0a, 0x04]), Buffer.from('Test', 'utf8'), Buffer.from([0x10, 0x03])];
    if (field8Text) {
      const payload = Buffer.from(field8Text, 'utf8');
      chunks.push(Buffer.from([0x42, payload.length]), payload);
    }
    return Buffer.concat(chunks);
  };

  const noWait = makeProto(null);
  const browserWait = makeProto('call_1 webview_browser zhihu.com');
  const cmdWait = makeProto('run_command ls -la');
  assert.equal(AntigravityMonitor.waitingReasonFromRawSummary(noWait), null);
  assert.equal(AntigravityMonitor.waitingReasonFromRawSummary(browserWait), '等待你审批浏览器操作');
  assert.equal(AntigravityMonitor.waitingReasonFromRawSummary(cmdWait), '等待你审批命令执行');

  const dir = makeTempDir();
  try {
    const dbPath = path.join(dir, 'conversation_summaries.db');
    const db = new DatabaseSync(dbPath);
    db.exec(`
      CREATE TABLE conversation_summaries (
        conversation_id TEXT PRIMARY KEY,
        title TEXT,
        preview TEXT,
        status TEXT,
        not_fully_idle INTEGER,
        killed INTEGER,
        last_modified_time TEXT,
        last_user_input_time TEXT,
        parent_conversation_id TEXT,
        step_count INTEGER,
        raw_summary BLOB
      );
    `);
    const ins = db.prepare(`
      INSERT INTO conversation_summaries
      (conversation_id, title, preview, status, not_fully_idle, killed, last_modified_time, last_user_input_time, parent_conversation_id, step_count, raw_summary)
      VALUES (?, ?, ?, ?, ?, 0, '2026-12-07T10:00:00Z', '2026-12-07T09:59:00Z', ?, 10, ?)
    `);
    ins.run('parent-conv', '审批测试任务', '', 'CASCADE_RUN_STATUS_IDLE', 1, '', noWait);
    ins.run('child-subagent', '', '', 'CASCADE_RUN_STATUS_RUNNING', 1, 'parent-conv', browserWait);
    db.close();

    const mon = new AntigravityMonitor({ baseDirectory: dir, cacheTTLMs: 30_000 });
    const t0 = new Date('2026-12-07T10:00:10Z');
    const observed = mon.poll(t0);
    assert.equal(observed.length, 1);
    assert.equal(observed[0].rawStatus.kind, 'needsInput');
    assert.equal(observed[0].rawStatus.reason, '等待你审批浏览器操作');

    // Remove DB -> within 30s TTL keeps cached result; after 30s TTL returns []
    fs.unlinkSync(dbPath);
    assert.equal(mon.poll(new Date(t0.getTime() + 15_000)).length, 1);
    assert.equal(mon.poll(new Date(t0.getTime() + 31_000)).length, 0);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test('Windows hardening: ClaudeHook BOM/backup/full-events/script-cleanup, Claude idle_prompt filter, 24MB LRU & StateStore prune baseline', () => {
  const dir = makeTempDir();
  try {
    // 1. ClaudeHookManager BOM + backup + fail-closed invalid hooks + all-event isInstalled + script cleanup
    const settingsPath = path.join(dir, 'settings.json');
    const supportDir = path.join(dir, 'support');
    const bomJSON = Buffer.concat([
      Buffer.from([0xef, 0xbb, 0xbf]),
      Buffer.from(JSON.stringify({ permissions: { deny: ['Read(.env)'] } }, null, 2), 'utf8'),
    ]);
    fs.writeFileSync(settingsPath, bomJSON);

    const mgr = new ClaudeHookManager({ settingsPath, supportDirectory: supportDir, platform: 'win32' });
    mgr.install();
    assert.equal(mgr.isInstalled(), true);
    assert.ok(fs.existsSync(mgr.backupSettingsPath));
    assert.ok(fs.existsSync(mgr.reporterScriptPath));

    // Removing one hook event must cause isInstalled() === false
    const partial = JSON.parse(fs.readFileSync(settingsPath, 'utf8'));
    delete partial.hooks.PostToolUse;
    fs.writeFileSync(settingsPath, JSON.stringify(partial, null, 2), 'utf8');
    assert.equal(mgr.isInstalled(), false);

    // Reinstall & uninstall cleans up reporter script and keeps permissions.deny
    mgr.install();
    assert.equal(mgr.isInstalled(), true);
    mgr.uninstall();
    assert.equal(mgr.isInstalled(), false);
    assert.equal(fs.existsSync(mgr.reporterScriptPath), false);
    const afterUn = JSON.parse(fs.readFileSync(settingsPath, 'utf8'));
    assert.deepEqual(afterUn.permissions.deny, ['Read(.env)']);

    // Invalid hooks structure must throw without overwriting settings.json
    const badSchema = JSON.stringify({ hooks: 'bad', keep: true });
    fs.writeFileSync(settingsPath, badSchema, 'utf8');
    assert.throws(() => mgr.install());
    assert.equal(fs.readFileSync(settingsPath, 'utf8'), badSchema);

    // 2. ClaudeMonitor filters idle_prompt and keeps Stop green
    const now = new Date(2_000_000_000 * 1000);
    const idleEv = { ts: now.getTime() / 1000, event: 'Notification', sessionId: 's-idle', cwd: 'C:\\p', notificationType: 'idle_prompt', toolName: '' };
    assert.equal(ClaudeMonitor.statusFromHookEvent(idleEv, now).status.kind, 'idle');

    const claudeDir = path.join(dir, 'claude');
    const projDir = path.join(claudeDir, 'projects', '-tmp-p');
    fs.mkdirSync(projDir, { recursive: true });
    const sid = '11111111-1111-1111-1111-111111111111';
    fs.writeFileSync(
      path.join(projDir, `${sid}.jsonl`),
      JSON.stringify({ type: 'assistant', timestamp: '2026-12-04T05:00:00Z', message: { stop_reason: 'end_turn', content: [{ type: 'text', text: 'Done' }] } }) + '\n',
      'utf8'
    );
    const eventsPath = path.join(dir, 'hooks.jsonl');
    const stopTs = now.getTime() / 1000 - 5;
    const notifTs = now.getTime() / 1000 - 2;
    fs.writeFileSync(
      eventsPath,
      [
        JSON.stringify({ ts: stopTs, event: 'Stop', session_id: sid, cwd: 'C:\\p', notification_type: '', tool_name: '' }),
        JSON.stringify({ ts: notifTs, event: 'Notification', session_id: sid, cwd: 'C:\\p', notification_type: 'idle_prompt', tool_name: '' }),
      ].join('\n') + '\n',
      'utf8'
    );
    const claudeObs = new ClaudeMonitor({ claudeDirectory: claudeDir, hookEventsPath: eventsPath }).poll(now);
    assert.equal(claudeObs.length, 1);
    assert.equal(claudeObs[0].rawStatus.kind, 'completed');

    // 3. TailFileReader byte-bounded LRU stays <= maxCachedBytes
    const smallReader = new TailFileReader(8, 2048);
    for (let i = 0; i < 6; i += 1) {
      const f = path.join(dir, `lru_${i}.txt`);
      fs.writeFileSync(f, 'A'.repeat(800) + '\n', 'utf8');
      smallReader.readTailLines(f, 2048);
    }
    assert.ok(smallReader.currentCachedBytes <= 2048);

    // 4. StateStore 30-day pruning advances baselineTimestamp so old read task never resurrects
    const t0 = new Date(1_700_000_000 * 1000);
    const store = new StateStore(path.join(dir, 'prune-state.json'), t0);
    const oldStamp = t0.getTime() / 1000 + 100;
    const oldObs = { app: 'codex', conversationId: 'old-read', title: 'Old', subtitle: '', rawStatus: { kind: 'completed', stamp: oldStamp }, updatedAt: new Date(oldStamp * 1000) };
    const first = store.reconcile([oldObs]);
    assert.equal(first.length, 1);
    store.markRead(first[0], new Date((oldStamp + 10) * 1000));

    const fortyDaysLater = new Date(t0.getTime() + 40 * 24 * 3600 * 1000);
    const newObs = { app: 'codex', conversationId: 'new-read', title: 'New', subtitle: '', rawStatus: { kind: 'completed', stamp: fortyDaysLater.getTime() / 1000 }, updatedAt: fortyDaysLater };
    const second = store.reconcile([oldObs, newObs]);
    assert.equal(second.length, 1);
    store.markRead(second[0], fortyDaysLater);
    assert.equal(store.reconcile([oldObs]).length, 0);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test('LocalUsageMonitor aggregates local tokens, high-context alerts, Codex rate limits & honors enabledApps', () => {
  const dir = makeTempDir();
  try {
    const now = new Date('2026-12-07T15:00:00Z');
    const todayISO = '2026-12-07T14:30:00Z';
    const yesterdayISO = '2026-12-06T02:00:00Z';

    // 1. Antigravity transcript (today + yesterday + high context 82%)
    const agyDir = path.join(dir, 'agy');
    const agyLogDir = path.join(agyDir, 'brain', 'conv-1', '.system_generated', 'logs');
    fs.mkdirSync(agyLogDir, { recursive: true });
    const agyLog = path.join(agyLogDir, 'transcript.jsonl');
    fs.writeFileSync(agyLog, [
      JSON.stringify({ type: 'PLANNER_RESPONSE', created_at: yesterdayISO, model: 'gemini-4', input_tokens: 99999, cache_read_tokens: 0, output_tokens: 500 }),
      JSON.stringify({ type: 'PLANNER_RESPONSE', created_at: todayISO, model: 'gemini-4', input_tokens: 20000, cache_read_tokens: 800000, output_tokens: 4000 }),
    ].join('\n') + '\n', 'utf8');
    fs.utimesSync(agyLog, now, now);

    // 2. Claude Code JSONL (dedup same message.id)
    const claudeDir = path.join(dir, 'claude');
    const claudeProj = path.join(claudeDir, 'projects', '-proj');
    fs.mkdirSync(claudeProj, { recursive: true });
    const claudeFile = path.join(claudeProj, 'sess-1.jsonl');
    fs.writeFileSync(claudeFile, [
      JSON.stringify({ timestamp: todayISO, message: { id: 'm1', model: 'claude-sonnet', usage: { input_tokens: 1000, output_tokens: 50, cache_read_input_tokens: 150000 } } }),
      JSON.stringify({ timestamp: todayISO, message: { id: 'm1', model: 'claude-sonnet', usage: { input_tokens: 1000, output_tokens: 200, cache_read_input_tokens: 150000 } } }),
    ].join('\n') + '\n', 'utf8');
    fs.utimesSync(claudeFile, now, now);

    // 3. WorkBuddy session_usage DB
    const wbPath = path.join(dir, 'workbuddy.db');
    const wb = new DatabaseSync(wbPath);
    wb.exec(`CREATE TABLE session_usage (session_id TEXT, used INTEGER, size INTEGER, updated_at INTEGER);`);
    wb.prepare('INSERT INTO session_usage VALUES (?, ?, ?, ?)').run('wb-1', 160000, 200000, now.getTime() - 10000);
    wb.close();

    // 4. Codex DB + rollout with rate_limits
    const codexDir = path.join(dir, 'codex');
    fs.mkdirSync(codexDir, { recursive: true });
    const rolloutPath = path.join(codexDir, 'rollout.jsonl');
    fs.writeFileSync(rolloutPath, JSON.stringify({
      timestamp: todayISO,
      type: 'event_msg',
      payload: {
        type: 'token_count',
        info: { model_context_window: 200000, last_token_usage: { input_tokens: 180000, cached_input_tokens: 100000, output_tokens: 2000 } },
        rate_limits: { primary: { used_percent: 42, resets_at: 1796660000 }, secondary: { used_percent: 18, resets_at: 1797000000 } },
      },
    }) + '\n', 'utf8');
    fs.utimesSync(rolloutPath, now, now);
    const codexDb = new DatabaseSync(path.join(codexDir, 'state_5.sqlite'));
    codexDb.exec(`CREATE TABLE threads (id TEXT, rollout_path TEXT, tokens_used INTEGER, updated_at INTEGER, updated_at_ms INTEGER, archived INTEGER, thread_source TEXT);`);
    codexDb.prepare('INSERT INTO threads VALUES (?, ?, ?, ?, ?, 0, NULL)').run('cdx-1', rolloutPath, 182000, Math.floor(now.getTime() / 1000), now.getTime());
    codexDb.close();

    // 5. Cline taskHistory.json
    const clineRoot = path.join(dir, 'cline');
    fs.mkdirSync(path.join(clineRoot, 'state'), { recursive: true });
    fs.writeFileSync(path.join(clineRoot, 'state', 'taskHistory.json'), JSON.stringify([
      { id: 't1', ts: now.getTime() - 5000, tokensIn: 5000, tokensOut: 1000, cacheReads: 0, cacheWrites: 0, totalCost: 0.12 },
    ]), 'utf8');

    const mon = new LocalUsageMonitor({
      antigravityDir: agyDir,
      claudeDir,
      codexDir,
      workBuddyDBPath: wbPath,
      qwenWorkDBPath: path.join(dir, 'no_qw.db'),
      openCodeBaseDirs: [],
      clineRoots: [{ hostId: 'code', flavorName: 'Cline', rootDir: clineRoot }],
    });

    const snap = mon.poll({ now });
    assert.equal(snap.byApp.length, 5);
    assert.equal(snap.byApp.find((s) => s.app === 'antigravity').todayTokens, 824000);
    assert.equal(snap.byApp.find((s) => s.app === 'claude').todayTokens, 151200);
    assert.equal(snap.byApp.find((s) => s.app === 'workbuddy').todayTokens, 160000);
    assert.equal(snap.byApp.find((s) => s.app === 'codex').todayTokens, 182000);
    assert.equal(snap.byApp.find((s) => s.app === 'cline').todayTokens, 6000);
    assert.equal(snap.contextByTaskKey['antigravity:conv-1'].percent, 82);
    assert.equal(snap.contextByTaskKey['claude:sess-1'].percent, 76);
    assert.equal(snap.contextByTaskKey['workbuddy:wb-1'].percent, 80);
    assert.equal(snap.contextByTaskKey['codex:cdx-1'].percent, 90);
    assert.equal(snap.highContextTaskCount, 4);
    assert.equal(snap.codexRateLimits.primaryUsedPercent, 42);
    assert.equal(formatTokens(1_323_200), '1.32M');

    // Honors enabledApps filter
    const onlyClaude = mon.poll({ enabledApps: new Set(['claude']), now });
    assert.equal(onlyClaude.byApp.length, 1);
    assert.equal(onlyClaude.todayTotalTokens, 151200);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test('RemotePushNotifier prepares Bark/DingTalk/Feishu/WeCom/ntfy/Webhook payloads, signs HMAC, and deduplicates events', async () => {
  // 1. Bark URL normalization strips sample copy-paste suffix
  assert.equal(normalizeBarkURL('https://api.day.app/MyKey123/这里改成你自己的推送内容'), 'https://api.day.app/MyKey123');
  assert.equal(normalizeBarkURL('https://api.day.app/MyKey123/'), 'https://api.day.app/MyKey123');
  assert.equal(normalizeBarkURL('ftp://bad.host/key'), null);

  const sampleMsg = {
    event: 'needs_input',
    app: 'claude',
    appLabel: 'Claude Code',
    title: '部署脚本审批',
    subtitle: '等待权限审批 (Bash)',
    projectName: 'AINotchIsland',
    isUrgent: true,
    timestamp: 1796660000,
  };
  const now = new Date(1796660000 * 1000);

  // 2. Bark request uses timeSensitive for urgent red alert
  const barkReq = prepareRequest({ enabled: true, channel: 'bark', endpointURL: 'https://api.day.app/KeyABC/测试' }, sampleMsg, now);
  assert.equal(barkReq.url, 'https://api.day.app/KeyABC');
  const barkBody = JSON.parse(barkReq.body);
  assert.equal(barkBody.level, 'timeSensitive');
  assert.ok(barkBody.title.includes('待审批'));

  // 3. DingTalk request appends timestamp & HMAC-SHA256 sign when secret provided
  const dtReq = prepareRequest({ enabled: true, channel: 'dingtalk', endpointURL: 'https://oapi.dingtalk.com/robot/send?access_token=tok', secret: 'SECtest123' }, sampleMsg, now);
  assert.ok(dtReq.url.includes('timestamp=1796660000000'));
  assert.ok(dtReq.url.includes('sign='));
  assert.ok(dingTalkSign('1796660000000', 'SECtest123').length > 20);

  // 4. Feishu request embeds timestamp & sign in body
  const fsReq = prepareRequest({ enabled: true, channel: 'feishu', endpointURL: 'https://open.feishu.cn/open-apis/bot/v2/hook/abc', secret: 'sec-fs' }, sampleMsg, now);
  const fsBody = JSON.parse(fsReq.body);
  assert.equal(fsBody.msg_type, 'text');
  assert.equal(fsBody.timestamp, '1796660000');
  assert.equal(fsBody.sign, feishuSign('1796660000', 'sec-fs'));

  // 5. WeCom, ntfy (ASCII headers!), and generic Webhook
  const wcReq = prepareRequest({ enabled: true, channel: 'wecom', endpointURL: 'https://qyapi.weixin.qq.com/cgi-bin/webhook/send?key=k1' }, sampleMsg, now);
  assert.equal(JSON.parse(wcReq.body).msgtype, 'text');
  const ntfyReq = prepareRequest({ enabled: true, channel: 'ntfy', endpointURL: 'https://ntfy.sh/ai-island-demo' }, sampleMsg, now);
  assert.equal(ntfyReq.headers.Priority, 'high');
  assert.ok(/^[\x20-\x7e]+$/.test(ntfyReq.headers.Title));
  const whReq = prepareRequest({ enabled: true, channel: 'webhook', endpointURL: 'https://example.com/hook' }, sampleMsg, now);
  assert.equal(JSON.parse(whReq.body).event, 'needs_input');

  // 6. Anti-spam deduplication + idle gating + send() error detection
  let sentCount = 0;
  const notifier = new RemotePushNotifier({
    fetchImpl: async () => {
      sentCount += 1;
      return { ok: true, status: 200, text: async () => '{"code":200,"message":"success"}' };
    },
  });
  const cfg = { enabled: true, channel: 'bark', endpointURL: 'https://api.day.app/KeyABC', notifyRed: true, notifyGreen: true, onlyWhenIdle: false };
  const t1 = { uniqueKey: 'claude:1', app: 'claude', title: 'Task 1', subtitle: '等待审批', state: 'red', stateTimestamp: 100 };

  // First poll seeds existing tasks without flooding
  assert.equal(notifier.extractMessagesToPush([t1], cfg, 0).length, 0);
  // Same stamp does not re-push
  assert.equal(notifier.extractMessagesToPush([t1], cfg, 0).length, 0);
  // New green completion pushes once
  const t2 = { uniqueKey: 'antigravity:2', app: 'antigravity', title: 'Task 2', subtitle: '已完成', state: 'green', stateTimestamp: 200 };
  const msgs = notifier.extractMessagesToPush([t1, t2], cfg, 0);
  assert.equal(msgs.length, 1);
  assert.equal(msgs[0].event, 'completed');
  // Duplicate poll does not re-push
  assert.equal(notifier.extractMessagesToPush([t1, t2], cfg, 0).length, 0);
  // onlyWhenIdle suppresses push while user is active (idleSec=5 < 60)
  const t3 = { uniqueKey: 'codex:3', app: 'codex', title: 'Task 3', subtitle: '已完成', state: 'green', stateTimestamp: 300 };
  assert.equal(notifier.extractMessagesToPush([t1, t2, t3], { ...cfg, onlyWhenIdle: true, idleThresholdSeconds: 60 }, 5).length, 0);

  const res = await notifier.send(cfg, msgs[0]);
  assert.equal(res.ok, true);
  assert.equal(sentCount, 1);
});

test('RemotePushNotifier supports per-channel remembered URLs and simultaneous multi-channel push', async () => {
  const pushedURLs = [];
  const notifier = new RemotePushNotifier({
    fetchImpl: async (url) => {
      pushedURLs.push(String(url));
      return { ok: true, status: 200, text: async () => '{"errcode":0,"errmsg":"ok"}' };
    },
  });

  const multiCfg = sanitizePushConfig({
    enabled: true,
    channel: 'dingtalk',
    endpointURL: 'https://oapi.dingtalk.com/robot/send?access_token=dt_tok',
    channelConfigs: {
      bark: { endpointURL: 'https://api.day.app/MyBarkKey/示例', secret: '', enabled: true },
      dingtalk: { endpointURL: 'https://oapi.dingtalk.com/robot/send?access_token=dt_tok', secret: '', enabled: true },
      feishu: { endpointURL: 'https://open.feishu.cn/open-apis/bot/v2/hook/fs1', secret: '', enabled: false },
    },
    notifyRed: true,
    notifyGreen: true,
  });

  const targets = getActiveTargets(multiCfg);
  assert.equal(targets.length, 2);
  assert.deepEqual(targets.map((t) => t.channel), ['bark', 'dingtalk']);

  const results = await notifier.sendAll(multiCfg, {
    event: 'needs_input',
    app: 'claude',
    appLabel: 'Claude Code',
    title: '双渠道测试',
    subtitle: '等待审批',
    isUrgent: true,
    timestamp: 1796660500,
  });
  assert.equal(results.length, 2);
  assert.ok(results.every((r) => r.ok));
  assert.ok(pushedURLs.includes('https://api.day.app/MyBarkKey'));
  assert.ok(pushedURLs.includes('https://oapi.dingtalk.com/robot/send?access_token=dt_tok'));
});

test('SQLiteReader caches unchanged DB queries, invalidates on write, and guards oversized temp copies', () => {
  const dir = makeTempDir();
  try {
    const dbPath = path.join(dir, 'cached.db');
    const db = new DatabaseSync(dbPath);
    db.exec(`CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT); INSERT INTO items VALUES (1, 'alpha');`);
    db.close();

    const reader = new SQLiteReader({ enableCache: true, maxTempCopyBytes: 1024 });
    const sql = 'SELECT id, name FROM items ORDER BY id';

    const r1 = reader.queryOptional(dbPath, sql);
    assert.equal(r1.length, 1);
    assert.equal(r1[0].name, 'alpha');
    assert.equal(reader.stats.diskReads, 1);
    assert.equal(reader.stats.cacheHits, 0);

    // Second identical query with unchanged DB hits signature cache (0 extra disk reads)
    const r2 = reader.queryOptional(dbPath, sql);
    assert.equal(r2.length, 1);
    assert.equal(reader.stats.diskReads, 1);
    assert.equal(reader.stats.cacheHits, 1);

    // Writing to DB invalidates signature cache immediately
    const db2 = new DatabaseSync(dbPath);
    db2.exec(`INSERT INTO items VALUES (2, 'beta');`);
    db2.close();

    const r3 = reader.queryOptional(dbPath, sql);
    assert.equal(r3.length, 2);
    assert.equal(r3[1].name, 'beta');
    assert.equal(reader.stats.diskReads, 2);

    // Oversized DB refuses temp snapshot copy (SSD guard)
    const skipped = reader._queryViaTempSnapshot(dbPath, sql, { dbSize: 64 * 1024 * 1024, walSize: 0 });
    assert.equal(skipped, null);
    assert.equal(reader.stats.skippedLargeCopies, 1);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test('shouldTreatAsFullscreen distinguishes real fullscreen apps from desktop/taskbar/self', () => {
  const mon = { left: 0, top: 0, right: 1920, bottom: 1080 };
  const full = { left: 0, top: 0, right: 1920, bottom: 1080 };
  const partial = { left: 100, top: 80, right: 1700, bottom: 980 };

  assert.equal(shouldTreatAsFullscreen({ winRect: full, monRect: mon, className: 'Chrome_WidgetWin_1', processName: 'chrome', pid: 500, excludePid: 100 }), true);
  assert.equal(shouldTreatAsFullscreen({ winRect: partial, monRect: mon, className: 'Chrome_WidgetWin_1', processName: 'chrome', pid: 500, excludePid: 100 }), false);
  assert.equal(shouldTreatAsFullscreen({ winRect: full, monRect: mon, className: 'WorkerW', processName: 'explorer', pid: 200, excludePid: 100 }), false);
  assert.equal(shouldTreatAsFullscreen({ winRect: full, monRect: mon, className: 'Progman', processName: 'explorer', pid: 200, excludePid: 100 }), false);
  assert.equal(shouldTreatAsFullscreen({ winRect: full, monRect: mon, className: 'Chrome_WidgetWin_1', processName: 'AINotchIsland', pid: 100, excludePid: 100 }), false);
});

test('RemotePushNotifier enforces 5-minute unhandled delay and 5-minute long-task completion filter', () => {
  const notifier = new RemotePushNotifier();
  const cfg = sanitizePushConfig({
    enabled: true,
    channel: 'dingtalk',
    endpointURL: 'https://oapi.dingtalk.com/robot/send?access_token=dt_tok',
    pendingDelaySeconds: 300,
    minDurationForGreenSeconds: 300,
    notifyRed: true,
    notifyGreen: true,
  });

  const baseMs = 1796670000 * 1000;
  // Seed empty
  assert.equal(notifier.extractMessagesToPush([], cfg, 0, new Date(baseMs)).length, 0);

  // Short task (30s) -> completes -> suppressed permanently even after 10 min
  const shortRun = { uniqueKey: 'claude:short', app: 'claude', title: 'Short', subtitle: '运行中', state: 'yellow', stateTimestamp: 1 };
  assert.equal(notifier.extractMessagesToPush([shortRun], cfg, 0, new Date(baseMs)).length, 0);
  const shortDone = { uniqueKey: 'claude:short', app: 'claude', title: 'Short', subtitle: '已完成', state: 'green', stateTimestamp: 30 };
  assert.equal(notifier.extractMessagesToPush([shortDone], cfg, 0, new Date(baseMs + 30_000)).length, 0);
  assert.equal(notifier.extractMessagesToPush([shortDone], cfg, 0, new Date(baseMs + 600_000)).length, 0);

  // Long task (6m) -> completes -> waits 5m unhandled -> pushes once with duration + pending notes
  const longRun = { uniqueKey: 'claude:long', app: 'claude', title: 'Long', subtitle: '运行中', state: 'yellow', stateTimestamp: 1 };
  assert.equal(notifier.extractMessagesToPush([longRun], cfg, 0, new Date(baseMs)).length, 0);
  const longDone = { uniqueKey: 'claude:long', app: 'claude', title: 'Long', subtitle: '已完成', state: 'green', stateTimestamp: 360 };
  assert.equal(notifier.extractMessagesToPush([longDone], cfg, 0, new Date(baseMs + 360_000)).length, 0);
  assert.equal(notifier.extractMessagesToPush([longDone], cfg, 0, new Date(baseMs + 600_000)).length, 0);
  const longMsgs = notifier.extractMessagesToPush([longDone], cfg, 0, new Date(baseMs + 661_000));
  assert.equal(longMsgs.length, 1);
  assert.ok(longMsgs[0].subtitle.includes('耗时 6 分钟'));
  assert.ok(longMsgs[0].subtitle.includes('已挂起 5 分钟未处理'));

  // Red approval stuck unhandled for 5m -> pushes even if run was short
  const redTask = { uniqueKey: 'claude:red', app: 'claude', title: 'Red', subtitle: '待审批', state: 'red', stateTimestamp: 500 };
  assert.equal(notifier.extractMessagesToPush([redTask], cfg, 0, new Date(baseMs + 500_000)).length, 0);
  assert.equal(notifier.extractMessagesToPush([redTask], cfg, 0, new Date(baseMs + 700_000)).length, 0);
  const redMsgs = notifier.extractMessagesToPush([redTask], cfg, 0, new Date(baseMs + 801_000));
  assert.equal(redMsgs.length, 1);
  assert.ok(redMsgs[0].subtitle.includes('已挂起 5 分钟未处理'));
});

test('Regression: disabled channels do not resurrect, 1-poll flicker preserves run duration, and delayed+idle waits cleanly', () => {
  // 1. Turning ALL configured channels OFF must yield 0 activeTargets (no legacy fallback resurrection!)
  const allOff = sanitizePushConfig({
    enabled: true,
    channel: 'dingtalk',
    endpointURL: 'https://oapi.dingtalk.com/robot/send?access_token=dt_tok',
    channelConfigs: {
      bark: { endpointURL: 'https://api.day.app/BarkKey', secret: '', enabled: false },
      dingtalk: { endpointURL: 'https://oapi.dingtalk.com/robot/send?access_token=dt_tok', secret: '', enabled: false },
    },
  });
  assert.equal(getActiveTargets(allOff).length, 0);

  // 2. Brief 1-poll disappearance during a 6-min task must NOT wipe runningStartedAt
  const notifier = new RemotePushNotifier();
  const cfg = sanitizePushConfig({
    enabled: true,
    channel: 'dingtalk',
    endpointURL: 'https://oapi.dingtalk.com/robot/send?access_token=dt_tok',
    pendingDelaySeconds: 300,
    minDurationForGreenSeconds: 300,
    onlyWhenIdle: true,
    idleThresholdSeconds: 60,
  });
  const baseMs = 1796680000 * 1000;
  notifier.extractMessagesToPush([], cfg, 0, new Date(baseMs));
  const running = { uniqueKey: 'claude:flicker', app: 'claude', title: 'Big Refactor', subtitle: '运行中', state: 'yellow', stateTimestamp: 1 };
  notifier.extractMessagesToPush([running], cfg, 0, new Date(baseMs));
  notifier.extractMessagesToPush([running], cfg, 0, new Date(baseMs + 350_000));
  // 1-poll flicker: task momentarily missing at t=355s
  notifier.extractMessagesToPush([], cfg, 0, new Date(baseMs + 355_000));
  // Reappears as completed at t=360s -> duration MUST still be 360s (>= 300s)
  const done = { uniqueKey: 'claude:flicker', app: 'claude', title: 'Big Refactor', subtitle: '已完成', state: 'green', stateTimestamp: 360 };
  assert.equal(notifier.extractMessagesToPush([done], cfg, 0, new Date(baseMs + 360_000)).length, 0);
  // At t=661s (5m unhandled), user is briefly active (idle=10s) -> waits instead of permanently swallowing!
  assert.equal(notifier.extractMessagesToPush([done], cfg, 10, new Date(baseMs + 661_000)).length, 0);
  // At t=730s, user stepped away (idle=70s >= 60s) -> pushes now!
  const pushed = notifier.extractMessagesToPush([done], cfg, 70, new Date(baseMs + 730_000));
  assert.equal(pushed.length, 1);
  assert.ok(pushed[0].subtitle.includes('耗时 6 分钟'));
});

test('iPhone Live Island sync (ActivitySmith & PushWard): real-time 🔴🟡🟢 counts, dedup, throttle, and 5s idle dismiss', async () => {
  const calls = [];
  const notifier = new RemotePushNotifier({
    fetchImpl: async (url, init) => {
      calls.push({ url: String(url), method: init.method, headers: init.headers, body: init.body });
      return { ok: true, status: 200, text: async () => '{"success":true}' };
    },
  });

  const liveCfg = sanitizePushConfig({
    enabled: true,
    channel: 'activitysmith',
    channelConfigs: {
      activitysmith: { endpointURL: 'Bearer ask_test_key', secret: '', enabled: true },
      pushward: { endpointURL: 'hlk_test_key', secret: '', enabled: true },
    },
  });

  assert.equal(getActiveAlertTargets(liveCfg).length, 0);
  assert.equal(getActiveLiveActivityTargets(liveCfg).length, 2);

  const baseMs = 1796690000 * 1000;
  const workingTask = { uniqueKey: 'claude:w1', app: 'claude', title: 'Live Sync Demo', subtitle: '运行中', state: 'yellow', stateTimestamp: 10 };

  // 1. First active poll -> starts both ActivitySmith (PUT) & PushWard (POST create + PATCH ongoing)
  await notifier.syncLiveIsland([workingTask], liveCfg, new Date(baseMs));
  const asPut = calls.find((c) => c.url.includes('activitysmith.com/api/live-activity/stream/ai-notch-island') && c.method === 'PUT');
  assert.ok(asPut);
  assert.equal(asPut.headers.Authorization, 'Bearer ask_test_key');
  assert.equal(JSON.parse(asPut.body).content_state.value, '🔴0 🟡1 🟢0');

  const pwPatch = calls.find((c) => c.url.includes('api.pushward.app/activities/ai-notch-island') && c.method === 'PATCH');
  assert.ok(pwPatch);
  assert.equal(JSON.parse(pwPatch.body).state, 'ongoing');
  assert.ok(JSON.parse(pwPatch.body).content.state.includes('🔴0 🟡1 🟢0'));

  // 2. Same state 2s later -> NOOP (0 extra calls)
  const countBefore = calls.length;
  await notifier.syncLiveIsland([workingTask], liveCfg, new Date(baseMs + 2000));
  assert.equal(calls.length, countBefore);

  // 3. Idle 0/0/0 waits 5s settle before ending
  await notifier.syncLiveIsland([], liveCfg, new Date(baseMs + 10_000));
  assert.equal(calls.length, countBefore);
  await notifier.syncLiveIsland([], liveCfg, new Date(baseMs + 16_000));
  const asDel = calls.find((c) => c.url.includes('activitysmith.com') && c.method === 'DELETE');
  assert.ok(asDel);
  const pwEnd = calls.filter((c) => c.url.includes('api.pushward.app/activities/') && c.method === 'PATCH').pop();
  assert.equal(JSON.parse(pwEnd.body).state, 'ended');

  // 4. Key validation rejects URLs pasted into API Key field
  assert.ok(prepareLiveActivityRequest('activitysmith', 'https://activitysmith.com', buildLiveIslandSnapshot([]), 'upsert').error);
});

test('computeAdaptiveFrameStride caps 240/360Hz at 120 FPS on AC and locks ~60 FPS on battery/idle with exact integer VSync divisors', () => {
  const { computeAdaptiveFrameStride } = require('../src/core/dockLayout');

  // AC + Active: 1:1 up to 165Hz, capped at 120 FPS on 240Hz (stride 2) & 360Hz (stride 3)
  assert.equal(computeAdaptiveFrameStride(60, { isOnBattery: false, isCalmIdle: false }), 1);
  assert.equal(computeAdaptiveFrameStride(75, { isOnBattery: false, isCalmIdle: false }), 1);
  assert.equal(computeAdaptiveFrameStride(90, { isOnBattery: false, isCalmIdle: false }), 1);
  assert.equal(computeAdaptiveFrameStride(120, { isOnBattery: false, isCalmIdle: false }), 1);
  assert.equal(computeAdaptiveFrameStride(144, { isOnBattery: false, isCalmIdle: false }), 1);
  assert.equal(computeAdaptiveFrameStride(165, { isOnBattery: false, isCalmIdle: false }), 1);
  assert.equal(computeAdaptiveFrameStride(240, { isOnBattery: false, isCalmIdle: false }), 2);
  assert.equal(computeAdaptiveFrameStride(360, { isOnBattery: false, isCalmIdle: false }), 3);

  // Battery or Calm Idle: steady ~60 FPS integer VSync divisors (zero 30fps drops on 60Hz!)
  assert.equal(computeAdaptiveFrameStride(60, { isOnBattery: true, isCalmIdle: false }), 1);
  assert.equal(computeAdaptiveFrameStride(90, { isOnBattery: true, isCalmIdle: false }), 1);
  assert.equal(computeAdaptiveFrameStride(120, { isOnBattery: true, isCalmIdle: false }), 2);
  assert.equal(computeAdaptiveFrameStride(144, { isOnBattery: true, isCalmIdle: false }), 2);
  assert.equal(computeAdaptiveFrameStride(240, { isOnBattery: true, isCalmIdle: false }), 4);
  assert.equal(computeAdaptiveFrameStride(360, { isOnBattery: false, isCalmIdle: true }), 6);
});

test('4-edge traffic-light dockLayout: top/bottom horizontal, left/right vertical, and bottom upward expansion', () => {
  const {
    DOCK_PRESETS,
    computeDockBounds,
    resolveSnapFromPoint,
    getActiveDockPresetId,
    presetToDockPatch,
    isSideDockMode,
    isHorizontalDockMode,
  } = require('../src/core/dockLayout');

  assert.equal(DOCK_PRESETS.length, 9);
  assert.equal(isSideDockMode('leftEdge'), true);
  assert.equal(isSideDockMode('rightEdge'), true);
  assert.equal(isHorizontalDockMode('topEdge'), true);
  assert.equal(isHorizontalDockMode('bottomEdge'), true);

  const wa = { x: 0, y: 0, width: 1920, height: 1040 };

  // Bottom edge snaps cleanly when dragged near taskbar and expands upward flush to bottom
  const snapBottom = resolveSnapFromPoint({ centerX: 960, centerY: 1012, workArea: wa });
  assert.equal(snapBottom.dockMode, 'bottomEdge');
  assert.equal(snapBottom.topAnchorRatio, 0.5);
  assert.equal(getActiveDockPresetId(snapBottom), 'bottomCenter');

  const compactBottom = computeDockBounds({ dockMode: 'bottomEdge', expanded: false, workArea: wa, topAnchorRatio: 0.5 });
  assert.equal(compactBottom.y + compactBottom.height, wa.y + wa.height);

  const expandedBottom = computeDockBounds({ dockMode: 'bottomEdge', expanded: true, workArea: wa, topAnchorRatio: 0.5 });
  assert.equal(expandedBottom.y + expandedBottom.height, wa.y + wa.height);
  assert.ok(expandedBottom.y < compactBottom.y);

  // Left & right edges snap into vertical beacon dimensions
  const snapLeft = resolveSnapFromPoint({ centerX: 28, centerY: 500, workArea: wa });
  assert.equal(snapLeft.dockMode, 'leftEdge');
  const compactLeft = computeDockBounds({ dockMode: 'leftEdge', expanded: false, workArea: wa, sideAnchorRatio: 0.4 });
  assert.ok(compactLeft.height > compactLeft.width);
  assert.equal(compactLeft.x, wa.x);

  const patchBottomRight = presetToDockPatch('bottomRight', wa);
  assert.equal(patchBottomRight.dockMode, 'bottomEdge');
  assert.equal(patchBottomRight.topAnchorRatio, 1.0);
});

test('evaluateLiveDragMagneticState provides approach pull, live 4-edge morph lock, hysteresis stability, and spring glide frames', () => {
  const {
    COMPACT_H_WIN,
    COMPACT_SIDE_WIN,
    evaluateLiveDragMagneticState,
    computeSpringGlideFrames,
  } = require('../src/core/dockLayout');

  const wa = { x: 0, y: 0, width: 1920, height: 1040 };

  // 1. Approach pull zone (~85px from right edge while floating): stays floating, gently tugs right
  const approachRight = evaluateLiveDragMagneticState({ cursorX: 1835, cursorY: 420, workArea: wa, currentPreviewMode: 'floating' });
  assert.equal(approachRight.previewMode, 'floating');
  assert.equal(approachRight.approachingEdge, 'right');
  assert.ok(approachRight.magnetStrength > 0 && approachRight.magnetStrength < 1);

  // 2. Enter right snap zone (<66px): live-morphs into flush vertical rightEdge beacon
  const lockRight = evaluateLiveDragMagneticState({ cursorX: 1875, cursorY: 420, workArea: wa, currentPreviewMode: 'floating' });
  assert.equal(lockRight.previewMode, 'rightEdge');
  assert.equal(lockRight.snappedEdge, 'right');
  assert.equal(lockRight.magnetStrength, 1);
  assert.equal(lockRight.targetBounds.width, COMPACT_SIDE_WIN.width);
  assert.equal(lockRight.targetBounds.x + lockRight.targetBounds.width, wa.width);

  // 3. Hysteresis check: pulling out to 82px (<96px exit) stays cleanly locked on rightEdge rail
  const holdRight = evaluateLiveDragMagneticState({ cursorX: 1838, cursorY: 460, workArea: wa, currentPreviewMode: 'rightEdge' });
  assert.equal(holdRight.previewMode, 'rightEdge');

  // 4. Break free (>96px): releases back to floating horizontal pill
  const breakFree = evaluateLiveDragMagneticState({ cursorX: 1790, cursorY: 460, workArea: wa, currentPreviewMode: 'rightEdge' });
  assert.equal(breakFree.previewMode, 'floating');
  assert.equal(breakFree.targetBounds.width, COMPACT_H_WIN.width);

  // 5. Bottom edge live lock with center detent
  const lockBottom = evaluateLiveDragMagneticState({ cursorX: 966, cursorY: 1005, workArea: wa, currentPreviewMode: 'floating' });
  assert.equal(lockBottom.previewMode, 'bottomEdge');
  assert.equal(lockBottom.dockPatch.topAnchorRatio, 0.5);
  assert.equal(lockBottom.targetBounds.y + lockBottom.targetBounds.height, wa.height);

  // 6. Spring glide frames converge monotonically to exact target bounds
  const frames = computeSpringGlideFrames({ x: 800, y: 400, width: 228, height: 108 }, { x: 1842, y: 380, width: 78, height: 186 }, 10);
  assert.equal(frames.length, 10);
  assert.deepEqual(frames[frames.length - 1], { x: 1842, y: 380, width: 78, height: 186 });
  assert.ok(frames[0].x > 800 && frames[4].x > frames[0].x);
});
