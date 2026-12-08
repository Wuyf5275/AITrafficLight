'use strict';

const COMPACT_H_WIN = Object.freeze({ width: 228, height: 108 });
const COMPACT_SIDE_WIN = Object.freeze({ width: 78, height: 186 });
const EXPANDED_WIN = Object.freeze({ width: 484, height: 548 });

const DOCK_MODES = Object.freeze({
  topEdge: 'topEdge',
  bottomEdge: 'bottomEdge',
  leftEdge: 'leftEdge',
  rightEdge: 'rightEdge',
  floating: 'floating',
});

const DOCK_PRESETS = Object.freeze([
  { id: 'topLeft', label: '顶部左侧（横灯）', shortLabel: '顶左', dockMode: 'topEdge', topAnchorRatio: 0.0 },
  { id: 'topCenter', label: '顶部居中（横灯）', shortLabel: '顶中', dockMode: 'topEdge', topAnchorRatio: 0.5 },
  { id: 'topRight', label: '顶部右侧（横灯）', shortLabel: '顶右', dockMode: 'topEdge', topAnchorRatio: 1.0 },
  { id: 'leftEdge', label: '左侧停靠（竖灯）', shortLabel: '左侧竖', dockMode: 'leftEdge', sideAnchorRatio: 0.36 },
  { id: 'floating', label: '自由悬浮（横灯）', shortLabel: '悬浮', dockMode: 'floating' },
  { id: 'rightEdge', label: '右侧停靠（竖灯）', shortLabel: '右侧竖', dockMode: 'rightEdge', sideAnchorRatio: 0.36 },
  { id: 'bottomLeft', label: '底部左侧（横灯）', shortLabel: '底左', dockMode: 'bottomEdge', topAnchorRatio: 0.0 },
  { id: 'bottomCenter', label: '底部居中（横灯）', shortLabel: '底中', dockMode: 'bottomEdge', topAnchorRatio: 0.5 },
  { id: 'bottomRight', label: '底部右侧（横灯）', shortLabel: '底右', dockMode: 'bottomEdge', topAnchorRatio: 1.0 },
]);

function clamp(val, min, max) {
  if (max < min) return min;
  return Math.min(Math.max(val, min), max);
}

function normalizeDockMode(mode) {
  if (mode === 'topIsland' || mode === 'topEdge') return DOCK_MODES.topEdge;
  if (mode === 'bottomEdge') return DOCK_MODES.bottomEdge;
  if (mode === 'leftEdge') return DOCK_MODES.leftEdge;
  if (mode === 'rightEdge') return DOCK_MODES.rightEdge;
  if (mode === 'floating') return DOCK_MODES.floating;
  return DOCK_MODES.topEdge;
}

function isSideDockMode(mode) {
  const m = normalizeDockMode(mode);
  return m === DOCK_MODES.leftEdge || m === DOCK_MODES.rightEdge;
}

function isHorizontalDockMode(mode) {
  return !isSideDockMode(mode);
}

function getWindowSizeForMode(dockMode, expanded) {
  if (expanded) return EXPANDED_WIN;
  return isSideDockMode(dockMode) ? COMPACT_SIDE_WIN : COMPACT_H_WIN;
}

function getCompactPillCenterOffset(dockMode, winSize) {
  const m = normalizeDockMode(dockMode);
  const sz = winSize || getWindowSizeForMode(m, false);
  if (m === DOCK_MODES.leftEdge) {
    return { x: 26, y: Math.round(sz.height * 0.5) };
  }
  if (m === DOCK_MODES.rightEdge) {
    return { x: sz.width - 26, y: Math.round(sz.height * 0.5) };
  }
  if (m === DOCK_MODES.bottomEdge) {
    return { x: Math.round(sz.width * 0.5), y: sz.height - 20 };
  }
  if (m === DOCK_MODES.floating) {
    return { x: Math.round(sz.width * 0.5), y: 26 };
  }
  return { x: Math.round(sz.width * 0.5), y: 20 };
}

function computeDockBounds({
  dockMode,
  expanded = false,
  workArea,
  topAnchorRatio = 0.5,
  sideAnchorRatio = 0.36,
  floatingTopCenter = null,
}) {
  const mode = normalizeDockMode(dockMode);
  const wa = workArea || { x: 0, y: 0, width: 1920, height: 1040 };
  const size = getWindowSizeForMode(mode, expanded);
  const topRatio = clamp(Number.isFinite(topAnchorRatio) ? topAnchorRatio : 0.5, 0, 1);
  const sideRatio = clamp(Number.isFinite(sideAnchorRatio) ? sideAnchorRatio : 0.36, 0.04, 0.96);

  if (mode === DOCK_MODES.topEdge || mode === DOCK_MODES.bottomEdge) {
    const minCenterX = wa.x + COMPACT_H_WIN.width * 0.5;
    const maxCenterX = Math.max(minCenterX, wa.x + wa.width - COMPACT_H_WIN.width * 0.5);
    const anchorCenterX = minCenterX + topRatio * (maxCenterX - minCenterX);
    const x = Math.round(clamp(anchorCenterX - size.width * 0.5, wa.x, wa.x + wa.width - size.width));
    const y = mode === DOCK_MODES.bottomEdge
      ? Math.round(Math.max(wa.y, wa.y + wa.height - size.height))
      : wa.y;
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
  const distBottom = Math.max(0, (wa.y + wa.height) - centerY);
  const distLeft = Math.max(0, centerX - wa.x);
  const distRight = Math.max(0, (wa.x + wa.width) - centerX);

  const TOP_SNAP_THRESHOLD = 54;
  const BOTTOM_SNAP_THRESHOLD = 54;
  const SIDE_SNAP_THRESHOLD = 68;

  const minCenterX = wa.x + COMPACT_H_WIN.width * 0.5;
  const maxCenterX = Math.max(minCenterX, wa.x + wa.width - COMPACT_H_WIN.width * 0.5);
  const minCenterY = wa.y + COMPACT_SIDE_WIN.height * 0.5;
  const maxCenterY = Math.max(minCenterY, wa.y + wa.height - COMPACT_SIDE_WIN.height * 0.5);

  const candidates = [];
  if (distTop <= TOP_SNAP_THRESHOLD) candidates.push({ edge: 'top', dist: distTop });
  if (distBottom <= BOTTOM_SNAP_THRESHOLD) candidates.push({ edge: 'bottom', dist: distBottom });
  if (distLeft <= SIDE_SNAP_THRESHOLD) candidates.push({ edge: 'left', dist: distLeft });
  if (distRight <= SIDE_SNAP_THRESHOLD) candidates.push({ edge: 'right', dist: distRight });

  if (candidates.length > 0) {
    candidates.sort((a, b) => a.dist - b.dist);
    const nearest = candidates[0].edge;
    if (nearest === 'top' || nearest === 'bottom') {
      let ratio = maxCenterX > minCenterX
        ? clamp((centerX - minCenterX) / (maxCenterX - minCenterX), 0, 1)
        : 0.5;
      if (Math.abs(ratio - 0.5) <= 0.035) ratio = 0.5;
      else if (ratio <= 0.03) ratio = 0.0;
      else if (ratio >= 0.97) ratio = 1.0;
      return {
        dockMode: nearest === 'bottom' ? DOCK_MODES.bottomEdge : DOCK_MODES.topEdge,
        topAnchorRatio: Number(ratio.toFixed(4)),
      };
    }

    const ratio = maxCenterY > minCenterY
      ? clamp((centerY - minCenterY) / (maxCenterY - minCenterY), 0.04, 0.96)
      : 0.36;
    return {
      dockMode: nearest === 'left' ? DOCK_MODES.leftEdge : DOCK_MODES.rightEdge,
      sideAnchorRatio: Number(ratio.toFixed(4)),
    };
  }

  return {
    dockMode: DOCK_MODES.floating,
    floatingTopCenter: {
      x: Math.round(clamp(centerX, wa.x + 114, wa.x + wa.width - 114)),
      y: Math.round(clamp(centerY - 26, wa.y + 6, wa.y + wa.height - COMPACT_H_WIN.height)),
    },
  };
}

function getActiveDockPresetId({ dockMode, topAnchorRatio = 0.5 }) {
  const mode = normalizeDockMode(dockMode);
  if (mode === DOCK_MODES.leftEdge) return 'leftEdge';
  if (mode === DOCK_MODES.rightEdge) return 'rightEdge';
  if (mode === DOCK_MODES.floating) return 'floating';
  if (mode === DOCK_MODES.bottomEdge) {
    if (topAnchorRatio <= 0.25) return 'bottomLeft';
    if (topAnchorRatio >= 0.75) return 'bottomRight';
    return 'bottomCenter';
  }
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
  if (presetId === 'bottomLeft') {
    return { dockMode: DOCK_MODES.bottomEdge, topAnchorRatio: 0.0 };
  }
  if (presetId === 'bottomCenter') {
    return { dockMode: DOCK_MODES.bottomEdge, topAnchorRatio: 0.5 };
  }
  if (presetId === 'bottomRight') {
    return { dockMode: DOCK_MODES.bottomEdge, topAnchorRatio: 1.0 };
  }
  if (presetId === 'leftEdge') {
    return { dockMode: DOCK_MODES.leftEdge, sideAnchorRatio: 0.36 };
  }
  if (presetId === 'rightEdge') {
    return { dockMode: DOCK_MODES.rightEdge, sideAnchorRatio: 0.36 };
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
 * Real-time magnetic edge-dock physics while dragging:
 * - Approach zone (<118px): smooth gravitational pull toward the nearest screen border + soft approach glow
 * - Snap-in zone (<58px top/bottom, <66px left/right): live morph into horizontal/vertical traffic light riding a flush magnetic rail
 * - Hysteresis break-free zone (>88px top/bottom, >96px left/right): zero boundary flicker when sliding along an edge
 */
function evaluateLiveDragMagneticState({
  cursorX,
  cursorY,
  workArea,
  currentPreviewMode = DOCK_MODES.floating,
}) {
  const wa = workArea || { x: 0, y: 0, width: 1920, height: 1040 };
  const distTop = Math.max(0, cursorY - wa.y);
  const distBottom = Math.max(0, (wa.y + wa.height) - cursorY);
  const distLeft = Math.max(0, cursorX - wa.x);
  const distRight = Math.max(0, (wa.x + wa.width) - cursorX);

  const ENTER_TB = 58;
  const EXIT_TB = 88;
  const ENTER_LR = 66;
  const EXIT_LR = 96;
  const APPROACH_RANGE = 118;

  const cur = normalizeDockMode(currentPreviewMode);

  // Hysteresis check: if already magnetically locked onto an edge, stay locked until pulled past exit threshold
  let lockedEdge = null;
  if (cur === DOCK_MODES.topEdge && distTop <= EXIT_TB) lockedEdge = 'top';
  else if (cur === DOCK_MODES.bottomEdge && distBottom <= EXIT_TB) lockedEdge = 'bottom';
  else if (cur === DOCK_MODES.leftEdge && distLeft <= EXIT_LR) lockedEdge = 'left';
  else if (cur === DOCK_MODES.rightEdge && distRight <= EXIT_LR) lockedEdge = 'right';

  // Even while locked, allow smooth corner handoff if the cursor enters another edge much closer
  const enterCandidates = [];
  if (distTop <= ENTER_TB) enterCandidates.push({ edge: 'top', dist: distTop });
  if (distBottom <= ENTER_TB) enterCandidates.push({ edge: 'bottom', dist: distBottom });
  if (distLeft <= ENTER_LR) enterCandidates.push({ edge: 'left', dist: distLeft });
  if (distRight <= ENTER_LR) enterCandidates.push({ edge: 'right', dist: distRight });

  if (enterCandidates.length > 0) {
    enterCandidates.sort((a, b) => a.dist - b.dist);
    if (!lockedEdge || enterCandidates[0].dist + 10 < (
      lockedEdge === 'top' ? distTop
        : lockedEdge === 'bottom' ? distBottom
          : lockedEdge === 'left' ? distLeft : distRight
    )) {
      lockedEdge = enterCandidates[0].edge;
    }
  }

  const minCenterX = wa.x + COMPACT_H_WIN.width * 0.5;
  const maxCenterX = Math.max(minCenterX, wa.x + wa.width - COMPACT_H_WIN.width * 0.5);
  const minCenterY = wa.y + COMPACT_SIDE_WIN.height * 0.5;
  const maxCenterY = Math.max(minCenterY, wa.y + wa.height - COMPACT_SIDE_WIN.height * 0.5);

  if (lockedEdge === 'top' || lockedEdge === 'bottom') {
    const mode = lockedEdge === 'bottom' ? DOCK_MODES.bottomEdge : DOCK_MODES.topEdge;
    let ratio = maxCenterX > minCenterX
      ? clamp((cursorX - minCenterX) / (maxCenterX - minCenterX), 0, 1)
      : 0.5;
    // Gentle center/corner magnetic detent on horizontal rail
    if (Math.abs(ratio - 0.5) <= 0.028) ratio = 0.5;
    else if (ratio <= 0.022) ratio = 0.0;
    else if (ratio >= 0.978) ratio = 1.0;

    const snappedCenterX = minCenterX + ratio * (maxCenterX - minCenterX);
    const x = Math.round(clamp(snappedCenterX - COMPACT_H_WIN.width * 0.5, wa.x, wa.x + wa.width - COMPACT_H_WIN.width));
    const y = mode === DOCK_MODES.bottomEdge
      ? Math.round(wa.y + wa.height - COMPACT_H_WIN.height)
      : wa.y;
    return {
      previewMode: mode,
      snappedEdge: lockedEdge,
      approachingEdge: lockedEdge,
      magnetStrength: 1,
      targetBounds: { x, y, width: COMPACT_H_WIN.width, height: COMPACT_H_WIN.height },
      dockPatch: { dockMode: mode, topAnchorRatio: Number(ratio.toFixed(4)) },
    };
  }

  if (lockedEdge === 'left' || lockedEdge === 'right') {
    const mode = lockedEdge === 'left' ? DOCK_MODES.leftEdge : DOCK_MODES.rightEdge;
    const ratio = maxCenterY > minCenterY
      ? clamp((cursorY - minCenterY) / (maxCenterY - minCenterY), 0.04, 0.96)
      : 0.36;
    const snappedCenterY = minCenterY + ratio * (maxCenterY - minCenterY);
    const x = mode === DOCK_MODES.leftEdge
      ? wa.x
      : Math.round(wa.x + wa.width - COMPACT_SIDE_WIN.width);
    const y = Math.round(clamp(snappedCenterY - COMPACT_SIDE_WIN.height * 0.5, wa.y, wa.y + wa.height - COMPACT_SIDE_WIN.height));
    return {
      previewMode: mode,
      snappedEdge: lockedEdge,
      approachingEdge: lockedEdge,
      magnetStrength: 1,
      targetBounds: { x, y, width: COMPACT_SIDE_WIN.width, height: COMPACT_SIDE_WIN.height },
      dockPatch: { dockMode: mode, sideAnchorRatio: Number(ratio.toFixed(4)) },
    };
  }

  // Free floating mode: apply smooth gravitational tug as cursor enters the outer 118px magnetic field
  let pullX = 0;
  let pullY = 0;
  let approachingEdge = null;
  let magnetStrength = 0;

  const nearest = [
    { edge: 'top', dist: distTop, enter: ENTER_TB },
    { edge: 'bottom', dist: distBottom, enter: ENTER_TB },
    { edge: 'left', dist: distLeft, enter: ENTER_LR },
    { edge: 'right', dist: distRight, enter: ENTER_LR },
  ].sort((a, b) => a.dist - b.dist)[0];

  if (nearest && nearest.dist < APPROACH_RANGE) {
    const norm = clamp(1 - (nearest.dist - nearest.enter) / Math.max(1, APPROACH_RANGE - nearest.enter), 0, 1);
    const easePull = norm * norm;
    const pullPx = easePull * 14;
    approachingEdge = nearest.edge;
    magnetStrength = Number((easePull * 0.85).toFixed(3));
    if (nearest.edge === 'top') pullY = -pullPx;
    else if (nearest.edge === 'bottom') pullY = pullPx;
    else if (nearest.edge === 'left') pullX = -pullPx;
    else if (nearest.edge === 'right') pullX = pullPx;
  }

  const rawX = cursorX - COMPACT_H_WIN.width * 0.5 + pullX;
  const rawY = cursorY - 26 + pullY;
  const x = Math.round(clamp(rawX, wa.x + 2, wa.x + wa.width - COMPACT_H_WIN.width - 2));
  const y = Math.round(clamp(rawY, wa.y + 2, wa.y + wa.height - COMPACT_H_WIN.height - 2));
  return {
    previewMode: DOCK_MODES.floating,
    snappedEdge: null,
    approachingEdge,
    magnetStrength,
    targetBounds: { x, y, width: COMPACT_H_WIN.width, height: COMPACT_H_WIN.height },
    dockPatch: {
      dockMode: DOCK_MODES.floating,
      floatingTopCenter: {
        x: Math.round(clamp(x + COMPACT_H_WIN.width * 0.5, wa.x + 114, wa.x + wa.width - 114)),
        y: Math.round(clamp(y, wa.y + 4, wa.y + wa.height - COMPACT_H_WIN.height)),
      },
    },
  };
}

/**
 * Smooth ease-out glide frames for elastic snap-to-edge window transitions.
 */
function computeSpringGlideFrames(from, to, steps = 11) {
  const n = Math.max(1, Math.round(steps));
  const frames = [];
  for (let i = 1; i <= n; i += 1) {
    const t = i / n;
    // Crisp Apple ease-out quintic curve (fast departure, silky magnetic settle, zero window-border overflow)
    const e = 1 - Math.pow(1 - t, 3.4);
    frames.push({
      x: i === n ? Math.round(to.x) : Math.round(from.x + (to.x - from.x) * e),
      y: i === n ? Math.round(to.y) : Math.round(from.y + (to.y - from.y) * e),
      width: Math.round(to.width),
      height: Math.round(to.height),
    });
  }
  return frames;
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
  isHorizontalDockMode,
  getWindowSizeForMode,
  getCompactPillCenterOffset,
  computeDockBounds,
  clampDragPosition,
  resolveSnapFromPoint,
  getActiveDockPresetId,
  presetToDockPatch,
  evaluateLiveDragMagneticState,
  computeSpringGlideFrames,
  computeAdaptiveFrameStride,
};
