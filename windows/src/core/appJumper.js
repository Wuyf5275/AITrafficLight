'use strict';

const { execFile } = require('node:child_process');
const { AIApp } = require('./models');

function deepLinkURL(task) {
  const id = String(task.conversationId || '').trim();
  if (!id) return null;

  if (task.app === AIApp.codex) {
    if (id.startsWith('ax:')) return null;
    return `codex://threads/${encodeURIComponent(id)}`;
  }

  if (task.app === AIApp.claude) {
    if (/^local_[A-Za-z0-9-]{1,64}$/.test(id)) {
      const route = task.state === 'red' ? 'needs-input' : 'continue';
      return `claude://code/${route}?session=${encodeURIComponent(id)}&source=desktop_action`;
    }
    if (/^(cse|session)_[A-Za-z0-9_-]+$/.test(id)) {
      return `claude://code/${encodeURIComponent(id)}`;
    }
    if (/^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$/.test(id)) {
      return `claude://resume?session=${encodeURIComponent(id)}`;
    }
    return 'claude://code/continue?session=last&source=desktop_action';
  }

  if (task.app === AIApp.workBuddy) {
    return `workbuddy://chat/${encodeURIComponent(id)}`;
  }

  return null;
}

function focusWindowsProcess(processCandidates, titleHint = '') {
  if (process.platform !== 'win32') return;
  const namesLiteral = processCandidates.map((n) => `'${n.replace(/'/g, "''")}'`).join(',');
  const hintEscaped = String(titleHint || '').replace(/'/g, "''").slice(0, 48);

  const ps = `
Add-Type @"
using System;
using System.Runtime.InteropServices;
public class WinFocus {
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
  [DllImport("user32.dll")] public static extern bool ShowWindowAsync(IntPtr hWnd, int nCmdShow);
  [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hWnd);
}
"@
$names = @(${namesLiteral})
$hint = '${hintEscaped}'
$procs = Get-Process | Where-Object { $_.MainWindowHandle -ne 0 -and ($names -contains $_.ProcessName.ToLower()) }
$target = $null
if ($hint.Length -ge 3) {
  $target = $procs | Where-Object { $_.MainWindowTitle -like "*$hint*" } | Select-Object -First 1
}
if (-not $target) {
  $target = $procs | Select-Object -First 1
}
if ($target) {
  $h = $target.MainWindowHandle
  if ([WinFocus]::IsIconic($h)) { [WinFocus]::ShowWindowAsync($h, 9) | Out-Null }
  [WinFocus]::SetForegroundWindow($h) | Out-Null
}
`;
  execFile(
    'powershell.exe',
    ['-NoProfile', '-NonInteractive', '-WindowStyle', 'Hidden', '-Command', ps],
    { timeout: 3000, windowsHide: true },
    () => {}
  );
}

function focusMacApp(appNames) {
  if (process.platform !== 'darwin') return;
  for (const name of appNames) {
    execFile('open', ['-a', name], { timeout: 2000 }, () => {});
    return;
  }
}

async function jumpToTask(task, openExternal) {
  const url = deepLinkURL(task);
  if (url && typeof openExternal === 'function') {
    try {
      await openExternal(url);
    } catch {}
  }

  if (process.platform === 'win32') {
    if (task.app === AIApp.antigravity) {
      focusWindowsProcess(['antigravity', 'antigravity ide'], task.title);
    } else if (task.app === AIApp.codex) {
      focusWindowsProcess(['codex'], task.title);
    } else if (task.app === AIApp.claude) {
      const isDesktop = /^local_|^cse_|^session_/.test(String(task.conversationId || ''));
      if (isDesktop) {
        focusWindowsProcess(['claude'], task.title);
      } else {
        focusWindowsProcess(['windowsterminal', 'pwsh', 'powershell', 'cmd', 'claude'], task.projectName || task.title);
      }
    } else if (task.app === AIApp.workBuddy) {
      focusWindowsProcess(['workbuddy'], task.title);
    } else if (task.app === AIApp.cursor) {
      focusWindowsProcess(['cursor'], task.projectName || task.title);
    } else if (task.app === AIApp.qwenWork) {
      focusWindowsProcess(['qwenworkcn', 'qwenwork'], task.title);
    } else if (task.app === AIApp.openCode) {
      focusWindowsProcess(['opencode', 'windowsterminal', 'pwsh', 'powershell', 'wezterm-gui'], task.projectName || task.title);
    } else if (task.app === AIApp.cline) {
      const host = String(task.conversationId || '').split(':')[0];
      if (host === 'cursor') {
        focusWindowsProcess(['cursor'], task.title);
      } else if (host === 'code-insiders') {
        focusWindowsProcess(['code - insiders', 'code'], task.title);
      } else {
        focusWindowsProcess(['code'], task.title);
      }
    }
  } else if (process.platform === 'darwin') {
    if (task.app === AIApp.antigravity) focusMacApp(['Antigravity']);
    else if (task.app === AIApp.codex) focusMacApp(['Codex']);
    else if (task.app === AIApp.claude) focusMacApp(['Claude']);
    else if (task.app === AIApp.workBuddy) focusMacApp(['WorkBuddy']);
    else if (task.app === AIApp.cursor) focusMacApp(['Cursor']);
    else if (task.app === AIApp.qwenWork) focusMacApp(['QwenWorkCN']);
    else if (task.app === AIApp.openCode) focusMacApp(['OpenCode', 'Ghostty', 'Warp', 'iTerm', 'Terminal']);
    else if (task.app === AIApp.cline) {
      const host = String(task.conversationId || '').split(':')[0];
      focusMacApp([host === 'cursor' ? 'Cursor' : 'Visual Studio Code']);
    }
  }
}

module.exports = {
  deepLinkURL,
  jumpToTask,
};
