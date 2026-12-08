'use strict';

const { contextBridge, ipcRenderer } = require('electron');

contextBridge.exposeInMainWorld('islandAPI', {
  getInitialState: () => ipcRenderer.invoke('island:get-state'),
  setMouseInteractive: (interactive) => ipcRenderer.send('island:set-mouse-interactive', Boolean(interactive)),
  setDrawerOpen: (open, filter, pinned = false) => ipcRenderer.send('island:set-drawer-open', { open: Boolean(open), filter, pinned: Boolean(pinned) }),
  setPopoverOpen: (open) => ipcRenderer.send('island:set-popover-open', Boolean(open)),
  selectTheme: (theme) => ipcRenderer.send('island:select-theme', theme),
  selectFilter: (filter) => ipcRenderer.send('island:select-filter', filter),
  toggleAppEnabled: (appId) => ipcRenderer.send('island:toggle-app-enabled', appId),
  enableAllApps: () => ipcRenderer.send('island:enable-all-apps'),
  setDisabledApps: (disabledApps) => ipcRenderer.send('island:set-disabled-apps', Array.isArray(disabledApps) ? disabledApps : []),
  setDailyTokenBudget: (tokens) => ipcRenderer.send('island:set-daily-token-budget', Number(tokens) || 0),
  saveRemotePushConfig: (config) => ipcRenderer.send('island:save-remote-push', config),
  sendTestPush: (config) => ipcRenderer.invoke('island:send-test-push', config),
  dismissLiveIsland: (config) => ipcRenderer.invoke('island:dismiss-live-island', config),
  readClipboardText: () => ipcRenderer.invoke('island:read-clipboard'),
  onOpenPushSettings: (callback) => {
    const handler = () => callback();
    ipcRenderer.on('island:open-push-settings', handler);
    return () => ipcRenderer.removeListener('island:open-push-settings', handler);
  },
  jumpToTask: (uniqueKey) => ipcRenderer.send('island:jump-task', uniqueKey),
  markRead: (uniqueKey) => ipcRenderer.send('island:mark-read', uniqueKey),
  markAllGreenRead: () => ipcRenderer.send('island:mark-all-green-read'),
  refreshNow: () => ipcRenderer.send('island:refresh-now'),
  toggleClaudeHook: () => ipcRenderer.invoke('island:toggle-claude-hook'),
  cycleDockMode: () => ipcRenderer.send('island:cycle-dock-mode'),
  setDockPreset: (presetId) => ipcRenderer.send('island:set-dock-preset', presetId),
  toggleHoverExpand: () => ipcRenderer.send('island:toggle-hover-expand'),
  toggleAutoReadGreen: () => ipcRenderer.send('island:toggle-auto-read-green'),
  toggleSoundAlerts: () => ipcRenderer.send('island:toggle-sound-alerts'),
  toggleHideOnFullscreen: () => ipcRenderer.send('island:toggle-hide-on-fullscreen'),
  resetFloatingPosition: () => ipcRenderer.send('island:reset-floating-position'),
  pokeCompanion: () => ipcRenderer.send('island:poke'),
  startDrag: (screenX, screenY) => ipcRenderer.send('island:drag-start', { screenX, screenY }),
  moveDrag: (screenX, screenY) => ipcRenderer.send('island:drag-move', { screenX, screenY }),
  endDrag: () => ipcRenderer.send('island:drag-end'),
  onDragPreview: (callback) => {
    const handler = (_event, payload) => callback(payload);
    ipcRenderer.on('island:drag-preview', handler);
    return () => ipcRenderer.removeListener('island:drag-preview', handler);
  },
  onSnapSettle: (callback) => {
    const handler = (_event, payload) => callback(payload);
    ipcRenderer.on('island:snap-settle', handler);
    return () => ipcRenderer.removeListener('island:snap-settle', handler);
  },
  onStateUpdate: (callback) => {
    const handler = (_event, payload) => callback(payload);
    ipcRenderer.on('island:state', handler);
    return () => ipcRenderer.removeListener('island:state', handler);
  },
});
