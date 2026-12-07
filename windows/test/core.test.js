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
const { ClaudeHookManager } = require('../src/core/claudeHookManager');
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
  assert.equal(
    deepLinkURL({ app: 'claude', conversationId: 'local_abc-1', state: 'red' }),
    'claude://code/needs-input?session=local_abc-1&source=desktop_action'
  );
  assert.equal(classifyFrontmost('WindowsTerminal', 'claude — AINotchIsland').target, 'claudeTerminal');
  assert.equal(classifyFrontmost('Claude', 'Claude').target, 'claudeDesktop');
  assert.equal(classifyFrontmost('Antigravity', 'Antigravity').target, 'antigravity');
  assert.equal(isClaudeDesktopSessionId('local_123'), true);
  assert.equal(isClaudeDesktopSessionId('5db9a090-a7fb-46b9-9afe-500f2ac5e42b'), false);
  assert.equal(
    tasksMatchingWindowTitle([{ title: 'Fix Auth Flow', projectName: 'AINotchIsland' }], 'PowerShell - AINotchIsland').length,
    1
  );
});
