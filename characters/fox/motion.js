// The fox in motion: what makes him look alive between and during his drawings, for screens where he's
// watched up close (the iPhone den). Three things on top of character.js:
//
//   1. Smooth time. His drawings are one pose per 1/24 s; this blends between neighbouring poses, so he moves
//      at the screen's own rate instead of stepping.
//   2. Overlap and follow-through. His tail, ears, head and eyes each chase their pose on a spring of their own
//      (the tail loosest, the eyes quickest), and his body's bounces kick them, so when he hops his ears and
//      tail lag and settle instead of moving in lockstep with him.
//   3. Idles that don't repeat. Awake, dozing and asleep at night aren't loops here: breathing, glances, blinks,
//      ear flicks, tail sway and weight shifts each run on their own clock and their own dice, and while dozing
//      he fidgets now and then.
//
// window.__motion(L) -> { setMood(m), play(name) -> bool, busy(), frame(seconds) -> { pose, tick } }
// L is window.__character. Nothing here draws: render(ctx, m, id, tick, { pose }) does.
(() => {
  window.__motion = L => {
    const ease = u => u * u * (3 - 2 * u);
    const pick = a => a[Math.floor(Math.random() * a.length)];
    const between = (a, b) => a + Math.random() * (b - a);
    const expand = seq => { const out = []; for (const [id, n] of seq || []) for (let k = 0; k < n; k++) if (L.D[id]) out.push(id); return out; };
    const first = m => L.D[(L.LOOPS[m] || L.LOOPS.awake)[0][0]];

    // ---------- springs: [stiffness, damping ratio] (lower ratio = more overshoot) ----------
    const SPRING = {
      tail: [42, 0.38], curl: [34, 0.45], tailK: [70, 0.6],
      earL: [150, 0.3], earR: [135, 0.3], perk: [170, 0.38],
      hx: [120, 0.55], hy: [110, 0.5], tilt: [75, 0.5],
      lookX: [900, 0.85], lookY: [900, 0.85],
      // his body: eased into and out of every move (no starting or stopping at full speed), still bouncy
      x: [120, 0.8], y: [170, 0.62], squash: [220, 0.5], lean: [95, 0.72],
      pawLx: [140, 0.75], pawLy: [140, 0.75], pawRx: [140, 0.75], pawRy: [140, 0.75],
    };
    const sp = {};                                   // name -> { x, v }
    function follow(name, target, dt, stiff = 1) {
      const [k0, z] = SPRING[name], k = k0 * stiff, s = sp[name] || (sp[name] = { x: target, v: 0 });
      const c = 2 * z * Math.sqrt(k);
      s.v += (k * (target - s.x) - c * s.v) * dt;   // semi-implicit Euler: stable at screen rates
      s.x += s.v * dt;
      return s.x;
    }

    // ---------- den gags: timed key poses, each move with its own easing ----------
    // A den gag (den-gags.js) is a list of [seconds, changes, easing?]. Changes add up from one key to the next
    // (a key lists only what moves); null means "back to how he is anyway". It plays over his awake idle (so he
    // keeps breathing and blinking where the gag leaves those alone), and finishes by easing every part it
    // touched back into that idle.
    const EASE = {
      linear: u => u,
      in: u => u * u * u,
      out: u => 1 - Math.pow(1 - u, 3),
      inOut: u => u < 0.5 ? 4 * u * u * u : 1 - Math.pow(-2 * u + 2, 3) / 2,
      back: u => { const c1 = 1.70158, c3 = c1 + 1; return 1 + c3 * Math.pow(u - 1, 3) + c1 * Math.pow(u - 1, 2); },
      hold: u => (u < 1 ? 0 : 1),
    };
    const PAIRS = new Set(['armL', 'armR', 'look']);
    const STEPS = new Set(['eyes', 'mouth', 'brows', 'blush', 'fx', 'tailFront', 'prop']);
    const TUCKED = { armL: [114, 186], armR: [142, 186], look: [0, 0] };
    function compile(g) {
      const keys = [], touched = new Set();
      let state = {};
      for (const [t, ch, e] of g.keys) {
        state = Object.assign({}, state, ch);
        Object.keys(ch).forEach(k => touched.add(k));
        keys.push({ t, s: state, e: e || 'inOut' });
      }
      const end = {}; touched.forEach(k => { end[k] = null; });
      keys.push({ t: keys[keys.length - 1].t + (g.settle ?? 0.55), s: end, e: 'inOut' });
      return { keys, touched: [...touched], dur: keys[keys.length - 1].t };
    }
    function gagPose(G, u, base) {
      const K = G.keys;
      let k = 0; while (k < K.length - 2 && K[k + 1].t <= u) k++;
      const a = K[k], b = K[k + 1], f = EASE[b.e]((Math.min(Math.max(u, a.t), b.t) - a.t) / Math.max(1e-6, b.t - a.t));
      const out = Object.assign({}, base);
      for (const p of G.touched) {
        const va = a.s[p] ?? null, vb = b.s[p] ?? null;
        if (STEPS.has(p)) { const v = f < 1 ? va : vb; out[p] = v ?? base[p]; continue; }
        if (PAIRS.has(p)) {
          const pa = va ?? base[p], pb = vb ?? base[p];
          if (!pa && !pb) { out[p] = null; continue; }
          const A = pa || TUCKED[p], B = pb || TUCKED[p];
          // a paw going away is tucked at the very end; one coming out appears at the very start
          out[p] = (!pb && f > 0.92) || (!pa && f < 0.04) ? null : [A[0] + (B[0] - A[0]) * f, A[1] + (B[1] - A[1]) * f];
          continue;
        }
        const na = va ?? (base[p] ?? (p === 'perk' || p === 'tailK' ? 1 : 0)), nb = vb ?? (base[p] ?? (p === 'perk' || p === 'tailK' ? 1 : 0));
        out[p] = na + (nb - na) * f;
      }
      return out;
    }
    let gag = null;                                  // { G, start }

    // ---------- what he's doing ----------
    const IDLE = new Set(['awake', 'idle', 'night']);      // these are made up as they go, not looped
    let mood = 'awake', clip = null, clipStart = 0, clipFrames = [];
    let loopIds = expand(L.LOOPS.awake), loopStart = 0;
    let from = null, fromAt = 0, last = null, lastT = null;
    const XF = 0.45;                                         // seconds to blend from one source into the next
    let y0 = null, vy = 0, lean0 = null, vlean = 0;
    let started = null;

    // the idle's own clocks
    const I = { blinkAt: 2, blinkEnd: 0, blink2: false, glanceAt: 1.5, gaze: [0, 0], twitchAt: 5, twitch: null, fidgetAt: 25, slowBlink: false };

    function handOff(now) { if (last) { from = last; fromAt = now; } }

    function setMood(m, now) {
      if (!L.LOOPS[m] || m === mood) return;
      const t = L.TRANS[`${mood}>${m}`];
      mood = m;
      loopIds = expand(L.LOOPS[m]); loopStart = now ?? 0;
      if (t && !clip) startClip(expand(t), now);              // the drawn move between the two, then the mood
      else handOff(now);
    }
    function startClip(frames, now) { gag = null; clip = true; clipFrames = frames; clipStart = now; handOff(now); }
    function play(name, now) {
      const DG = window.__denGags || {};
      if (DG[name]) {                                // a den gag: over his awake idle, from wherever he is
        gag = { G: compile(DG[name]), start: now }; clip = null; handOff(now);
        return true;
      }
      // a gag comes in a version for each mood (tap_zoomies_idle, tap_zoomies_awake...): play the one for the
      // mood he's in, so it starts and ends where he already is instead of snapping back afterwards
      const base = name.replace(/_(idle|working|alert|done|waiting|longhaul|night|meeting|awake|letter|flag|boombox|hop|printdone|printfail)$/, '');
      if (base !== name && L.CLIPS[`${base}_${mood}`]) name = `${base}_${mood}`;
      const s = expand((L.CLIPS[name] || {}).seq);
      if (!s.length) return false;
      startClip(s, now);
      return true;
    }

    // One pose from a run of drawings at a moment in seconds, blending the two either side of it.
    function along(ids, t, wrap) {
      const u = t * 24, n = ids.length;
      if (!wrap && u >= n - 1) return { pose: L.D[ids[n - 1]], tick: n - 1, end: u >= n };
      const i = Math.floor(u), f = u - i, a = ids[i % n], b = ids[(i + 1) % n];
      return { pose: L.blend(L.D[a], L.D[b], f), tick: i, end: false };
    }

    // ---------- idles ----------
    function idle(m, t) {
      // breathing: a slow in and out (slower asleep), the head lagging the chest a little
      const period = m === 'awake' ? 3.7 : m === 'idle' ? 4.8 : 5.6;
      const br = Math.sin(t * 2 * Math.PI / period), brh = Math.sin(t * 2 * Math.PI / period - 0.7);
      const p = Object.assign({}, first(m));
      if (m === 'awake') {
        // glances: the eyes jump to somewhere new every few seconds (often back to the middle), the head follows
        if (t >= I.glanceAt) {
          I.gaze = Math.random() < 0.35 ? [0, 0] : [Math.round(between(-3.5, 3.5)), Math.round(between(-1.5, 2))];
          I.glanceAt = t + between(1.6, 5.2);
        }
        // blinks: every couple of seconds, sometimes twice, now and then a slow contented one
        if (t >= I.blinkAt) {
          I.slowBlink = Math.random() < 0.12;
          I.blinkEnd = t + (I.slowBlink ? 0.38 : 0.12);
          I.blink2 = !I.slowBlink && Math.random() < 0.18;
          I.blinkAt = t + (I.blink2 ? 0.28 : between(2.2, 6.5));
        }
        const blinking = t < I.blinkEnd;
        Object.assign(p, {
          eyes: blinking ? (I.slowBlink ? 'happy' : 'closed') : 'look', look: I.gaze,
          tilt: I.gaze[0] * 0.022 + Math.sin(t * 0.7) * 0.025,
          hx: I.gaze[0] * 0.6, hy: brh * 0.8,
          squash: br * 0.014,
          lean: Math.sin(t * 0.23) * 0.022 + Math.sin(t * 0.61 + 1) * 0.01,     // weight shifting foot to foot
          earL: (I.gaze[0] < -1 ? -0.1 : 0.02), earR: (I.gaze[0] > 1 ? -0.1 : 0.02),
          tail: 0.1 * Math.sin(t * 2 * Math.PI / 4.3) + 0.05 * Math.sin(t * 2 * Math.PI / 1.9 + 1),
          curl: 0.07 * Math.sin(t * 2 * Math.PI / 6.1),
          mouth: I.slowBlink && blinking ? 'smile' : 'w',
        });
      } else {
        Object.assign(p, {
          squash: (p.squash || 0) + br * (m === 'idle' ? 0.022 : 0.016),
          hy: (p.hy || 0) + brh * (m === 'idle' ? 1.6 : 1.1),
          tail: (p.tail || 0) + 0.04 * Math.sin(t * 2 * Math.PI / 7.3),
        });
      }
      // ear flicks: one ear, a quick turn and back, whatever he's doing
      if (t >= I.twitchAt) {
        I.twitch = { ear: Math.random() < 0.5 ? 'earL' : 'earR', until: t + 0.11, by: m === 'awake' ? -0.32 : 0.35 };
        I.twitchAt = t + (m === 'awake' ? between(4, 11) : between(6, 16));
      }
      if (I.twitch && t < I.twitch.until) p[I.twitch.ear] = (p[I.twitch.ear] || 0) + I.twitch.by;
      return p;
    }

    // ---------- each frame ----------
    function frame(now) {
      if (started === null) { started = now; loopStart = now; }
      const dt = Math.min(1 / 30, Math.max(1 / 240, lastT === null ? 1 / 60 : now - lastT));
      lastT = now;
      const t = now - started;
      let src, tick;
      if (gag) {
        const u = now - gag.start;
        if (u >= gag.G.dur) { gag = null; handOff(now); }
        else { src = gagPose(gag.G, u, idle('awake', t)); tick = Math.floor(u * 24); }
      }
      if (!src && clip) {
        const a = along(clipFrames, now - clipStart, false);
        if (a.end) { clip = null; handOff(now); }
        else { src = a.pose; tick = a.tick; }
      }
      if (!src) {
        if (IDLE.has(mood)) {
          src = idle(mood, t); tick = Math.floor(t * 24);
          // dozing: a fidget now and then (a toss, an ear twitch, a bubble)
          if (mood === 'idle' && t >= I.fidgetAt) {
            I.fidgetAt = t + between(18, 45);
            play(pick(['fidget_twitch', 'fidget_toss', 'fidget_bubble']), now);
          }
        } else {
          const a = along(loopIds, now - loopStart, true);
          src = a.pose; tick = a.tick;
        }
      }
      // blend from whatever he was just doing, so a new source never jumps
      if (from && now - fromAt < XF) src = L.blend(from, src, ease((now - fromAt) / XF));
      else from = null;
      last = src;

      // the body leads, eased; its bounces and sways kick the loose parts, which follow a beat behind
      const stiff = clip ? 1.6 : gag ? 1.35 : 1;   // gags keep their snap, but ease in and settle
      const x = follow('x', src.x || 0, dt, stiff), y = follow('y', src.y || 0, dt, stiff);
      const lean = follow('lean', src.lean || 0, dt, stiff), squash = follow('squash', src.squash || 0, dt, stiff);
      if (y0 === null) { y0 = y; lean0 = lean; }
      const vy2 = (y - y0) / dt, ay = Math.max(-5000, Math.min(5000, (vy2 - vy) / dt));
      const vl = (lean - lean0) / dt;
      y0 = y; vy = vy2; lean0 = lean; vlean = vl;
      const paw = (arm, kx, ky) => {
        if (!arm) { delete sp[kx]; delete sp[ky]; return null; }   // tucked away: the blend already eases that
        return [follow(kx, arm[0], dt, stiff), follow(ky, arm[1], dt, stiff)];
      };
      const look = src.look || [0, 0];
      const pose = Object.assign({}, src, {
        x, y, lean, squash,
        armL: paw(src.armL, 'pawLx', 'pawLy'), armR: paw(src.armR, 'pawRx', 'pawRy'),
        tail: follow('tail', (src.tail || 0) + ay * 0.00028 - vlean * 0.25, dt, stiff),
        curl: follow('curl', (src.curl || 0) - ay * 0.00012, dt, stiff),
        tailK: follow('tailK', src.tailK ?? 1, dt, stiff),
        earL: follow('earL', (src.earL || 0) - ay * 0.00022, dt, stiff),
        earR: follow('earR', (src.earR || 0) - ay * 0.0002, dt, stiff),
        perk: follow('perk', src.perk ?? 1, dt, stiff),
        hx: follow('hx', (src.hx || 0) - vlean * 2, dt, stiff),
        hy: follow('hy', (src.hy || 0) + ay * 0.0022, dt, stiff),
        tilt: follow('tilt', (src.tilt || 0) - vlean * 0.12, dt, stiff),
        look: [follow('lookX', look[0], dt), follow('lookY', look[1], dt)],
      });
      return { pose, tick: tick || 0 };
    }

    return {
      setMood: (m, now) => setMood(m, now),
      play: (n, now) => play(n, now),
      busy: () => !!clip || !!gag,
      mood: () => mood,
      frame,
    };
  };
})();
