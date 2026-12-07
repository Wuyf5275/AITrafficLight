'use strict';

const { execFile } = require('node:child_process');
const { AIApp } = require('./models');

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

function queryFrontmostWindowsInfo() {
  return new Promise((resolve) => {
    if (process.platform !== 'win32') {
      resolve(null);
      return;
    }
    const ps = `
Add-Type @"
using System;
using System.Text;
using System.Runtime.InteropServices;
public class FgInfo {
  [StructLayout(LayoutKind.Sequential)]
  public struct LASTINPUTINFO { public uint cbSize; public uint dwTime; }
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr hWnd, StringBuilder text, int count);
  [DllImport("user32.dll")] public static extern bool GetLastInputInfo(ref LASTINPUTINFO plii);
  public static double IdleSec() {
    LASTINPUTINFO li = new LASTINPUTINFO();
    li.cbSize = (uint)Marshal.SizeOf(typeof(LASTINPUTINFO));
    if (!GetLastInputInfo(ref li)) return 0;
    return (Environment.TickCount - (int)li.dwTime) / 1000.0;
  }
}
"@
$h = [FgInfo]::GetForegroundWindow()
$pidOut = [uint32]0
[FgInfo]::GetWindowThreadProcessId($h, [ref]$pidOut) | Out-Null
$sb = New-Object System.Text.StringBuilder 512
[FgInfo]::GetWindowText($h, $sb, 512) | Out-Null
$pname = ""
try { $pname = (Get-Process -Id $pidOut -ErrorAction Stop).ProcessName } catch {}
$obj = [ordered]@{
  process = $pname
  title = $sb.ToString()
  idleSec = [Math]::Max(0, [FgInfo]::IdleSec())
}
$obj | ConvertTo-Json -Compress
`;
    execFile(
      'powershell.exe',
      ['-NoProfile', '-NonInteractive', '-WindowStyle', 'Hidden', '-Command', ps],
      { timeout: 2200, windowsHide: true },
      (err, stdout) => {
        if (err || !stdout) {
          resolve(null);
          return;
        }
        try {
          const parsed = JSON.parse(stdout.trim());
          resolve({
            processName: String(parsed.process || ''),
            windowTitle: String(parsed.title || ''),
            idleSeconds: Number(parsed.idleSec || 0),
          });
        } catch {
          resolve(null);
        }
      }
    );
  });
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
