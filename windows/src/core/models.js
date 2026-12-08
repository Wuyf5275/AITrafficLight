'use strict';

const AIApp = Object.freeze({
  antigravity: 'antigravity',
  codex: 'codex',
  claude: 'claude',
  workBuddy: 'workbuddy',
  cursor: 'cursor',
  qwenWork: 'qwenwork',
  openCode: 'opencode',
  cline: 'cline',
});

const APP_META = Object.freeze({
  antigravity: { displayName: 'Antigravity', shortTag: 'Gemini' },
  codex: { displayName: 'Codex', shortTag: 'Codex' },
  claude: { displayName: 'Claude Code', shortTag: 'Claude' },
  workbuddy: { displayName: 'WorkBuddy', shortTag: 'WorkBuddy' },
  cursor: { displayName: 'Cursor', shortTag: 'Cursor' },
  qwenwork: { displayName: '千问办公', shortTag: '千问办公' },
  opencode: { displayName: 'OpenCode', shortTag: 'OpenCode' },
  cline: { displayName: 'Cline / Roo Code', shortTag: 'Cline/Roo' },
});

const TaskLightState = Object.freeze({
  red: 'red',
  green: 'green',
  yellow: 'yellow',
});

const STATE_PRIORITY = Object.freeze({
  red: 0,
  green: 1,
  yellow: 2,
});

function parseDate(raw) {
  if (raw == null) return null;
  if (raw instanceof Date) return Number.isNaN(raw.getTime()) ? null : raw;
  const s = String(raw).trim();
  if (!s) return null;

  // Normalize SQLite datetime like "2026-12-06 11:25:28.52375+00:00" to ISO-8601
  let normalized = s;
  if (/^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}/.test(normalized)) {
    normalized = normalized.replace(' ', 'T');
  }
  // Truncate sub-millisecond fractional digits (>3 digits) for consistent JS Date parsing
  normalized = normalized.replace(/(\.\d{3})\d+/, '$1');

  const ms = Date.parse(normalized);
  if (!Number.isNaN(ms)) {
    return new Date(ms);
  }
  const fallbackMs = Date.parse(s);
  return Number.isNaN(fallbackMs) ? null : new Date(fallbackMs);
}

function cleanTitle(raw, fallback, maxLength = 56) {
  if (!raw || typeof raw !== 'string') return fallback;
  const collapsed = raw.replace(/\r\n|\n|\t/g, ' ').replace(/\s+/g, ' ').trim();
  if (!collapsed) return fallback;
  const chars = Array.from(collapsed);
  if (chars.length <= maxLength) return collapsed;
  return chars.slice(0, maxLength).join('') + '…';
}

function makeUniqueKey(app, conversationId) {
  return `${app}:${conversationId}`;
}

module.exports = {
  AIApp,
  APP_META,
  TaskLightState,
  STATE_PRIORITY,
  parseDate,
  cleanTitle,
  makeUniqueKey,
};
