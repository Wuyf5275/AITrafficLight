'use strict';

(function () {
  const SPRITE_BASE = '../../assets/sprites/';
  const spriteCache = new Map();

  function loadSprite(name) {
    if (spriteCache.has(name)) return spriteCache.get(name);
    const img = new Image();
    img.src = `${SPRITE_BASE}${name}.png`;
    spriteCache.set(name, img);
    return img;
  }

  // Preload all 24 sprites once at startup
  const SPRITES = {
    duoduo: {
      idle: loadSprite('duoduo_idle'),
      working: loadSprite('duoduo_working'),
      attention: loadSprite('duoduo_attention'),
      done: loadSprite('duoduo_done'),
      run: loadSprite('duoduo_run'),
      jump: loadSprite('duoduo_jump'),
      cute: loadSprite('duoduo_cute'),
      lick: loadSprite('duoduo_lick'),
    },
    pixelPet: {
      idle: loadSprite('gpt_idle'),
      working: loadSprite('gpt_working'),
      attention: loadSprite('gpt_attention'),
      done: loadSprite('gpt_done'),
    },
    mochiGhost: {
      idle: loadSprite('gemini_idle'),
      working: loadSprite('gemini_working'),
      attention: loadSprite('gemini_attention'),
      done: loadSprite('gemini_done'),
    },
    appleAura: {
      idle: loadSprite('claude_idle'),
      working: loadSprite('claude_working'),
      attention: loadSprite('claude_attention'),
      done: loadSprite('claude_done'),
    },
    deepseekWhale: {
      idle: loadSprite('whale_idle'),
      working: loadSprite('whale_working'),
      attention: loadSprite('whale_attention'),
      done: loadSprite('whale_done'),
    },
  };

  function isImgReady(img) {
    return img && img.complete && img.naturalWidth > 0;
  }

  function smoothStep(x) {
    const c = Math.min(Math.max(x, 0), 1);
    return c * c * (3 - 2 * c);
  }

  // Unified 22s deterministic excursion clock (matches Swift IslandExcursionClock)
  const ExcursionClock = {
    cycleDuration: 22.0,
    homeDuration: 4.6,
    exitDuration: 0.75,
    roamDuration: 15.3,
    returnDuration: 0.75,

    phase(t, mood) {
      if (mood !== 'working') return { kind: 'atHome', isOutside: false };
      let c = t % this.cycleDuration;
      if (c < 0) c += this.cycleDuration;
      if (c < this.homeDuration) return { kind: 'atHome', isOutside: false };
      const tExitEnd = this.homeDuration + this.exitDuration;
      if (c < tExitEnd) {
        return { kind: 'exiting', progress: (c - this.homeDuration) / this.exitDuration, isOutside: true };
      }
      const tRoamEnd = tExitEnd + this.roamDuration;
      if (c < tRoamEnd) {
        const local = c - tExitEnd;
        return { kind: 'roaming', progress: local / this.roamDuration, localTime: local, isOutside: true };
      }
      const tReturnEnd = tRoamEnd + this.returnDuration;
      if (c < tReturnEnd) {
        return { kind: 'returning', progress: (c - tRoamEnd) / this.returnDuration, isOutside: true };
      }
      return { kind: 'atHome', isOutside: false };
    },

    landingBounceProgress(t, mood) {
      if (mood !== 'working') return null;
      let c = t % this.cycleDuration;
      if (c < 0) c += this.cycleDuration;
      const landStart = this.homeDuration + this.exitDuration + this.roamDuration + this.returnDuration; // 21.40
      const landDur = 0.65;
      if (c >= landStart) {
        const elapsed = c - landStart;
        return elapsed <= landDur ? elapsed / landDur : null;
      }
      const wrap = landDur - (this.cycleDuration - landStart);
      if (wrap > 0 && c < wrap) {
        return (c + (this.cycleDuration - landStart)) / landDur;
      }
      return null;
    },

    leftWingPatrolScale(t, mood) {
      if (mood !== 'working') return 1.0;
      let c = t % this.cycleDuration;
      if (c < 0) c += this.cycleDuration;
      const preExit = this.homeDuration - 0.55;
      if (c >= preExit && c < this.homeDuration) {
        const p = (c - preExit) / 0.55;
        return 1.0 - smoothStep(p);
      }
      const lp = this.landingBounceProgress(t, mood);
      if (lp !== null) {
        const ramp = Math.min(1, Math.max(0, (lp - 0.45) / 0.55));
        return smoothStep(ramp);
      }
      return 1.0;
    },
  };

  function drawStar(ctx, cx, cy, r, color) {
    ctx.save();
    ctx.fillStyle = color;
    ctx.beginPath();
    ctx.moveTo(cx, cy - r);
    ctx.quadraticCurveTo(cx, cy, cx + r, cy);
    ctx.quadraticCurveTo(cx, cy, cx, cy + r);
    ctx.quadraticCurveTo(cx, cy, cx - r, cy);
    ctx.quadraticCurveTo(cx, cy, cx, cy - r);
    ctx.closePath();
    ctx.fill();
    ctx.restore();
  }

  function drawHeart(ctx, x, y, s, color) {
    ctx.save();
    ctx.fillStyle = color;
    ctx.beginPath();
    ctx.moveTo(x, y + s * 0.45);
    ctx.bezierCurveTo(x - s * 0.55, y + s * 0.15, x - s * 0.62, y - s * 0.25, x - s * 0.27, y - s * 0.28);
    ctx.bezierCurveTo(x - s * 0.08, y - s * 0.30, x, y - s * 0.12, x, y - s * 0.08);
    ctx.bezierCurveTo(x, y - s * 0.12, x + s * 0.08, y - s * 0.30, x + s * 0.27, y - s * 0.28);
    ctx.bezierCurveTo(x + s * 0.62, y - s * 0.25, x + s * 0.55, y + s * 0.15, x, y + s * 0.45);
    ctx.closePath();
    ctx.fill();
    ctx.restore();
  }

  function drawAlertBadge(ctx, cx, cy, r, t) {
    const pulse = 1 + Math.sin(t * 7) * 0.1;
    const rr = r * pulse;
    ctx.save();
    ctx.beginPath();
    ctx.arc(cx, cy, rr, 0, Math.PI * 2);
    ctx.fillStyle = '#ff4752';
    ctx.fill();
    ctx.lineWidth = Math.max(0.8, rr * 0.2);
    ctx.strokeStyle = 'rgba(255,255,255,0.88)';
    ctx.stroke();

    ctx.fillStyle = '#ffffff';
    const bw = Math.max(1.2, rr * 0.34);
    ctx.fillRect(cx - bw * 0.5, cy - rr * 0.52, bw, rr * 0.64);
    ctx.beginPath();
    ctx.arc(cx, cy + rr * 0.36, bw * 0.55, 0, Math.PI * 2);
    ctx.fill();
    ctx.restore();
  }

  // Authentic Left-Wing Away Logos while character is running laps outside
  function drawLeftWingAwayHome(ctx, themeId, w, s, t, mood, poke) {
    const cx = w * 0.5;
    const cy = s * 0.53;
    ctx.save();

    if (themeId === 'minimalCat') {
      // Pink yarn ball + paw print cozy nest
      const bob = Math.sin(t * 2.4) * 1.1 - Math.sin(poke * Math.PI) * 3.0;
      const g = ctx.createRadialGradient(cx, cy, 1, cx, cy, s * 0.62);
      g.addColorStop(0, 'rgba(255, 200, 140, 0.30)');
      g.addColorStop(1, 'rgba(255, 200, 140, 0)');
      ctx.fillStyle = g;
      ctx.beginPath();
      ctx.ellipse(cx, cy, s * 0.62, s * 0.44, 0, 0, Math.PI * 2);
      ctx.fill();

      // Curly yarn tail
      ctx.strokeStyle = 'rgba(255, 178, 202, 0.85)';
      ctx.lineWidth = 1.4;
      ctx.lineCap = 'round';
      ctx.beginPath();
      ctx.moveTo(cx + 1, cy + 4);
      ctx.bezierCurveTo(cx + 7, cy + 8, cx + 12, cy + 1, cx + 17, cy + 3 + Math.sin(t * 3.2) * 1.4);
      ctx.stroke();

      // Yarn ball
      const r = s * 0.28;
      const bx = cx - 4;
      const by = cy + bob;
      const bg = ctx.createRadialGradient(bx - r * 0.3, by - r * 0.35, 1, bx, by, r * 1.1);
      bg.addColorStop(0, '#ffdbe6');
      bg.addColorStop(0.6, '#fa9ebd');
      bg.addColorStop(1, '#e07094');
      ctx.fillStyle = bg;
      ctx.beginPath();
      ctx.arc(bx, by, r, 0, Math.PI * 2);
      ctx.fill();
      ctx.strokeStyle = 'rgba(255,255,255,0.55)';
      ctx.lineWidth = 0.75;
      ctx.stroke();

      // Mini paw icon
      const px = cx + 10;
      const py = cy - 3 + Math.sin(t * 2.8 + 1) * 1.1;
      const alpha = 0.68 + 0.25 * Math.sin(t * 3);
      ctx.fillStyle = `rgba(255, 199, 217, ${alpha})`;
      ctx.beginPath();
      ctx.ellipse(px, py, 2.8, 2.0, 0, 0, Math.PI * 2);
      ctx.fill();
      for (const [dx, dy] of [[-2.8, -3.1], [0, -4.1], [2.8, -3.1]]) {
        ctx.beginPath();
        ctx.arc(px + dx, py + dy, 1.1, 0, Math.PI * 2);
        ctx.fill();
      }
    } else if (themeId === 'pixelPet') {
      // Rotating monochrome OpenAI 6-loop hexagonal knot logo
      const g = ctx.createRadialGradient(cx, cy, 1, cx, cy, 12.5);
      g.addColorStop(0, 'rgba(255, 255, 255, 0.24)');
      g.addColorStop(1, 'rgba(255, 255, 255, 0)');
      ctx.fillStyle = g;
      ctx.beginPath();
      ctx.arc(cx, cy, 12.5, 0, Math.PI * 2);
      ctx.fill();

      ctx.translate(cx, cy);
      ctx.rotate(t * 0.62);
      ctx.strokeStyle = 'rgba(255, 255, 255, 0.92)';
      ctx.lineWidth = 1.25;
      ctx.lineCap = 'round';
      ctx.lineJoin = 'round';
      for (let i = 0; i < 6; i += 1) {
        ctx.save();
        ctx.rotate((i * Math.PI) / 3);
        ctx.beginPath();
        ctx.moveTo(-1.4, -2.0);
        ctx.lineTo(2.3, -2.0);
        ctx.arc(2.3, -4.8, 2.75, Math.PI * 0.5, -Math.PI * 0.67, true);
        ctx.lineTo(-1.4, -2.0);
        ctx.stroke();
        ctx.restore();
      }
    } else if (themeId === 'mochiGhost') {
      // Glowing Gemini iridescent blue-violet curved 4-point star logo
      const pulse = 1 + Math.sin(t * 2.8) * 0.08;
      const g = ctx.createRadialGradient(cx, cy, 1, cx, cy, 13);
      g.addColorStop(0, 'rgba(112, 143, 255, 0.36)');
      g.addColorStop(0.55, 'rgba(184, 112, 255, 0.18)');
      g.addColorStop(1, 'rgba(184, 112, 255, 0)');
      ctx.fillStyle = g;
      ctx.beginPath();
      ctx.arc(cx, cy, 13, 0, Math.PI * 2);
      ctx.fill();

      const r = 8.2 * pulse;
      const lg = ctx.createLinearGradient(cx - r, cy - r, cx + r, cy + r);
      lg.addColorStop(0, '#4d9eff');
      lg.addColorStop(0.5, '#9470ff');
      lg.addColorStop(1, '#db7aff');
      ctx.fillStyle = lg;
      ctx.beginPath();
      ctx.moveTo(cx, cy - r);
      ctx.quadraticCurveTo(cx + r * 0.14, cy - r * 0.14, cx + r, cy);
      ctx.quadraticCurveTo(cx + r * 0.14, cy + r * 0.14, cx, cy + r);
      ctx.quadraticCurveTo(cx - r * 0.14, cy + r * 0.14, cx - r, cy);
      ctx.quadraticCurveTo(cx - r * 0.14, cy - r * 0.14, cx, cy - r);
      ctx.closePath();
      ctx.fill();
      ctx.strokeStyle = 'rgba(255,255,255,0.45)';
      ctx.lineWidth = 0.6;
      ctx.stroke();
      drawStar(ctx, cx + 7.2, cy - 5.4, 2.3, 'rgba(210,224,255,0.88)');
    } else if (themeId === 'appleAura') {
      // Rotating Claude warm terracotta starburst emblem
      const g = ctx.createRadialGradient(cx, cy, 1, cx, cy, 12);
      g.addColorStop(0, 'rgba(250, 158, 86, 0.34)');
      g.addColorStop(1, 'rgba(250, 158, 86, 0)');
      ctx.fillStyle = g;
      ctx.beginPath();
      ctx.arc(cx, cy, 12, 0, Math.PI * 2);
      ctx.fill();

      const rot = t * 1.1;
      ctx.strokeStyle = 'rgba(255, 184, 108, 0.90)';
      ctx.lineWidth = 1.5;
      ctx.lineCap = 'round';
      for (let i = 0; i < 8; i += 1) {
        const ang = rot + (i * Math.PI) / 4;
        ctx.beginPath();
        ctx.moveTo(cx + Math.cos(ang) * 2.0, cy + Math.sin(ang) * 2.0);
        ctx.lineTo(cx + Math.cos(ang) * 6.8, cy + Math.sin(ang) * 6.8);
        ctx.stroke();
      }
    } else if (themeId === 'deepseekWhale') {
      // Smiling blue DeepSeek whale logo bobbing with bubble
      const wy = cy + Math.sin(t * 2.6) * 1.0;
      const g = ctx.createRadialGradient(cx, wy, 1, cx, wy, 13);
      g.addColorStop(0, 'rgba(71, 133, 255, 0.38)');
      g.addColorStop(0.6, 'rgba(56, 209, 255, 0.16)');
      g.addColorStop(1, 'rgba(56, 209, 255, 0)');
      ctx.fillStyle = g;
      ctx.beginPath();
      ctx.ellipse(cx, wy, 13, 9.8, 0, 0, Math.PI * 2);
      ctx.fill();

      ctx.save();
      ctx.translate(cx, wy);
      const wg = ctx.createLinearGradient(-8, -5, 8, 5);
      wg.addColorStop(0, '#4d73ff');
      wg.addColorStop(1, '#3db8ff');
      ctx.fillStyle = wg;
      ctx.beginPath();
      ctx.moveTo(-5.2, 2.2);
      ctx.bezierCurveTo(-7.4, 1.2, -7.8, -1.4, -8.6, -3.2);
      ctx.quadraticCurveTo(-8.0, -5.2, -5.8, -3.8);
      ctx.quadraticCurveTo(-5.0, -5.2, -3.6, -5.4);
      ctx.quadraticCurveTo(-2.4, -3.2, -4.2, -1.2);
      ctx.bezierCurveTo(-1.4, -5.6, 5.4, -6.2, 7.4, -2.2);
      ctx.bezierCurveTo(9.2, -0.2, 9.2, 2.2, 8.0, 3.4);
      ctx.bezierCurveTo(4.8, 5.8, -2.2, 5.4, -5.2, 2.2);
      ctx.closePath();
      ctx.fill();
      ctx.strokeStyle = 'rgba(255,255,255,0.45)';
      ctx.lineWidth = 0.55;
      ctx.stroke();

      ctx.fillStyle = '#ffffff';
      ctx.beginPath();
      ctx.arc(4.8, -0.1, 0.9, 0, Math.PI * 2);
      ctx.fill();
      ctx.restore();

      const dropP = (t * 1.1) % 1.0;
      const dropAlpha = Math.sin(dropP * Math.PI) * 0.85;
      ctx.fillStyle = `rgba(133, 230, 255, ${dropAlpha})`;
      ctx.beginPath();
      ctx.arc(cx + 2.5, wy - 5.5 - dropP * 4.5, 1.15, 0, Math.PI * 2);
      ctx.fill();
    }

    ctx.restore();
  }

  function pickSpriteForTheme(themeId, mood, t, poke, pokeNonce) {
    if (themeId === 'minimalCat') {
      const d = SPRITES.duoduo;
      if (poke > 0.15) return d.jump;
      if (mood === 'idle') {
        const c = t % 9.0;
        if (c > 5.0 && c < 7.2) return d.lick;
        if (c >= 7.2 && c < 8.4) return d.cute;
        return d.idle;
      }
      if (mood === 'working') {
        const c = t % 8.8;
        if (c < 3.0) return Math.floor(t * 6) % 2 === 0 ? d.run : d.working;
        if (c < 4.5) return d.jump;
        if (c < 6.6) return d.lick;
        return d.cute;
      }
      if (mood === 'attention') {
        return (t % 1.28) < 0.66 ? d.attention : d.cute;
      }
      const cc = t % 3.2;
      if (cc < 1.5) return d.jump;
      if (cc > 2.2) return d.cute;
      return d.done;
    }

    const set = SPRITES[themeId] || SPRITES.pixelPet;
    if (poke > 0.15) {
      return (pokeNonce % 2 === 0 ? set.done : set.attention) || set[mood] || set.idle;
    }
    return set[mood] || set.idle;
  }

  function renderStageCanvas(canvas, opts) {
    const {
      themeId, mood, t, pokeAge, arrivalAge, wasUrgentRecall,
      allowExcursionHandoff, pokeNonce,
    } = opts;
    const dpr = window.devicePixelRatio || 1;
    const rect = canvas.getBoundingClientRect();
    if (rect.width <= 0 || rect.height <= 0) return;

    const targetW = Math.round(rect.width * dpr);
    const targetH = Math.round(rect.height * dpr);
    if (canvas.width !== targetW || canvas.height !== targetH) {
      canvas.width = targetW;
      canvas.height = targetH;
    }

    const ctx = canvas.getContext('2d');
    ctx.save();
    ctx.scale(dpr, dpr);
    ctx.clearRect(0, 0, rect.width, rect.height);

    const w = rect.width;
    const s = Math.min(rect.width, rect.height);
    const poke = (pokeAge >= 0 && pokeAge < 0.95) ? (1 - pokeAge / 0.95) : 0;
    const phase = allowExcursionHandoff ? ExcursionClock.phase(t, mood) : { kind: 'atHome', isOutside: false };

    if (phase.isOutside) {
      drawLeftWingAwayHome(ctx, themeId, w, s, t, mood, poke);
      ctx.restore();
      return;
    }

    const theme = window.ISLAND_THEMES[themeId] || window.ISLAND_THEMES.minimalCat;
    const clockLanding = allowExcursionHandoff ? ExcursionClock.landingBounceProgress(t, mood) : null;
    const moodLanding = (allowExcursionHandoff && arrivalAge >= 0 && arrivalAge < 0.68)
      ? arrivalAge / 0.68
      : null;
    const landingP = moodLanding !== null ? moodLanding : clockLanding;

    const patrolSpan = Math.max(0, (w - s) * 0.36);
    const patrolScale = allowExcursionHandoff ? ExcursionClock.leftWingPatrolScale(t, mood) : 1;
    const effSpan = moodLanding !== null ? 0 : patrolSpan * patrolScale;

    let offsetX = 0;
    let offsetY = 0;
    let scaleX = 1;
    let scaleY = 1;
    let tilt = 0;

    if (poke > 0.12) {
      const hop = Math.sin(poke * Math.PI);
      offsetY = -hop * s * 0.12;
      scaleX = 1 + hop * 0.06;
      scaleY = 1 + hop * 0.08;
      tilt = Math.sin(poke * Math.PI * 2) * 0.08;
    } else if (mood === 'idle') {
      const breath = Math.sin(t * 2.0);
      offsetY = breath * s * 0.018;
      scaleX = 1 + breath * 0.025;
      scaleY = 1 - breath * 0.025;
    } else if (mood === 'working') {
      const sway = Math.sin(t * 1.8);
      const tap = Math.abs(Math.sin(t * 8.4));
      offsetX = effSpan > 0 ? sway * effSpan * 0.55 : sway * s * 0.04;
      offsetY = -tap * s * 0.055;
      scaleX = 1 + (1 - tap) * 0.04;
      scaleY = 1 + tap * 0.05;
      tilt = sway * 0.06;
    } else if (mood === 'attention') {
      const bounce = Math.abs(Math.sin(t * 5.8));
      offsetY = -bounce * s * 0.10;
      scaleX = 1 - bounce * 0.04;
      scaleY = 1 + bounce * 0.06;
      tilt = Math.sin(t * 5.8) * 0.09;
    } else if (mood === 'done') {
      const sway = Math.sin(t * 3.4);
      const hop = Math.abs(Math.sin(t * 6.0));
      offsetY = -hop * s * 0.07;
      scaleX = 1 + (1 - hop) * 0.04;
      scaleY = 1 + hop * 0.05;
      tilt = sway * 0.09;
    }

    const cx = w * 0.5 + offsetX;
    const cy = s * 0.53 + offsetY;

    // Soft mood backdrop glow
    const glowR = s * 0.52;
    const g = ctx.createRadialGradient(cx, cy, s * 0.04, cx, cy, glowR);
    const glowCol = mood === 'attention' ? '#ff4c58' : (mood === 'done' ? '#38de8f' : theme.primary);
    g.addColorStop(0, `${glowCol}44`);
    g.addColorStop(1, 'rgba(0,0,0,0)');
    ctx.fillStyle = g;
    ctx.beginPath();
    ctx.arc(cx, cy, glowR, 0, Math.PI * 2);
    ctx.fill();

    // Attention dual radar ring
    if (mood === 'attention') {
      const rp = (t % 1.05) / 1.05;
      const rr = s * (0.26 + rp * 0.28);
      ctx.strokeStyle = `rgba(255, 76, 88, ${(1 - rp) * 0.72})`;
      ctx.lineWidth = Math.max(0.9, s * 0.03);
      ctx.beginPath();
      ctx.arc(cx, cy, rr, 0, Math.PI * 2);
      ctx.stroke();
    }

    // Landing ripple burst when returning from excursion
    if (landingP !== null) {
      const fade = Math.pow(1 - landingP, 1.25);
      const r = s * (0.22 + landingP * 0.48);
      ctx.strokeStyle = (wasUrgentRecall ? '#ff5468' : theme.primary);
      ctx.globalAlpha = fade * 0.8;
      ctx.lineWidth = 1.4;
      ctx.beginPath();
      ctx.ellipse(w * 0.5, s * 0.54, r * 1.18, r * 0.72, 0, 0, Math.PI * 2);
      ctx.stroke();
      ctx.globalAlpha = 1;

      const damp = Math.exp(-landingP * 4.2);
      const jelly = Math.sin(landingP * Math.PI * 2.5) * damp;
      scaleX *= (1 + jelly * 0.22);
      scaleY *= (1 - jelly * 0.20);
    }

    // Draw character sprite
    const img = pickSpriteForTheme(themeId, mood, t, poke, pokeNonce);
    const drawSide = s * 0.98;
    if (isImgReady(img)) {
      ctx.save();
      ctx.translate(cx, cy);
      ctx.rotate(tilt);
      ctx.scale(scaleX, scaleY);
      ctx.imageSmoothingEnabled = true;
      ctx.drawImage(img, -drawSide * 0.5, -drawSide * 0.5, drawSide, drawSide);
      ctx.restore();
    }

    if (mood === 'attention') {
      drawAlertBadge(ctx, cx + s * 0.34, cy - s * 0.30, s * 0.115, t);
    } else if (mood === 'done') {
      drawStar(ctx, cx - s * 0.34, cy - s * 0.26, s * 0.075, '#ffd954');
      drawStar(ctx, cx + s * 0.35, cy - s * 0.30, s * 0.07, '#4ef2a6');
    }

    if (poke > 0.03) {
      const prog = 1 - poke;
      for (let i = 0; i < 3; i += 1) {
        const ang = -Math.PI * 0.75 + i * 0.45;
        const dist = prog * s * 0.36;
        const px = w * 0.5 + Math.cos(ang) * dist;
        const py = s * 0.36 + Math.sin(ang) * dist - prog * s * 0.08;
        drawStar(ctx, px, py, s * 0.07 * (1 - prog * 0.4), theme.primary);
      }
    }

    ctx.restore();
  }

  function sampleTwoLapPatrol(p, homeFrac) {
    const rightEnd = 0.88;
    if (p < 0.22) {
      return { normX: homeFrac + smoothStep(p / 0.22) * (rightEnd - homeFrac), facing: 1, hop: 0, turn: false };
    }
    if (p < 0.29) {
      const f = (p - 0.22) / 0.07;
      return { normX: rightEnd, facing: 1, hop: Math.sin(f * Math.PI), turn: true };
    }
    if (p < 0.51) {
      return { normX: rightEnd - smoothStep((p - 0.29) / 0.22) * (rightEnd - homeFrac), facing: -1, hop: 0, turn: false };
    }
    if (p < 0.72) {
      return { normX: homeFrac + smoothStep((p - 0.51) / 0.21) * (rightEnd - homeFrac), facing: 1, hop: 0, turn: false };
    }
    if (p < 0.79) {
      const f = (p - 0.72) / 0.07;
      return { normX: rightEnd, facing: -1, hop: Math.sin(f * Math.PI), turn: true };
    }
    return { normX: rightEnd - smoothStep((p - 0.79) / 0.21) * (rightEnd - homeFrac), facing: -1, hop: 0, turn: false };
  }

  function renderExcursionCanvas(canvas, islandRect, opts) {
    const { themeId, mood, t, pokeAge, isExpanded } = opts;
    const dpr = window.devicePixelRatio || 1;
    const winW = window.innerWidth;
    const winH = window.innerHeight;
    const targetW = Math.round(winW * dpr);
    const targetH = Math.round(winH * dpr);
    if (canvas.width !== targetW || canvas.height !== targetH) {
      canvas.width = targetW;
      canvas.height = targetH;
    }

    const ctx = canvas.getContext('2d');
    ctx.save();
    ctx.scale(dpr, dpr);
    ctx.clearRect(0, 0, winW, winH);

    const phase = ExcursionClock.phase(t, mood);
    if (!phase.isOutside || !islandRect || islandRect.width < 40) {
      ctx.restore();
      return;
    }

    const theme = window.ISLAND_THEMES[themeId] || window.ISLAND_THEMES.minimalCat;
    const xMin = islandRect.left + 12;
    const xMax = islandRect.right - 12;
    const span = Math.max(40, xMax - xMin);
    const size = isExpanded ? 34 : 30;
    const groundY = Math.min(winH - 6, islandRect.bottom + (isExpanded ? 30 : 28));
    const restY = groundY - size * 0.48;
    const leftHome = {
      x: islandRect.left + (isExpanded ? 46 : 36),
      y: isExpanded ? islandRect.bottom - 6 : islandRect.top + islandRect.height * 0.5,
    };
    const homeFrac = Math.min(Math.max((leftHome.x - xMin) / span, 0.06), 0.22);
    const startPt = { x: xMin + homeFrac * span, y: restY };

    const poke = (pokeAge >= 0 && pokeAge < 1.1) ? (1 - pokeAge / 1.1) : 0;
    let cx = startPt.x;
    let cy = startPt.y;
    let facing = 1;
    let liftY = Math.sin(poke * Math.PI) * 9;
    let isRoaming = false;
    let isDancing = false;
    let useAttentionPose = poke > 0.12;

    if (phase.kind === 'exiting') {
      const e = smoothStep(phase.progress);
      cx = leftHome.x + (startPt.x - leftHome.x) * e;
      cy = leftHome.y + (startPt.y - leftHome.y) * e - Math.sin(phase.progress * Math.PI) * 9.5;
      // Portal halo
      ctx.strokeStyle = theme.primary;
      ctx.globalAlpha = Math.sin(phase.progress * Math.PI) * 0.72;
      ctx.lineWidth = 1.4;
      ctx.beginPath();
      ctx.ellipse(leftHome.x, leftHome.y, 6 + phase.progress * 11, (6 + phase.progress * 11) * 0.75, 0, 0, Math.PI * 2);
      ctx.stroke();
      ctx.globalAlpha = 1;
    } else if (phase.kind === 'returning') {
      const e = smoothStep(phase.progress);
      cx = startPt.x + (leftHome.x - startPt.x) * e;
      cy = startPt.y + (leftHome.y - startPt.y) * e - Math.sin(phase.progress * Math.PI) * 9.5;
      facing = -1;
      useAttentionPose = true;
      ctx.strokeStyle = theme.secondary;
      ctx.globalAlpha = Math.sin(phase.progress * Math.PI) * 0.72;
      ctx.lineWidth = 1.4;
      ctx.beginPath();
      const rr = 16 - phase.progress * 7;
      ctx.ellipse(leftHome.x, leftHome.y, rr, rr * 0.75, 0, 0, Math.PI * 2);
      ctx.stroke();
      ctx.globalAlpha = 1;
    } else if (phase.kind === 'roaming') {
      isRoaming = true;
      const p = phase.progress;
      if (themeId === 'deepseekWhale' && ((p >= 0.22 && p < 0.48) || (p >= 0.70 && p < 0.90))) {
        isDancing = true;
        const stageNorm = p < 0.5 ? 0.78 : homeFrac + 0.08;
        const sideStep = Math.sin(t * 6.0) * 4.5;
        cx = xMin + stageNorm * span + sideStep;
        liftY += Math.abs(Math.sin(t * 5.0)) * 3.5;
      } else {
        const patrol = sampleTwoLapPatrol(p, homeFrac);
        cx = xMin + patrol.normX * span;
        facing = patrol.facing;
        if (patrol.turn) {
          useAttentionPose = true;
          liftY += patrol.hop * 9.0;
        } else {
          liftY += Math.abs(Math.sin(t * 8.2)) * 4.0;
        }
      }
    }

    // Bottom rim shimmer directly above the roaming pet
    const rimStart = Math.max(xMin, cx - 42);
    const rimEnd = Math.min(xMax, cx + 42);
    if (rimEnd > rimStart) {
      const rg = ctx.createLinearGradient(rimStart, islandRect.bottom, rimEnd, islandRect.bottom);
      rg.addColorStop(0, 'rgba(0,0,0,0)');
      rg.addColorStop(0.5, theme.primary);
      rg.addColorStop(1, 'rgba(0,0,0,0)');
      ctx.strokeStyle = rg;
      ctx.lineWidth = 2.2;
      ctx.beginPath();
      ctx.moveTo(rimStart, islandRect.bottom);
      ctx.lineTo(rimEnd, islandRect.bottom);
      ctx.stroke();
    }

    if (isRoaming) {
      if (isDancing) {
        // Neon cyber-idol stage ring for DeepSeek
        const pulse = 0.5 + 0.5 * Math.sin(t * 8);
        const rw = size * (0.95 + pulse * 0.2);
        const rh = 6.2 + pulse * 1.4;
        ctx.strokeStyle = '#3ddbff';
        ctx.lineWidth = 1.25;
        ctx.beginPath();
        ctx.ellipse(cx, groundY, rw * 0.5, rh * 0.5, 0, 0, Math.PI * 2);
        ctx.stroke();
      } else if (themeId === 'minimalCat') {
        // Trailing pink paw prints + fluttering butterfly
        for (let idx = 1; idx <= 3; idx += 1) {
          const px = cx - facing * idx * 14;
          if (px < xMin || px > xMax) continue;
          const py = groundY - 2 + (idx % 2 === 0 ? 1.2 : -1.2);
          ctx.fillStyle = `rgba(255, 158, 189, ${(1 - idx / 4.5) * 0.82})`;
          ctx.beginPath();
          ctx.ellipse(px, py, 2.2, 1.5, 0, 0, Math.PI * 2);
          ctx.fill();
        }
        const bx = Math.min(Math.max(cx + facing * 22, xMin), xMax);
        const by = groundY - 17 - Math.sin(t * 8.2) * 3.5;
        const wingW = 2.2 + Math.abs(Math.sin(t * 16)) * 2.8;
        ctx.fillStyle = '#ff94c8';
        ctx.beginPath();
        ctx.ellipse(bx - wingW * 0.6, by, wingW * 0.6, 2.2, 0, 0, Math.PI * 2);
        ctx.fill();
        ctx.fillStyle = '#ffc76b';
        ctx.beginPath();
        ctx.ellipse(bx + wingW * 0.6, by, wingW * 0.6, 2.2, 0, 0, Math.PI * 2);
        ctx.fill();
      } else {
        // Glowing wake ribbon & trailing stars
        const startX = cx - facing * 10;
        const endX = Math.min(Math.max(xMin, startX - facing * 74), xMax);
        if (Math.abs(endX - startX) > 4) {
          const wg = ctx.createLinearGradient(startX, groundY - 8, endX, groundY - 8);
          wg.addColorStop(0, `${theme.primary}aa`);
          wg.addColorStop(0.45, `${theme.secondary}44`);
          wg.addColorStop(1, 'rgba(0,0,0,0)');
          ctx.strokeStyle = wg;
          ctx.lineWidth = 3.2;
          ctx.lineCap = 'round';
          ctx.beginPath();
          ctx.moveTo(startX, groundY - 8);
          ctx.lineTo(endX, groundY - 8);
          ctx.stroke();
        }
        for (let i = 0; i < 3; i += 1) {
          const ph = (t * 1.4 + i * 0.33) % 1.0;
          const sx = cx - facing * (12 + ph * 56);
          if (sx < xMin || sx > xMax) continue;
          const sy = groundY - 9 + Math.sin(ph * Math.PI * 2 + i) * 4;
          drawStar(ctx, sx, sy, 2.7, i % 2 === 0 ? theme.primary : theme.sparkleAlt);
        }
      }

      // Ground shadow
      const sScale = Math.max(0.45, 1 - liftY / 20);
      ctx.fillStyle = `rgba(0,0,0,${0.24 * sScale})`;
      ctx.beginPath();
      ctx.ellipse(cx, groundY, 9 * sScale, 1.8 * sScale, 0, 0, Math.PI * 2);
      ctx.fill();
    }

    // Choose excursion sprite
    let img;
    let flipX = 1;
    if (themeId === 'minimalCat') {
      const d = SPRITES.duoduo;
      if (phase.kind === 'exiting' || phase.kind === 'returning' || poke > 0.12) {
        img = d.jump;
        flipX = phase.kind === 'returning' ? -1 : 1;
      } else {
        const beat = (t * 6.8) % 1;
        img = beat < 0.64 ? d.run : d.working;
        flipX = beat < 0.64 ? facing : -facing;
      }
    } else if (themeId === 'deepseekWhale') {
      const w = SPRITES.deepseekWhale;
      if (isDancing) {
        const slot = Math.floor(t * 1.6) % 3;
        img = slot === 0 ? w.working : (slot === 1 ? w.attention : w.done);
      } else {
        img = (facing > 0 ? w.done : w.attention) || w.working;
      }
    } else {
      const set = SPRITES[themeId] || SPRITES.pixelPet;
      img = useAttentionPose ? (set.attention || set.done) : (set.done || set.working);
    }

    if (isImgReady(img)) {
      const hopWave = Math.abs(Math.sin(t * 7.8));
      const tilt = facing * (0.055 + Math.sin(t * 7.8) * 0.055);
      const sx = 1 + (1 - hopWave) * 0.04 - hopWave * 0.02;
      const sy = 1 + hopWave * 0.05 - (1 - hopWave) * 0.03;
      ctx.save();
      ctx.translate(cx, cy - liftY);
      ctx.rotate(tilt);
      ctx.scale(flipX * sx, sy);
      ctx.drawImage(img, -size * 0.5, -size * 0.5, size, size);
      ctx.restore();
    }

    if (isDancing) {
      const notes = ['♪', '♫', '✦'];
      ctx.font = 'bold 9px "Segoe UI", sans-serif';
      for (let i = 0; i < notes.length; i += 1) {
        const ph = (t * 1.25 + i * 0.33) % 1.0;
        const side = i % 2 === 0 ? -1 : 1;
        const nx = cx + side * (11 + i * 3);
        const ny = (cy - liftY) - size * 0.25 - ph * 12;
        ctx.fillStyle = i % 2 === 0 ? `rgba(61, 219, 255, ${Math.sin(ph * Math.PI)})` : `rgba(92, 245, 219, ${Math.sin(ph * Math.PI)})`;
        ctx.fillText(notes[i], nx, ny);
      }
      if (Math.floor(t * 1.6) % 3 === 1) {
        drawHeart(ctx, cx, (cy - liftY) - size * 0.55, 6, '#6bf5ff');
      }
    }

    ctx.restore();
  }

  window.CompanionCanvas = {
    ExcursionClock,
    renderStageCanvas,
    renderExcursionCanvas,
  };
})();
