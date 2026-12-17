/* ───────────────────────────────────────────────────────────────────────────
   Portierung von kanshi_gui/lib/services/layout_math.dart und der
   resizeByGrip-Funktion aus lib/widgets/monitor_tile.dart.

   Dieselben Regeln, dieselbe Reihenfolge, dieselben Konstanten. Der Grund für
   die Portierung statt einer Nachempfindung: die drei Verhaltensweisen unten
   sind nicht Details, sondern das, was das Anordnen überhaupt benutzbar
   macht. Eine Demo, die stattdessen frei fängt, überlappen lässt und nicht
   skalieren kann, zeigt ein anderes Programm.
   ─────────────────────────────────────────────────────────────────────────── */

export type Screen = {
  id: string
  name: string
  /** Physische Pixel des Panels. */
  w: number
  h: number
  /** Position in logischen Pixeln (post-scale). */
  x: number
  y: number
  /** Output-Scale. Die logische Größe ist w/scale — mehr Scale, kleineres Rechteck. */
  scale: number
  refresh: number
}

/** Logische Breite/Höhe: das, was der Compositor als Fläche belegt. */
export const logicalW = (s: Screen) => s.w / s.scale
export const logicalH = (s: Screen) => s.h / s.scale

export type Guide = {
  axis: 'v' | 'h'
  at: number
  from: number
  to: number
}

export type SnapResult = { x: number; y: number; guides: Guide[] }

/**
 * Fängt die obere linke Ecke von [m] an die nächstgelegene passende Kante
 * eines anderen Bildschirms.
 *
 * Wichtig und der Unterschied zu einem naiven „fange an jede Kante": auf der
 * X-Achse gibt es genau zwei Kandidaten — meine linke Kante an deren rechte,
 * oder meine rechte an deren linke. Kein Fangen von Mitte auf Mitte, kein
 * links-auf-links. Genau das ist die No-Overlap-/No-Gap-Garantie: zwei
 * Bildschirme landen bündig aneinander und nicht ineinander.
 *
 * Erst *nachdem* eine Achse gefangen hat, wird auf der anderen Achse
 * ausgerichtet (oben / unten / mittig). Ausrichtung ist die Kür, Kantenfang
 * die Pflicht.
 */
export function snapToEdges(
  m: Screen,
  others: Screen[],
  threshold: number,
): SnapResult {
  let newX = m.x
  let newY = m.y
  const guides: Guide[] = []
  const width = logicalW(m)
  const height = logicalH(m)

  for (const o of others) {
    if (o.id === m.id) continue
    const oLeft = o.x
    const oRight = o.x + logicalW(o)
    const oTop = o.y
    const oBottom = o.y + logicalH(o)

    // ── Kantenfang auf der X-Achse ──────────────────────────────────────
    let xSnapped = false
    if (Math.abs(newX - oRight) <= threshold) {
      newX = oRight
      xSnapped = true
      guides.push({ axis: 'v', at: oRight, from: oTop, to: oBottom })
    } else if (Math.abs(newX + width - oLeft) <= threshold) {
      newX = oLeft - width
      xSnapped = true
      guides.push({ axis: 'v', at: oLeft, from: oTop, to: oBottom })
    }

    if (xSnapped) {
      const candidates = [
        { target: oTop, pos: oTop, edge: () => newY },
        { target: oBottom, pos: oBottom - height, edge: () => newY + height },
        {
          target: (oTop + oBottom) / 2,
          pos: (oTop + oBottom) / 2 - height / 2,
          edge: () => newY + height / 2,
        },
      ]
      let best: (typeof candidates)[number] | null = null
      let bestDist = Infinity
      for (const c of candidates) {
        const dist = Math.abs(c.edge() - c.target)
        if (dist <= threshold && dist < bestDist) {
          best = c
          bestDist = dist
        }
      }
      if (best) {
        newY = best.pos
        guides.push({
          axis: 'h',
          at: best.target,
          from: Math.min(newX, oLeft),
          to: Math.max(newX + width, oRight),
        })
      }
    }

    // ── Kantenfang auf der Y-Achse ──────────────────────────────────────
    let ySnapped = false
    if (Math.abs(newY - oBottom) <= threshold) {
      newY = oBottom
      ySnapped = true
      guides.push({ axis: 'h', at: oBottom, from: oLeft, to: oRight })
    } else if (Math.abs(newY + height - oTop) <= threshold) {
      newY = oTop - height
      ySnapped = true
      guides.push({ axis: 'h', at: oTop, from: oLeft, to: oRight })
    }

    // Ausrichtung auf X nur, wenn X nicht ohnehin schon gefangen hat —
    // sonst würde die Ausrichtung den Kantenfang wieder aufheben.
    if (ySnapped && !xSnapped) {
      const candidates = [
        { target: oLeft, pos: oLeft, edge: () => newX },
        { target: oRight, pos: oRight - width, edge: () => newX + width },
        {
          target: (oLeft + oRight) / 2,
          pos: (oLeft + oRight) / 2 - width / 2,
          edge: () => newX + width / 2,
        },
      ]
      let best: (typeof candidates)[number] | null = null
      let bestDist = Infinity
      for (const c of candidates) {
        const dist = Math.abs(c.edge() - c.target)
        if (dist <= threshold && dist < bestDist) {
          best = c
          bestDist = dist
        }
      }
      if (best) {
        newX = best.pos
        guides.push({
          axis: 'v',
          at: best.target,
          from: Math.min(newY, oTop),
          to: Math.max(newY + height, oBottom),
        })
      }
    }
  }

  // Zwei Nachbarn können dieselbe Kante liefern. Übrig bleibt je Achse und
  // Position eine Linie — die längste, damit sie über alles reicht, was sie
  // ausrichtet.
  const merged = new Map<string, Guide>()
  for (const g of guides) {
    const key = `${g.axis}:${Math.round(g.at)}`
    const prev = merged.get(key)
    merged.set(
      key,
      prev
        ? { ...prev, from: Math.min(prev.from, g.from), to: Math.max(prev.to, g.to) }
        : g,
    )
  }

  return { x: newX, y: newY, guides: [...merged.values()] }
}

/**
 * Überlappen zwei Bildschirme?
 *
 * Strikt wie Flutters `Rect.overlaps`: bündig aneinanderliegende Kanten
 * überlappen *nicht*. Sonst wäre jede saubere Anordnung eine Kollision.
 */
export function overlaps(a: Screen, b: Screen): boolean {
  return (
    a.x < b.x + logicalW(b) &&
    b.x < a.x + logicalW(a) &&
    a.y < b.y + logicalH(b) &&
    b.y < a.y + logicalH(a)
  )
}

export const hasOverlap = (m: Screen, others: Screen[]) =>
  others.some((o) => o.id !== m.id && overlaps(m, o))

/**
 * Neue Kachelgröße, nachdem der Eckgriff um [dx]/[dy] bewegt wurde.
 *
 * Der Griff ändert den SCALE des Outputs, und der ist uniform — die Kachel
 * muss ihr Seitenverhältnis also behalten. Breite und Höhe unabhängig
 * voneinander zu verändern ließe das Rechteck mitten in der Geste aufhören,
 * die Form des Monitors darzustellen: ein 16:9-Schirm ließe sich zum Quadrat
 * ziehen, während der Scale, den er festschreibt, etwas völlig anderes
 * beschreibt.
 *
 * Stattdessen wird die Zeigerbewegung auf die Diagonale der Kachel
 * projiziert. Ziehen entlang der Diagonale folgt dem Cursor 1:1, Ziehen quer
 * dazu tut nichts — denn das wäre eine Formänderung, und die kann ein
 * uniformer Scale nicht ausdrücken.
 */
export function resizeByGrip(
  curW: number,
  curH: number,
  dx: number,
  dy: number,
  minSide = 20,
): [number, number] {
  if (curW <= 0 || curH <= 0) return [curW, curH]
  const k = (dx * curW + dy * curH) / (curW * curW + curH * curH)
  let nw = curW * (1 + k)
  let nh = curH * (1 + k)
  // Auf der Seite klemmen, die zuerst den Boden erreicht, und die andere
  // mitskalieren — damit das Seitenverhältnis auch das Klemmen überlebt.
  if (nw < minSide) {
    nh *= minSide / nw
    nw = minSide
  }
  if (nh < minSide) {
    nw *= minSide / nh
    nh = minSide
  }
  return [nw, nh]
}

/**
 * Scale-Werte, auf die beim Loslassen gerastert wird. Aus drag_sessions.dart:
 * für reale HiDPI-Fälle gewählt und bewusst ohne ganze Zahlen über 3, die
 * praktisch nie nützlich sind und aus jeder Ganzzahl einen Magneten machen
 * würden, von dem man nicht mehr wegkommt.
 */
export const SCALE_SNAP_VALUES = [1.0, 1.25, 1.333, 1.5, 1.75, 2.0, 2.5, 3.0]
export const SCALE_SNAP_TOLERANCE = 0.03

/** Rastert einen Scale beim Loslassen auf einen der Standardwerte. */
export function snapScale(raw: number): number {
  let best = raw
  let bestDist = SCALE_SNAP_TOLERANCE
  for (const v of SCALE_SNAP_VALUES) {
    const dist = Math.abs(raw - v)
    if (dist <= bestDist) {
      best = v
      bestDist = dist
    }
  }
  return Math.round(best * 100) / 100
}
