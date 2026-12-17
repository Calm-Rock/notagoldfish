/* The whole film is one pure function of time, so every render is identical. Bars are 2.5 s (96 BPM). */
const DUR = 49, $ = s => document.querySelector(s), F = window.Fish, TAU = Math.PI * 2
const clamp = (x, a = 0, b = 1) => Math.min(b, Math.max(a, x)), mix = (a, b, k) => a + (b - a) * k
const prog = (t, a, d) => clamp((t - a) / d)
const out = k => 1 - Math.pow(1 - k, 4), inn = k => k * k * k, io = k => k < .5 ? 4 * k * k * k : 1 - Math.pow(-2 * k + 2, 3) / 2
const back = k => k <= 0 ? 0 : k >= 1 ? 1 : 1 + 2.1 * Math.pow(k - 1, 3) + 1.1 * Math.pow(k - 1, 2)
const hash = n => { const x = Math.sin(n * 127.1 + 11.7) * 43758.5453; return x - Math.floor(x) }
const put = (el, x, y, s = 1, o = 1, r = 0) => { el.style.visibility = o <= .002 ? 'hidden' : 'visible'; el.style.opacity = o; el.style.transform = `translate(${x}px,${y}px) rotate(${r}deg) scale(${s})` }
const el = (parent, cls, html = '') => { const d = document.createElement('div'); d.className = cls; d.innerHTML = html; $(parent).appendChild(d); return d }
const icon = { minus: 'M5 12h14', check: 'M5 12.500l4.700 4.700L19 7.500', plus: 'M12 5v14M5 12h14', cup: 'M4 8h12v5a5 5 0 0 1-5 5H9a5 5 0 0 1-5-5zM16 9.500h1.500a2.500 2.500 0 0 1 0 5H16M4 21h12' }
const svgi = (d, c = '#16211F', w = 3.2) => `<svg viewBox="0 0 24 24" fill="none" stroke="${c}" stroke-width="${w}" stroke-linecap="round" stroke-linejoin="round"><path d="${d}"/></svg>`

/* ---------- words: at most one line on screen ---------- */
const lines = [
  [.35, 4.7, 'You sat down to do one thing.', 800],
  [5.25, 6.85, 'Then you opened a tab.', 800],
  [10.15, 12.55, 'What were you doing?', 690],
  [17.9, 22.2, 'Name one thing.', 130],
  [23.6, 27.2, 'It stays in sight.', 940],
  [27.7, 32.2, 'Everything else waits outside.', 940],
  [32.8, 37.2, 'Change your mind out loud.', 130],
  [38.6, 42.1, 'It won’t let you forget.', 130],
].map(([a, b, text, y], i) => { const e = el('#words', 'say', text); e.style.top = y + 'px'; if (i === 2) e.style.fontSize = '168px'; return { a, b, e, i } })

/* ---------- the pile of tabs ---------- */
const tabs = ['Inbox (42)', 'One quick search', 'Group chat', 'Cheap flights', 'Can goldfish hear music?', 'Cart (3)', 'Weather, hourly', 'Is cereal a soup', 'New tab', 'Trending', 'Old photos', 'Desk chairs', 'Inbox (43)', 'New tab', 'Capital of Australia', 'Group chat (19)', 'Sale ends soon', 'New tab', 'Inbox (44)']
const spots = [[1330, 250], [420, 290], [1010, 700], [300, 760], [1560, 660], [840, 250], [1640, 330], [640, 560], [1240, 480], [180, 470], [1420, 870], [560, 900], [1100, 180], [900, 470], [1720, 900], [300, 180], [1180, 880], [700, 740], [1500, 480]]
// Four slow arrivals, then the rest ever faster.
const pops = tabs.map((_, i) => i < 4 ? 5.35 + i * .72 : 8.0 + (1 - Math.pow(1 - (i - 4) / 15, 1.7)) * 1.55)
const pile = tabs.map((name, i) => {
  const w = 400 + hash(i) * 130, h = 270 + hash(i + 40) * 90
  const e = el('#pile', 'at', `<div class="win" style="width:${w}px;height:${h}px;left:${-w / 2}px;top:${-h / 2}px"><div class="bar"><i></i><i></i><i></i><b>${name}</b></div>
    <u style="left:24px;top:70px;width:${w * .55}px;height:22px"></u><u style="left:24px;top:108px;width:${w - 48}px;height:${h - 190}px;background:${['#DCE6E1', '#E6E9E1', '#D6E1DE', '#E9EBE4'][i % 4]}"></u><u style="left:24px;bottom:26px;width:${w * .7}px;height:14px"></u><u style="left:24px;bottom:50px;width:${w - 48}px;height:0"></u></div>`)
  return { e, x: spots[i][0], y: spots[i][1], at: pops[i], r: (hash(i + 9) - .5) * 7 }
})
$('#goal').innerHTML = `<div class="win" style="width:560px;height:150px;left:-280px;top:-75px;border-radius:36px;background:#fff"><div style="position:absolute;left:36px;top:47px;width:56px;height:56px;border-radius:50%;box-shadow:0 0 0 5px #CFDBD5 inset"></div><div style="position:absolute;left:120px;top:0;line-height:150px;font-size:48px;font-weight:600">Write the report</div></div>`

/* ---------- the fish's route ---------- */
const CX = 960, CY = 400, R = 190, LEN = 220, HOLD = .98
const way = [[-.6, -420, 420], [.6, 120, 470], [1.7, 420, 520], [2.9, 720, 500], [4.1, 985, 486], [4.9, 1130, 450], [5.7, 1300, 300], [6.35, 1010, 170], [7.0, 600, 250], [7.6, 440, 540], [8.2, 720, 800], [8.8, 1150, 760], [9.35, 1350, 500], [9.85, 1150, 250], [10.4, 800, 240]]
const spline = t => {
  let i = 1; while (i < way.length - 2 && t > way[i + 1][0]) i++
  const a = way[Math.max(0, i - 1)], b = way[i], c = way[i + 1], d = way[Math.min(way.length - 1, i + 2)], h = c[0] - b[0], k = clamp((t - b[0]) / h, 0, 1), k2 = k * k, k3 = k2 * k
  return [1, 2].map(n => (2 * k3 - 3 * k2 + 1) * b[n] + (k3 - 2 * k2 + k) * h * (c[n] - a[n]) / (c[0] - a[0]) + (-2 * k3 + 3 * k2) * c[n] + (k3 - k2) * h * (d[n] - b[n]) / (d[0] - b[0]))
}
// From 10.4 it circles: one slow lost lap, then the lap that draws the ring, stopping where the logo has it.
const A0 = Math.atan2(800 - CX, CY - 240) // angle at hand-over
const lap = t => { const k = prog(t, 10.4, 4.75); return mix(A0, HOLD + 2 * TAU, k < .45 ? k * .9 : .405 + (1 - .405) * (1 - Math.pow(1 - (k - .45) / .55, 2.2))) }
const rad = t => mix(Math.hypot(800 - CX, 240 - CY), R, io(prog(t, 10.4, 1.4)))
const route = t => t < 10.4 ? spline(t) : [CX + rad(t) * Math.sin(lap(t)), CY - rad(t) * Math.cos(lap(t))]
const trail = []; { let l = 0, p = null; for (let i = 0; i <= 1600; i++) { const t = -.6 + i * .01, q = route(t); if (p) l += Math.hypot(q[0] - p[0], q[1] - p[1]); trail.push([t, q[0], q[1], l]); p = q } }
const lenAt = t => { const x = clamp((t + .6) / .01, 0, 1599.99), i = x | 0; return mix(trail[i][3], trail[i + 1][3], x - i) }
const atLen = l => {
  if (l <= 0) return [trail[0][1] + l, trail[0][2]]
  let a = 0, b = 1600; while (b - a > 1) { const m = (a + b) >> 1; trail[m][3] > l ? b = m : a = m }
  const k = clamp((l - trail[a][3]) / (trail[b][3] - trail[a][3] || 1)); return [mix(trail[a][1], trail[b][1], k), mix(trail[a][2], trail[b][2], k)]
}
const follow = t => { const L = lenAt(t); return s => { const p = atLen(L - s), f = atLen(L - s + 46), g = atLen(L - s - 46), dx = f[0] - g[0], dy = f[1] - g[1], m = Math.hypot(dx, dy) || 1; return { x: p[0], y: p[1], nx: dy / m, ny: -dx / m } } }

/* ---------- the app, rebuilt 1:1 from screenshots of it ---------- */
const hues = [[.97, .75, 1], [.06, .85, 1], [.13, .85, 1], [.35, .75, .9], [.49, .8, .95], [.60, .8, 1], [.75, .65, 1], [.87, .65, 1], [.97, .75, 1]]
const css = ([h, s, v]) => { const l = v * (1 - s / 2), sl = l === 0 || l === 1 ? 0 : (v - l) / Math.min(l, 1 - l); return `hsl(${h * 360} ${sl * 100}% ${l * 100}%)` }
const pal = { focus: hues.map(css).reverse(), ending: [[.13, .75, 1], [.07, .85, 1], [.01, .7, 1], [.07, .85, 1], [.13, .75, 1]].map(css), alarm: [[.02, .75, 1], [.93, .6, 1], [.08, .8, 1], [.02, .75, 1]].map(css) }
function ring(e, size, w, t, frac = 1, mood = 'focus') {
  const turn = (t * 90) % 360, cut = `radial-gradient(farthest-side,transparent calc(100% - ${w + .7}px),#000 calc(100% - ${w}px))`
  e.style.width = e.style.height = size + 'px'
  e.style.background = `conic-gradient(from ${turn}deg,${pal[mood].join(',')})`
  e.style.webkitMaskImage = frac >= .999 ? cut : `${cut},conic-gradient(#000 ${frac * 360}deg,transparent ${frac * 360 + .5}deg)`
  e.style.webkitMaskComposite = 'source-in'
}
const makeDial = () => {
  const e = el('#app', 'at', `<div class="dial glass" style="position:absolute;left:-250px;top:-250px"><div class="track" style="position:absolute;inset:16px;border-radius:50%;box-shadow:0 0 0 19px rgba(140,140,140,.28) inset"></div><div class="rb" style="left:16px;top:16px"></div><div class="t">Write the report</div><div class="n"></div><div class="btns"><span>${svgi(icon.minus)}</span><span class="ok" style="background:var(--blue)">${svgi(icon.check, '#fff')}</span><span class="alt">${svgi(icon.plus)}</span></div></div>`)
  return { e, body: e.firstChild, rb: e.querySelector('.rb'), n: e.querySelector('.n'), ok: e.querySelector('.ok'), first: e.querySelector('.btns span'), alt: e.querySelector('.alt') }
}
const dial = makeDial()
const box = el('#app', 'at', `<div class="box glass" style="position:absolute;left:-500px;top:-135px"><div class="q"></div><div class="chips">${[5, 15, 20, 25, 50, 90, 'min'].map(n => `<span>${n}</span>`).join('')}</div></div>`)
const q = box.querySelector('.q'), chip = box.querySelectorAll('.chips span')[3]
const talk = el('#app', 'at', `<div class="talk glass" style="position:absolute;left:-480px;top:-96px"><div class="rb" style="left:51px;top:51px"></div><svg style="position:absolute;left:79px;top:77px" width="36" height="38" viewBox="0 0 24 24" fill="none" stroke="#16211F" stroke-width="2.400" stroke-linecap="round"><rect x="8.500" y="2" width="7" height="12" rx="3.500" fill="#16211F"/><path d="M5 11a7 7 0 0 0 14 0M12 18v4"/></svg><p></p></div>`)
const key = el('#app', 'at', `<div class="key" style="position:absolute;left:-115px;top:-85px"><b>⌥</b><em>option</em></div>`)
const clock = s => { s = Math.max(0, Math.ceil(s)); return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}` }
const setDial = (t, text, frac, mood = 'focus', glow = 0) => {
  ring(dial.rb, 468, 19.2, t, frac, mood); dial.n.textContent = text
  dial.body.style.background = glow ? `color-mix(in srgb,rgba(252,253,251,.82),#F26152 ${glow * 100}%)` : ''
  dial.ok.style.background = mood === 'alarm' ? 'var(--coral)' : 'var(--blue)'
  const a = mood === 'alarm'; if (dial.a !== a) { dial.a = a; dial.first.innerHTML = svgi(a ? icon.plus : icon.minus); dial.alt.innerHTML = svgi(a ? icon.cup : icon.plus, '#16211F', a ? 2.4 : 3.2) }
}

/* ---------- the Mac ---------- */
const bars = (n, x, y, w, gap = 34) => Array.from({ length: n }, (_, i) => `<u class="ln" style="left:${x}px;top:${y + i * gap}px;width:${w * (i % 4 === 3 ? .55 : .86 + hash(i + 3) * .14)}px;height:13px;transform-origin:0 0"></u>`).join('')
const mac = el('#desk', 'at', `<div id="mac">
  <div class="win" id="doc" style="left:70px;top:92px;width:760px;height:690px"><div class="bar"><i></i><i></i><i></i><b>Report</b></div><div style="position:absolute;left:56px;top:86px;font-size:40px;font-weight:700">The report</div>${bars(15, 56, 160, 640)}</div>
  <div class="win" id="web" style="left:870px;top:150px;width:580px;height:560px"><div class="tabs">${['Sources', 'Figures', 'Notes', 'Draft', 'New tab'].map((s, i) => `<div class="tab${i ? '' : ' on'}">${s}</div>`).join('')}</div><u style="left:36px;top:86px;width:300px;height:26px"></u><u style="left:36px;top:136px;width:508px;height:210px;background:#DCE6E1"></u>${bars(4, 36, 376, 508)}</div>
  <div class="win" id="chat" style="left:0;top:0;width:640px;height:430px"><div class="bar"><i></i><i></i><i></i><b></b></div><u style="left:30px;top:80px;width:330px;height:60px;border-radius:30px"></u><u style="right:30px;top:162px;width:270px;height:60px;border-radius:30px;background:#CFDBD5"></u><u style="left:30px;top:244px;width:390px;height:60px;border-radius:30px"></u><u style="left:30px;bottom:30px;width:580px;height:50px;border-radius:25px"></u></div>
  <div id="menu"><b>Writer</b><span class="m"></span></div>
  <div id="dot" style="position:absolute;left:1449px;top:58px;width:44px;height:44px;border-radius:50%"><div class="glass" style="position:absolute;inset:0;border-radius:50%"></div><div class="rb" style="left:4px;top:4px"></div></div></div>`)
const M = { x: 200, y: 52 }, DOT = [1471, 80]
const menuM = $('#menu .m'), dot = $('#dot .rb'), chat = $('#chat'), fifth = document.querySelectorAll('.tab')[4], docLines = [...document.querySelectorAll('#doc .ln')]

/* ---------- name cards ---------- */
const name1 = el('#words', 'say name', 'Not A Goldfish'), sub1 = el('#words', 'say', 'A focus timer for your Mac.')
name1.style.top = '700px'; name1.style.fontSize = '150px'; sub1.style.top = '872px'; sub1.style.fontSize = '56px'; sub1.style.fontWeight = 500; sub1.style.color = 'var(--soft)'; sub1.style.letterSpacing = '-.01em'
const tag = el('#words', 'say', 'Remember what you were doing.'), url = el('#words', 'say', 'notagoldfish.site')
tag.style.top = '868px'; tag.style.fontSize = '60px'; tag.style.fontWeight = 500; tag.style.letterSpacing = '-.015em'; url.style.top = '968px'; url.style.fontSize = '42px'; url.style.fontWeight = 600; url.style.color = 'var(--fish)'; url.style.letterSpacing = '0'

function water(t, calm) { // slow contour lines, never still
  let s = ''
  for (let i = 0; i < 9; i++) {
    const y = 70 + i * 122, pts = []
    for (let x = -60; x <= 1980; x += 170) pts.push([x, y + Math.sin(x * .0031 + t * .42 + i * 1.3) * 26 * calm + Math.sin(x * .0073 - t * .3 + i) * 11 * calm])
    s += `<path d="${F.smooth(pts, false)}" fill="none" stroke="#E3EAE5" stroke-width="${3 + (i % 3)}" stroke-linecap="round"/>`
  }
  return s
}
const W = $('#water'), RS = $('#ringsvg'), goal = $('#goal'), cur = $('#cursor')

function frame(t) {
  W.innerHTML = water(t, 1)
  for (const l of lines) { // rise in, leave faster
    const a = out(prog(t, l.a, .5)), b = inn(prog(t, l.b - .22, .22))
    put(l.e, 0, (1 - a) * 46 - b * 24, 1, a * (1 - b))
  }

  /* 1 to 4: one thing, nineteen tabs, the ring */
  const lost = prog(t, 10, .5), hit = t < 14.2 ? 0 : 1
  { // the one thing: waits for the fish, then gets buried
    const a = out(prog(t, 1.2, .7)), gone = prog(t, 14.05, .7)
    put(goal, 1440 + (1 - a) * 560, 480 + Math.sin(t * 1.1) * 5, 1, t < 14.8 ? a * (1 - .9 * prog(t, 9.6, .5)) * (1 - gone) : 0)
  }
  for (const p of pile) {
    const k = back(prog(t, p.at, .42)), push = inn(prog(t, 13.9, 1.1)), dx = p.x - CX, dy = p.y - CY, m = Math.hypot(dx, dy) || 1
    const on = t >= p.at && push < 1
    put(p.e, p.x + dx / m * push * 1700, p.y + dy / m * push * 1300 + Math.sin(t * .9 + p.x) * 4, mix(.6, 1, k) * (1 + push * .1), on ? clamp(prog(t, p.at, .12)) * mix(1, .17, lost) : 0, p.r * (1 + push * 6))
  }
  let s = ''
  // Zooming through the ring at 17.2; coming back for the end card at 42.5.
  const zoom = 1 + 9 * inn(prog(t, 17.0, .75)), end = t >= 41.9
  if (t < 17.75) {
    const pos = follow(t), idle = t > 15.15, d = F.draw(idle ? F.onRing(CX, CY, R, HOLD + .02 * Math.sin((t - 15.15) * 2)) : pos, { len: LEN, t, sway: mix(1, .5, prog(t, 13.5, 1.5)) })
    if (t > 12.5 && t < 17.75) {
      const nose = t < 15.15 ? lap(t) : HOLD + 2 * TAU, k0 = HOLD + TAU + 39 / R / 2 + .13, k1 = nose - 1.6 * LEN / R - .09
      if (k1 > k0) s += `<path d="${F.arc(CX, CY, R, k0, k1)}" fill="none" stroke="#16211F" stroke-width="38" stroke-linecap="round"/>`
    }
    s += F.svg(d)
    // ripples from the fish
    for (let i = 0; i < 3; i++) { const b = [1.5, 4.95, 15][i], k = prog(t, b, 1.8); if (k > 0 && k < 1) { const p = route(Math.min(b, 15)); const [x, y] = i === 2 ? [CX, CY] : p; s = `<circle cx="${x}" cy="${y}" r="${out(k) * (i === 2 ? 1100 : 260)}" fill="none" stroke="#CFDBD5" stroke-width="${(1 - k) * (i === 2 ? 16 : 8)}"/>` + s } }
  }
  if (end) { // the last ring: the fish swims in and closes it
    const k = prog(t, 42.1, 2.4), nose = HOLD - TAU * .98 * (1 - out(k)), y = 372
    const a1 = nose - 1.6 * LEN / R - .09, full = HOLD - 1.6 * LEN / R - .09 + TAU, a0 = HOLD + 39 / R / 2 + .13 - TAU
    if (a1 > a0) s += `<path d="${F.arc(CX, y, R, a0, a1)}" fill="none" stroke="#16211F" stroke-width="38" stroke-linecap="round"/>`
    const o = prog(t, 42.1, .25), late = t > 44.5 ? .03 * Math.sin((t - 44.5) * 1.7) : 0
    s += `<g opacity="${o}">${F.svg(F.draw(F.onRing(CX, y, R, nose + late), { len: LEN, t, sway: mix(1, .5, prog(t, 43, 1.5)) }))}</g>`
  }
  RS.innerHTML = s; RS.style.transformOrigin = `${CX}px ${CY}px`; RS.style.transform = end ? '' : `scale(${zoom})`
  const n1 = out(prog(t, 15, .6)), nx = inn(prog(t, 16.95, .35))
  put(name1, 0, t > 30 ? (1 - out(prog(t, 43.7, .6))) * 60 + 0 : (1 - n1) * 70 + nx * 240, 1, t > 30 ? out(prog(t, 43.7, .5)) : n1 * (1 - nx))
  put(sub1, 0, (1 - out(prog(t, 15.65, .5))) * 40 + nx * 240, 1, out(prog(t, 15.65, .5)) * (1 - nx))
  put(tag, 0, (1 - out(prog(t, 44.4, .6))) * 40, 1, out(prog(t, 44.4, .6)))
  put(url, 0, (1 - out(prog(t, 45.1, .6))) * 30, 1, out(prog(t, 45.1, .6)))

  /* 5: name one thing */
  const bx = out(prog(t, 17.45, .7)), morph = io(prog(t, 20.95, .55))
  const typed = 'Write the report', nch = Math.floor(clamp((t - 18.35) / 1.5) * typed.length + .001), caret = t < 20.9 && (t % 1.06 < .62 || (t > 18.3 && t < 19.9))
  q.innerHTML = (nch ? typed.slice(0, nch) : '') + `<span style="display:inline-block;width:4px;height:54px;margin:0 3px;vertical-align:-10px;background:${caret ? '#3D8FF2' : 'transparent'}"></span>` + (nch ? '' : '<span style="color:#7b8985">What’s the one thing?</span>')
  const press = t > 20.72 && t < 20.92
  chip.style.background = 'var(--blue)'; chip.style.color = '#fff'; chip.style.transform = press ? 'scale(.93)' : ''
  const b0 = box.firstChild; b0.style.width = mix(1000, 500, morph) + 'px'; b0.style.height = mix(270, 500, morph) + 'px'; b0.style.left = -mix(500, 250, morph) + 'px'; b0.style.top = -mix(135, 250, morph) + 'px'; b0.style.borderRadius = mix(78, 250, morph) + 'px'
  for (const c of b0.children) c.style.opacity = 1 - clamp(morph * 3)
  put(box, 960, 590, mix(.35, 1, bx), t > 17.4 && t < 21.45 ? clamp(bx * 1.6) : 0)

  /* dial: opens at 21, flies to the corner at 22.6, returns for voice, then rings */
  const fly = io(prog(t, 22.5, 1.15)), T0 = 21.3
  const dx = M.x + DOT[0], dy = M.y + DOT[1]
  const pull = io(prog(t, 22.5, 1.15)), push2 = io(prog(t, 32.3, .7)), z = t < 30 ? mix(5.6, 1, pull) : mix(1, 5.2, push2)
  // The camera is centred on the ring while close, so the desk arrives from around it.
  const fx = t < 30 ? mix(960, dx, pull) : mix(dx, 960, push2), fy = t < 30 ? mix(590, dy, pull) : mix(dy, 560, push2)
  put(mac, fx - DOT[0] * z, fy - DOT[1] * z, z, t > 22.5 && t < 33 ? clamp(prog(t, 22.5, .5)) * (1 - prog(t, 32.45, .4)) : 0)
  if (t < 30) {
    const o = t >= 21.08 ? 1 - prog(t, 23.2, .3) : 0
    setDial(t, clock(1500 - Math.max(0, t - T0)), 1 - Math.max(0, t - T0) / 1500)
    put(dial.e, fx, fy, mix(1, .088, fly), o * prog(t, 21.08, .25))
  }
  const left = 1500 - (t - T0) - (t > 26 ? Math.floor((t - 26) * 150) : 0)
  const runLeft = t < 30 ? left : 1500 - (t - T0) - Math.floor((Math.min(t, 32) - 26) * 150)
  menuM.innerHTML = `<svg viewBox="0 0 24 24" fill="none" stroke="#16211F" stroke-width="3.400"><circle cx="12" cy="12" r="9"/></svg>Write the report&ensp;${clock(runLeft)}`
  ring(dot, 36, 6.4, t, clamp(runLeft / 1500)); dot.parentNode.style.opacity = prog(t, 23.15, .3)
  docLines.forEach((l, i) => { const a = 24 + i * .55; l.style.transform = `scaleX(${out(prog(t, a, .6))})` })

  /* 7: everything else waits outside. A window opens, and is sent straight back. Twice, then a fifth tab. */
  const visits = [[28.05, 430, 250, 'Group chat'], [29.6, 760, 330, 'Trending']]; let v = visits[t < 29.4 ? 0 : 1], o = prog(t, v[0], .16), a = back(prog(t, v[0], .34)), g = inn(prog(t, v[0] + .62, .36))
  chat.querySelector('b').textContent = v[3]; chat.style.opacity = t > v[0] && g < 1 ? o : 0; chat.style.transform = `translate(${v[1]}px,${v[2] + g * 760}px) scale(${mix(.8, 1, a) * mix(1, .86, g)})`
  const t5 = out(prog(t, 30.85, .25)) * (1 - io(prog(t, 31.35, .22))); fifth.style.width = 128 * t5 + 'px'; fifth.style.paddingLeft = 14 * t5 + 'px'; fifth.style.opacity = t5 > .02 ? 1 : 0

  /* 8: change your mind out loud */
  const said = ['Give', 'me', 'ten', 'more', 'minutes'], k = t < 33.75 ? 0 : Math.min(5, 1 + Math.floor((t - 33.75) / .26)), bub = back(prog(t, 32.95, .45)), melt = io(prog(t, 35.3, .5))
  ring(talk.querySelector('.rb'), 90, 16, t * 1.4, 1); talk.querySelector('p').innerHTML = k ? said.slice(0, k).join(' ') : '<span style="color:#7b8985">Listening…</span>'
  const tb = talk.firstChild; tb.style.width = mix(960, 500, melt) + 'px'; tb.style.height = mix(192, 500, melt) + 'px'; tb.style.left = -mix(480, 250, melt) + 'px'; tb.style.top = -mix(96, 250, melt) + 'px'; tb.style.borderRadius = mix(96, 250, melt) + 'px'
  for (const c of tb.children) c.style.opacity = 1 - clamp(melt * 3)
  put(talk, 960, 560, mix(.5, 1, bub), t > 32.95 && t < 35.75 ? prog(t, 32.95, .15) : 0)
  const down = t > 33.3 && t < 35.15, kf = out(prog(t, 33.0, .5)), kb = inn(prog(t, 35.35, .3))
  put(key, 960, 850 + (1 - kf) * 120 + (down ? 10 : 0) + kb * 160, 1, kf * (1 - kb)); key.firstChild.style.boxShadow = down ? '0 2px 0 #C6D0CB,0 0 0 1px rgba(22,33,31,.1),0 0 0 7px rgba(61,143,242,.28)' : '0 12px 0 #C6D0CB,0 20px 34px rgba(22,33,31,.12),0 0 0 1px rgba(22,33,31,.08)'

  if (t >= 30) { // 4:12 becomes 14:12, runs down, rings, done
    const add = io(prog(t, 35.95, .7)), run = io(prog(t, 37.35, 1.1)), sec = t < 37.35 ? 252 - Math.max(0, t - 35.6) * .9 + add * 600 : mix(850, 0, run)
    const ringing = t >= 38.45, over = Math.floor(t - 38.45), pulse = ringing ? .3 + .22 * Math.cos((t - 38.45) * TAU / 1.25) : 0
    const shake = ringing && t < 41.2 ? Math.sin(t * 58) * 4 * Math.exp(-((t - 38.45) % 1.25) * 3.2) : 0
    setDial(t, ringing ? '+0:0' + over : clock(sec), ringing ? 1 : clamp(sec / 2100 * 1.4), ringing ? 'alarm' : sec < 300 && t > 36.7 ? 'ending' : 'focus', pulse)
    const donek = inn(prog(t, 41.25, .4)), tap = t > 41.05 && t < 41.2
    dial.ok.style.transform = tap ? 'scale(.9)' : ''
    put(dial.e, 960 + shake, 560 - donek * 60, mix(1, .5, donek), t >= 35.6 ? prog(t, 35.6, .15) * (1 - donek) : 0)
  } else dial.ok.style.transform = ''

  /* the pointer, only when something is clicked */
  const c1 = t < 30, ca = c1 ? io(prog(t, 19.9, .75)) : io(prog(t, 40.0, .95)), co = c1 ? prog(t, 19.9, .2) * (1 - prog(t, 21.1, .2)) : prog(t, 40, .2) * (1 - prog(t, 41.3, .2))
  const to = c1 ? [992, 625] : [958, 590], from = c1 ? [1420, 960] : [1380, 930], dn = (t > 20.72 && t < 20.92) || (t > 41.05 && t < 41.2)
  put(cur, mix(from[0], to[0], ca), mix(from[1], to[1], ca) - Math.sin(ca * Math.PI) * 40, dn ? .88 : 1, co)
}

const clockwork = { get now() { return this._t || 0 }, set now(t) { this._t = t; frame(t) } }
const still = new URLSearchParams(location.search).get('t')
if (still !== null) frame(+still) // one frame, for checking in a browser
else {
  const tl = gsap.timeline({ paused: true }); tl.fromTo(clockwork, { now: 0 }, { now: DUR, duration: DUR, ease: 'none' }, 0)
  window.__timelines = window.__timelines || {}; window.__timelines.main = tl
  frame(0)
}
