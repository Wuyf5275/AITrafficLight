'use strict';

const path = require('node:path');
const {
  app,
  BrowserWindow,
  Tray,
  Menu,
  ipcMain,
  screen,
  shell,
  nativeImage,
  clipboard,
  powerMonitor,
  globalShortcut,
} = require('electron');
const { AntigravityMonitor } = require('../core/antigravityMonitor');
const { CodexMonitor } = require('../core/codexMonitor');
const { ClaudeMonitor } = require('../core/claudeMonitor');
const { WorkBuddyMonitor } = require('../core/workBuddyMonitor');
const { CursorMonitor } = require('../core/cursorMonitor');
const { QwenWorkMonitor } = require('../core/qwenWorkMonitor');
const { OpenCodeMonitor } = require('../core/openCodeMonitor');
const { ClineMonitor } = require('../core/clineMonitor');
const { LocalUsageMonitor, formatTokens } = require('../core/localUsageMonitor');
const { RemotePushNotifier, PUSH_CHANNELS, sanitizePushConfig, getActiveTargets, isLiveActivityChannel } = require('../core/remotePushNotifier');
const { ClaudeHookManager } = require('../core/claudeHookManager');
const { StateStore } = require('../core/stateStore');
const { jumpToTask } = require('../core/appJumper');
const { sharedWin32Helper } = require('../core/win32Helper');
const {
  classifyFrontmost,
  queryFrontmostWindowsInfo,
  isClaudeDesktopSessionId,
  tasksMatchingWindowTitle,
} = require('../core/autoReadWatcher');
const { PreferencesStore } = require('./preferences');
const {
  DOCK_PRESETS,
  normalizeDockMode,
  getCompactPillCenterOffset,
  computeDockBounds,
  clampDragPosition,
  resolveSnapFromPoint,
  getActiveDockPresetId,
  presetToDockPatch,
  evaluateLiveDragMagneticState,
  computeSpringGlideFrames,
} = require('../core/dockLayout');

const THEMES = [
  { id: 'minimalCat', menuTitle: '多多（布偶猫皮肤）' },
  { id: 'pixelPet', menuTitle: '银龙娘（GPT 灵感皮肤）' },
  { id: 'mochiGhost', menuTitle: '星狐娘（Gemini 灵感皮肤）' },
  { id: 'appleAura', menuTitle: '焦糖妹（Claude 灵感皮肤）' },
  { id: 'deepseekWhale', menuTitle: '鲸鱼娘（DeepSeek 灵感皮肤）' },
  { id: 'lxjFarmer', menuTitle: '抱鸡场长（老乡鸡品牌皮肤）' },
];

const SUPPORTED_APPS = [
  { id: 'antigravity', label: 'Gemini (AGY)', shortTag: 'Gemini', color: '#8cb8ff' },
  { id: 'codex', label: 'Codex (GPT)', shortTag: 'Codex', color: '#56f0e0' },
  { id: 'claude', label: 'Claude Code', shortTag: 'Claude', color: '#ffb984' },
  { id: 'workbuddy', label: 'WorkBuddy', shortTag: 'WorkBuddy', color: '#73baff' },
  { id: 'cursor', label: 'Cursor', shortTag: 'Cursor', color: '#b38fff' },
  { id: 'qwenwork', label: '千问办公', shortTag: '千问办公', color: '#61adff' },
  { id: 'opencode', label: 'OpenCode', shortTag: 'OpenCode', color: '#52e0a8' },
  { id: 'cline', label: 'Cline / Roo', shortTag: 'Cline/Roo', color: '#ff80b8' },
];

const PREVIEW_MOODS = [
  { id: 'idle', label: '空闲打盹' },
  { id: 'working', label: '进行中干活' },
  { id: 'attention', label: '等你拍板提醒' },
  { id: 'done', label: '已完成庆祝' },
];

const gotSingleLock = app.requestSingleInstanceLock();
if (!gotSingleLock) {
  app.quit();
}

let mainWindow = null;
let tray = null;
let trayIcons = null;
let lastTrayBadgeState = null;
let lastTrayTooltip = '';
let lastTrayMenuSignature = '';
let pollTimer = null;
let currentPollIntervalMs = 0;
let shrinkTimer = null;
let isTransitioningDrawer = false;
let mouseInteractive = false;
const GLOBAL_SHORTCUT_ACCEL = 'Alt+Shift+I';

let prefsStore;
let stateStore;
let hookManager;
let antigravityMonitor;
let codexMonitor;
let claudeMonitor;
let workBuddyMonitor;
let cursorMonitor;
let qwenWorkMonitor;
let openCodeMonitor;
let clineMonitor;
let localUsageMonitor;
let remotePushNotifier;

const EMPTY_USAGE = {
  updatedAtMs: 0,
  todayTotalTokens: 0,
  todayInputTokens: 0,
  todayOutputTokens: 0,
  todayCacheTokens: 0,
  todayEstimatedCostUSD: 0,
  byApp: [],
  contextByTaskKey: {},
  highContextTaskCount: 0,
  codexRateLimits: null,
};

const runtime = {
  tasks: [],
  usageSnapshot: EMPTY_USAGE,
  lastUsagePollAtMs: 0,
  selectedFilter: 'all',
  isDrawerOpen: false,
  isIslandVisible: true,
  isClaudeHookInstalled: false,
  previewMoodOverride: null,
  pokeNonce: 0,
  jumpedTaskKey: null,
  lastUpdatedMs: null,
  stateEpoch: 0,
  isPolling: false,
  pendingRefresh: false,
  greenFirstSeenAt: new Map(),
  frontmostTarget: null,
  activeViewingStartedAt: null,
  floatingAnchorTopCenter: null,
  dragState: null,
  isScreenLocked: false,
  isSystemSuspended: false,
  isOnBattery: false,
  hiddenByFullscreen: false,
  hasOpenPopover: false,
};

function getSupportDir() {
  return path.join(app.getPath('userData'));
}

function getTargetDisplay(prefs) {
  const all = screen.getAllDisplays();
  if (prefs && prefs.dockDisplayId != null) {
    const matched = all.find((d) => d.id === prefs.dockDisplayId);
    if (matched) return matched;
  }
  const mode = normalizeDockMode(prefs && prefs.dockMode);
  if (mode === 'floating') {
    const anchor = runtime.floatingAnchorTopCenter || (prefs && prefs.floatingTopCenter);
    if (anchor && Number.isFinite(anchor.x) && Number.isFinite(anchor.y)) {
      return screen.getDisplayNearestPoint({ x: Math.round(anchor.x), y: Math.round(anchor.y) })
        || screen.getPrimaryDisplay();
    }
  }
  return screen.getPrimaryDisplay();
}

function getDefaultFloatingTopCenter() {
  const display = screen.getPrimaryDisplay();
  const wa = display.workArea;
  return {
    x: Math.round(wa.x + wa.width * 0.5),
    y: wa.y + 44,
  };
}

function computeWindowBounds(expanded) {
  const prefs = prefsStore.getAll();
  const mode = normalizeDockMode(prefs.dockMode);
  const display = getTargetDisplay(prefs);
  const anchor = runtime.floatingAnchorTopCenter || prefs.floatingTopCenter || getDefaultFloatingTopCenter();
  if (mode === 'floating') {
    runtime.floatingAnchorTopCenter = anchor;
  }
  return computeDockBounds({
    dockMode: mode,
    expanded,
    workArea: display.workArea,
    topAnchorRatio: prefs.topAnchorRatio,
    sideAnchorRatio: prefs.sideAnchorRatio,
    floatingTopCenter: anchor,
  });
}

let glideTimer = null;
let dragTrackTimer = null;

function setWindowBoundsSafe(target) {
  if (!mainWindow || mainWindow.isDestroyed() || !target) return;
  const cur = mainWindow.getBounds();
  const sizeChanged = Math.abs(cur.width - target.width) > 0 || Math.abs(cur.height - target.height) > 0;
  if (sizeChanged) {
    // Temporarily allow programmatic resize so Electron never clamps vertical <-> horizontal morphs
    try { mainWindow.setResizable(true); } catch {}
    mainWindow.setBounds(target, false);
    try { mainWindow.setResizable(false); } catch {}
  } else if (cur.x !== target.x || cur.y !== target.y) {
    mainWindow.setPosition(target.x, target.y, false);
  }
}

function stopDragTracker() {
  if (dragTrackTimer) {
    clearInterval(dragTrackTimer);
    dragTrackTimer = null;
  }
}

function stepLiveDrag() {
  if (!mainWindow || mainWindow.isDestroyed() || !runtime.dragState) {
    stopDragTracker();
    return;
  }
  const d = runtime.dragState;
  const cursor = screen.getCursorScreenPoint();
  const display = screen.getDisplayNearestPoint(cursor) || screen.getPrimaryDisplay();
  const live = evaluateLiveDragMagneticState({
    cursorX: cursor.x,
    cursorY: cursor.y,
    workArea: display.workArea,
    currentPreviewMode: d.previewMode,
  });

  setWindowBoundsSafe(live.targetBounds);

  const bucket = Math.round((live.magnetStrength || 0) * 10);
  const previewChanged = live.previewMode !== d.previewMode
    || live.snappedEdge !== d.lastSnappedEdge
    || live.approachingEdge !== d.lastApproachingEdge
    || bucket !== d.lastMagnetBucket;

  d.previewMode = live.previewMode;
  d.lastSnappedEdge = live.snappedEdge;
  d.lastApproachingEdge = live.approachingEdge;
  d.lastMagnetBucket = bucket;
  d.lastDockPatch = live.dockPatch;
  d.lastDisplayId = display.id;

  if (previewChanged && mainWindow.webContents) {
    mainWindow.webContents.send('island:drag-preview', {
      active: true,
      previewMode: live.previewMode,
      snappedEdge: live.snappedEdge,
      approachingEdge: live.approachingEdge,
      magnetStrength: live.magnetStrength,
    });
  }
}

function cancelWindowGlide() {
  if (glideTimer) {
    clearInterval(glideTimer);
    glideTimer = null;
  }
}

function glideWindowToBounds(target, onDone) {
  cancelWindowGlide();
  if (!mainWindow || mainWindow.isDestroyed()) return;
  const current = mainWindow.getBounds();
  const dist = Math.hypot(current.x - target.x, current.y - target.y);
  const sizeChanged = Math.abs(current.width - target.width) > 1 || Math.abs(current.height - target.height) > 1;
  if (dist <= 3 && !sizeChanged) {
    setWindowBoundsSafe(target);
    if (onDone) onDone();
    return;
  }
  const steps = dist > 260 ? 12 : (dist > 80 ? 9 : 6);
  const frames = computeSpringGlideFrames(current, target, steps);
  let idx = 0;
  // Apply final dimensions on frame 0 so horizontal <-> vertical morph starts cleanly with zero frame-size wobble
  const first = frames[0];
  setWindowBoundsSafe(first);
  idx = 1;
  if (idx >= frames.length) {
    if (onDone) onDone();
    return;
  }
  glideTimer = setInterval(() => {
    if (!mainWindow || mainWindow.isDestroyed()) {
      cancelWindowGlide();
      return;
    }
    const f = frames[idx];
    idx += 1;
    if (f) {
      mainWindow.setPosition(f.x, f.y, false);
    }
    if (idx >= frames.length) {
      cancelWindowGlide();
      setWindowBoundsSafe(target);
      if (onDone) onDone();
    }
  }, 14);
}

function applyWindowBounds(expanded, immediate = false) {
  cancelWindowGlide();
  if (!mainWindow || mainWindow.isDestroyed()) return;
  if (!immediate && isTransitioningDrawer) return;
  const target = computeWindowBounds(expanded);
  const current = mainWindow.getBounds();
  if (
    immediate
    || Math.abs(current.x - target.x) > 1
    || Math.abs(current.y - target.y) > 1
    || Math.abs(current.width - target.width) > 1
    || Math.abs(current.height - target.height) > 1
  ) {
    setWindowBoundsSafe(target);
  }
}

function previewTasksForMood(mood) {
  const now = Date.now();
  if (mood === 'idle') return [];
  if (mood === 'working') {
    return [
      {
        uniqueKey: 'preview:antigravity:work-1',
        app: 'antigravity',
        conversationId: 'preview-work-1',
        title: '灵动岛 Windows 版动效与渲染引擎调优',
        subtitle: '正在思考与执行',
        state: 'yellow',
        stateTimestamp: now / 1000,
        updatedAtMs: now - 15000,
        projectName: 'AINotchIsland',
      },
      {
        uniqueKey: 'preview:codex:work-2',
        app: 'codex',
        conversationId: 'preview-work-2',
        title: '重构 SQLite WAL 只读监控管道',
        subtitle: '正在执行任务',
        state: 'yellow',
        stateTimestamp: now / 1000,
        updatedAtMs: now - 45000,
        projectName: 'windows',
      },
    ];
  }
  if (mood === 'attention') {
    return [
      {
        uniqueKey: 'preview:claude:red-1',
        app: 'claude',
        conversationId: 'preview-red-1',
        title: '部署脚本需要执行 Bash 权限审批',
        subtitle: '等待权限审批 (Bash)',
        state: 'red',
        stateTimestamp: now / 1000,
        updatedAtMs: now - 8000,
        projectName: 'AINotchIsland',
      },
      {
        uniqueKey: 'preview:antigravity:work-3',
        app: 'antigravity',
        conversationId: 'preview-work-3',
        title: '自动打包 Windows 便携版 .exe',
        subtitle: '正在思考与执行',
        state: 'yellow',
        stateTimestamp: now / 1000,
        updatedAtMs: now - 30000,
        projectName: 'AINotchIsland',
      },
    ];
  }
  if (mood === 'done') {
    return [
      {
        uniqueKey: 'preview:antigravity:done-1',
        app: 'antigravity',
        conversationId: 'preview-done-1',
        title: '5 款皮肤像素精灵与绕岛巡游已全部就绪',
        subtitle: '已完成，待查看',
        state: 'green',
        stateTimestamp: now / 1000,
        updatedAtMs: now - 12000,
        projectName: 'AINotchIsland',
      },
    ];
  }
  return [];
}

function getDisabledAppSet() {
  const raw = prefsStore ? prefsStore.getAll().disabledApps : [];
  const valid = new Set(SUPPORTED_APPS.map((a) => a.id));
  if (!Array.isArray(raw)) return new Set();
  return new Set(raw.filter((id) => valid.has(id)));
}

function getEnabledAppSet() {
  const disabled = getDisabledAppSet();
  return new Set(SUPPORTED_APPS.map((a) => a.id).filter((id) => !disabled.has(id)));
}

function setDisabledApps(disabledSet) {
  const arr = Array.from(disabledSet).sort();
  prefsStore.update({ disabledApps: arr });
  runtime.stateEpoch += 1;
  const enabled = getEnabledAppSet();
  runtime.tasks = runtime.tasks.filter((t) => enabled.has(t.app));
  const kept = new Set(runtime.tasks.map((t) => t.uniqueKey));
  for (const key of Array.from(runtime.greenFirstSeenAt.keys())) {
    if (!kept.has(key)) runtime.greenFirstSeenAt.delete(key);
  }
  pushStateToRenderer();
  refreshNow(true);
}

function toggleAppEnabled(appId) {
  if (!SUPPORTED_APPS.some((a) => a.id === appId)) return;
  const disabled = getDisabledAppSet();
  if (disabled.has(appId)) disabled.delete(appId);
  else disabled.add(appId);
  setDisabledApps(disabled);
}

function enableAllApps() {
  if (getDisabledAppSet().size === 0) return;
  setDisabledApps(new Set());
}

function getEffectiveTasks() {
  const enabled = getEnabledAppSet();
  if (runtime.previewMoodOverride) {
    return previewTasksForMood(runtime.previewMoodOverride).filter((t) => enabled.has(t.app));
  }
  return runtime.tasks.filter((t) => enabled.has(t.app));
}

function buildStatePayload() {
  const prefs = prefsStore.getAll();
  const disabledApps = Array.from(getDisabledAppSet()).sort();
  const targetDisplay = getTargetDisplay(prefs);
  const displayRefreshHz = Math.max(60, Math.round(Number(targetDisplay && targetDisplay.displayFrequency) || 60));
  return {
    tasks: getEffectiveTasks(),
    selectedFilter: runtime.selectedFilter,
    isDrawerOpen: runtime.isDrawerOpen,
    isIslandVisible: runtime.isIslandVisible,
    isClaudeHookInstalled: runtime.isClaudeHookInstalled,
    previewMoodOverride: runtime.previewMoodOverride,
    pokeNonce: runtime.pokeNonce,
    jumpedTaskKey: runtime.jumpedTaskKey,
    lastUpdatedMs: runtime.lastUpdatedMs,
    theme: prefs.theme,
    dockMode: normalizeDockMode(prefs.dockMode),
    topAnchorRatio: typeof prefs.topAnchorRatio === 'number' ? prefs.topAnchorRatio : 0.5,
    sideAnchorRatio: typeof prefs.sideAnchorRatio === 'number' ? prefs.sideAnchorRatio : 0.32,
    activeDockPreset: getActiveDockPresetId(prefs),
    dockPresets: DOCK_PRESETS,
    hoverToExpand: prefs.hoverToExpand,
    autoReadGreen: prefs.autoReadGreen,
    hideOnFullscreen: prefs.hideOnFullscreen !== false,
    soundAlerts: Boolean(prefs.soundAlerts),
    globalShortcutEnabled: prefs.globalShortcutEnabled !== false,
    isAnimationPaused: runtime.isScreenLocked || runtime.isSystemSuspended || runtime.hiddenByFullscreen,
    isOnBattery: Boolean(runtime.isOnBattery),
    displayRefreshHz,
    disabledApps,
    supportedApps: SUPPORTED_APPS,
    usageSnapshot: runtime.usageSnapshot,
    dailyTokenBudget: Math.max(0, Number(prefs.dailyTokenBudget) || 0),
    remotePush: sanitizePushConfig(prefs.remotePush),
    pushChannels: PUSH_CHANNELS,
    platform: process.platform,
  };
}

function pushStateToRenderer() {
  if (mainWindow && !mainWindow.isDestroyed() && mainWindow.webContents) {
    mainWindow.webContents.send('island:state', buildStatePayload());
  }
  rebuildTrayMenu();
}

function setDrawerOpen(open, filter, pinned = false) {
  if (filter) {
    runtime.selectedFilter = filter;
  }
  if (shrinkTimer) {
    clearTimeout(shrinkTimer);
    shrinkTimer = null;
  }

  if (open) {
    if (runtime.hiddenByFullscreen) {
      runtime.hiddenByFullscreen = false;
    }
    if (!runtime.isIslandVisible) {
      runtime.isIslandVisible = true;
      mainWindow.showInactive();
    } else if (mainWindow && !mainWindow.isDestroyed() && !mainWindow.isVisible()) {
      mainWindow.showInactive();
    }
    if (!runtime.isDrawerOpen) {
      isTransitioningDrawer = true;
      applyWindowBounds(true, true);
      runtime.isDrawerOpen = true;
      if (pinned && mainWindow && !mainWindow.isDestroyed()) {
        mainWindow.focus();
      }
      pushStateToRenderer();
      setTimeout(() => {
        isTransitioningDrawer = false;
      }, 60);
    } else {
      if (pinned && mainWindow && !mainWindow.isDestroyed()) {
        mainWindow.focus();
      }
      pushStateToRenderer();
    }
  } else {
    runtime.hasOpenPopover = false;
    if (!runtime.isDrawerOpen) {
      pushStateToRenderer();
      return;
    }
    isTransitioningDrawer = true;
    runtime.isDrawerOpen = false;
    pushStateToRenderer();
    shrinkTimer = setTimeout(() => {
      shrinkTimer = null;
      isTransitioningDrawer = false;
      if (!runtime.isDrawerOpen) {
        applyWindowBounds(false, true);
      }
    }, 250);
  }
}

function tasksEqual(a, b) {
  if (a.length !== b.length) return false;
  for (let i = 0; i < a.length; i += 1) {
    const x = a[i];
    const y = b[i];
    if (
      x.uniqueKey !== y.uniqueKey
      || x.state !== y.state
      || x.title !== y.title
      || x.subtitle !== y.subtitle
      || x.stateTimestamp !== y.stateTimestamp
    ) {
      return false;
    }
  }
  return true;
}

async function evaluateForegroundAndAutoRead(now) {
  const nowMs = now.getTime();
  const currentGreenKeys = new Set(runtime.tasks.filter((t) => t.state === 'green').map((t) => t.uniqueKey));
  for (const k of Array.from(runtime.greenFirstSeenAt.keys())) {
    if (!currentGreenKeys.has(k)) runtime.greenFirstSeenAt.delete(k);
  }
  for (const k of currentGreenKeys) {
    if (!runtime.greenFirstSeenAt.has(k)) runtime.greenFirstSeenAt.set(k, nowMs);
  }

  const prefs = prefsStore.getAll();
  const wantsAutoRead = Boolean(prefs.autoReadGreen && !runtime.previewMoodOverride && currentGreenKeys.size > 0);
  const wantsFullscreenGuard = Boolean(
    process.platform === 'win32'
    && prefs.hideOnFullscreen !== false
    && runtime.isIslandVisible
    && !runtime.isDrawerOpen
    && !runtime.dragState
    && !runtime.hasOpenPopover
  );

  if (runtime.isScreenLocked || runtime.isSystemSuspended || (!wantsAutoRead && !wantsFullscreenGuard)) {
    if (!wantsFullscreenGuard && runtime.hiddenByFullscreen && !runtime.isScreenLocked && !runtime.isSystemSuspended) {
      runtime.hiddenByFullscreen = false;
      if (runtime.isIslandVisible && mainWindow && !mainWindow.isDestroyed()) {
        applyWindowBounds(runtime.isDrawerOpen, true);
        mainWindow.showInactive();
      }
      pushStateToRenderer();
    }
    return;
  }

  const fg = await queryFrontmostWindowsInfo({ excludePid: process.pid });
  if (!fg) return;

  if (wantsFullscreenGuard) {
    if (fg.isFullscreen && !runtime.hiddenByFullscreen) {
      runtime.hiddenByFullscreen = true;
      if (mainWindow && !mainWindow.isDestroyed()) {
        mainWindow.hide();
      }
      pushStateToRenderer();
    } else if (!fg.isFullscreen && runtime.hiddenByFullscreen) {
      runtime.hiddenByFullscreen = false;
      if (runtime.isIslandVisible && mainWindow && !mainWindow.isDestroyed()) {
        applyWindowBounds(runtime.isDrawerOpen, true);
        mainWindow.showInactive();
      }
      pushStateToRenderer();
    }
  }

  if (!wantsAutoRead) return;

  const detected = classifyFrontmost(fg.processName, fg.windowTitle);
  const targetKey = detected ? detected.target : null;
  if (targetKey !== runtime.frontmostTarget) {
    runtime.frontmostTarget = targetKey;
    runtime.activeViewingStartedAt = targetKey ? nowMs : null;
  }
  if (!detected) return;

  if (fg.idleSeconds > 25) {
    runtime.activeViewingStartedAt = null;
    return;
  }
  if (!runtime.activeViewingStartedAt) {
    runtime.activeViewingStartedAt = nowMs;
    return;
  }

  const greenForApp = runtime.tasks.filter((task) => {
    if (task.state !== 'green' || task.app !== detected.app) return false;
    if (detected.target === 'claudeTerminal') return !isClaudeDesktopSessionId(task.conversationId);
    if (detected.target === 'claudeDesktop') return isClaudeDesktopSessionId(task.conversationId);
    return true;
  });
  if (greenForApp.length === 0) return;

  const toMarkRead = [];
  const viewStart = runtime.activeViewingStartedAt;

  if (detected.target === 'claudeTerminal') {
    const winTitle = detected.windowTitle || '';
    if (!winTitle) return;
    const matched = tasksMatchingWindowTitle(greenForApp, winTitle);
    const candidates = matched.length > 0
      ? matched
      : (winTitle.toLowerCase().includes('claude') ? greenForApp : []);
    const dwellMs = matched.length > 0 || greenForApp.length === 1 ? 2000 : 3500;
    for (const t of candidates) {
      const effStart = Math.max(viewStart, runtime.greenFirstSeenAt.get(t.uniqueKey) || nowMs);
      if (nowMs - effStart >= dwellMs) toMarkRead.push(t);
    }
  } else if (greenForApp.length === 1) {
    const t = greenForApp[0];
    const effStart = Math.max(viewStart, runtime.greenFirstSeenAt.get(t.uniqueKey) || nowMs);
    if (nowMs - effStart >= 2000) toMarkRead.push(t);
  } else {
    const matched = tasksMatchingWindowTitle(greenForApp, detected.windowTitle || '');
    const candidates = matched.length > 0 ? matched : greenForApp;
    const dwellMs = matched.length > 0 ? 2000 : 3500;
    for (const t of candidates) {
      const effStart = Math.max(viewStart, runtime.greenFirstSeenAt.get(t.uniqueKey) || nowMs);
      if (nowMs - effStart >= dwellMs) toMarkRead.push(t);
    }
  }

  if (toMarkRead.length === 0) return;
  runtime.stateEpoch += 1;
  const clearKeys = new Set(toMarkRead.map((t) => t.uniqueKey));
  for (const t of toMarkRead) {
    stateStore.markRead(t, now);
    runtime.greenFirstSeenAt.delete(t.uniqueKey);
  }
  runtime.tasks = runtime.tasks.filter((t) => !clearKeys.has(t.uniqueKey));
  pushStateToRenderer();
}

async function refreshNow(forceUsage = false) {
  if (runtime.isPolling) {
    runtime.pendingRefresh = true;
    return;
  }
  runtime.isPolling = true;
  runtime.pendingRefresh = false;
  const pollEpoch = runtime.stateEpoch;

  try {
    const now = new Date();
    const nowMs = now.getTime();
    const enabledApps = getEnabledAppSet();
    const observed = [];
    if (enabledApps.has('antigravity')) observed.push(...antigravityMonitor.poll(now));
    if (enabledApps.has('codex')) observed.push(...codexMonitor.poll(now));
    if (enabledApps.has('claude')) observed.push(...claudeMonitor.poll(now));
    if (enabledApps.has('workbuddy')) observed.push(...workBuddyMonitor.poll(now));
    if (enabledApps.has('cursor')) observed.push(...cursorMonitor.poll(now));
    if (enabledApps.has('qwenwork')) observed.push(...qwenWorkMonitor.poll(now));
    if (enabledApps.has('opencode')) observed.push(...openCodeMonitor.poll(now));
    if (enabledApps.has('cline')) observed.push(...clineMonitor.poll(now));
    const reconciled = stateStore.reconcile(observed);

    let usageChanged = false;
    if (localUsageMonitor && (forceUsage || !runtime.lastUsagePollAtMs || (nowMs - runtime.lastUsagePollAtMs) >= 15_000)) {
      const nextUsage = localUsageMonitor.poll({ enabledApps, now });
      runtime.lastUsagePollAtMs = nowMs;
      const prevSig = `${runtime.usageSnapshot.todayTotalTokens}|${runtime.usageSnapshot.highContextTaskCount}|${runtime.usageSnapshot.byApp.length}`;
      const nextSig = `${nextUsage.todayTotalTokens}|${nextUsage.highContextTaskCount}|${nextUsage.byApp.length}`;
      runtime.usageSnapshot = nextUsage;
      if (prevSig !== nextSig) usageChanged = true;
    }

    if (runtime.stateEpoch !== pollEpoch) {
      runtime.isPolling = false;
      runtime.pendingRefresh = false;
      setImmediate(() => refreshNow(forceUsage));
      return;
    }

    const changed = !tasksEqual(runtime.tasks, reconciled);
    if (changed || usageChanged) {
      runtime.tasks = reconciled;
      runtime.lastUpdatedMs = nowMs;
      pushStateToRenderer();
    } else if (runtime.lastUpdatedMs === null) {
      runtime.lastUpdatedMs = nowMs;
      pushStateToRenderer();
    }

    if (remotePushNotifier && !runtime.previewMoodOverride) {
      const pushCfg = sanitizePushConfig(prefsStore.getAll().remotePush);
      let idleSec = 0;
      try {
        idleSec = powerMonitor.getSystemIdleTime();
      } catch {}
      const pending = remotePushNotifier.extractMessagesToPush(reconciled, pushCfg, idleSec, now);
      for (const msg of pending) {
        remotePushNotifier.sendAll(pushCfg, msg).catch(() => {});
      }
      remotePushNotifier.syncLiveIsland(reconciled, pushCfg, now).catch(() => {});
    }

    await evaluateForegroundAndAutoRead(now);
  } catch (err) {
    console.error('[AINotchIsland] Poll error:', err);
  } finally {
    runtime.isPolling = false;
    if (runtime.pendingRefresh) {
      runtime.pendingRefresh = false;
      setImmediate(refreshNow);
    }
  }
}

function markReadByKey(uniqueKey) {
  if (runtime.previewMoodOverride) {
    runtime.previewMoodOverride = null;
    pushStateToRenderer();
    return;
  }
  const task = runtime.tasks.find((t) => t.uniqueKey === uniqueKey);
  if (!task) return;
  runtime.stateEpoch += 1;
  stateStore.markRead(task, new Date());
  runtime.greenFirstSeenAt.delete(uniqueKey);
  runtime.tasks = runtime.tasks.filter((t) => t.uniqueKey !== uniqueKey);
  pushStateToRenderer();
  refreshNow(true);
}

function markAllGreenRead() {
  if (runtime.previewMoodOverride) {
    runtime.previewMoodOverride = null;
    pushStateToRenderer();
    return;
  }
  runtime.stateEpoch += 1;
  stateStore.markAllGreenRead(runtime.tasks, new Date());
  runtime.greenFirstSeenAt.clear();
  runtime.tasks = runtime.tasks.filter((t) => t.state !== 'green');
  pushStateToRenderer();
  refreshNow(true);
}

function setDockPreset(presetId) {
  const prefs = prefsStore.getAll();
  const display = getTargetDisplay(prefs);
  const patch = presetToDockPatch(presetId, display.workArea);
  if (patch.floatingTopCenter) {
    runtime.floatingAnchorTopCenter = patch.floatingTopCenter;
  }
  prefsStore.update({ ...patch, dockDisplayId: display.id });
  if (!runtime.isIslandVisible && mainWindow && !mainWindow.isDestroyed()) {
    runtime.isIslandVisible = true;
    mainWindow.showInactive();
  }
  pushStateToRenderer();
  const target = computeWindowBounds(runtime.isDrawerOpen);
  if (!runtime.isDrawerOpen) {
    glideWindowToBounds(target, () => {
      if (mainWindow && !mainWindow.isDestroyed() && mainWindow.webContents) {
        mainWindow.webContents.send('island:snap-settle', { dockMode: normalizeDockMode(patch.dockMode) });
      }
    });
  } else {
    applyWindowBounds(true, true);
  }
}

function cycleDockMode() {
  const active = getActiveDockPresetId(prefsStore.getAll());
  const order = ['topCenter', 'rightEdge', 'bottomCenter', 'leftEdge', 'floating'];
  const idx = order.indexOf(active);
  const nextPreset = order[(idx + 1) % order.length];
  setDockPreset(nextPreset);
}

function resetFloatingPosition() {
  const primary = screen.getPrimaryDisplay();
  const pt = getDefaultFloatingTopCenter();
  runtime.floatingAnchorTopCenter = pt;
  prefsStore.update({
    dockMode: 'topEdge',
    topAnchorRatio: 0.5,
    sideAnchorRatio: 0.36,
    dockDisplayId: primary.id,
    floatingTopCenter: pt,
  });
  if (!runtime.isIslandVisible && mainWindow && !mainWindow.isDestroyed()) {
    runtime.isIslandVisible = true;
    mainWindow.showInactive();
  }
  pushStateToRenderer();
  const target = computeWindowBounds(runtime.isDrawerOpen);
  if (!runtime.isDrawerOpen) {
    glideWindowToBounds(target, () => {
      if (mainWindow && !mainWindow.isDestroyed() && mainWindow.webContents) {
        mainWindow.webContents.send('island:snap-settle', { dockMode: 'topEdge' });
      }
    });
  } else {
    applyWindowBounds(true, true);
  }
}

function toggleIslandVisibility() {
  if (!mainWindow || mainWindow.isDestroyed()) return;
  if (runtime.isIslandVisible) {
    setDrawerOpen(false);
    runtime.isIslandVisible = false;
    mainWindow.hide();
  } else {
    runtime.isIslandVisible = true;
    applyWindowBounds(runtime.isDrawerOpen, true);
    mainWindow.showInactive();
  }
  pushStateToRenderer();
}

function buildTrayIconVariants(iconPath) {
  const base = nativeImage.createFromPath(iconPath).resize({ width: 20, height: 20 });
  const size = base.getSize();
  const baseBitmap = base.toBitmap();
  const variants = { idle: base };

  if (!baseBitmap || baseBitmap.length < size.width * size.height * 4) {
    variants.yellow = base;
    variants.green = base;
    variants.red = base;
    return variants;
  }

  const dotColors = {
    red: [92, 84, 255], // BGRA: #ff545c
    green: [143, 222, 56], // BGRA: #38de8f
    yellow: [61, 194, 252], // BGRA: #fcc23d
  };

  for (const [key, [b, g, r]] of Object.entries(dotColors)) {
    const buf = Buffer.from(baseBitmap);
    const cx = size.width - 4.5;
    const cy = size.height - 4.5;
    const outerR = 4.2;
    const innerR = 3.0;
    for (let y = 0; y < size.height; y += 1) {
      for (let x = 0; x < size.width; x += 1) {
        const dist = Math.hypot(x - cx, y - cy);
        if (dist <= outerR) {
          const offset = (y * size.width + x) * 4;
          if (dist <= innerR) {
            buf[offset] = b;
            buf[offset + 1] = g;
            buf[offset + 2] = r;
            buf[offset + 3] = 255;
          } else {
            buf[offset] = 18;
            buf[offset + 1] = 18;
            buf[offset + 2] = 24;
            buf[offset + 3] = 240;
          }
        }
      }
    }
    variants[key] = nativeImage.createFromBitmap(buf, { width: size.width, height: size.height });
  }
  return variants;
}

function serializeMenuSignature(items) {
  return JSON.stringify(items.map((item) => ({
    t: item.type || 'normal',
    l: item.label || '',
    c: Boolean(item.checked),
    e: item.enabled !== false,
    s: item.submenu ? serializeMenuSignature(item.submenu) : undefined,
  })));
}

function syncGlobalShortcut() {
  if (!prefsStore) return;
  try {
    globalShortcut.unregister(GLOBAL_SHORTCUT_ACCEL);
  } catch {}
  if (prefsStore.getAll().globalShortcutEnabled === false) return;
  try {
    globalShortcut.register(GLOBAL_SHORTCUT_ACCEL, () => {
      if (!mainWindow || mainWindow.isDestroyed()) return;
      if (!runtime.isIslandVisible || runtime.hiddenByFullscreen) {
        runtime.hiddenByFullscreen = false;
        runtime.isIslandVisible = true;
        setDrawerOpen(true, undefined, true);
        return;
      }
      setDrawerOpen(!runtime.isDrawerOpen, undefined, !runtime.isDrawerOpen);
    });
  } catch {}
}

function schedulePollTimer() {
  if (pollTimer) {
    clearInterval(pollTimer);
    pollTimer = null;
    currentPollIntervalMs = 0;
  }
  if (runtime.isSystemSuspended) return;
  const intervalMs = runtime.isScreenLocked ? 3500 : 1500;
  currentPollIntervalMs = intervalMs;
  pollTimer = setInterval(refreshNow, intervalMs);
}

function rebuildTrayMenu(force = false) {
  if (!tray) return;
  const prefs = prefsStore.getAll();
  const effective = getEffectiveTasks();
  const redCount = effective.filter((t) => t.state === 'red').length;
  const greenCount = effective.filter((t) => t.state === 'green').length;
  const yellowCount = effective.filter((t) => t.state === 'yellow').length;
  const alertCount = redCount + greenCount;

  const badgeState = redCount > 0 ? 'red' : (greenCount > 0 ? 'green' : (yellowCount > 0 ? 'yellow' : 'idle'));
  if (trayIcons && (force || badgeState !== lastTrayBadgeState)) {
    lastTrayBadgeState = badgeState;
    tray.setImage(trayIcons[badgeState] || trayIcons.idle);
  }

  const nextTooltip = alertCount > 0
    ? `AI 灵动岛 · ${redCount} 待处理 / ${greenCount} 已完成 / ${yellowCount} 进行中`
    : (yellowCount > 0 ? `AI 灵动岛 · ${yellowCount} 个任务进行中` : 'AI 灵动岛 · 空闲守护中');
  if (force || nextTooltip !== lastTrayTooltip) {
    lastTrayTooltip = nextTooltip;
    tray.setToolTip(nextTooltip);
  }

  const loginEnabled = (() => {
    try {
      return app.getLoginItemSettings().openAtLogin;
    } catch {
      return false;
    }
  })();

  const template = [
    {
      label: runtime.isIslandVisible ? '隐藏 AI 灵动岛' : '显示 AI 灵动岛',
      click: () => toggleIslandVisibility(),
    },
    {
      label: runtime.isDrawerOpen ? '收起灵动岛面板' : '展开灵动岛面板',
      click: () => setDrawerOpen(!runtime.isDrawerOpen),
    },
    { type: 'separator' },
    {
      label: '切换皮肤',
      submenu: THEMES.map((t) => ({
        label: t.menuTitle,
        type: 'radio',
        checked: prefs.theme === t.id,
        click: () => {
          prefsStore.update({ theme: t.id });
          pushStateToRenderer();
        },
      })),
    },
    {
      label: (() => {
        const disabled = getDisabledAppSet();
        if (disabled.size === 0) return '监控平台：全量';
        const enabledCount = SUPPORTED_APPS.length - disabled.size;
        return `监控平台：${enabledCount === 0 ? '未选' : `${enabledCount}/${SUPPORTED_APPS.length}`}`;
      })(),
      submenu: [
        {
          label: '全量平台（全部监控）',
          type: 'checkbox',
          checked: getDisabledAppSet().size === 0,
          click: () => enableAllApps(),
        },
        {
          label: '全不选（暂停监控）',
          type: 'checkbox',
          checked: getDisabledAppSet().size >= SUPPORTED_APPS.length,
          click: () => setDisabledApps(new Set(SUPPORTED_APPS.map((a) => a.id))),
        },
        { type: 'separator' },
        ...SUPPORTED_APPS.map((a) => ({
          label: a.label,
          type: 'checkbox',
          checked: !getDisabledAppSet().has(a.id),
          click: () => toggleAppEnabled(a.id),
        })),
      ],
    },
    {
      label: (() => {
        const totalTxt = formatTokens(runtime.usageSnapshot.todayTotalTokens);
        const budget = Math.max(0, Number(prefs.dailyTokenBudget) || 0);
        if (budget > 0) {
          const pct = Math.round((runtime.usageSnapshot.todayTotalTokens / budget) * 100);
          return `今日用量：${totalTxt}（预算 ${pct}%）`;
        }
        return `今日用量：${totalTxt}`;
      })(),
      submenu: [
        { label: '关闭每日预算提醒（仅统计）', limit: 0 },
        { label: '每日提醒阈值：5M tokens', limit: 5_000_000 },
        { label: '每日提醒阈值：10M tokens', limit: 10_000_000 },
        { label: '每日提醒阈值：20M tokens', limit: 20_000_000 },
        { label: '每日提醒阈值：50M tokens', limit: 50_000_000 },
      ].map((entry) => ({
        label: entry.label,
        type: 'radio',
        checked: (Number(prefs.dailyTokenBudget) || 0) === entry.limit,
        click: () => {
          prefsStore.update({ dailyTokenBudget: entry.limit });
          pushStateToRenderer();
          refreshNow(true);
        },
      })),
    },
    {
      label: (() => {
        const pushCfg = sanitizePushConfig(prefs.remotePush);
        const targets = getActiveTargets(pushCfg);
        if (pushCfg.enabled && targets.length > 0) {
          const names = targets.map((t) => {
            const ch = PUSH_CHANNELS.find((c) => c.id === t.channel);
            return ch ? ch.shortName : t.channel;
          });
          return `手机/手表推送：已开启（${names.join(' + ')}）`;
        }
        return '手机/手表推送联动（Bark / 钉钉 / 飞书 / 企微）...';
      })(),
      click: () => {
        setDrawerOpen(true, undefined, true);
        setTimeout(() => {
          if (mainWindow && !mainWindow.isDestroyed()) {
            mainWindow.webContents.send('island:open-push-settings');
          }
        }, 100);
      },
    },
    {
      label: runtime.previewMoodOverride ? `试看动画效果（预览中）` : '试看动画效果',
      submenu: [
        {
          label: '真实实时监控',
          type: 'radio',
          checked: runtime.previewMoodOverride === null,
          click: () => {
            runtime.previewMoodOverride = null;
            pushStateToRenderer();
          },
        },
        { type: 'separator' },
        ...PREVIEW_MOODS.map((m) => ({
          label: m.label,
          type: 'radio',
          checked: runtime.previewMoodOverride === m.id,
          click: () => {
            runtime.previewMoodOverride = m.id;
            if (!runtime.isIslandVisible && mainWindow) {
              runtime.isIslandVisible = true;
              mainWindow.showInactive();
            }
            pushStateToRenderer();
          },
        })),
      ],
    },
    { type: 'separator' },
    {
      label: (() => {
        const activePreset = getActiveDockPresetId(prefs);
        const found = DOCK_PRESETS.find((p) => p.id === activePreset);
        return `停靠位置：${found ? found.label : '顶部居中'}`;
      })(),
      submenu: [
        ...DOCK_PRESETS.map((p) => ({
          label: p.label,
          type: 'radio',
          checked: getActiveDockPresetId(prefs) === p.id,
          click: () => setDockPreset(p.id),
        })),
        { type: 'separator' },
        { label: '重置到主屏顶部居中', click: () => resetFloatingPosition() },
      ],
    },
    {
      label: '鼠标滑入自动展开',
      type: 'checkbox',
      checked: prefs.hoverToExpand,
      click: () => {
        prefsStore.update({ hoverToExpand: !prefs.hoverToExpand });
        pushStateToRenderer();
      },
    },
    {
      label: '看完自动消除绿色提醒',
      type: 'checkbox',
      checked: prefs.autoReadGreen,
      click: () => {
        prefsStore.update({ autoReadGreen: !prefs.autoReadGreen });
        pushStateToRenderer();
      },
    },
    {
      label: '全屏应用时自动隐藏',
      type: 'checkbox',
      checked: prefs.hideOnFullscreen !== false,
      click: () => {
        const nextVal = !(prefs.hideOnFullscreen !== false);
        prefsStore.update({ hideOnFullscreen: nextVal });
        if (!nextVal && runtime.hiddenByFullscreen) {
          runtime.hiddenByFullscreen = false;
          if (runtime.isIslandVisible && mainWindow && !mainWindow.isDestroyed()) {
            applyWindowBounds(runtime.isDrawerOpen, true);
            mainWindow.showInactive();
          }
        }
        pushStateToRenderer();
      },
    },
    {
      label: '提示音提醒（审批 / 完成）',
      type: 'checkbox',
      checked: Boolean(prefs.soundAlerts),
      click: () => {
        prefsStore.update({ soundAlerts: !prefs.soundAlerts });
        pushStateToRenderer();
      },
    },
    {
      label: `全局快捷键 (${GLOBAL_SHORTCUT_ACCEL})`,
      type: 'checkbox',
      checked: prefs.globalShortcutEnabled !== false,
      click: () => {
        const nextVal = !(prefs.globalShortcutEnabled !== false);
        prefsStore.update({ globalShortcutEnabled: nextVal });
        syncGlobalShortcut();
        pushStateToRenderer();
      },
    },
    { type: 'separator' },
    {
      label: greenCount > 0 ? `全部已完成标为已读 (${greenCount})` : '全部已完成标为已读',
      enabled: greenCount > 0,
      click: () => markAllGreenRead(),
    },
    {
      label: '启用 Claude Code 实时审批 Hook',
      type: 'checkbox',
      checked: runtime.isClaudeHookInstalled,
      click: () => {
        try {
          if (hookManager.isInstalled()) hookManager.uninstall();
          else hookManager.install();
        } catch (err) {
          console.error('[AINotchIsland] Hook toggle error:', err);
        }
        runtime.isClaudeHookInstalled = hookManager.isInstalled();
        pushStateToRenderer();
      },
    },
    {
      label: '开机自动启动',
      type: 'checkbox',
      checked: loginEnabled,
      click: () => {
        try {
          app.setLoginItemSettings({ openAtLogin: !loginEnabled });
        } catch {}
        rebuildTrayMenu(true);
      },
    },
    {
      label: '打开配置与数据目录',
      click: () => {
        try {
          shell.openPath(getSupportDir());
        } catch {}
      },
    },
    { type: 'separator' },
    {
      label: '退出 AI 灵动岛',
      click: () => app.quit(),
    },
  ];

  const sig = serializeMenuSignature(template);
  if (force || sig !== lastTrayMenuSignature) {
    lastTrayMenuSignature = sig;
    tray.setContextMenu(Menu.buildFromTemplate(template));
  }
}

function createWindow() {
  const initialBounds = computeWindowBounds(false);
  mainWindow = new BrowserWindow({
    x: initialBounds.x,
    y: initialBounds.y,
    width: initialBounds.width,
    height: initialBounds.height,
    frame: false,
    transparent: true,
    backgroundColor: '#00000000',
    hasShadow: false,
    resizable: false,
    movable: true,
    minimizable: false,
    maximizable: false,
    fullscreenable: false,
    skipTaskbar: true,
    alwaysOnTop: true,
    focusable: true,
    acceptFirstMouse: true,
    show: false,
    webPreferences: {
      preload: path.join(__dirname, 'preload.js'),
      contextIsolation: true,
      nodeIntegration: false,
      backgroundThrottling: false,
    },
  });

  mainWindow.setAlwaysOnTop(true, 'screen-saver');
  mainWindow.setVisibleOnAllWorkspaces(true, { visibleOnFullScreen: true });
  const initialMode = normalizeDockMode(prefsStore.getAll().dockMode);
  if (initialMode === 'leftEdge' || initialMode === 'rightEdge') {
    mouseInteractive = true;
    mainWindow.setIgnoreMouseEvents(false);
  } else {
    mouseInteractive = false;
    mainWindow.setIgnoreMouseEvents(true, { forward: true });
  }

  mainWindow.loadFile(path.join(__dirname, '..', 'renderer', 'index.html'));

  mainWindow.once('ready-to-show', () => {
    if (runtime.isIslandVisible) {
      mainWindow.showInactive();
    }
    pushStateToRenderer();
  });

  mainWindow.on('blur', () => {
    if (runtime.isDrawerOpen && !runtime.hasOpenPopover) {
      setDrawerOpen(false);
    }
  });

  mainWindow.on('closed', () => {
    mainWindow = null;
  });
}

function createTray() {
  const iconPath = path.join(__dirname, '..', '..', 'assets', 'tray-icon.png');
  trayIcons = buildTrayIconVariants(iconPath);
  tray = new Tray(trayIcons.idle);
  tray.on('click', () => {
    if (!runtime.isIslandVisible || runtime.hiddenByFullscreen) {
      runtime.hiddenByFullscreen = false;
      runtime.isIslandVisible = true;
      setDrawerOpen(true, undefined, true);
    } else {
      setDrawerOpen(!runtime.isDrawerOpen, undefined, true);
    }
  });
  rebuildTrayMenu(true);
}

function registerIPC() {
  ipcMain.handle('island:get-state', () => buildStatePayload());

  ipcMain.on('island:set-mouse-interactive', (_ev, interactive) => {
    if (!mainWindow || mainWindow.isDestroyed()) return;
    // Never turn click-through back on mid-drag
    const desired = runtime.dragState ? true : Boolean(interactive);
    if (mouseInteractive === desired) return;
    mouseInteractive = desired;
    if (desired) {
      mainWindow.setIgnoreMouseEvents(false);
    } else {
      mainWindow.setIgnoreMouseEvents(true, { forward: true });
    }
  });

  ipcMain.on('island:set-drawer-open', (_ev, { open, filter, pinned }) => {
    setDrawerOpen(open, filter, Boolean(pinned));
  });

  ipcMain.on('island:set-popover-open', (_ev, open) => {
    runtime.hasOpenPopover = Boolean(open);
  });

  ipcMain.on('island:select-theme', (_ev, theme) => {
    if (!THEMES.some((t) => t.id === theme)) return;
    prefsStore.update({ theme });
    pushStateToRenderer();
  });

  ipcMain.on('island:select-filter', (_ev, filter) => {
    runtime.selectedFilter = filter;
    pushStateToRenderer();
  });

  ipcMain.on('island:toggle-app-enabled', (_ev, appId) => {
    toggleAppEnabled(appId);
  });

  ipcMain.on('island:enable-all-apps', () => {
    enableAllApps();
  });

  ipcMain.on('island:set-disabled-apps', (_ev, disabledList) => {
    const valid = new Set(SUPPORTED_APPS.map((a) => a.id));
    const next = new Set(
      (Array.isArray(disabledList) ? disabledList : []).filter((id) => valid.has(id))
    );
    setDisabledApps(next);
  });

  ipcMain.on('island:jump-task', async (_ev, uniqueKey) => {
    const effective = getEffectiveTasks();
    const task = effective.find((t) => t.uniqueKey === uniqueKey);
    if (!task) return;
    runtime.jumpedTaskKey = uniqueKey;
    pushStateToRenderer();
    setTimeout(() => {
      if (runtime.jumpedTaskKey === uniqueKey) {
        runtime.jumpedTaskKey = null;
        pushStateToRenderer();
      }
    }, 1200);

    if (runtime.previewMoodOverride) return;
    await jumpToTask(task, (url) => shell.openExternal(url));
    if (prefsStore.getAll().autoReadGreen && task.state === 'green') {
      markReadByKey(uniqueKey);
    }
  });

  ipcMain.on('island:mark-read', (_ev, uniqueKey) => {
    markReadByKey(uniqueKey);
  });

  ipcMain.on('island:mark-all-green-read', () => {
    markAllGreenRead();
  });

  ipcMain.on('island:set-daily-token-budget', (_ev, tokens) => {
    const clamped = Math.max(0, Math.round(Number(tokens) || 0));
    prefsStore.update({ dailyTokenBudget: clamped });
    pushStateToRenderer();
    refreshNow(true);
  });

  ipcMain.on('island:save-remote-push', (_ev, rawCfg) => {
    const prev = sanitizePushConfig(prefsStore.getAll().remotePush);
    const next = sanitizePushConfig(rawCfg);
    prefsStore.update({ remotePush: next });
    if (remotePushNotifier && !prev.enabled && next.enabled) {
      remotePushNotifier.resetTracking();
    }
    if (remotePushNotifier && !runtime.previewMoodOverride) {
      remotePushNotifier.syncLiveIsland(runtime.tasks, next, new Date()).catch(() => {});
    }
    pushStateToRenderer();
  });

  ipcMain.handle('island:send-test-push', async (_ev, rawCfg) => {
    const cfg = sanitizePushConfig(rawCfg || prefsStore.getAll().remotePush);
    if (isLiveActivityChannel(cfg.channel)) {
      return remotePushNotifier.sendLiveIslandTest(cfg.channel, cfg.endpointURL, getEffectiveTasks());
    }
    const msg = {
      event: 'test',
      app: 'system',
      appLabel: 'AI 灵动岛',
      title: '手机/手表联动推送已连通！',
      subtitle: '当 AI 任务完成或等待审批时，将第一时间震动提醒你',
      isUrgent: true,
      timestamp: Date.now() / 1000,
    };
    return remotePushNotifier.send(cfg, msg);
  });

  ipcMain.handle('island:dismiss-live-island', async (_ev, rawCfg) => {
    const cfg = sanitizePushConfig(rawCfg || prefsStore.getAll().remotePush);
    if (!isLiveActivityChannel(cfg.channel)) {
      return { ok: false, message: '当前渠道不是实时灵动岛渠道' };
    }
    return remotePushNotifier.dismissLiveIsland(cfg.channel, cfg.endpointURL);
  });

  ipcMain.handle('island:read-clipboard', () => {
    try {
      return clipboard.readText().trim();
    } catch {
      return '';
    }
  });

  ipcMain.on('island:refresh-now', () => {
    refreshNow(true);
  });

  ipcMain.handle('island:toggle-claude-hook', () => {
    let error = null;
    try {
      if (hookManager.isInstalled()) hookManager.uninstall();
      else hookManager.install();
    } catch (err) {
      error = err.message || String(err);
    }
    runtime.isClaudeHookInstalled = hookManager.isInstalled();
    pushStateToRenderer();
    return { installed: runtime.isClaudeHookInstalled, error };
  });

  ipcMain.on('island:cycle-dock-mode', () => {
    cycleDockMode();
  });

  ipcMain.on('island:set-dock-preset', (_ev, presetId) => {
    setDockPreset(presetId);
  });

  ipcMain.on('island:toggle-hover-expand', () => {
    const current = prefsStore.getAll().hoverToExpand;
    prefsStore.update({ hoverToExpand: !current });
    pushStateToRenderer();
  });

  ipcMain.on('island:toggle-auto-read-green', () => {
    const current = prefsStore.getAll().autoReadGreen;
    prefsStore.update({ autoReadGreen: !current });
    pushStateToRenderer();
  });

  ipcMain.on('island:toggle-sound-alerts', () => {
    const current = Boolean(prefsStore.getAll().soundAlerts);
    prefsStore.update({ soundAlerts: !current });
    pushStateToRenderer();
  });

  ipcMain.on('island:toggle-hide-on-fullscreen', () => {
    const current = prefsStore.getAll().hideOnFullscreen !== false;
    prefsStore.update({ hideOnFullscreen: !current });
    if (current && runtime.hiddenByFullscreen) {
      runtime.hiddenByFullscreen = false;
      if (runtime.isIslandVisible && mainWindow && !mainWindow.isDestroyed()) {
        applyWindowBounds(runtime.isDrawerOpen, true);
        mainWindow.showInactive();
      }
    }
    pushStateToRenderer();
  });

  ipcMain.on('island:reset-floating-position', () => {
    resetFloatingPosition();
  });

  ipcMain.on('island:poke', () => {
    runtime.pokeNonce += 1;
    pushStateToRenderer();
  });

  ipcMain.on('island:drag-start', () => {
    if (!mainWindow || mainWindow.isDestroyed() || runtime.isDrawerOpen) return;
    cancelWindowGlide();
    stopDragTracker();
    mouseInteractive = true;
    mainWindow.setIgnoreMouseEvents(false);
    try { mainWindow.focus(); } catch {}
    const bounds = mainWindow.getBounds();
    const cursor = screen.getCursorScreenPoint();
    const prefs = prefsStore.getAll();
    const pillOffset = getCompactPillCenterOffset(prefs.dockMode, bounds);
    const startMode = normalizeDockMode(prefs.dockMode);
    runtime.dragState = {
      startCursorX: cursor.x,
      startCursorY: cursor.y,
      startWinX: bounds.x,
      startWinY: bounds.y,
      width: bounds.width,
      height: bounds.height,
      pillOffset,
      previewMode: startMode,
      lastSnappedEdge: startMode === 'floating' ? null : startMode.replace('Edge', ''),
      lastApproachingEdge: null,
      lastMagnetBucket: -1,
      lastDockPatch: null,
      lastDisplayId: prefs.dockDisplayId || null,
    };
    stepLiveDrag();
    dragTrackTimer = setInterval(stepLiveDrag, 8);
  });

  ipcMain.on('island:drag-move', () => {
    stepLiveDrag();
  });

  ipcMain.on('island:drag-end', () => {
    stopDragTracker();
    if (!mainWindow || mainWindow.isDestroyed() || !runtime.dragState) return;
    const d = runtime.dragState;
    const bounds = mainWindow.getBounds();
    runtime.dragState = null;

    const cursor = screen.getCursorScreenPoint();
    const display = screen.getDisplayNearestPoint(cursor) || screen.getPrimaryDisplay();
    const snap = d.lastDockPatch || resolveSnapFromPoint({
      centerX: bounds.x + d.pillOffset.x,
      centerY: bounds.y + d.pillOffset.y,
      workArea: display.workArea,
    });
    if (snap.floatingTopCenter) {
      runtime.floatingAnchorTopCenter = snap.floatingTopCenter;
    }
    prefsStore.update({ ...snap, dockDisplayId: d.lastDisplayId || display.id });

    if (mainWindow.webContents) {
      mainWindow.webContents.send('island:drag-preview', {
        active: false,
        previewMode: null,
        snappedEdge: null,
        approachingEdge: null,
        magnetStrength: 0,
      });
    }

    pushStateToRenderer();
    const target = computeWindowBounds(false);
    glideWindowToBounds(target, () => {
      if (mainWindow && !mainWindow.isDestroyed() && mainWindow.webContents) {
        mainWindow.webContents.send('island:snap-settle', { dockMode: normalizeDockMode(snap.dockMode) });
      }
    });
  });
}

app.whenReady().then(() => {
  if (process.platform === 'darwin' && app.dock) {
    app.dock.hide();
  }

  const supportDir = getSupportDir();
  prefsStore = new PreferencesStore(path.join(supportDir, 'preferences.json'));
  stateStore = new StateStore(path.join(supportDir, 'state.json'));
  hookManager = new ClaudeHookManager({ supportDirectory: supportDir });
  antigravityMonitor = new AntigravityMonitor();
  codexMonitor = new CodexMonitor();
  claudeMonitor = new ClaudeMonitor({ hookEventsPath: hookManager.hookEventsPath });
  workBuddyMonitor = new WorkBuddyMonitor();
  cursorMonitor = new CursorMonitor();
  qwenWorkMonitor = new QwenWorkMonitor();
  openCodeMonitor = new OpenCodeMonitor();
  clineMonitor = new ClineMonitor();
  localUsageMonitor = new LocalUsageMonitor();
  remotePushNotifier = new RemotePushNotifier();

  runtime.isClaudeHookInstalled = hookManager.isInstalled();
  runtime.floatingAnchorTopCenter = prefsStore.getAll().floatingTopCenter || getDefaultFloatingTopCenter();

  registerIPC();
  createWindow();
  createTray();
  syncGlobalShortcut();

  screen.on('display-metrics-changed', () => {
    applyWindowBounds(runtime.isDrawerOpen, true);
    pushStateToRenderer();
  });
  screen.on('display-added', () => {
    applyWindowBounds(runtime.isDrawerOpen, true);
    pushStateToRenderer();
  });
  screen.on('display-removed', () => {
    applyWindowBounds(runtime.isDrawerOpen, true);
    pushStateToRenderer();
  });

  try {
    runtime.isOnBattery = Boolean(powerMonitor.isOnBatteryPower());
  } catch {
    runtime.isOnBattery = false;
  }

  powerMonitor.on('on-battery', () => {
    runtime.isOnBattery = true;
    pushStateToRenderer();
  });

  powerMonitor.on('on-ac', () => {
    runtime.isOnBattery = false;
    pushStateToRenderer();
  });

  powerMonitor.on('lock-screen', () => {
    runtime.isScreenLocked = true;
    schedulePollTimer();
    pushStateToRenderer();
  });

  powerMonitor.on('unlock-screen', () => {
    runtime.isScreenLocked = false;
    schedulePollTimer();
    pushStateToRenderer();
    refreshNow();
  });

  powerMonitor.on('suspend', () => {
    runtime.isSystemSuspended = true;
    schedulePollTimer();
    pushStateToRenderer();
  });

  powerMonitor.on('resume', () => {
    runtime.isSystemSuspended = false;
    schedulePollTimer();
    pushStateToRenderer();
    refreshNow(true);
  });

  refreshNow();
  schedulePollTimer();
});

app.on('second-instance', () => {
  if (!runtime.isIslandVisible || runtime.hiddenByFullscreen) {
    runtime.hiddenByFullscreen = false;
    runtime.isIslandVisible = true;
    setDrawerOpen(true, undefined, true);
  } else {
    setDrawerOpen(true);
  }
});

app.on('window-all-closed', (e) => {
  e.preventDefault();
});

app.on('will-quit', () => {
  try { globalShortcut.unregisterAll(); } catch {}
});

app.on('before-quit', () => {
  cancelWindowGlide();
  if (pollTimer) clearInterval(pollTimer);
  if (shrinkTimer) clearTimeout(shrinkTimer);
  try { sharedWin32Helper.dispose(); } catch {}
});
