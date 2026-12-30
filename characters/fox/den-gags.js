// The den's gags: what he does in the iPhone app, as timed key poses (played by motion.js).
//
// Each gag is { keys: [[seconds, changes, easing], ...], settle? }. A key lists only what changes; everything
// else carries on from the key before, and null means "back to his idle". Easing is how he gets INTO that key:
//   inOut  (the default) speeds up and slows down      out   starts fast, slows into it (a launch, a flick)
//   in     starts slow, speeds into it (a fall, a landing)   back  overshoots a little and settles (a wave)
//   linear even (fast repeated beats)                   hold  stays put, then snaps (rarely)
// After the last key every part the gag moved eases back into his idle over `settle` seconds (0.55).
//
// Pose settings are the rig's (see the top of rig.js). In his 240 x 240 drawing: his paws tuck at about
// [114, 186] and [142, 186]; overhead is about y 66; y < 0 lifts him; squash > 0 squashes, < 0 stretches.
(() => {
  const G = {};

  // Hello: he notices you, a little dip, then a wave whose paw overshoots each swing.
  G.den_hello = { keys: [
    [0, {}],
    [0.25, { perk: 1.08, eyes: 'wide', look: [0, 0], squash: -0.03, hy: -1 }, 'out'],
    [0.45, { eyes: 'happy', mouth: 'smile', squash: 0.05, hy: 1 }],
    [0.75, { armR: [170, 104], squash: -0.04, hy: -1, lean: -0.04, tail: 0.25 }, 'back'],
    [1.05, { armR: [184, 90], tilt: 0.08 }],
    [1.35, { armR: [174, 101] }],
    [1.65, { armR: [185, 88], mouth: 'open' }],
    [1.95, { armR: [175, 100] }],
    [2.3, { armR: [182, 92], tilt: 0.05, mouth: 'smile' }],
    [2.8, { armR: null, eyes: null, mouth: 'w', tilt: 0, lean: 0, perk: null, tail: 0.15 }],
  ] };

  // Morning: still half asleep, a big yawn and stretch, a drop, then he pops awake and waves.
  G.den_morning = { keys: [
    [0, {}],
    [0.5, { eyes: 'squint', squash: 0.05, hy: 2, perk: 0.9, earL: 0.28, earR: 0.28 }],
    [1.0, { eyes: 'closed', mouth: 'o', squash: -0.03, armL: [96, 104], armR: [160, 104] }],
    [1.6, { mouth: 'open', squash: -0.1, y: -3, armL: [84, 66], armR: [172, 66], tilt: -0.06, earL: 0.12, earR: 0.12, perk: 0.95, tail: 0.2 }],
    [2.25, { lean: -0.1, tilt: -0.1, armL: [76, 74], armR: [168, 60] }],
    [2.7, { mouth: 'grin', lean: 0.06, tilt: 0.04, squash: -0.07 }],
    [3.0, { mouth: 'w', squash: 0.1, y: 0, lean: 0, tilt: 0, armL: [100, 150], armR: [156, 150] }, 'in'],
    [3.25, { squash: -0.02, eyes: 'dot', perk: 1.06, earL: -0.06, earR: -0.06, armL: null, armR: null, hy: 0 }, 'back'],
    [3.6, { eyes: 'happy', mouth: 'smile', armR: [172, 104] }, 'back'],
    [3.9, { armR: [184, 90] }], [4.2, { armR: [174, 100] }], [4.5, { armR: [184, 90] }],
    [4.9, { armR: null, eyes: null, mouth: 'w', perk: null, earL: null, earR: null, squash: null, tail: null }],
  ] };

  // Pounce: eyes on something, a crouch with a wiggle (the wind-up), a launch, a thud, and a sheepish miss.
  G.den_pounce = { keys: [
    [0, {}],
    [0.35, { eyes: 'look', look: [0, 2], squash: 0.1, hy: 3, earL: -0.18, earR: -0.18, tail: 0.05, mouth: 'flat' }],
    [0.55, { lean: 0.05, x: 1 }], [0.7, { lean: -0.05, x: -1 }], [0.85, { lean: 0.05, x: 1 }],
    [1.02, { lean: -0.03, x: 0, squash: 0.16, hy: 4 }],
    [1.14, { lean: 0, squash: -0.1, y: -16, hy: 0, eyes: 'wide', mouth: 'open', armL: [94, 126], armR: [162, 126], perk: 1.1, tail: 0.35 }, 'out'],
    [1.32, { y: -18, squash: -0.06, armL: [100, 150], armR: [156, 150] }],
    [1.48, { y: 0, squash: 0.17, armL: [104, 196], armR: [152, 196], eyes: 'closed', fx: 'thud', mouth: 'o' }, 'in'],
    [1.64, { squash: 0.08, eyes: 'look', look: [0, 4] }, 'out'],
    [2.1, { eyes: 'squint', mouth: 'wobble', blush: true, look: [2, 0], squash: 0.05, fx: null }],
    [2.5, {}],
  ] };

  // Zoomies: a crouch leaning back, a burst, skidding turns at each end, braking in the middle, panting.
  // (He stays inside his own frame: about 50 either way is as far as he can go without being cut off.)
  G.den_zoomies = { keys: [
    [0, {}],
    [0.3, { squash: 0.14, eyes: 'wide', perk: 1.12, lean: -0.12, earL: -0.15, earR: -0.15, tail: 0.1 }],
    [0.42, { squash: -0.05, lean: 0.32, fx: 'speedR', x: 12 }, 'in'],
    [0.76, { x: 48, lean: 0.28 }, 'out'],
    [0.9, { x: 52, lean: -0.1, squash: 0.08, fx: null }, 'out'],
    [1.02, { lean: -0.32, squash: -0.04, fx: 'speedL' }],
    [1.56, { x: -48, lean: -0.28 }],
    [1.7, { x: -52, lean: 0.1, squash: 0.08, fx: null }, 'out'],
    [1.82, { lean: 0.3, squash: -0.04, fx: 'speedR' }],
    [2.26, { x: 4, lean: 0.18 }],
    [2.46, { x: 0, lean: -0.06, squash: 0.14, fx: null }, 'out'],
    [2.76, { squash: 0.04, lean: 0, eyes: 'happy', mouth: 'open', tail: 0.3, fx: 'pant', perk: 1, earL: 0.05, earR: 0.05 }, 'back'],
    [3.6, { squash: 0.02 }],
  ] };

  // Tail chase: he spots his tail, winds up, goes round after it three times, then wobbles, dizzy.
  G.den_tailchase = { keys: [
    [0, {}],
    [0.4, { eyes: 'look', look: [3, 1], tilt: 0.14, tail: -0.2, earR: -0.12 }],
    [0.7, { squash: 0.08, lean: 0.06 }],
    [0.9, { x: -10, lean: -0.14, tailFront: true, tail: -1.2, curl: -0.7, look: [3, 2], squash: 0 }, 'out'],
    [1.15, { x: -16, lean: -0.2, tail: -1.4, curl: -0.85 }],
    [1.38, { x: -8, lean: 0.12, tailFront: false, tail: 0.6, curl: 0 }],
    [1.62, { x: 6, lean: -0.12, tailFront: true, tail: -1.3, curl: -0.8 }],
    [1.86, { x: 12, lean: 0.14, tailFront: false, tail: 0.55, curl: 0 }],
    [2.1, { x: 2, lean: -0.12, tailFront: true, tail: -1.3, curl: -0.8 }],
    [2.36, { x: -4, lean: 0.1, tailFront: false, tail: 0.5, curl: 0 }],
    [2.62, { x: 0, lean: 0.08, tilt: -0.12, eyes: 'spiral', mouth: 'wobble', fx: 'dizzy', squash: 0.04, earR: 0.1 }, 'out'],
    [2.98, { lean: -0.07, tilt: 0.12 }], [3.32, { lean: 0.05, tilt: -0.08 }],
    [3.72, { lean: 0, tilt: 0, eyes: 'squint', mouth: 'w', fx: null, blush: true }],
  ] };

  // Boop: something boops his nose: a quick squish, ears out, then a happy wiggle.
  G.den_boop = { keys: [
    [0, {}],
    [0.12, { eyes: 'closed', squash: 0.12, hy: 4, earL: 0.6, earR: 0.6, fx: 'boop', tilt: -0.03 }, 'out'],
    [0.45, { eyes: 'happy', squash: 0.04, earL: 0.35, earR: 0.35, blush: true, mouth: 'smile', hy: 1, tilt: 0 }, 'back'],
    [0.75, { mouth: 'open', lean: -0.05, tail: 0.3 }],
    [1.0, { lean: 0.05 }], [1.25, { lean: -0.04 }], [1.5, { lean: 0.03, earL: 0.1, earR: 0.1 }],
    [2.1, { lean: 0, mouth: 'smile', fx: null }],
  ] };

  // Stretch: paws up, a long lean each way, arms wide, then he drops and gives a satisfied shake.
  G.den_stretch = { keys: [
    [0, {}],
    [0.4, { eyes: 'squint', mouth: 'o', squash: -0.02, armL: [96, 104], armR: [160, 104] }],
    [1.0, { eyes: 'closed', mouth: 'open', squash: -0.11, y: -3, perk: 0.95, armL: [84, 66], armR: [172, 66], tail: 0.2 }],
    [1.6, { lean: -0.13, tilt: -0.08, armL: [74, 76], armR: [166, 58], tail: 0.35, mouth: 'flat' }],
    [2.2, { lean: 0.13, tilt: 0.08, armL: [90, 58], armR: [182, 76], tail: -0.1 }],
    [2.6, { lean: 0, tilt: 0, mouth: 'grin', armL: [70, 108], armR: [186, 108], squash: -0.06, earL: 0.15, earR: 0.15 }],
    [2.85, { squash: 0.08, y: 0, eyes: 'happy', mouth: 'smile', armL: null, armR: null }, 'in'],
    [3.0, { hx: -2, earL: -0.1, earR: 0.1 }, 'linear'], [3.12, { hx: 2, earL: 0.1, earR: -0.1 }, 'linear'],
    [3.24, { hx: -1 }, 'linear'], [3.42, { hx: 0, mouth: 'open', blush: true, tail: 0.3, squash: 0.02, earL: null, earR: null }],
  ] };

  // Taps, by where you tap. Head: he ducks, then his ears flick back up and he looks up at you.
  G.den_tap_head = { keys: [
    [0, {}],
    [0.08, { eyes: 'closed', hy: 3, squash: 0.06, earL: 0.5, earR: 0.45, perk: 0.9, tilt: -0.04 }, 'out'],
    [0.35, { eyes: 'squint', mouth: 'w', earL: 0.2, earR: 0.2, hy: 1 }, 'out'],
    [0.55, { earL: -0.25 }, 'out'], [0.68, { earL: 0.12 }],
    [0.8, { earR: -0.25 }, 'out'], [0.95, { earR: 0.1, eyes: 'look', look: [0, -3], mouth: 'smile', blush: true, tilt: 0.04 }],
    [1.6, { perk: 1 }],
  ] };
  // Tail: it jumps, he looks round at it, it swishes, he gives it a look, then looks back at you all innocent.
  G.den_tap_tail = { keys: [
    [0, {}],
    [0.1, { tail: 0.55, curl: 0.3 }, 'out'],
    [0.3, { eyes: 'look', look: [3, 1], tilt: 0.12, hx: 2, earR: -0.12 }],
    [0.5, { tail: 0.1, curl: -0.1 }], [0.7, { tail: 0.45 }], [0.9, { tail: 0.15 }],
    [1.1, { eyes: 'squint', look: [3, 0], brows: 'cross', mouth: 'flat' }],
    [1.6, { eyes: 'look', look: [-1, 0], tilt: 0, hx: 0, brows: null, mouth: 'w', earR: null }],
    [2.0, {}],
  ] };
  // Tummy: he curls in, giggling, and comes out of it beaming.
  G.den_tap_tummy = { keys: [
    [0, {}],
    [0.1, { squash: 0.1, eyes: 'closed', mouth: 'grin', hy: 3, armL: [112, 170], armR: [144, 170], blush: true }, 'out'],
    [0.28, { lean: -0.05, squash: 0.06 }], [0.43, { lean: 0.05 }], [0.58, { lean: -0.05 }], [0.73, { lean: 0.04 }], [0.9, { lean: -0.02 }],
    [1.2, { eyes: 'happy', mouth: 'open', squash: 0.03, armL: null, armR: null, lean: 0, hy: 0 }],
    [1.9, {}],
  ] };

  // Press and hold: he leans into a scratch, eyes shut, and his back leg thumps (his whole body bobs with it).
  G.den_scratch = { keys: [
    [0, {}],
    [0.3, { tilt: 0.18, hx: 4, eyes: 'happy', earL: 0.35, earR: 0.1, mouth: 'smile', lean: 0.06 }],
    [0.7, { tilt: 0.22, blush: true, eyes: 'closed', mouth: 'w', squash: 0.04 }],
    ...[0.9, 1.0, 1.1, 1.2, 1.3, 1.4, 1.5, 1.6].map((t, i) => [t, i % 2 ? { squash: 0.03, tail: 0.12 } : { squash: 0.075, tail: 0.45 }, 'linear']),
    [2.2, { tilt: 0.12, eyes: 'happy', mouth: 'smile' }],
    [2.8, {}],
  ] };

  // Today's find: he notices it, leans over, sniffs (four quick ones), approves, and wags.
  // _floor is low on his left, _desk is on his right, _window is up on his right.
  const sniff = ({ look, lean, x, hx, hy, tilt }) => ({ keys: [
    [0, {}],
    [0.35, { eyes: 'look', look, perk: 1.1, earL: -0.1, earR: -0.1, tilt }, 'out'],
    [0.6, { lean: lean * 0.6, x: x * 0.5, squash: 0.04 }],
    [0.9, { lean, x, hx, hy, mouth: 'o' }],
    [1.02, { hy: hy - 1.2 }, 'linear'], [1.12, { hy: hy + 1 }, 'linear'], [1.22, { hy: hy - 1.2 }, 'linear'], [1.32, { hy: hy + 1 }, 'linear'],
    [1.7, { eyes: 'happy', mouth: 'smile', blush: true, perk: 1.05, tail: 0.35, lean: lean * 0.4, x: x * 0.4, hx: hx * 0.5, hy: 0 }, 'back'],
    [2.05, { tail: 0.1 }], [2.35, { tail: 0.35 }], [2.65, { tail: 0.15 }],
  ], settle: 0.7 });
  G.den_sniff_floor = sniff({ look: [-3, 3], lean: -0.1, x: -8, hx: -3, hy: 4, tilt: -0.06 });
  G.den_sniff_desk = sniff({ look: [3, 0], lean: 0.12, x: 10, hx: 4, hy: 0, tilt: 0.06 });
  G.den_sniff_window = sniff({ look: [3, -3], lean: 0.08, x: 8, hx: 3, hy: -3, tilt: 0.1 });

  // Logging a habit: about two seconds, and pointed at the thing in his room it feeds, so you see the tap land.
  // In his drawing the bowl (Energy) is low on his left, the bed (Rest) up on his left, the plant (Spirit) low on
  // his right and the desk (Focus) up on his right. A habit filling up gets one of the bigger moves instead.
  const toward = {
    energy: { look: [-3, 3], lean: -0.08, x: -6, hx: -3, tilt: -0.06 },
    rest: { look: [-3, -2], lean: -0.06, x: -4, hx: -2, tilt: -0.09 },
    spirit: { look: [3, 3], lean: 0.08, x: 6, hx: 3, tilt: 0.06 },
    focus: { look: [3, -1], lean: 0.08, x: 6, hx: 3, tilt: 0.07 },
  };
  // A glance at the thing, a nod, a pleased look back at you and a flick of the tail.
  const nod = m => ({ keys: [
    [0, {}],
    [0.28, { eyes: 'look', look: toward[m].look, tilt: toward[m].tilt, perk: 1.08 }, 'out'],
    [0.55, { lean: toward[m].lean, x: toward[m].x, hx: toward[m].hx }],
    [0.75, { hy: 3, squash: 0.04 }, 'in'], [0.92, { hy: -1, squash: -0.02 }, 'out'], [1.08, { hy: 2, squash: 0.02 }],
    [1.4, { eyes: 'happy', mouth: 'smile', lean: 0, x: 0, hx: 0, hy: 0, tilt: 0.04, tail: 0.3 }, 'back'],
    [1.65, { tail: 0.08 }], [1.9, { tail: 0.24 }],
  ], settle: 0.6 });
  for (const m of Object.keys(toward)) G[`den_log_${m}`] = nod(m);

  // Water feeds the plant: he looks over at it, a few drops land on it, he smacks his lips.
  G.den_log_water = { keys: [
    [0, {}],
    [0.25, { eyes: 'look', look: [3, 3], tilt: 0.07, perk: 1.08 }, 'out'],
    [0.5, { lean: 0.09, x: 7, hx: 3, fx: 'drops', mouth: 'o' }],
    [0.75, { hy: 2 }], [0.9, { hy: 0 }], [1.05, { hy: 2 }], [1.2, { hy: 0 }],
    [1.45, { fx: null, eyes: 'happy', mouth: 'w', lean: 0, x: 0, hx: 0, tilt: 0.03, tail: 0.3 }, 'back'],
    [1.75, { tail: 0.1 }], [2.0, { tail: 0.25 }],
  ], settle: 0.6 };

  // A walk: a little trot on the spot, four steps, ears bouncing, then a happy look.
  G.den_log_steps = { keys: [
    [0, {}],
    [0.2, { eyes: 'dot', perk: 1.1, tail: 0.3, mouth: 'smile' }, 'out'],
    [0.36, { y: -5, lean: 0.05, x: 2, squash: -0.04, earL: -0.08, earR: 0.08 }, 'out'], [0.52, { y: 0, squash: 0.05 }, 'in'],
    [0.68, { y: -5, lean: -0.05, x: -2, squash: -0.04, earL: 0.08, earR: -0.08 }, 'out'], [0.84, { y: 0, squash: 0.05 }, 'in'],
    [1.0, { y: -5, lean: 0.05, x: 2, squash: -0.04, earL: -0.08, earR: 0.08 }, 'out'], [1.16, { y: 0, squash: 0.05 }, 'in'],
    [1.32, { y: -5, lean: -0.05, x: -2, squash: -0.04, earL: 0.08, earR: -0.08 }, 'out'], [1.48, { y: 0, squash: 0.06, lean: 0, x: 0 }, 'in'],
    [1.8, { eyes: 'happy', squash: 0, earL: 0, earR: 0, tail: 0.12 }, 'back'], [2.05, { tail: 0.3 }],
  ], settle: 0.6 };

  // Exercise: two little squats, paws out for balance, and a puff of breath at the end.
  G.den_log_exercise = { keys: [
    [0, {}],
    [0.25, { eyes: 'dot', mouth: 'flat', perk: 1.05, armL: [92, 150], armR: [164, 150] }, 'out'],
    [0.55, { squash: 0.15, hy: 3, y: 2 }, 'inOut'], [0.85, { squash: -0.08, y: -4, hy: -1 }, 'out'],
    [1.15, { squash: 0.15, hy: 3, y: 2 }, 'inOut'], [1.45, { squash: -0.08, y: -4, hy: -1 }, 'out'],
    [1.75, { squash: 0, y: 0, hy: 0, armL: null, armR: null, eyes: 'happy', mouth: 'open', fx: 'puff', tail: 0.3 }, 'back'],
    [2.2, { fx: null, mouth: 'smile' }],
  ], settle: 0.6 };

  // Sleep: a look up at the bed, a long yawn, eyes shut for a moment, a contented little sigh.
  G.den_log_sleep = { keys: [
    [0, {}],
    [0.3, { eyes: 'look', look: [-3, -2], tilt: -0.09, perk: 1.04 }, 'out'],
    [0.65, { eyes: 'squint', mouth: 'o', squash: -0.05, y: -2, earL: 0.18, earR: 0.18, tilt: -0.04 }],
    [1.1, { eyes: 'closed', mouth: 'open', squash: -0.08, y: -3, perk: 0.92 }],
    [1.5, { mouth: 'w', squash: 0.06, y: 0, tilt: 0.05, earL: 0.1, earR: 0.1 }, 'in'],
    [1.95, { eyes: 'happy', mouth: 'smile', squash: 0.02, tail: 0.25, perk: 1, earL: 0, earR: 0 }, 'back'],
  ], settle: 0.7 };

  // Reading: a book comes up in both paws, his eyes go down the page, a page turns, and he looks up, pleased.
  G.den_log_read = { keys: [
    [0, {}],
    [0.3, { prop: 'book', armL: [106, 170], armR: [150, 170], eyes: 'look', look: [0, 3], tilt: 0.04, hy: 2 }, 'out'],
    [0.7, { look: [-2, 3] }], [1.05, { look: [2, 3] }],
    [1.25, { page: 1, earR: 0.16, look: [0, 3] }, 'out'],
    [1.55, { page: 0, earR: 0, look: [-2, 3], tilt: 0.07 }],
    [1.95, { eyes: 'happy', mouth: 'smile', hy: 0, tilt: 0, tail: 0.28 }, 'back'],
    [2.35, { prop: null, armL: null, armR: null }],
  ], settle: 0.6 };

  // Family time: a blush, a wiggle, a happy wag.
  G.den_log_family = { keys: [
    [0, {}],
    [0.25, { eyes: 'happy', mouth: 'smile', blush: true, perk: 1.06, tail: 0.3 }, 'out'],
    [0.5, { lean: 0.06, x: 2, tilt: 0.06 }], [0.75, { lean: -0.06, x: -2, tilt: -0.06, tail: 0.1 }],
    [1.0, { lean: 0.06, x: 2, tilt: 0.06, tail: 0.32 }], [1.25, { lean: -0.04, x: -1, tilt: -0.03, tail: 0.12 }],
    [1.55, { lean: 0, x: 0, tilt: 0.03, squash: 0.04, hy: 2, tail: 0.3 }, 'back'],
    [2.0, { blush: null, squash: 0, hy: 0 }],
  ], settle: 0.7 };

  // A good day, just now: he sits up, takes it in, lets out a breath and settles in, content.
  G.den_goodday = { keys: [
    [0, {}],
    [0.3, { eyes: 'wide', perk: 1.12, squash: -0.05, y: -2, tail: 0.3 }, 'out'],
    [0.7, { eyes: 'happy', mouth: 'smile', squash: -0.07, y: -3, armL: [98, 150], armR: [158, 150] }, 'back'],
    [1.2, { eyes: 'closed', mouth: 'w', squash: -0.04, fx: 'puff', tilt: 0.04 }],
    [1.8, { squash: 0.08, y: 0, hy: 2, armL: null, armR: null, fx: null, tail: 0.18, earL: 0.08, earR: 0.08 }, 'in'],
    [2.3, { eyes: 'happy', mouth: 'smile', blush: true, squash: 0.04, hy: 1 }, 'back'],
    [2.7, { tail: 0.32 }], [3.0, { tail: 0.14 }], [3.3, { tail: 0.3 }],
  ], settle: 0.9 };

  window.__denGags = G;
})();
