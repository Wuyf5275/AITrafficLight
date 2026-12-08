'use strict';

const { AIApp } = require('./models');
const { sharedWin32Helper } = require('./win32Helper');

const WINDOWS_TERMINALS = new Set([
  'windowsterminal',
  'pwsh',
  'powershell',
  'cmd',
  'wezterm-gui',
  'alacritty',
  'kitty',
  'mintty',
  'conemu64',
  'hyper',
]);

function classifyFrontmost(processName, windowTitle) {
  const proc = String(processName || '').toLowerCase();
  if (!proc) return null;
  if (proc.includes('antigravity')) {
    return { target: 'antigravity', app: AIApp.antigravity, windowTitle };
  }
  if (proc === 'codex' || proc.includes('codex')) {
    return { target: 'codex', app: AIApp.codex, windowTitle };
  }
  if (proc === 'claude' || proc.includes('claude')) {
    return { target: 'claudeDesktop', app: AIApp.claude, windowTitle };
  }
  if (proc.includes('workbuddy')) {
    return { target: 'workBuddy', app: AIApp.workBuddy, windowTitle };
  }
  if (proc === 'cursor' || proc.includes('cursor')) {
    return { target: 'cursor', app: AIApp.cursor, windowTitle };
  }
  if (proc.includes('qwenwork')) {
    return { target: 'qwenWork', app: AIApp.qwenWork, windowTitle };
  }
  if (proc === 'opencode' || proc.includes('opencode')) {
    return { target: 'openCode', app: AIApp.openCode, windowTitle };
  }
  if (proc === 'code' || proc === 'code - insiders') {
    return { target: 'vscode', app: AIApp.cline, windowTitle };
  }
  if (WINDOWS_TERMINALS.has(proc)) {
    return { target: 'claudeTerminal', app: AIApp.claude, windowTitle };
  }
  return null;
}

function queryFrontmostWindowsInfo({ excludePid = process.pid } = {}) {
  return sharedWin32Helper.queryForeground({ excludePid });
}

function isClaudeDesktopSessionId(id) {
  const s = String(id || '');
  return s.startsWith('local_') || s.startsWith('cse_') || s.startsWith('session_');
}

function tasksMatchingWindowTitle(candidates, windowTitle) {
  if (!windowTitle) return [];
  const lowerWin = windowTitle.toLowerCase();
  return candidates.filter((task) => {
    const cleanTaskTitle = String(task.title || '').trim().toLowerCase();
    if (cleanTaskTitle.length >= 4 && lowerWin.includes(cleanTaskTitle)) return true;
    const proj = String(task.projectName || '').trim().toLowerCase();
    if (proj.length >= 3 && lowerWin.includes(proj)) return true;
    return false;
  });
}

module.exports = {
  classifyFrontmost,
  queryFrontmostWindowsInfo,
  isClaudeDesktopSessionId,
  tasksMatchingWindowTitle,
};
