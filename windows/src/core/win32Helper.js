'use strict';

const { spawn } = require('node:child_process');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

const SHELL_CLASSES = new Set([
  'progman',
  'workerw',
  'shell_traywnd',
  'shell_secondarytraywnd',
  'notifyiconoverflowwindow',
  'dv2controlhost',
  'windows.ui.core.corewindow',
  'applicationframewindow',
]);

const SHELL_PROCESSES = new Set([
  'explorer',
  'shellexperiencehost',
  'searchhost',
  'searchui',
  'startmenuexperiencehost',
  'lockapp',
  'dwm',
  'taskmgr',
  'screenclippinghost',
  'snippingtool',
]);

/**
 * Pure heuristic to decide whether a foreground window is genuinely fullscreen
 * (e.g. fullscreen video, game, PowerPoint slideshow) vs desktop/shell chrome.
 */
function shouldTreatAsFullscreen({
  winRect,
  monRect,
  className = '',
  processName = '',
  pid = 0,
  excludePid = 0,
}) {
  if (!winRect || !monRect) return false;
  if (excludePid > 0 && pid === excludePid) return false;

  const monW = Number(monRect.right) - Number(monRect.left);
  const monH = Number(monRect.bottom) - Number(monRect.top);
  if (!Number.isFinite(monW) || !Number.isFinite(monH) || monW < 200 || monH < 200) {
    return false;
  }

  const cls = String(className || '').trim().toLowerCase();
  const proc = String(processName || '').trim().toLowerCase();
  if (SHELL_CLASSES.has(cls) || SHELL_PROCESSES.has(proc)) {
    return false;
  }

  const tol = 4;
  const coversLeft = Number(winRect.left) <= Number(monRect.left) + tol;
  const coversTop = Number(winRect.top) <= Number(monRect.top) + tol;
  const coversRight = Number(winRect.right) >= Number(monRect.right) - tol;
  const coversBottom = Number(winRect.bottom) >= Number(monRect.bottom) - tol;
  return coversLeft && coversTop && coversRight && coversBottom;
}

const POWERSHELL_WORKER_SCRIPT = `
$ErrorActionPreference = "SilentlyContinue"
[Console]::InputEncoding = [System.Text.UTF8Encoding]::new($false)
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$OutputEncoding = [System.Text.UTF8Encoding]::new($false)

Add-Type @"
using System;
using System.Text;
using System.Runtime.InteropServices;

public class AINotchWin32 {
  [StructLayout(LayoutKind.Sequential)]
  public struct LASTINPUTINFO {
    public uint cbSize;
    public uint dwTime;
  }

  [StructLayout(LayoutKind.Sequential)]
  public struct RECT {
    public int Left;
    public int Top;
    public int Right;
    public int Bottom;
  }

  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Auto)]
  public struct MONITORINFO {
    public int cbSize;
    public RECT rcMonitor;
    public RECT rcWork;
    public uint dwFlags;
  }

  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr hWnd, StringBuilder text, int count);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr hWnd, StringBuilder text, int count);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);
  [DllImport("user32.dll")] public static extern IntPtr MonitorFromWindow(IntPtr hWnd, uint dwFlags);
  [DllImport("user32.dll", CharSet = CharSet.Auto)] public static extern bool GetMonitorInfo(IntPtr hMonitor, ref MONITORINFO lpmi);
  [DllImport("user32.dll")] public static extern bool GetLastInputInfo(ref LASTINPUTINFO plii);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
  [DllImport("user32.dll")] public static extern bool BringWindowToTop(IntPtr hWnd);
  [DllImport("user32.dll")] public static extern bool ShowWindowAsync(IntPtr hWnd, int nCmdShow);
  [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hWnd);
  [DllImport("user32.dll")] public static extern bool AttachThreadInput(uint idAttach, uint idAttachTo, bool fAttach);
  [DllImport("user32.dll")] public static extern bool AllowSetForegroundWindow(int dwProcessId);
  [DllImport("kernel32.dll")] public static extern uint GetCurrentThreadId();

  public static double IdleSec() {
    LASTINPUTINFO li = new LASTINPUTINFO();
    li.cbSize = (uint)Marshal.SizeOf(typeof(LASTINPUTINFO));
    if (!GetLastInputInfo(ref li)) return 0;
    uint diff = unchecked((uint)Environment.TickCount - li.dwTime);
    return diff / 1000.0;
  }

  public static bool ForceForeground(IntPtr targetHwnd) {
    if (targetHwnd == IntPtr.Zero) return false;
    if (IsIconic(targetHwnd)) {
      ShowWindowAsync(targetHwnd, 9);
    }
    IntPtr fg = GetForegroundWindow();
    uint fgPid = 0;
    uint fgThread = fg != IntPtr.Zero ? GetWindowThreadProcessId(fg, out fgPid) : 0;
    uint curThread = GetCurrentThreadId();
    bool attached = false;
    if (fgThread != 0 && fgThread != curThread) {
      attached = AttachThreadInput(curThread, fgThread, true);
    }
    try {
      AllowSetForegroundWindow(-1);
      BringWindowToTop(targetHwnd);
      return SetForegroundWindow(targetHwnd);
    } finally {
      if (attached) {
        AttachThreadInput(curThread, fgThread, false);
      }
    }
  }
}
"@

[Console]::Out.WriteLine('{"ready":true}')
[Console]::Out.Flush()

while ($true) {
  $line = [Console]::In.ReadLine()
  if ($null -eq $line) { break }
  if ([string]::IsNullOrWhiteSpace($line)) { continue }

  try {
    $req = $line | ConvertFrom-Json
  } catch {
    continue
  }

  $id = [int]$req.id
  $op = [string]$req.op

  if ($op -eq "fg") {
    $h = [AINotchWin32]::GetForegroundWindow()
    $pidOut = [uint32]0
    if ($h -ne [IntPtr]::Zero) {
      [AINotchWin32]::GetWindowThreadProcessId($h, [ref]$pidOut) | Out-Null
    }
    $titleSb = New-Object System.Text.StringBuilder 512
    $classSb = New-Object System.Text.StringBuilder 256
    if ($h -ne [IntPtr]::Zero) {
      [AINotchWin32]::GetWindowText($h, $titleSb, 512) | Out-Null
      [AINotchWin32]::GetClassName($h, $classSb, 256) | Out-Null
    }
    $pname = ""
    if ($pidOut -gt 0) {
      try { $pname = (Get-Process -Id $pidOut -ErrorAction Stop).ProcessName } catch {}
    }

    $wr = New-Object AINotchWin32+RECT
    $hasWinRect = ($h -ne [IntPtr]::Zero) -and ([AINotchWin32]::GetWindowRect($h, [ref]$wr))
    $mi = New-Object AINotchWin32+MONITORINFO
    $mi.cbSize = [System.Runtime.InteropServices.Marshal]::SizeOf($mi)
    $hasMon = $false
    if ($h -ne [IntPtr]::Zero) {
      $mon = [AINotchWin32]::MonitorFromWindow($h, 2)
      if ($mon -ne [IntPtr]::Zero) {
        $hasMon = [AINotchWin32]::GetMonitorInfo($mon, [ref]$mi)
      }
    }

    $resp = [ordered]@{
      id = $id
      ok = $true
      pid = [int]$pidOut
      process = $pname
      title = $titleSb.ToString()
      className = $classSb.ToString()
      idleSec = [Math]::Max(0, [AINotchWin32]::IdleSec())
      winRect = if ($hasWinRect) { [ordered]@{ left = $wr.Left; top = $wr.Top; right = $wr.Right; bottom = $wr.Bottom } } else { $null }
      monRect = if ($hasMon) { [ordered]@{ left = $mi.rcMonitor.Left; top = $mi.rcMonitor.Top; right = $mi.rcMonitor.Right; bottom = $mi.rcMonitor.Bottom } } else { $null }
    }
    [Console]::Out.WriteLine(($resp | ConvertTo-Json -Compress -Depth 4))
    [Console]::Out.Flush()
    continue
  }

  if ($op -eq "focus") {
    $names = @()
    if ($req.names) {
      foreach ($n in $req.names) {
        $names += ([string]$n).ToLowerInvariant()
      }
    }
    $hint = if ($req.hint) { ([string]$req.hint).Trim() } else { "" }
    $procs = @(Get-Process | Where-Object { $_.MainWindowHandle -ne 0 -and ($names -contains $_.ProcessName.ToLowerInvariant()) })
    $target = $null
    if ($hint.Length -ge 3) {
      $target = $procs | Where-Object { $_.MainWindowTitle -and $_.MainWindowTitle.IndexOf($hint, [System.StringComparison]::OrdinalIgnoreCase) -ge 0 } | Select-Object -First 1
    }
    if (-not $target) {
      $target = $procs | Select-Object -First 1
    }
    $focused = $false
    if ($target) {
      $focused = [AINotchWin32]::ForceForeground($target.MainWindowHandle)
    }
    $resp = [ordered]@{ id = $id; ok = [bool]$focused }
    [Console]::Out.WriteLine(($resp | ConvertTo-Json -Compress -Depth 4))
    [Console]::Out.Flush()
    continue
  }

  if ($op -eq "quit") {
    break
  }
}
`;

class Win32Helper {
  constructor({ platform = process.platform, spawnImpl = spawn } = {}) {
    this.platform = platform;
    this.spawnImpl = spawnImpl;
    this.child = null;
    this.readyPromise = null;
    this.buffer = '';
    this.nextId = 1;
    this.pending = new Map();
    this.disposed = false;
    this.lastSpawnFailureAtMs = 0;
    this.spawnCooldownMs = 5000;
  }

  isSupported() {
    return this.platform === 'win32' && !this.disposed;
  }

  _ensureWorker() {
    if (!this.isSupported()) return Promise.resolve(false);
    if (this.child && !this.child.killed && this.readyPromise) {
      return this.readyPromise;
    }
    const now = Date.now();
    if (now - this.lastSpawnFailureAtMs < this.spawnCooldownMs) {
      return Promise.resolve(false);
    }

    this.readyPromise = new Promise((resolve) => {
      let settled = false;
      const finish = (ok) => {
        if (settled) return;
        settled = true;
        if (!ok) {
          this.lastSpawnFailureAtMs = Date.now();
          this._teardownChild();
        }
        resolve(ok);
      };

      const readyTimer = setTimeout(() => finish(false), 6000);

      let child;
      try {
        const scriptPath = path.join(os.tmpdir(), 'ainotchisland-win32-worker.ps1');
        // Write clean readable UTF-8 BOM script instead of 17KB -EncodedCommand (avoids CLI limits & EDR false positives)
        fs.writeFileSync(scriptPath, `\uFEFF${POWERSHELL_WORKER_SCRIPT}`, 'utf8');
        child = this.spawnImpl(
          'powershell.exe',
          ['-NoProfile', '-NonInteractive', '-WindowStyle', 'Hidden', '-ExecutionPolicy', 'Bypass', '-File', scriptPath],
          { stdio: ['pipe', 'pipe', 'ignore'], windowsHide: true }
        );
      } catch {
        clearTimeout(readyTimer);
        finish(false);
        return;
      }

      this.child = child;
      this.buffer = '';

      child.stdout.setEncoding('utf8');
      child.stdout.on('data', (chunk) => {
        this.buffer += chunk;
        let idx = this.buffer.indexOf('\n');
        while (idx !== -1) {
          const line = this.buffer.slice(0, idx).trim();
          this.buffer = this.buffer.slice(idx + 1);
          idx = this.buffer.indexOf('\n');
          if (!line) continue;
          let msg;
          try {
            msg = JSON.parse(line);
          } catch {
            continue;
          }
          if (msg && msg.ready) {
            clearTimeout(readyTimer);
            finish(true);
            continue;
          }
          if (msg && typeof msg.id === 'number') {
            const entry = this.pending.get(msg.id);
            if (entry) {
              this.pending.delete(msg.id);
              clearTimeout(entry.timer);
              entry.resolve(msg);
            }
          }
        }
      });

      const onDead = () => {
        clearTimeout(readyTimer);
        finish(false);
        this._rejectAllPending();
        if (this.child === child) {
          this.child = null;
          this.readyPromise = null;
        }
      };

      child.once('error', onDead);
      child.once('exit', onDead);
    });

    return this.readyPromise;
  }

  _rejectAllPending() {
    for (const [id, entry] of this.pending.entries()) {
      clearTimeout(entry.timer);
      entry.resolve(null);
      this.pending.delete(id);
    }
  }

  _teardownChild() {
    const child = this.child;
    this.child = null;
    this.readyPromise = null;
    this._rejectAllPending();
    if (child && !child.killed) {
      try { child.stdin.end(); } catch {}
      try { child.kill(); } catch {}
    }
  }

  async _request(payload, timeoutMs = 1800) {
    const ok = await this._ensureWorker();
    if (!ok || !this.child || this.child.killed) return null;

    const id = this.nextId;
    this.nextId += 1;
    return new Promise((resolve) => {
      const timer = setTimeout(() => {
        this.pending.delete(id);
        resolve(null);
      }, timeoutMs);
      this.pending.set(id, { resolve, timer });
      try {
        this.child.stdin.write(`${JSON.stringify({ ...payload, id })}\n`, 'utf8');
      } catch {
        clearTimeout(timer);
        this.pending.delete(id);
        this._teardownChild();
        resolve(null);
      }
    });
  }

  async queryForeground({ excludePid = process.pid } = {}) {
    if (!this.isSupported()) return null;
    const msg = await this._request({ op: 'fg' }, 1800);
    if (!msg || !msg.ok) return null;
    const isFullscreen = shouldTreatAsFullscreen({
      winRect: msg.winRect,
      monRect: msg.monRect,
      className: msg.className,
      processName: msg.process,
      pid: Number(msg.pid || 0),
      excludePid,
    });
    return {
      pid: Number(msg.pid || 0),
      processName: String(msg.process || ''),
      windowTitle: String(msg.title || ''),
      className: String(msg.className || ''),
      idleSeconds: Number(msg.idleSec || 0),
      isFullscreen,
    };
  }

  async focusProcess(processCandidates, titleHint = '') {
    if (!this.isSupported()) return false;
    const names = Array.isArray(processCandidates)
      ? processCandidates.map((n) => String(n || '').trim().toLowerCase()).filter(Boolean)
      : [];
    if (names.length === 0) return false;
    const hint = String(titleHint || '').slice(0, 64);
    const msg = await this._request({ op: 'focus', names, hint }, 2200);
    return Boolean(msg && msg.ok);
  }

  dispose() {
    this.disposed = true;
    if (this.child && !this.child.killed) {
      try {
        this.child.stdin.write(`${JSON.stringify({ id: 0, op: 'quit' })}\n`, 'utf8');
      } catch {}
    }
    this._teardownChild();
  }
}

const sharedWin32Helper = new Win32Helper();

module.exports = {
  Win32Helper,
  sharedWin32Helper,
  shouldTreatAsFullscreen,
};
