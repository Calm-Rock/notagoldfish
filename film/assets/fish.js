/* The Not A Goldfish fish, seen from above. One drawing for the logo, the site and the film.
   Fish.draw(at, {len, t, sway}) returns SVG path strings. `at(s)` maps a distance behind the nose to {x, y, nx, ny}. */
(function (root) {
  const body = [[0, 0], [.03, .1], [.09, .165], [.2, .225], [.34, .245], [.5, .215], [.68, .145], [.85, .08], [1, .05]]
  const width = u => { // smooth interpolation of the half-width table
    let i = 1; while (i < body.length - 1 && u > body[i][0]) i++
    const [a, wa] = body[i - 1], [b, wb] = body[i], k = Math.min(1, Math.max(0, (u - a) / (b - a)))
    if (i === 1) return wb * Math.sqrt(k)
    const p = body[i - 2], n = body[Math.min(body.length - 1, i + 1)], h = b - a
    const ma = (wb - p[1]) / (b - p[0]) * h, mb = (n[1] - wa) / (n[0] - a || 1) * h, k2 = k * k, k3 = k2 * k
    return (2 * k3 - 3 * k2 + 1) * wa + (k3 - 2 * k2 + k) * ma + (-2 * k3 + 3 * k2) * wb + (k3 - k2) * mb
  }
  const f = n => n.toFixed(2)
  function smooth(p, closed = true) { // Catmull-Rom through the points, as cubic curves
    const n = p.length, g = i => closed ? p[(i + n) % n] : p[Math.max(0, Math.min(n - 1, i))]
    let d = `M${f(p[0][0])} ${f(p[0][1])}`
    for (let i = 0; i < (closed ? n : n - 1); i++) {
      const a = g(i - 1), b = g(i), c = g(i + 1), e = g(i + 2)
      d += `C${f(b[0] + (c[0] - a[0]) / 6)} ${f(b[1] + (c[1] - a[1]) / 6)} ${f(c[0] - (e[0] - b[0]) / 6)} ${f(c[1] - (e[1] - b[1]) / 6)} ${f(c[0])} ${f(c[1])}`
    }
    return d + (closed ? 'Z' : '')
  }
  function draw(at, o) {
    const L = o.len, t = o.t || 0, sway = o.sway == null ? 1 : o.sway
    const bend = u => sway * .075 * Math.pow(Math.max(0, u - .15), 1.4) * Math.sin(t * 7 - u * 3.4)
    const P = (u, v) => { const q = at(u * L), w = (v + bend(u)) * L; return [q.x + q.nx * w, q.y + q.ny * w] }
    const up = [], down = []
    for (const u of [0, .012, .04, .09, .16, .25, .36, .48, .6, .72, .85, 1]) { up.push(P(u, width(u))); if (u) down.unshift(P(u, -width(u))) }
    const flick = sway * .05 * Math.sin(t * 7 - 4.6)
    const lobe = m => smooth([[.93, .035 * m], [1.1, .105 * m], [1.3, .215 * m], [1.5, .285 * m], [1.655, .275 * m], [1.62, .2 * m], [1.52, .125 * m], [1.36, .05 * m], [1.12, .0]].map(([u, v]) => P(u, v + flick * (u - .9) * 2)))
    const flap = sway * .03 * Math.sin(t * 3.5)
    const fin = m => smooth([[.25, .19], [.31, .3 + flap], [.42, .385 + flap * 2], [.545, .4 + flap * 2], [.565, .33 + flap], [.5, .19]].map(([u, v]) => P(u, v * m)))
    const eye = m => P(.12, .125 * m)
    return {
      body: smooth(up.concat(down)), tail: [lobe(1), lobe(-1)], fins: [fin(1), fin(-1)],
      back: smooth([[.34, 0], [.46, .042], [.62, .045], [.8, .026], [.95, 0], [.8, -.026], [.62, -.045], [.46, -.042]].map(([u, v]) => P(u, v))),
      eyes: [eye(1), eye(-1)], eye: .034 * L,
    }
  }
  /** Swimming clockwise round a circle; `a` is the nose's angle in radians, 0 at the top. */
  const onRing = (cx, cy, r, a) => s => { const q = a - s / r, x = Math.sin(q), y = -Math.cos(q); return { x: cx + r * x, y: cy + r * y, nx: x, ny: y } }
  /** Swimming straight, nose at x,y, heading `h` radians (0 is right). */
  const onLine = (x, y, h) => s => ({ x: x - Math.cos(h) * s, y: y - Math.sin(h) * s, nx: Math.sin(h), ny: -Math.cos(h) })
  const ink = { body: '#F0682B', fin: '#F8A878', back: '#D94F17', eye: '#16211F' }
  function svg(d, c = ink) {
    return d.tail.concat(d.fins).map(p => `<path d="${p}" fill="${c.fin}"/>`).join('') + `<path d="${d.body}" fill="${c.body}"/><path d="${d.back}" fill="${c.back}"/>` +
      d.eyes.map(e => `<circle cx="${f(e[0])}" cy="${f(e[1])}" r="${f(d.eye)}" fill="${c.eye}"/>`).join('')
  }
  const arc = (cx, cy, r, a0, a1) => { // clockwise, angles from the top
    const p = a => `${f(cx + r * Math.sin(a))} ${f(cy - r * Math.cos(a))}`, m = (a0 + a1) / 2
    return `M${p(a0)}A${r} ${r} 0 0 1 ${p(m)}A${r} ${r} 0 0 1 ${p(a1)}`
  }
  root.Fish = { draw, onRing, onLine, svg, arc, smooth, ink }
})(typeof window === 'undefined' ? globalThis : window)
