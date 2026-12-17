'use client'

import { useCallback, useEffect, useLayoutEffect, useRef, useState } from 'react'
import { IconBulb, IconMonitor, IconCheck, IconDot } from './icons'
import {
  type Guide,
  type Screen,
  hasOverlap,
  logicalH,
  logicalW,
  resizeByGrip,
  snapScale,
  snapToEdges,
} from '@/lib/layout-math'

/* ───────────────────────────────────────────────────────────────────────────
   Der Canvas aus der App, im Browser.

   Er ist bewusst kein Video und kein GIF: das eine Versprechen der App ist,
   dass eine Anordnung dorthin springt, wo sie hingehört, und das lässt sich
   nur behaupten oder ausprobieren. Also ausprobieren.

   Die Geometrie liegt vollständig in lib/layout-math.ts und ist von
   layout_math.dart portiert — Kantenfang, Ausrichtung, Überlappungsprüfung
   und die Diagonalprojektion des Eckgriffs verhalten sich hier wie dort.
   ─────────────────────────────────────────────────────────────────────────── */

/** Der Aufbau aus dem README-Screenshot: zwei 1440p und ein 1080p daneben. */
const WIDE: Screen[] = [
  {
    id: 'DP-1',
    name: 'Samsung Electric Company',
    w: 2560,
    h: 1440,
    x: 0,
    y: 0,
    scale: 1,
    refresh: 60,
  },
  {
    id: 'DP-2',
    name: 'Samsung Electric Company',
    w: 2560,
    h: 1440,
    x: 2560,
    y: 0,
    scale: 1,
    refresh: 60,
  },
  {
    id: 'HDMI-A-1',
    name: 'InfoVision Optoelectronics',
    w: 1920,
    h: 1080,
    x: 5120,
    y: 360,
    scale: 1,
    refresh: 60,
  },
]

/** Auf dem Telefon passen drei nebeneinander nicht mehr lesbar aufs Blatt. */
const NARROW: Screen[] = [
  { ...WIDE[0], x: 0, y: 0 },
  { ...WIDE[2], x: 2560, y: 360 },
]

type View = {
  scale: number
  originX: number
  originY: number
  offsetX: number
  offsetY: number
}

const MARGIN = 26

function fitView(screens: Screen[], w: number, h: number): View {
  const minX = Math.min(...screens.map((s) => s.x))
  const minY = Math.min(...screens.map((s) => s.y))
  const maxX = Math.max(...screens.map((s) => s.x + logicalW(s)))
  const maxY = Math.max(...screens.map((s) => s.y + logicalH(s)))
  const spanX = Math.max(maxX - minX, 1)
  const spanY = Math.max(maxY - minY, 1)
  const scale = Math.min((w - MARGIN * 2) / spanX, (h - MARGIN * 2) / spanY)
  return {
    scale,
    originX: minX,
    originY: minY,
    offsetX: (w - spanX * scale) / 2,
    offsetY: (h - spanY * scale) / 2,
  }
}

const toPx = (v: View, x: number, y: number) => ({
  left: (x - v.originX) * v.scale + v.offsetX,
  top: (y - v.originY) * v.scale + v.offsetY,
})

/** Was die Statuszeile gerade zu sagen hat. */
type Activity =
  | { kind: 'idle' }
  | { kind: 'move'; id: string; x: number; y: number }
  | { kind: 'scale'; id: string; value: number }
  | { kind: 'rejected'; id: string }
  | { kind: 'placed'; id: string; x: number; y: number }

export function LayoutCanvas() {
  const boxRef = useRef<HTMLDivElement>(null)
  const [screens, setScreens] = useState<Screen[]>(WIDE)
  const [size, setSize] = useState({ w: 1120, h: 400 })
  const [view, setView] = useState<View>(() => fitView(WIDE, 1120, 400))
  const [selected, setSelected] = useState<string | null>('DP-2')
  const [busy, setBusy] = useState<string | null>(null)
  const [guides, setGuides] = useState<Guide[]>([])
  const [identify, setIdentify] = useState(false)
  const [touched, setTouched] = useState(false)
  const [activity, setActivity] = useState<Activity>({ kind: 'idle' })

  // Während einer Geste bleibt die Projektion eingefroren — genauso wie der
  // Controller der App die Bounding-Box beim Drag-Start festhält. Sonst
  // rechnet sich der Canvas unter dem Finger neu ein und die Kachel rutscht
  // relativ zum Zeiger weg, obwohl der Zeiger stillsteht.
  const busyRef = useRef<string | null>(null)
  busyRef.current = busy

  const screensRef = useRef(screens)
  screensRef.current = screens

  const viewRef = useRef(view)
  viewRef.current = view

  const sizeRef = useRef(size)
  sizeRef.current = size

  const settle = useRef<number | undefined>(undefined)
  useEffect(() => () => window.clearTimeout(settle.current), [])

  useLayoutEffect(() => {
    const el = boxRef.current
    if (!el) return
    const ro = new ResizeObserver(([entry]) => {
      const w = entry.contentRect.width
      const h = entry.contentRect.height
      setSize({ w, h })
      if (!busyRef.current) setView(fitView(screensRef.current, w, h))
    })
    ro.observe(el)
    return () => ro.disconnect()
  }, [])

  // Auf schmalen Viewports fällt der dritte Bildschirm weg: bei 340px Breite
  // wäre ein 1920er Tile 90px breit, und darin steht nichts mehr, was man
  // lesen könnte. Läuft erst nach dem Mount, damit Server- und Client-Render
  // identisch sind.
  useEffect(() => {
    if (window.innerWidth >= 700) return
    setScreens(NARROW)
    setSelected('HDMI-A-1')
    const el = boxRef.current
    if (el) setView(fitView(NARROW, el.clientWidth, el.clientHeight))
  }, [])

  /** Nach einer Geste wieder einpassen und die Statuszeile beruhigen. */
  const finish = useCallback((note: Activity) => {
    setBusy(null)
    setGuides([])
    setActivity(note)
    requestAnimationFrame(() =>
      setView(fitView(screensRef.current, sizeRef.current.w, sizeRef.current.h)),
    )
    window.clearTimeout(settle.current)
    settle.current = window.setTimeout(
      () => setActivity({ kind: 'idle' }),
      note.kind === 'rejected' ? 2200 : 1400,
    )
  }, [])

  /**
   * Die Fangdistanz. Die App leitet sie über `Derived.snapDistance` aus der
   * Diagonale des Canvas ab, damit sie sich bei kleinem und maximiertem
   * Fenster gleich anfühlt. Hier dieselbe Absicht, nur in Canvas-Pixeln
   * gerechnet und dann in Monitor-Einheiten umgelegt.
   */
  const threshold = useCallback(() => 12 / viewRef.current.scale, [])

  // ── Verschieben ───────────────────────────────────────────────────────
  const startDrag = (e: React.PointerEvent, id: string) => {
    if (busyRef.current) return
    const target = e.currentTarget as HTMLElement
    target.setPointerCapture(e.pointerId)
    const startPx = { x: e.clientX, y: e.clientY }
    const origin = screensRef.current.find((s) => s.id === id)!
    const rollback = { ...origin }
    setSelected(id)
    setBusy(id)
    setTouched(true)

    const move = (ev: PointerEvent) => {
      const list = screensRef.current
      const moving = list.find((s) => s.id === id)!
      const others = list.filter((s) => s.id !== id)
      const raw = {
        ...moving,
        x: origin.x + (ev.clientX - startPx.x) / viewRef.current.scale,
        y: origin.y + (ev.clientY - startPx.y) / viewRef.current.scale,
      }
      const res = snapToEdges(raw, others, threshold())
      setGuides(res.guides)
      setScreens((prev) =>
        prev.map((s) => (s.id === id ? { ...s, x: res.x, y: res.y } : s)),
      )
      setActivity({ kind: 'move', id, x: res.x, y: res.y })
    }

    const end = () => {
      target.removeEventListener('pointermove', move)
      target.removeEventListener('pointerup', end)
      target.removeEventListener('pointercancel', end)

      // Wie der Controller beim Loslassen: überlappt das Ergebnis, geht die
      // Kachel dorthin zurück, wo die Geste angefangen hat. Zwei Bildschirme,
      // die sich denselben logischen Bereich teilen, sind keine Anordnung,
      // die irgendein Compositor sinnvoll umsetzen kann.
      const list = screensRef.current
      const moved = list.find((s) => s.id === id)!
      if (hasOverlap(moved, list)) {
        setScreens((prev) => prev.map((s) => (s.id === id ? rollback : s)))
        finish({ kind: 'rejected', id })
        return
      }
      finish({ kind: 'placed', id, x: moved.x, y: moved.y })
    }

    target.addEventListener('pointermove', move)
    target.addEventListener('pointerup', end)
    target.addEventListener('pointercancel', end)
  }

  // ── Skalieren über den Eckgriff ───────────────────────────────────────
  const startResize = (e: React.PointerEvent, id: string) => {
    if (busyRef.current) return
    e.stopPropagation()
    e.preventDefault()
    const target = e.currentTarget as HTMLElement
    target.setPointerCapture(e.pointerId)
    const origin = screensRef.current.find((s) => s.id === id)!
    const rollback = { ...origin }
    const v = viewRef.current
    // In Canvas-Pixeln rechnen, wie der Griff in der App auch.
    const tile = {
      w: logicalW(origin) * v.scale,
      h: logicalH(origin) * v.scale,
    }
    let last = { x: e.clientX, y: e.clientY }
    setSelected(id)
    setBusy(id)
    setTouched(true)

    const apply = (raw: number) => {
      const clamped = Math.min(3, Math.max(0.5, raw))
      setScreens((prev) =>
        prev.map((s) => (s.id === id ? { ...s, scale: clamped } : s)),
      )
      return clamped
    }

    const move = (ev: PointerEvent) => {
      const dx = ev.clientX - last.x
      const dy = ev.clientY - last.y
      last = { x: ev.clientX, y: ev.clientY }
      const [nw, nh] = resizeByGrip(tile.w, tile.h, dx, dy)
      tile.w = nw
      tile.h = nh
      // Mehr Fläche heißt kleinerer Scale: die logische Breite ist w/scale.
      const value = apply(origin.w / (nw / viewRef.current.scale))
      setActivity({ kind: 'scale', id, value })
    }

    const end = () => {
      target.removeEventListener('pointermove', move)
      target.removeEventListener('pointerup', end)
      target.removeEventListener('pointercancel', end)

      const list = screensRef.current
      const current = list.find((s) => s.id === id)!
      // Erst beim Loslassen rastern — währenddessen bekommt man ungefiltertes
      // Feedback und fühlt sich nie an 1.0 festgeklebt.
      const snapped = { ...current, scale: snapScale(current.scale) }
      if (hasOverlap(snapped, list)) {
        setScreens((prev) => prev.map((s) => (s.id === id ? rollback : s)))
        finish({ kind: 'rejected', id })
        return
      }
      setScreens((prev) => prev.map((s) => (s.id === id ? snapped : s)))
      finish({ kind: 'scale', id, value: snapped.scale })
    }

    target.addEventListener('pointermove', move)
    target.addEventListener('pointerup', end)
    target.addEventListener('pointercancel', end)
  }

  /** Pfeiltasten verschieben — dieselbe Fang- und Überlappungsregel. */
  const nudge = (id: string, dx: number, dy: number) => {
    setTouched(true)
    const list = screensRef.current
    const moving = list.find((s) => s.id === id)!
    const others = list.filter((s) => s.id !== id)
    const res = snapToEdges(
      { ...moving, x: moving.x + dx, y: moving.y + dy },
      others,
      threshold(),
    )
    const next = { ...moving, x: res.x, y: res.y }
    if (hasOverlap(next, list)) {
      setActivity({ kind: 'rejected', id })
      window.clearTimeout(settle.current)
      settle.current = window.setTimeout(
        () => setActivity({ kind: 'idle' }),
        2200,
      )
      return
    }
    setScreens((prev) => prev.map((s) => (s.id === id ? next : s)))
    setGuides(res.guides)
    window.setTimeout(() => setGuides([]), 420)
    setActivity({ kind: 'placed', id, x: res.x, y: res.y })
    requestAnimationFrame(() =>
      setView(fitView(screensRef.current, sizeRef.current.w, sizeRef.current.h)),
    )
    window.clearTimeout(settle.current)
    settle.current = window.setTimeout(() => setActivity({ kind: 'idle' }), 1400)
  }

  const reset = () => {
    const base = screens.length === 2 ? NARROW : WIDE
    setScreens(base)
    setTouched(false)
    setGuides([])
    setActivity({ kind: 'idle' })
    requestAnimationFrame(() =>
      setView(fitView(base, sizeRef.current.w, sizeRef.current.h)),
    )
  }

  const flashIdentify = () => {
    setIdentify(true)
    window.setTimeout(() => setIdentify(false), 2600)
  }

  return (
    <div className="w-full">
      {/* ── Kopfzeile: 56px, wie Sp.titleBar ───────────────────────────── */}
      <div className="flex h-14 items-center gap-3 border border-hairline border-b-0 bg-surface px-3 sm:px-4">
        <IconMonitor className="h-[18px] w-[18px] shrink-0 text-accent" />
        <span className="truncate text-[13px] font-medium text-ink">Setup 1</span>
        <span className="chip chip-quiet hidden sm:inline-flex">
          {screens.length} screens
        </span>
        <div className="ml-auto flex items-center gap-1 sm:gap-2">
          <button
            type="button"
            onClick={flashIdentify}
            className="inline-flex items-center gap-1.5 rounded-chip px-2 py-1.5 text-[12px] font-medium text-ink-soft transition-colors duration-[120ms] hover:bg-accent-soft hover:text-ink"
          >
            <IconBulb className="h-4 w-4" />
            <span className="hidden sm:inline">Identify</span>
          </button>
          <button
            type="button"
            onClick={reset}
            className="rounded-chip px-2 py-1.5 text-[12px] font-medium text-ink-soft transition-colors duration-[120ms] hover:bg-accent-soft hover:text-ink"
          >
            Reset
          </button>
        </div>
      </div>

      {/* ── Der Canvas ─────────────────────────────────────────────────── */}
      <div
        ref={boxRef}
        className="dotgrid relative h-[248px] select-none overflow-hidden border border-hairline bg-canvas sm:h-[320px] lg:h-[380px]"
      >
        {/* Fanglinien: 2px, Akzent bei 85%, mit 12px Überstand — damit sie
            als Hilfslinie und nicht als Rahmen gelesen werden. */}
        {guides.map((g, i) => {
          const a = toPx(
            view,
            g.axis === 'v' ? g.at : g.from,
            g.axis === 'v' ? g.from : g.at,
          )
          const b = toPx(
            view,
            g.axis === 'v' ? g.at : g.to,
            g.axis === 'v' ? g.to : g.at,
          )
          return g.axis === 'v' ? (
            <div
              key={`v${i}`}
              className="pointer-events-none absolute z-30 w-[2px] bg-accent/85"
              style={{ left: a.left - 1, top: a.top - 12, height: b.top - a.top + 24 }}
            />
          ) : (
            <div
              key={`h${i}`}
              className="pointer-events-none absolute z-30 h-[2px] bg-accent/85"
              style={{ top: a.top - 1, left: a.left - 12, width: b.left - a.left + 24 }}
            />
          )
        })}

        {screens.map((s, i) => {
          const p = toPx(view, s.x, s.y)
          const w = logicalW(s) * view.scale
          const h = logicalH(s) * view.scale
          const isSel = selected === s.id
          const isBusy = busy === s.id
          const rejected = activity.kind === 'rejected' && activity.id === s.id
          return (
            <div
              key={s.id}
              role="button"
              tabIndex={0}
              aria-label={`${s.name}, ${s.w} by ${s.h}, scale ${s.scale}. Drag to move, or use the arrow keys.`}
              onPointerDown={(e) => startDrag(e, s.id)}
              onKeyDown={(e) => {
                const step = e.shiftKey ? 10 : 80
                const map: Record<string, [number, number]> = {
                  ArrowLeft: [-step, 0],
                  ArrowRight: [step, 0],
                  ArrowUp: [0, -step],
                  ArrowDown: [0, step],
                }
                const d = map[e.key]
                if (!d) return
                e.preventDefault()
                setSelected(s.id)
                nudge(s.id, d[0], d[1])
              }}
              className={[
                'cursor-grab-tile absolute touch-none overflow-hidden',
                'flex flex-col items-center justify-center px-2 text-center',
                isSel ? 'bg-screen-selected' : 'bg-screen',
                isBusy ? 'z-20' : 'z-10',
                isBusy
                  ? ''
                  : 'transition-[left,top,width,height] duration-[220ms] ease-standard',
              ].join(' ')}
              style={{
                left: p.left,
                top: p.top,
                width: w,
                height: h,
                borderRadius: 2,
                boxShadow: rejected
                  ? 'inset 0 0 0 2px var(--color-danger)'
                  : isSel
                    ? 'inset 0 0 0 2px var(--color-accent)'
                    : 'inset 0 0 0 1px var(--color-hairline-strong)',
                animation: `tile-in 320ms var(--ease-standard) ${i * 60}ms both`,
              }}
            >
              {w > 130 && (
                <span className="tnum pointer-events-none absolute left-2 top-1.5 font-mono text-[10px] tracking-wide text-ink-faint">
                  {s.id}
                </span>
              )}
              {w > 130 && (
                <span
                  aria-hidden="true"
                  className="pointer-events-none absolute right-2 top-1.5 flex flex-col gap-[3px]"
                >
                  <i className="block h-[2px] w-[2px] bg-ink-faint" />
                  <i className="block h-[2px] w-[2px] bg-ink-faint" />
                  <i className="block h-[2px] w-[2px] bg-ink-faint" />
                </span>
              )}

              <span className="pointer-events-none flex items-center gap-2">
                <IconMonitor className="h-[18px] w-[18px] text-accent" />
                <i
                  className="block h-2 w-2 rounded-full bg-accent"
                  style={{ boxShadow: '0 0 6px var(--color-accent)' }}
                />
              </span>

              {h > 62 && (
                <span className="pointer-events-none mt-2 line-clamp-2 px-1 text-[13px] font-semibold leading-tight text-ink sm:text-[15px]">
                  {w > 168 ? s.name : s.id}
                </span>
              )}
              {h > 96 && (
                <span className="tnum pointer-events-none mt-1 font-mono text-[11px] text-ink-soft sm:text-[12px]">
                  {s.w} × {s.h}
                </span>
              )}
              {h > 132 && w > 210 && (
                <span className="pointer-events-none mt-2 flex flex-wrap items-center justify-center gap-1.5">
                  <span className="chip">landscape</span>
                  <span className="chip">0°</span>
                  {s.scale !== 1 ? (
                    <span className="chip">{s.scale}×</span>
                  ) : (
                    <span className="chip">{s.refresh} Hz</span>
                  )}
                </span>
              )}

              {/* Der Griff unten rechts skaliert den Output — uniform, über
                  die Diagonale. */}
              {w > 130 && h > 62 && (
                <span
                  role="button"
                  tabIndex={-1}
                  aria-label={`Resize ${s.id}`}
                  onPointerDown={(e) => startResize(e, s.id)}
                  className="absolute bottom-[3px] right-[3px] flex h-5 w-5 cursor-nwse-resize touch-none items-center justify-center bg-accent"
                  style={{ borderRadius: '2px 0 2px 0' }}
                >
                  <svg
                    viewBox="0 0 24 24"
                    className="pointer-events-none h-3 w-3 text-black/80"
                    fill="none"
                    stroke="currentColor"
                    strokeWidth="2.4"
                  >
                    <path d="M20 10V4h-6M4 14v6h6" strokeLinecap="square" />
                  </svg>
                </span>
              )}

              {identify && (
                <span
                  className="pointer-events-none absolute inset-0 flex items-center justify-center bg-black/55 text-accent"
                  style={{
                    fontSize: Math.max(28, Math.min(h * 0.5, 96)),
                    fontWeight: 700,
                    animation: 'pulse-dot 900ms var(--ease-emphasised) infinite',
                  }}
                >
                  {i + 1}
                </span>
              )}
            </div>
          )
        })}

        <div
          className={[
            'pointer-events-none absolute inset-x-0 bottom-3 flex justify-center transition-opacity duration-[200ms]',
            touched ? 'opacity-0' : 'opacity-100',
          ].join(' ')}
        >
          <span className="rounded-chip border border-hairline bg-raised/90 px-2.5 py-1 text-[11px] text-ink-soft backdrop-blur-sm">
            Drag a screen, or its corner to scale
          </span>
        </div>
      </div>

      {/* ── Assurance-Line: 36px, immer sichtbar, nie leer, genau eine
             Aussage. ─────────────────────────────────────────────────────── */}
      <div className="flex h-9 items-center gap-2.5 border border-hairline border-t-0 bg-surface px-3.5">
        {activity.kind === 'rejected' ? (
          <>
            <IconDot className="h-3.5 w-3.5 shrink-0 text-danger" />
            <span className="truncate text-[12px] text-danger sm:text-[13px]">
              {activity.id} would overlap another screen. Put back.
            </span>
          </>
        ) : activity.kind === 'move' ? (
          <>
            <IconDot className="h-3.5 w-3.5 shrink-0 text-attention" />
            <span className="tnum truncate font-mono text-[12px] text-ink-soft">
              {activity.id} → {Math.round(activity.x)}, {Math.round(activity.y)}
            </span>
            <span className="ml-auto hidden shrink-0 text-[11px] text-ink-faint sm:inline">
              applying live
            </span>
          </>
        ) : activity.kind === 'scale' ? (
          <>
            <IconDot className="h-3.5 w-3.5 shrink-0 text-attention" />
            <span className="tnum truncate font-mono text-[12px] text-ink-soft">
              {activity.id} → scale {activity.value.toFixed(2)}
            </span>
            <span className="ml-auto hidden shrink-0 text-[11px] text-ink-faint sm:inline">
              applying live
            </span>
          </>
        ) : activity.kind === 'placed' ? (
          <>
            <IconCheck className="h-4 w-4 shrink-0 text-accent" />
            <span className="tnum truncate font-mono text-[12px] text-ink-soft">
              {activity.id} sits at {Math.round(activity.x)},{' '}
              {Math.round(activity.y)}
            </span>
          </>
        ) : (
          <>
            <IconCheck className="h-4 w-4 shrink-0 text-accent" />
            <span className="truncate text-[12px] text-ink-soft sm:text-[13px]">
              Saved. These {screens.length} screens come back exactly like this.
            </span>
            <span className="ml-auto hidden shrink-0 text-[11px] text-ink-faint sm:inline">
              verified now
            </span>
          </>
        )}
      </div>
    </div>
  )
}
