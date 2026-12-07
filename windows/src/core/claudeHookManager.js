'use strict';

const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

const HOOK_EVENTS = [
  'PermissionRequest',
  'Notification',
  'UserPromptSubmit',
  'PreToolUse',
  'PostToolUse',
  'Stop',
  'SessionEnd',
];

class ClaudeHookManager {
  constructor({
    settingsPath = path.join(os.homedir(), '.claude', 'settings.json'),
    supportDirectory,
    platform = process.platform,
  } = {}) {
    this.settingsPath = settingsPath;
    this.supportDirectory = supportDirectory || path.join(os.homedir(), '.ainotchisland');
    this.platform = platform;
    this.marker = this.platform === 'win32'
      ? 'ainotchisland-claude-hook.ps1'
      : 'ainotchisland-claude-hook.sh';
  }

  get hookEventsPath() {
    return path.join(this.supportDirectory, 'claude-hook-events.jsonl');
  }

  get reporterScriptPath() {
    return path.join(this.supportDirectory, this.marker);
  }

  get hookCommand() {
    if (this.platform === 'win32') {
      return `powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "${this.reporterScriptPath}"`;
    }
    return `"${this.reporterScriptPath}"`;
  }

  isInstalled() {
    if (!fs.existsSync(this.settingsPath)) return false;
    try {
      const root = JSON.parse(fs.readFileSync(this.settingsPath, 'utf8'));
      const hooks = root && typeof root === 'object' ? root.hooks : null;
      if (!hooks || typeof hooks !== 'object') return false;
      for (const groups of Object.values(hooks)) {
        if (!Array.isArray(groups)) continue;
        for (const group of groups) {
          const inner = group && Array.isArray(group.hooks) ? group.hooks : [];
          for (const item of inner) {
            if (item && typeof item.command === 'string' && item.command.includes(this.marker)) {
              return true;
            }
          }
        }
      }
    } catch {
      return false;
    }
    return false;
  }

  install() {
    fs.mkdirSync(this.supportDirectory, { recursive: true });
    this._writeReporterScript();

    let root = {};
    if (fs.existsSync(this.settingsPath)) {
      const raw = fs.readFileSync(this.settingsPath, 'utf8');
      if (raw.trim().length > 0) {
        let parsed;
        try {
          parsed = JSON.parse(raw);
        } catch (err) {
          throw new Error(`现有 Claude 配置文件 ${this.settingsPath} 不是合法 JSON，已中止写入以防覆盖原有配置：${err.message}`);
        }
        if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) {
          throw new Error(`现有 Claude 配置文件 ${this.settingsPath} 根节点不是 JSON 对象，已中止写入。`);
        }
        root = parsed;
      }
    }

    const hooks = (root.hooks && typeof root.hooks === 'object' && !Array.isArray(root.hooks))
      ? { ...root.hooks }
      : {};

    for (const eventName of HOOK_EVENTS) {
      const groups = Array.isArray(hooks[eventName]) ? [...hooks[eventName]] : [];
      const present = groups.some((group) => {
        const inner = group && Array.isArray(group.hooks) ? group.hooks : [];
        return inner.some((item) => typeof item?.command === 'string' && item.command.includes(this.marker));
      });
      if (!present) {
        groups.push({
          hooks: [
            {
              type: 'command',
              command: this.hookCommand,
              timeout: 4,
            },
          ],
        });
      }
      hooks[eventName] = groups;
    }

    root.hooks = hooks;
    this._writeSettingsJSON(root);
  }

  uninstall() {
    if (!fs.existsSync(this.settingsPath)) return;
    const raw = fs.readFileSync(this.settingsPath, 'utf8');
    if (!raw.trim()) return;
    let root;
    try {
      root = JSON.parse(raw);
    } catch {
      return;
    }
    if (!root || typeof root !== 'object' || !root.hooks || typeof root.hooks !== 'object') return;

    const hooks = { ...root.hooks };
    for (const eventName of Object.keys(hooks)) {
      if (!Array.isArray(hooks[eventName])) continue;
      const nextGroups = [];
      for (const group of hooks[eventName]) {
        if (!group || !Array.isArray(group.hooks)) {
          nextGroups.push(group);
          continue;
        }
        const filtered = group.hooks.filter(
          (item) => !(typeof item?.command === 'string' && item.command.includes(this.marker))
        );
        if (filtered.length > 0) {
          nextGroups.push({ ...group, hooks: filtered });
        }
      }
      if (nextGroups.length === 0) {
        delete hooks[eventName];
      } else {
        hooks[eventName] = nextGroups;
      }
    }

    if (Object.keys(hooks).length === 0) {
      delete root.hooks;
    } else {
      root.hooks = hooks;
    }
    this._writeSettingsJSON(root);
  }

  _writeReporterScript() {
    if (this.platform === 'win32') {
      const escapedEvents = this.hookEventsPath.replace(/'/g, "''");
      const psScript = [
        '$ErrorActionPreference = "SilentlyContinue"',
        `$eventsPath = '${escapedEvents}'`,
        '$raw = [Console]::In.ReadToEnd()',
        'if ([string]::IsNullOrWhiteSpace($raw)) { exit 0 }',
        'try { $d = $raw | ConvertFrom-Json } catch { exit 0 }',
        '$sid = if ($d.session_id) { [string]$d.session_id } else { "" }',
        'if (-not $sid) { exit 0 }',
        '$dir = Split-Path -Parent $eventsPath',
        'if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }',
        '$ts = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() / 1000.0',
        '$out = [ordered]@{',
        '  ts = $ts',
        '  event = if ($d.hook_event_name) { [string]$d.hook_event_name } else { "" }',
        '  session_id = $sid',
        '  cwd = if ($d.cwd) { [string]$d.cwd } else { "" }',
        '  notification_type = if ($d.notification_type) { [string]$d.notification_type } else { "" }',
        '  tool_name = if ($d.tool_name) { [string]$d.tool_name } else { "" }',
        '}',
        '$line = ($out | ConvertTo-Json -Compress) + "`n"',
        '[System.IO.File]::AppendAllText($eventsPath, $line, [System.Text.UTF8Encoding]::new($false))',
        'try {',
        '  $fi = Get-Item -LiteralPath $eventsPath',
        '  if ($fi.Length -gt 262144) {',
        '    $tail = Get-Content -LiteralPath $eventsPath -Tail 400 -Encoding UTF8',
        '    $tmp = "$eventsPath.tmp"',
        '    [System.IO.File]::WriteAllLines($tmp, $tail, [System.Text.UTF8Encoding]::new($false))',
        '    Move-Item -LiteralPath $tmp -Destination $eventsPath -Force',
        '  }',
        '} catch {}',
        'exit 0',
      ].join('\r\n');
      fs.writeFileSync(this.reporterScriptPath, psScript, 'utf8');
      return;
    }

    const escaped = this.hookEventsPath.replace(/'/g, "'\\''");
    const shScript = `#!/usr/bin/env bash
set -u
EVENTS_FILE='${escaped}'
mkdir -p "$(dirname "$EVENTS_FILE")"
/usr/bin/python3 -c '
import json, os, sys, time
raw = sys.stdin.read()
if not raw.strip():
    sys.exit(0)
try:
    d = json.loads(raw)
except Exception:
    sys.exit(0)
out = {
    "ts": time.time(),
    "event": d.get("hook_event_name") or "",
    "session_id": d.get("session_id") or "",
    "cwd": d.get("cwd") or "",
    "notification_type": d.get("notification_type") or "",
    "tool_name": d.get("tool_name") or "",
}
if out["session_id"]:
    path = sys.argv[1]
    with open(path, "a", encoding="utf-8") as f:
        f.write(json.dumps(out, ensure_ascii=False) + "\\n")
    try:
        if os.path.getsize(path) > 262144:
            with open(path, "r", encoding="utf-8", errors="ignore") as rf:
                lines = rf.readlines()[-400:]
            tmp = path + ".tmp"
            with open(tmp, "w", encoding="utf-8") as wf:
                wf.writelines(lines)
            os.replace(tmp, path)
    except Exception:
        pass
' "$EVENTS_FILE" >/dev/null 2>&1 || true
`;
    fs.writeFileSync(this.reporterScriptPath, shScript, { encoding: 'utf8', mode: 0o755 });
  }

  _writeSettingsJSON(root) {
    fs.mkdirSync(path.dirname(this.settingsPath), { recursive: true });
    const tmp = `${this.settingsPath}.tmp.${process.pid}`;
    fs.writeFileSync(tmp, JSON.stringify(root, null, 2) + '\n', 'utf8');
    fs.renameSync(tmp, this.settingsPath);
  }
}

module.exports = { ClaudeHookManager, HOOK_EVENTS };
