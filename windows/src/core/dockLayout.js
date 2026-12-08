'use strict';

const COMPACT_H_WIN = Object.freeze({ width: 220, height: 104 });
const COMPACT_SIDE_WIN = Object.freeze({ width: 72, height: 168 });
const EXPANDED_WIN = Object.freeze({ width: 484, height: 548 });

const DOCK_MODES = Object.freeze({
  topEdge: 'topEdge',
  leftEdge: 'leftEdge',
  rightEdge: 'rightEdge',
  floating: 'floating',
});

const DOCK_PRESETS = Object.freeze([
  { id: 'topLeft', label: '顶部左侧', shortLabel: '顶左', dockMode: 'topEdge', topAnchorRatio: 0.0 },
  { id: 'topCenter', label: '顶部居中', shortLabel: '顶中', dockMode: 'topEdge', topAnchorRatio: 0.5 },
  { id: 'topRight', label: '顶部右侧', shortLabel: '顶右', dockMode: 'topEdge', topAnchorRatio: 1.0 },
  { id: 'leftEdge', label: '左侧边停靠', shortLabel: '左侧边', dockMode: 'leftEdge', sideAnchorRatio: 0.32 },
  { id: 'floating', label: '自由悬浮', shortLabel: '自由悬浮', dockMode: 'floating' },
  { id: 'rightEdge', label: '右侧边停靠', shortLabel: '右侧边', dockMode: 'rightEdge', sideAnchorRatio: 0.32 },
]);

function clamp(val, min, max) {
  if (max < min) return min;
  return Math.min(Math.max(val, min), max);
}

function normalizeDockMode(mode) {
  if (mode === 'topIsland' || mode === 'topEdge') return DOCK_MODES.topEdge;
  if (mode === 'leftEdge') return DOCK_MODES.leftEdge;
  if (mode === 'rightEdge') return DOCK_MODES.rightEdge;
  if (mode === 'floating') return DOCK_MODES.floating;
  return DOCK_MODES.topEdge;
}

function isSideDockMode(mode) {
  const m = normalizeDockMode(mode);
  return m === DOCK_MODES.leftEdge || m === DOCK_MODES.rightEdge;
}

function getWindowSizeForMode(dockMode, expanded) {
  if (expanded) return EXPANDED_WIN;
  return isSideDockMode(dockMode) ? COMPACT_SIDE_WIN : COMPACT_H_WIN;
}

function getCompactPillCenterOffset(dockMode, winSize) {
  const m = normalizeDockMode(dockMode);
  const sz = winSize || getWindowSizeForMode(m, false);
  if (m === DOCK_MODES.leftEdge) {
    return { x: 24, y: Math.round(sz.height * 0.5) };
  }
  if (m === DOCK_MODES.rightEdge) {
    return { x: sz.width - 24, y: Math.round(sz.height * 0.5) };
  }
  if (m === DOCK_MODES.floating) {
    return { x: Math.round(sz.width * 0.5), y: 25 };
  }
  return { x: Math.round(sz.width * 0.5), y: 19 };
}

function computeDockBounds({
  dockMode,
  expanded = false,
  workArea,
  topAnchorRatio = 0.5,
  sideAnchorRatio = 0.32,
  floatingTopCenter = null,
}) {
  const mode = normalizeDockMode(dockMode);
  const wa = workArea || { x: 0, y: 0, width: 1920, height: 1040 };
  const size = getWindowSizeForMode(mode, expanded);
  const topRatio = clamp(Number.isFinite(topAnchorRatio) ? topAnchorRatio : 0.5, 0, 1);
  const sideRatio = clamp(Number.isFinite(sideAnchorRatio) ? sideAnchorRatio : 0.32, 0.04, 0.96);

  if (mode === DOCK_MODES.topEdge) {
    const minCenterX = wa.x + COMPACT_H_WIN.width * 0.5;
    const maxCenterX = Math.max(minCenterX, wa.x + wa.width - COMPACT_H_WIN.width * 0.5);
    const anchorCenterX = minCenterX + topRatio * (maxCenterX - minCenterX);
    const x = Math.round(clamp(anchorCenterX - size.width * 0.5, wa.x, wa.x + wa.width - size.width));
    const y = wa.y;
    return { x, y, width: size.width, height: size.height };
  }

  if (mode === DOCK_MODES.leftEdge || mode === DOCK_MODES.rightEdge) {
    const minCenterY = wa.y + COMPACT_SIDE_WIN.height * 0.5;
    const maxCenterY = Math.max(minCenterY, wa.y + wa.height - COMPACT_SIDE_WIN.height * 0.5);
    const anchorCenterY = minCenterY + sideRatio * (maxCenterY - minCenterY);
    const compactY = Math.round(clamp(anchorCenterY - COMPACT_SIDE_WIN.height * 0.5, wa.y, wa.y + wa.height - COMPACT_SIDE_WIN.height));
    const x = mode === DOCK_MODES.leftEdge
      ? wa.x
      : Math.round(Math.max(wa.x, wa.x + wa.width - size.width));
    const y = expanded
      ? Math.round(clamp(compactY, wa.y + 8, wa.y + wa.height - size.height - 4))
      : compactY;
    return { x, y, width: size.width, height: size.height };
  }

  // floating
  const anchor = (floatingTopCenter && Number.isFinite(floatingTopCenter.x) && Number.isFinite(floatingTopCenter.y))
    ? floatingTopCenter
    : { x: Math.round(wa.x + wa.width * 0.5), y: wa.y + 12 };
  const x = Math.round(clamp(anchor.x - size.width * 0.5, wa.x + 4, wa.x + wa.width - size.width - 4));
  const y = Math.round(clamp(anchor.y, wa.y + 2, wa.y + wa.height - size.height - 4));
  return { x, y, width: size.width, height: size.height };
}

function clampDragPosition({ x, y, width, height, workArea }) {
  const wa = workArea || { x: 0, y: 0, width: 1920, height: 1040 };
  return {
    x: Math.round(clamp(x, wa.x, wa.x + wa.width - width)),
    y: Math.round(clamp(y, wa.y, wa.y + wa.height - height)),
  };
}

function resolveSnapFromPoint({ centerX, centerY, workArea }) {
  const wa = workArea || { x: 0, y: 0, width: 1920, height: 1040 };
  const distTop = Math.max(0, centerY - wa.y);
  const distLeft = Math.max(0, centerX - wa.x);
  const distRight = Math.max(0, (wa.x + wa.width) - centerX);

  const TOP_SNAP_THRESHOLD = 54;
  const SIDE_SNAP_THRESHOLD = 68;

  const minCenterX = wa.x + COMPACT_H_WIN.width * 0.5;
  const maxCenterX = Math.max(minCenterX, wa.x + wa.width - COMPACT_H_WIN.width * 0.5);
  const minCenterY = wa.y + COMPACT_SIDE_WIN.height * 0.5;
  const maxCenterY = Math.max(minCenterY, wa.y + wa.height - COMPACT_SIDE_WIN.height * 0.5);

  const canTop = distTop <= TOP_SNAP_THRESHOLD;
  const canLeft = distLeft <= SIDE_SNAP_THRESHOLD;
  const canRight = distRight <= SIDE_SNAP_THRESHOLD;

  if (canTop && (!canLeft || distTop <= distLeft) && (!canRight || distTop <= distRight)) {
    let ratio = maxCenterX > minCenterX
      ? clamp((centerX - minCenterX) / (maxCenterX - minCenterX), 0, 1)
      : 0.5;
    if (Math.abs(ratio - 0.5) <= 0.035) ratio = 0.5;
    else if (ratio <= 0.03) ratio = 0.0;
    else if (ratio >= 0.97) ratio = 1.0;
    return { dockMode: DOCK_MODES.topEdge, topAnchorRatio: Number(ratio.toFixed(4)) };
  }

  if (canLeft && (!canRight || distLeft <= distRight)) {
    const ratio = maxCenterY > minCenterY
      ? clamp((centerY - minCenterY) / (maxCenterY - minCenterY), 0.04, 0.96)
      : 0.32;
    return { dockMode: DOCK_MODES.leftEdge, sideAnchorRatio: Number(ratio.toFixed(4)) };
  }

  if (canRight) {
    const ratio = maxCenterY > minCenterY
      ? clamp((centerY - minCenterY) / (maxCenterY - minCenterY), 0.04, 0.96)
      : 0.32;
    return { dockMode: DOCK_MODES.rightEdge, sideAnchorRatio: Number(ratio.toFixed(4)) };
  }

  return {
    dockMode: DOCK_MODES.floating,
    floatingTopCenter: {
      x: Math.round(clamp(centerX, wa.x + 110, wa.x + wa.width - 110)),
      y: Math.round(clamp(centerY - 25, wa.y + 6, wa.y + wa.height - COMPACT_H_WIN.height)),
    },
  };
}

function getActiveDockPresetId({ dockMode, topAnchorRatio = 0.5 }) {
  const mode = normalizeDockMode(dockMode);
  if (mode === DOCK_MODES.leftEdge) return 'leftEdge';
  if (mode === DOCK_MODES.rightEdge) return 'rightEdge';
  if (mode === DOCK_MODES.floating) return 'floating';
  if (topAnchorRatio <= 0.25) return 'topLeft';
  if (topAnchorRatio >= 0.75) return 'topRight';
  return 'topCenter';
}

function presetToDockPatch(presetId, workArea) {
  const wa = workArea || { x: 0, y: 0, width: 1920, height: 1040 };
  if (presetId === 'topLeft') {
    return { dockMode: DOCK_MODES.topEdge, topAnchorRatio: 0.0 };
  }
  if (presetId === 'topRight') {
    return { dockMode: DOCK_MODES.topEdge, topAnchorRatio: 1.0 };
  }
  if (presetId === 'leftEdge') {
    return { dockMode: DOCK_MODES.leftEdge, sideAnchorRatio: 0.32 };
  }
  if (presetId === 'rightEdge') {
    return { dockMode: DOCK_MODES.rightEdge, sideAnchorRatio: 0.32 };
  }
  if (presetId === 'floating') {
    return {
      dockMode: DOCK_MODES.floating,
      floatingTopCenter: {
        x: Math.round(wa.x + wa.width * 0.5),
        y: wa.y + 44,
      },
    };
  }
  return { dockMode: DOCK_MODES.topEdge, topAnchorRatio: 0.5 };
}

/**
 * Exact integer-divisor VSync stride so animation NEVER hits 3:2 pulldown judder:
 * - Active on AC: 1:1 native VSync up to 165Hz; caps 240Hz/360Hz gaming monitors smoothly at 120 FPS (stride 2 / 3)
 * - Battery or calm idle: exact integer divisor targeting ~60 FPS (60/75/90Hz -> 1:1, 120Hz -> 60, 144Hz -> 72, 240/360Hz -> 60)
 */
function computeAdaptiveFrameStride(displayHz, { isOnBattery = false, isCalmIdle = false } = {}) {
  const hz = Math.max(60, Math.round(Number(displayHz) || 60));
  if (isOnBattery || isCalmIdle) {
    return Math.max(1, Math.floor(hz / 58));
  }
  return Math.max(1, Math.round(hz / 120));
}

module.exports = {
  COMPACT_H_WIN,
  COMPACT_SIDE_WIN,
  EXPANDED_WIN,
  DOCK_MODES,
  DOCK_PRESETS,
  normalizeDockMode,
  isSideDockMode,
  getWindowSizeForMode,
  getCompactPillCenterOffset,
  computeDockBounds,
  clampDragPosition,
  resolveSnapFromPoint,
  getActiveDockPresetId,
  presetToDockPatch,
  computeAdaptiveFrameStride,
};
