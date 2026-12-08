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

  function loadActionPack(prefix) {
    return {
      idle: loadSprite(`${prefix}_idle`),
      working: loadSprite(`${prefix}_working`),
      attention: loadSprite(`${prefix}_attention`),
      done: loadSprite(`${prefix}_done`),
      run: [1, 2, 3, 4].map((i) => loadSprite(`${prefix}_run_${i}`)),
      dance: [1, 2, 3, 4].map((i) => loadSprite(`${prefix}_dance_${i}`)),
    };
  }

  // Preload all 56 sprites (Duoduo x8 + 4 AI model skins x12 each)
  const SPRITES = {
    minimalCat: {
      idle: loadSprite('duoduo_idle'),
      working: loadSprite('duoduo_working'),
      attention: loadSprite('duoduo_attention'),
      done: loadSprite('duoduo_done'),
      run: loadSprite('duoduo_run'),
      jump: loadSprite('duoduo_jump'),
      cute: loadSprite('duoduo_cute'),
      lick: loadSprite('duoduo_lick'),
    },
    pixelPet: loadActionPack('gpt'),
    mochiGhost: loadActionPack('gemini'),
    appleAura: loadActionPack('claude'),
    deepseekWhale: loadActionPack('whale'),
    lxjFarmer: loadActionPack('lxj'),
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
      const bob = Math.sin(t * 2.4) * 1.1 - Math.sin(poke * Math.PI) * 3.0;
      const g = ctx.createRadialGradient(cx, cy, 1, cx, cy, s * 0.62);
      g.addColorStop(0, 'rgba(255, 200, 140, 0.30)');
      g.addColorStop(1, 'rgba(255, 200, 140, 0)');
      ctx.fillStyle = g;
      ctx.beginPath();
      ctx.ellipse(cx, cy, s * 0.62, s * 0.44, 0, 0, Math.PI * 2);
      ctx.fill();

      ctx.strokeStyle = 'rgba(255, 178, 202, 0.85)';
      ctx.lineWidth = 1.4;
      ctx.lineCap = 'round';
      ctx.beginPath();
      ctx.moveTo(cx + 1, cy + 4);
      ctx.bezierCurveTo(cx + 7, cy + 8, cx + 12, cy + 1, cx + 17, cy + 3 + Math.sin(t * 3.2) * 1.4);
      ctx.stroke();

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
    } else if (themeId === 'lxjFarmer') {
      // Authentic LaoXiangJi VI A-44 #13 steaming soup bowl emblem while the paper-cut hen roams!
      const by = cy + Math.sin(t * 2.4) * 0.9;
      const g = ctx.createRadialGradient(cx, by, 1, cx, by, 13);
      g.addColorStop(0, 'rgba(16, 200, 108, 0.40)');
      g.addColorStop(0.6, 'rgba(255, 214, 92, 0.14)');
      g.addColorStop(1, 'rgba(16, 200, 108, 0)');
      ctx.fillStyle = g;
      ctx.beginPath();
      ctx.ellipse(cx, by, 13, 10, 0, 0, Math.PI * 2);
      ctx.fill();

      ctx.save();
      ctx.translate(cx, by);
      ctx.fillStyle = '#12bc62';
      ctx.strokeStyle = 'rgba(255, 255, 255, 0.85)';
      ctx.lineWidth = 0.9;
      ctx.beginPath();
      ctx.moveTo(-7.8, 0.5);
      ctx.lineTo(7.8, 0.5);
      ctx.lineTo(5.6, 5.2);
      ctx.lineTo(2.8, 6.6);
      ctx.lineTo(-2.8, 6.6);
      ctx.lineTo(-5.6, 5.2);
      ctx.closePath();
      ctx.fill();
      ctx.stroke();

      for (let i = 0; i < 3; i += 1) {
        const sx = (i - 1) * 3.8;
        const ph = t * 3.2 + i * 0.9;
        const sa = 0.55 + 0.38 * Math.sin(ph);
        ctx.strokeStyle = `rgba(198, 255, 218, ${sa.toFixed(3)})`;
        ctx.lineWidth = 1.35;
        ctx.lineCap = 'round';
        ctx.beginPath();
        ctx.moveTo(sx, -1.2);
        ctx.bezierCurveTo(sx - 1.4, -3.4, sx + 1.4, -5.4, sx + Math.sin(ph) * 1.2, -7.6);
        ctx.stroke();
      }
      ctx.restore();
    }

    ctx.restore();
  }

  function drawFluidSprite(ctx, {
    img,
    nextImg = null,
    blend = 0,
    x,
    y,
    size,
    scaleX = 1,
    scaleY = 1,
    tiltRad = 0,
    flipX = 1,
    nextFlipX = null,
    echoX = 0,
    echoY = 0,
    echoOpacity = 0,
  }) {
    if (!isImgReady(img)) return;
    const pivotY = size * 0.42;
    const drawY = -size * 0.5 - pivotY;
    const clampedBlend = Math.min(Math.max(blend || 0, 0), 1);
    const shouldBlend = isImgReady(nextImg) && nextImg !== img && clampedBlend > 0.01;
    const smoothB = clampedBlend * clampedBlend * (3 - 2 * clampedBlend);

    if (echoOpacity > 0.01) {
      ctx.save();
      ctx.globalAlpha = echoOpacity;
      ctx.translate(x + echoX, y + echoY + pivotY);
      ctx.rotate(tiltRad * 0.85);
      ctx.scale(scaleX * flipX * 0.96, scaleY * 0.96);
      ctx.imageSmoothingEnabled = true;
      ctx.drawImage(img, -size * 0.5, drawY, size, size);
      ctx.restore();
    }

    ctx.save();
    if (shouldBlend) {
      ctx.globalAlpha = 1 - smoothB * 0.44;
    }
    ctx.translate(x, y + pivotY);
    ctx.rotate(tiltRad);
    ctx.scale(scaleX * flipX, scaleY);
    ctx.imageSmoothingEnabled = true;
    ctx.drawImage(img, -size * 0.5, drawY, size, size);
    ctx.restore();

    if (shouldBlend) {
      const targetFlip = nextFlipX != null ? nextFlipX : flipX;
      ctx.save();
      ctx.globalAlpha = smoothB;
      ctx.translate(x, y + pivotY);
      ctx.rotate(tiltRad);
      ctx.scale(scaleX * targetFlip, scaleY);
      ctx.imageSmoothingEnabled = true;
      ctx.drawImage(nextImg, -size * 0.5, drawY, size, size);
      ctx.restore();
    }
  }

  function phasedSwitchPick(segments, cycle, t, fadeWin = 0.18) {
    let pos = t % cycle;
    if (pos < 0) pos += cycle;
    let prevEnd = 0;
    for (let i = 0; i < segments.length; i += 1) {
      const seg = segments[i];
      if (pos < seg.end || i === segments.length - 1) {
        const nextSeg = segments[(i + 1) % segments.length];
        const dur = Math.max(0.05, seg.end - prevEnd);
        const localFrac = Math.min(1, Math.max(0, (pos - prevEnd) / dur));
        const timeLeft = seg.end - pos;
        const timeIn = pos - prevEnd;
        const blend = (timeLeft < fadeWin && seg.img !== nextSeg.img)
          ? (1 - Math.max(0, timeLeft / fadeWin))
          : 0;
        const pop = timeIn < 0.20 ? (1 - timeIn / 0.20) : 0;
        const lift = typeof seg.lift === 'function' ? seg.lift(localFrac, t) : (seg.lift || 0);
        return { img: seg.img, nextImg: nextSeg.img, blend, lift, pop };
      }
      prevEnd = seg.end;
    }
    return { img: segments[0].img, nextImg: null, blend: 0, lift: 0, pop: 0 };
  }

  function pickStageSpriteAndLift(themeId, mood, t, poke, pokeNonce, allowExcursionHandoff) {
    if (themeId === 'minimalCat') {
      const d = SPRITES.minimalCat;
      if (poke > 0.12) return { img: d.jump, nextImg: null, blend: 0, lift: Math.sin(poke * Math.PI) * 0.12, pop: poke };
      if (mood === 'idle') {
        return phasedSwitchPick([
          { end: 5.0, img: d.idle, lift: 0 },
          { end: 7.2, img: d.lick, lift: 0 },
          { end: 8.4, img: d.cute, lift: 0 },
          { end: 9.0, img: d.idle, lift: 0 },
        ], 9.0, t, 0.20);
      }
      if (mood === 'working') {
        const pos = ((t % 8.8) + 8.8) % 8.8;
        if (pos < 3.0) {
          const sp = t * 6.5;
          const idx = Math.floor(sp) % 2;
          const frac = sp - Math.floor(sp);
          return {
            img: idx === 0 ? d.run : d.working,
            nextImg: idx === 0 ? d.working : d.run,
            blend: frac > 0.62 ? (frac - 0.62) / 0.38 : 0,
            lift: Math.abs(Math.sin(sp * Math.PI)) * 0.045,
            pop: 0,
          };
        }
        return phasedSwitchPick([
          { end: 3.0, img: d.run, lift: 0.04 },
          { end: 4.5, img: d.jump, lift: (f) => Math.sin(f * Math.PI) * 0.085 },
          { end: 6.6, img: d.lick, lift: 0 },
          { end: 8.8, img: d.cute, lift: (f) => Math.sin(f * Math.PI) * 0.025 },
        ], 8.8, t, 0.20);
      }
      if (mood === 'attention') {
        return phasedSwitchPick([
          { end: 0.64, img: d.attention, lift: 0.05 },
          { end: 1.28, img: d.cute, lift: 0.04 },
        ], 1.28, t, 0.16);
      }
      return phasedSwitchPick([
        { end: 1.5, img: d.jump, lift: (f) => Math.sin(f * Math.PI) * 0.095 },
        { end: 2.2, img: d.done, lift: 0.02 },
        { end: 3.2, img: d.cute, lift: (f) => Math.sin(f * Math.PI) * 0.03 },
      ], 3.2, t, 0.18);
    }

    const pack = SPRITES[themeId] || SPRITES.pixelPet;
    const base = pack[mood] || pack.idle;
    if (poke > 0.12 && pack.dance && pack.dance.length >= 4) {
      return {
        img: pack.dance[Math.abs(pokeNonce) % pack.dance.length],
        nextImg: null,
        blend: 0,
        lift: Math.sin(poke * Math.PI) * 0.11,
        pop: poke,
      };
    }

    if (mood === 'working' && pack.dance && pack.dance.length >= 4) {
      if (allowExcursionHandoff) {
        let c = t % ExcursionClock.cycleDuration;
        if (c < 0) c += ExcursionClock.cycleDuration;
        if (c >= 3.55 && c < ExcursionClock.homeDuration) {
          if (c < 4.15) {
            const left = 4.15 - c;
            return {
              img: pack.dance[3],
              nextImg: pack.dance[0],
              blend: left < 0.18 ? 1 - Math.max(0, left / 0.18) : 0,
              lift: 0.025,
              pop: c < 3.75 ? 1 - (c - 3.55) / 0.20 : 0,
            };
          }
          const hf = (c - 4.15) / Math.max(0.05, ExcursionClock.homeDuration - 4.15);
          return {
            img: pack.dance[0],
            nextImg: null,
            blend: 0,
            lift: Math.sin(hf * Math.PI) * 0.075,
            pop: c < 4.35 ? 1 - (c - 4.15) / 0.20 : 0,
          };
        }
        const preBlend = (c >= 3.37 && c < 3.55) ? (c - 3.37) / 0.18 : 0;
        return { img: base, nextImg: preBlend > 0 ? pack.dance[3] : null, blend: preBlend, lift: 0, pop: 0 };
      }
      return phasedSwitchPick([
        { end: 2.6, img: base, lift: 0 },
        { end: 3.4, img: pack.dance[3], lift: (f) => Math.sin(f * Math.PI) * 0.032 },
        { end: 4.1, img: pack.dance[1], lift: (f) => Math.sin(f * Math.PI) * 0.040 },
        { end: 4.8, img: pack.dance[2], lift: (f) => Math.sin(f * Math.PI) * 0.040 },
        { end: 5.6, img: pack.dance[0], lift: (f) => Math.sin(f * Math.PI) * 0.095 },
      ], 5.6, t, 0.18);
    }

    if (mood === 'done' && pack.dance && pack.dance.length >= 4) {
      return phasedSwitchPick([
        { end: 0.75, img: pack.dance[0], lift: (f) => Math.sin(f * Math.PI) * 0.115 },
        { end: 1.40, img: pack.dance[1], lift: (f) => Math.sin(f * Math.PI) * 0.032 },
        { end: 2.05, img: pack.dance[2], lift: (f) => Math.sin(f * Math.PI) * 0.032 },
        { end: 2.70, img: pack.dance[3], lift: (_f, now) => Math.abs(Math.sin(now * 7.4)) * 0.038 },
        { end: 4.50, img: base, lift: 0 },
      ], 4.5, t, 0.18);
    }

    return { img: base, nextImg: null, blend: 0, lift: 0, pop: 0 };
  }

  function renderStageCanvas(canvas, opts) {
    const {
      themeId, mood, t, pokeAge, arrivalAge, wasUrgentRecall,
      allowExcursionHandoff, isVerticalSide = false, dockMode = 'topEdge', pokeNonce,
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

    const pick = pickStageSpriteAndLift(themeId, mood, t, poke, pokeNonce, allowExcursionHandoff);

    const popElastic = Math.sin((pick.pop || 0) * Math.PI) * 0.05;
    let offsetX = 0;
    let offsetY = -pick.lift * s;
    let scaleX = 1 + popElastic;
    let scaleY = 1 - popElastic * 0.85;
    let tiltRad = 0;

    if (mood === 'idle') {
      const breath = Math.sin(t * 2.1);
      offsetX = Math.sin(t * 0.85) * s * 0.012;
      offsetY += breath * s * 0.016;
      scaleX *= (1 + breath * 0.022);
      scaleY *= (1 - breath * 0.020);
      tiltRad = Math.sin(t * 1.15) * 0.028;
    } else if (mood === 'working') {
      const tap = Math.abs(Math.sin(t * 6.8));
      const sq = (1 - tap) * 0.026;
      const stretch = pick.lift * 0.55;
      offsetX = Math.sin(t * 3.4) * s * 0.014;
      offsetY -= tap * s * 0.026;
      scaleX *= (1 + sq - stretch * 0.5);
      scaleY *= (1 - sq + stretch * 0.65);
      tiltRad = Math.sin(t * 3.4) * 0.042;
    } else if (mood === 'attention') {
      const c = ((t % 1.32) + 1.32) % 1.32;
      if (c < 0.12) {
        const k = Math.sin((c / 0.12) * Math.PI * 0.5);
        scaleX *= (1 + k * 0.075);
        scaleY *= (1 - k * 0.075);
      } else if (c < 0.44) {
        const p = (c - 0.12) / 0.32;
        const hop = Math.sin(p * Math.PI);
        offsetY -= hop * s * 0.095;
        scaleX *= (1 - hop * 0.055);
        scaleY *= (1 + hop * 0.068);
        tiltRad = 0.065 * Math.cos(p * Math.PI);
      } else if (c < 0.72) {
        const p = (c - 0.44) / 0.28;
        const hop = Math.sin(p * Math.PI) * 0.76;
        offsetY -= hop * s * 0.095;
        scaleX *= (1 - hop * 0.042);
        scaleY *= (1 + hop * 0.052);
        tiltRad = -0.055 * Math.cos(p * Math.PI);
      } else if (c < 0.90) {
        const lp = (c - 0.72) / 0.18;
        const damp = Math.sin(lp * Math.PI) * (1 - lp * 0.5);
        scaleX *= (1 + damp * 0.065);
        scaleY *= (1 - damp * 0.060);
      } else {
        tiltRad = Math.sin(t * 4.5) * 0.025;
      }
    } else if (mood === 'done') {
      const bounce = Math.abs(Math.sin(t * 4.6));
      const stretch = Math.min(0.075, pick.lift * 0.65);
      offsetX = Math.sin(t * 2.3) * s * 0.018;
      offsetY -= bounce * s * 0.024;
      scaleX *= (1 + (1 - bounce) * 0.028 - stretch * 0.55);
      scaleY *= (1 - (1 - bounce) * 0.026 + stretch * 0.70);
      tiltRad = Math.sin(t * 2.3) * 0.055;
    }

    const cx = w * 0.5 + offsetX;
    // In vertical side portrait showcase, ground the mascot cleanly inside the portrait window
    const cy = (isVerticalSide ? rect.height * 0.56 : s * 0.53) + offsetY;
    // Face inward toward the user's desktop when docked on the right edge!
    const portraitFlipX = (isVerticalSide && dockMode === 'rightEdge') ? -1 : 1;

    const glowR = s * 0.52;
    const g = ctx.createRadialGradient(cx, cy, s * 0.04, cx, cy, glowR);
    const glowCol = mood === 'attention' ? '#ff4c58' : (mood === 'done' ? '#38de8f' : theme.primary);
    g.addColorStop(0, `${glowCol}40`);
    g.addColorStop(1, 'rgba(0,0,0,0)');
    ctx.fillStyle = g;
    ctx.beginPath();
    ctx.arc(cx, cy, glowR, 0, Math.PI * 2);
    ctx.fill();

    if (mood === 'attention') {
      const rp = (t % 1.05) / 1.05;
      const rr = s * (0.26 + rp * 0.28);
      ctx.strokeStyle = `rgba(255, 76, 88, ${(1 - rp) * 0.72})`;
      ctx.lineWidth = Math.max(0.9, s * 0.03);
      ctx.beginPath();
      ctx.arc(cx, cy, rr, 0, Math.PI * 2);
      ctx.stroke();
    }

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
      scaleX *= (1 + jelly * 0.20);
      scaleY *= (1 - jelly * 0.18);
    }

    // Subtle soft floor pedestal shadow inside vertical portrait showcase window
    if (isVerticalSide) {
      ctx.fillStyle = 'rgba(0, 0, 0, 0.32)';
      ctx.beginPath();
      ctx.ellipse(w * 0.5, rect.height * 0.84, s * 0.28, 2.2, 0, 0, Math.PI * 2);
      ctx.fill();
    }

    const drawSide = s * (isVerticalSide ? 0.90 : 0.98);
    drawFluidSprite(ctx, {
      img: pick.img,
      nextImg: pick.nextImg,
      blend: pick.blend,
      x: cx,
      y: cy,
      size: drawSide,
      scaleX,
      scaleY,
      tiltRad: tiltRad * portraitFlipX,
      flipX: portraitFlipX,
    });

    if (mood === 'attention') {
      drawAlertBadge(ctx, cx + s * 0.34, cy - s * 0.30, s * 0.115, t);
    } else if (mood === 'done') {
      drawStar(ctx, cx - s * 0.34, cy - s * 0.26, s * 0.075, '#ffd954');
      drawStar(ctx, cx + s * 0.35, cy - s * 0.30, s * 0.07, '#4ef2a6');
    } else if (themeId === 'lxjFarmer' && mood === 'idle') {
      // Rising warm chicken-soup steam wisps
      for (let i = 0; i < 2; i += 1) {
        const p = (t * 0.55 + i * 0.5) % 1.0;
        const sx = cx + s * (i === 0 ? 0.10 : 0.22) + Math.sin(t * 2.8 + i * 1.7) * s * 0.03;
        const sy = cy - s * (0.12 + p * 0.28);
        const rr = s * (0.040 + p * 0.032);
        ctx.fillStyle = `rgba(255, 245, 214, ${(Math.sin(p * Math.PI) * 0.42).toFixed(3)})`;
        ctx.beginPath();
        ctx.arc(sx, sy, rr, 0, Math.PI * 2);
        ctx.fill();
      }
    } else if (themeId === 'lxjFarmer' && mood === 'working') {
      // Magnifying glass emerald-gold inspection glint
      drawStar(ctx, cx - portraitFlipX * s * 0.28, cy - s * 0.24, s * 0.07, '#ffd65c');
      drawStar(ctx, cx + portraitFlipX * s * 0.34, cy - s * 0.30, s * 0.055, '#4ef2a6');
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

  function renderExcursionCanvas(canvas, islandRect, opts) {
    const { themeId, mood, t, pokeAge, isExpanded, dockMode } = opts;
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

    // Compact vertical side-dock keeps pet neatly inside the vertical bar without clipping
    if (!isExpanded && (dockMode === 'leftEdge' || dockMode === 'rightEdge')) {
      ctx.restore();
      return;
    }

    const phase = ExcursionClock.phase(t, mood);
    if (!phase.isOutside || !islandRect || islandRect.width < 40) {
      ctx.restore();
      return;
    }

    const theme = window.ISLAND_THEMES[themeId] || window.ISLAND_THEMES.minimalCat;
    const xMin = islandRect.left + 12;
    const xMax = islandRect.right - 12;
    const span = Math.max(40, xMax - xMin);
    const size = isExpanded ? 36 : 33;
    // On bottomEdge (above Windows taskbar), let the mascot hop & dance along the TOP roof of the traffic bar!
    const isBottomRoof = dockMode === 'bottomEdge';
    const groundY = isBottomRoof
      ? Math.max(size * 0.68, islandRect.top + 3)
      : Math.min(winH - 6, islandRect.bottom + (isExpanded ? 32 : 30));
    const rimY = isBottomRoof ? islandRect.top : islandRect.bottom;
    const restY = groundY - size * 0.48;
    const leftHome = {
      x: islandRect.left + (isExpanded ? 46 : 38),
      y: isBottomRoof
        ? islandRect.top + 10
        : (isExpanded ? islandRect.bottom - 6 : islandRect.top + islandRect.height * 0.5),
    };
    const homeFrac = Math.min(Math.max((leftHome.x - xMin) / span, 0.06), 0.22);
    const startPt = { x: xMin + homeFrac * span, y: restY };

    const poke = (pokeAge >= 0 && pokeAge < 1.1) ? (1 - pokeAge / 1.1) : 0;
    let cx = startPt.x;
    let cy = startPt.y;
    let facing = 1;
    let liftY = Math.sin(poke * Math.PI) * 9.5;
    let isRoaming = false;
    let isDancing = false;
    let danceProgress = 0;

    if (phase.kind === 'exiting') {
      const e = smoothStep(phase.progress);
      cx = leftHome.x + (startPt.x - leftHome.x) * e;
      cy = leftHome.y + (startPt.y - leftHome.y) * e - Math.sin(phase.progress * Math.PI) * 10;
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
      cy = startPt.y + (leftHome.y - startPt.y) * e - Math.sin(phase.progress * Math.PI) * 10;
      facing = -1;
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
      const rightStage = 0.80;
      if (p < 0.21) {
        const f = smoothStep(p / 0.21);
        cx = xMin + (homeFrac + f * (rightStage - homeFrac)) * span;
        facing = 1;
      } else if (p < 0.46) {
        isDancing = true;
        danceProgress = (p - 0.21) / 0.25;
        cx = xMin + rightStage * span + Math.sin(danceProgress * Math.PI * 4) * 4.5;
      } else if (p < 0.67) {
        const f = smoothStep((p - 0.46) / 0.21);
        cx = xMin + (rightStage - f * (rightStage - homeFrac)) * span;
        facing = -1;
      } else if (p < 0.89) {
        isDancing = true;
        danceProgress = (p - 0.67) / 0.22;
        cx = xMin + (homeFrac + 0.10) * span + Math.sin(danceProgress * Math.PI * 3) * 3.8;
      } else {
        const f = smoothStep((p - 0.89) / 0.11);
        cx = xMin + ((homeFrac + 0.10) - f * 0.10) * span;
        facing = -1;
      }
    }

    // Rim shimmer along the active running edge (bottom edge on top/floating, top roof on bottomEdge)
    const rimStart = Math.max(xMin, cx - 42);
    const rimEnd = Math.min(xMax, cx + 42);
    if (rimEnd > rimStart) {
      const rg = ctx.createLinearGradient(rimStart, rimY, rimEnd, rimY);
      rg.addColorStop(0, 'rgba(0,0,0,0)');
      rg.addColorStop(0.5, theme.primary);
      rg.addColorStop(1, 'rgba(0,0,0,0)');
      ctx.strokeStyle = rg;
      ctx.lineWidth = 2.2;
      ctx.beginPath();
      ctx.moveTo(rimStart, rimY);
      ctx.lineTo(rimEnd, rimY);
      ctx.stroke();
    }

    // Select fluid sprite, continuous gait physics, crossfade & velocity echo
    let img;
    let nextImg = null;
    let blend = 0;
    let flipX = 1;
    let nextFlipX = null;
    let scaleX = 1;
    let scaleY = 1;
    let tiltRad = 0;
    let echoX = 0;
    let echoY = 0;
    let echoOpacity = 0;
    let isStarJumpBeat = false;

    if (themeId === 'minimalCat') {
      const d = SPRITES.minimalCat;
      if (phase.kind === 'exiting' || phase.kind === 'returning' || poke > 0.12) {
        img = d.jump;
        flipX = phase.kind === 'returning' ? -1 : 1;
        const arc = Math.sin((poke > 0.12 ? poke : phase.progress) * Math.PI);
        scaleX = 1 - arc * 0.05;
        scaleY = 1 + arc * 0.08;
        echoX = -flipX * 2.2;
        echoY = 1.4;
        echoOpacity = 0.13;
      } else if (isDancing) {
        const pos = danceProgress * 4;
        const beat = Math.floor(pos) % 4;
        const nextBeat = (beat + 1) % 4;
        const frac = pos - Math.floor(pos);
        const mapImg = (b) => (b === 0 ? d.jump : (b === 1 || b === 3 ? d.cute : d.lick));
        img = mapImg(beat);
        if (frac > 0.76) {
          nextImg = mapImg(nextBeat);
          blend = (frac - 0.76) / 0.24;
        }
        if (beat === 0) {
          const arc = Math.sin(frac * Math.PI);
          liftY += arc * 8.5;
          scaleX = 1 - arc * 0.05;
          scaleY = 1 + arc * 0.07;
          echoY = arc * 2.4;
          echoOpacity = arc * 0.13;
          isStarJumpBeat = true;
        } else {
          tiltRad = Math.sin(frac * Math.PI * 2) * 0.08;
          const b = Math.abs(Math.sin(frac * Math.PI * 2));
          scaleX = 1 + (1 - b) * 0.04;
          scaleY = 1 - (1 - b) * 0.04;
        }
      } else {
        const stridePhase = t * 7.4;
        const beat = stridePhase % 1;
        if (beat < 0.62) {
          img = d.run;
          flipX = facing;
          if (beat > 0.44) {
            nextImg = d.working;
            nextFlipX = -facing;
            blend = (beat - 0.44) / 0.18;
          }
        } else {
          img = d.working;
          flipX = -facing;
          if (beat > 0.82) {
            nextImg = d.run;
            nextFlipX = facing;
            blend = (beat - 0.82) / 0.18;
          }
        }
        const hop = Math.pow(Math.abs(Math.sin(stridePhase * Math.PI)), 1.25);
        liftY += hop * 4.4;
        scaleX = 1 + (1 - hop) * 0.065 - hop * 0.04;
        scaleY = 1 - (1 - hop) * 0.055 + hop * 0.068;
        tiltRad = facing * (0.045 + Math.sin(stridePhase * Math.PI * 2) * 0.055);
        echoX = -facing * 2.6;
        echoY = 0.4;
        echoOpacity = 0.13;
      }
    } else {
      const pack = SPRITES[themeId] || SPRITES.pixelPet;
      const fallback = pack.done || pack.working;
      if (poke > 0.12) {
        img = pack.dance[0] || fallback;
        isStarJumpBeat = true;
        const s = Math.sin(poke * Math.PI);
        scaleX = 1 - s * 0.05;
        scaleY = 1 + s * 0.08;
        echoY = 2.4;
        echoOpacity = 0.14;
      } else if (phase.kind === 'exiting' || phase.kind === 'returning') {
        img = pack.dance[0] || fallback;
        flipX = phase.kind === 'returning' ? -1 : 1;
        const arc = Math.sin(phase.progress * Math.PI);
        scaleX = 1 - arc * 0.05;
        scaleY = 1 + arc * 0.08;
        tiltRad = flipX * Math.cos(phase.progress * Math.PI) * 0.14;
        echoX = -flipX * 2.4;
        echoY = 1.4;
        echoOpacity = 0.14;
      } else if (isDancing) {
        const seq = [0, 1, 3, 2, 0, 1, 2, 3];
        const stepPos = danceProgress * seq.length;
        const idx = Math.min(seq.length - 1, Math.max(0, Math.floor(stepPos)));
        const nextIdx = (idx + 1) % seq.length;
        const frac = stepPos - Math.floor(stepPos);
        const sIdx = seq[idx];
        const nextSIdx = seq[nextIdx];
        img = pack.dance[sIdx] || fallback;
        if (frac > 0.76 && nextSIdx !== sIdx) {
          nextImg = pack.dance[nextSIdx] || fallback;
          blend = (frac - 0.76) / 0.24;
        }
        const arrivalElastic = Math.exp(-frac * 7.5) * Math.sin(frac * Math.PI * 3);
        if (sIdx === 0) {
          const arc = Math.sin(frac * Math.PI);
          liftY += arc * 9.0;
          const landSq = frac > 0.80 ? Math.sin(((frac - 0.80) / 0.20) * Math.PI) : 0;
          scaleX = 1 - arc * 0.055 + landSq * 0.075;
          scaleY = 1 + arc * 0.072 - landSq * 0.068;
          tiltRad = Math.sin(frac * Math.PI * 2) * 0.055;
          echoY = arc * 2.6;
          echoOpacity = arc * 0.14;
          isStarJumpBeat = true;
        } else if (sIdx === 1 || sIdx === 2) {
          const waveArc = Math.sin(frac * Math.PI);
          liftY += waveArc * 2.8;
          scaleX = 1 + arrivalElastic * 0.055;
          scaleY = 1 - arrivalElastic * 0.050 + waveArc * 0.025;
          tiltRad = (sIdx === 1 ? -1 : 1) * (0.045 + waveArc * 0.042);
        } else {
          const bounce = Math.abs(Math.sin(frac * Math.PI * 2));
          liftY += bounce * 2.2;
          scaleX = 1 + (1 - bounce) * 0.045;
          scaleY = 1 - (1 - bounce) * 0.042;
          tiltRad = Math.sin(frac * Math.PI * 2) * 0.070;
        }
      } else {
        // High-refresh fluid running: 10.5 FPS stride + 38% optical micro-crossfade
        // + continuous sine gait arc + feet-anchored squash/stretch + momentum lean + sprint echo!
        flipX = facing;
        const stridePhase = t * 10.5;
        const gait = Math.pow(Math.abs(Math.sin((stridePhase * 0.5) * Math.PI)), 1.25);
        const count = pack.run.length || 1;
        const rIdx = Math.floor(stridePhase) % count;
        const nextRIdx = (rIdx + 1) % count;
        const frac = stridePhase - Math.floor(stridePhase);
        img = pack.run[rIdx] || fallback;
        if (frac > 0.62) {
          nextImg = pack.run[nextRIdx] || fallback;
          blend = (frac - 0.62) / 0.38;
        }
        liftY += gait * 4.4;
        scaleX = 1 + (1 - gait) * 0.048 - gait * 0.032;
        scaleY = 1 - (1 - gait) * 0.045 + gait * 0.042;
        tiltRad = facing * (0.055 + Math.sin(stridePhase * Math.PI) * 0.032);
        echoX = -facing * 2.8;
        echoY = 0.4;
        echoOpacity = 0.14;
      }
    }

    if (isRoaming) {
      if (isDancing) {
        const pulse = 0.5 + 0.5 * Math.sin(t * 7.5);
        const rw = size * (0.94 + pulse * 0.18);
        const rh = 6.2 + pulse * 1.4;
        ctx.strokeStyle = theme.primary;
        ctx.lineWidth = 1.2;
        ctx.beginPath();
        ctx.ellipse(cx, groundY, rw * 0.5, rh * 0.5, 0, 0, Math.PI * 2);
        ctx.stroke();
      } else if (themeId === 'minimalCat') {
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

      const sScale = Math.max(0.42, 1 - liftY / 20);
      ctx.fillStyle = `rgba(0,0,0,${0.24 * sScale})`;
      ctx.beginPath();
      ctx.ellipse(cx, groundY, 9 * sScale, 1.8 * sScale, 0, 0, Math.PI * 2);
      ctx.fill();
    }

    drawFluidSprite(ctx, {
      img,
      nextImg,
      blend,
      x: cx,
      y: cy - liftY,
      size,
      scaleX,
      scaleY,
      tiltRad,
      flipX,
      nextFlipX,
      echoX,
      echoY,
      echoOpacity,
    });

    if (isDancing) {
      if (isStarJumpBeat) {
        drawHeart(ctx, cx, (cy - liftY) - size * 0.55, 5.8, theme.sparkleAlt);
      }
      const notes = ['♪', '♫', '✦'];
      ctx.font = 'bold 9px "Segoe UI", sans-serif';
      for (let i = 0; i < notes.length; i += 1) {
        const ph = (t * 1.25 + i * 0.33) % 1.0;
        const side = i % 2 === 0 ? -1 : 1;
        const nx = cx + side * (11 + i * 3);
        const ny = (cy - liftY) - size * 0.25 - ph * 12;
        ctx.fillStyle = i % 2 === 0 ? theme.primary : theme.sparkleAlt;
        ctx.globalAlpha = Math.sin(ph * Math.PI) * 0.94;
        ctx.fillText(notes[i], nx, ny);
      }
      ctx.globalAlpha = 1;
    }

    ctx.restore();
  }

  window.CompanionCanvas = {
    ExcursionClock,
    renderStageCanvas,
    renderExcursionCanvas,
  };
})();
