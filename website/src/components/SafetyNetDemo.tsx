'use client'

import { useEffect, useRef, useState } from 'react'
import { IconCheck, IconDot, IconMonitor } from './icons'

/* ───────────────────────────────────────────────────────────────────────────
   Das Sicherheitsnetz, zum Anfassen.

   Eine Modusänderung kann einen Bildschirm schwarz lassen — und wer nichts
   mehr sieht, kann auch nichts mehr zurücknehmen. Deshalb gilt in der App:
   eine unumkehrbare Änderung bleibt nur, wenn jemand aktiv Ja sagt. Ein
   Klick daneben, ein Fokuswechsel oder ein Timeout zählen ausdrücklich
   nicht als Ja. Der Timeout stellt immer zurück.

   Genau diese Regel steht hier — inklusive der Konsequenz, dass Nichtstun
   der sichere Weg ist.
   ─────────────────────────────────────────────────────────────────────────── */

const WINDOW_MS = 12_000

type Phase = 'idle' | 'armed' | 'kept' | 'reverted'

export function SafetyNetDemo() {
  const [phase, setPhase] = useState<Phase>('idle')
  const [remaining, setRemaining] = useState(WINDOW_MS)
  const cardRef = useRef<HTMLDivElement>(null)
  const deadline = useRef(0)

  useEffect(() => {
    if (phase !== 'armed') return
    deadline.current = performance.now() + WINDOW_MS
    // 200ms, wie der Ticker der DecisionCard: oft genug, um als Uhr gelesen
    // zu werden, selten genug, um nichts zu kosten.
    const t = window.setInterval(() => {
      const left = deadline.current - performance.now()
      if (left <= 0) {
        window.clearInterval(t)
        setRemaining(0)
        setPhase('reverted')
      } else {
        setRemaining(left)
      }
    }, 200)
    return () => window.clearInterval(t)
  }, [phase])

  useEffect(() => {
    if (phase === 'armed') cardRef.current?.focus()
  }, [phase])

  const arm = () => {
    setRemaining(WINDOW_MS)
    setPhase('armed')
  }

  const seconds = Math.max(0, Math.ceil(remaining / 1000))
  const progress = Math.max(0, Math.min(1, remaining / WINDOW_MS))
  const changed = phase === 'kept'

  return (
    <div
      className="w-full"
      onKeyDown={(e) => {
        if (phase !== 'armed') return
        if (e.key === 'Enter') {
          e.preventDefault()
          setPhase('kept')
        }
        if (e.key === 'Escape') {
          e.preventDefault()
          setPhase('reverted')
        }
      }}
    >
      <div className="flex h-14 items-center gap-3 border border-hairline border-b-0 bg-surface px-4">
        <IconMonitor className="h-[18px] w-[18px] shrink-0 text-accent" />
        <span className="text-[13px] font-medium">Setup 1</span>
        <button
          type="button"
          onClick={arm}
          disabled={phase === 'armed'}
          className="ml-auto rounded-chip border border-hairline-strong px-3 py-1.5 text-[12px] font-medium text-ink-soft transition-colors duration-[120ms] hover:border-accent-line hover:bg-accent-soft hover:text-ink disabled:pointer-events-none disabled:opacity-40"
        >
          {phase === 'idle' ? 'Change DP-2 to 3840 × 2160' : 'Try it again'}
        </button>
      </div>

      <div className="dotgrid relative flex h-[260px] items-end justify-center overflow-hidden border border-hairline bg-canvas px-4 pb-10 sm:h-[300px] sm:pb-14">
        {/* Zwei Bildschirme auf einer gemeinsamen Unterkante — so stehen sie
            auch auf dem Schreibtisch. Der rechte ist der, dessen Modus gleich
            wechselt: mehr Pixel heißt größeres Rechteck, das ist die einzige
            Stelle, an der die Größe eines Tiles etwas bedeutet. */}
        <div
          className="relative flex h-[86px] w-[152px] shrink-0 flex-col items-center justify-center bg-screen sm:h-[132px] sm:w-[234px]"
          style={{ borderRadius: 2, boxShadow: 'inset 0 0 0 1px var(--color-hairline-strong)' }}
        >
          <span className="absolute left-2 top-1.5 font-mono text-[10px] text-ink-faint">
            DP-1
          </span>
          <IconMonitor className="h-[18px] w-[18px] text-accent" />
          <span className="mt-1.5 font-mono text-[11px] text-ink-soft tnum sm:text-[12px]">
            2560 × 1440
          </span>
          <span className="chip mt-2 hidden sm:inline-flex">60 Hz</span>
        </div>

        {/* Die Größen stehen in Klassen statt im style-Attribut, damit der
            Breakpoint sie mitnimmt: zwei feste Pixelbreiten nebeneinander
            passen auf einem Telefon sonst nicht ins Fenster und schieben die
            ganze Seite seitlich auf. */}
        <div
          className={[
            'relative flex shrink-0 flex-col items-center justify-center bg-screen',
            'transition-all duration-[300ms] ease-standard',
            changed
              ? 'h-[99px] w-[176px] sm:h-[153px] sm:w-[272px]'
              : 'h-[86px] w-[152px] sm:h-[132px] sm:w-[234px]',
          ].join(' ')}
          style={{
            borderRadius: 2,
            boxShadow: `inset 0 0 0 2px ${changed ? 'var(--color-accent)' : 'var(--color-hairline-strong)'}`,
          }}
        >
          <span className="absolute left-2 top-1.5 font-mono text-[10px] text-ink-faint">
            DP-2
          </span>
          <IconMonitor className="h-[18px] w-[18px] text-accent" />
          <span className="mt-1.5 font-mono text-[11px] text-ink-soft tnum sm:text-[12px]">
            {changed ? '3840 × 2160' : '2560 × 1440'}
          </span>
          <span className="chip mt-2 hidden sm:inline-flex">60 Hz</span>
        </div>

        {/* Die Karte über abgedunkeltem, aber sichtbarem Canvas: man soll
            weiterhin sehen, was sich geändert hat. Bewusst kein onClick auf
            dem Scrim — Wegklicken darf die Frage nicht beantworten. */}
        {phase === 'armed' && (
          <div
            className="absolute inset-0 flex items-center justify-center bg-black/40 px-4"
            style={{ animation: 'tile-in 200ms var(--ease-standard) both' }}
          >
            <div
              ref={cardRef}
              tabIndex={-1}
              role="alertdialog"
              aria-label="Can you read this?"
              className="w-full max-w-[420px] border border-hairline bg-raised px-6 pb-[18px] pt-[22px] outline-none"
              style={{ borderRadius: 3, boxShadow: '0 18px 48px rgba(0,0,0,.55)' }}
            >
              <h3 className="text-[20px] font-semibold leading-tight tracking-[-0.01em] text-ink">
                Can you read this?
              </h3>
              <p className="mt-2 text-[15px] leading-[1.35] text-ink-soft">
                DP-2 is now 3840 × 2160. If you can read this, it worked.
                Otherwise it puts itself back in{' '}
                <span className="tnum text-ink">{seconds}</span> seconds.
              </p>
              <div className="mt-4 h-1 w-full overflow-hidden bg-hairline-strong" style={{ borderRadius: 2 }}>
                <div
                  className="h-full bg-attention"
                  style={{ width: `${progress * 100}%`, transition: 'width 200ms linear' }}
                />
              </div>
              <div className="mt-3.5 flex items-center gap-2">
                <span className="flex-1 text-[12px] text-ink-faint">
                  Enter keeps · Esc puts it back
                </span>
                <button
                  type="button"
                  onClick={() => setPhase('reverted')}
                  className="rounded-chip px-3 py-2 text-[13px] font-medium text-ink-soft transition-colors duration-[120ms] hover:bg-accent-soft hover:text-ink"
                >
                  Put it back
                </button>
                <button
                  type="button"
                  onClick={() => setPhase('kept')}
                  className="rounded-chip bg-accent px-4 py-2 text-[13px] font-medium text-[#08130d] transition-[filter] duration-[120ms] hover:brightness-110"
                >
                  Keep it
                </button>
              </div>
            </div>
          </div>
        )}
      </div>

      {/* Dieselbe Assurance-Line wie im Canvas oben — eine Aussage, immer da. */}
      <div className="flex h-9 items-center gap-2.5 border border-hairline border-t-0 bg-surface px-3.5">
        {phase === 'armed' ? (
          <>
            <IconDot className="h-3.5 w-3.5 shrink-0 animate-pulse text-danger" />
            <span className="truncate text-[12px] text-danger sm:text-[13px]">
              Waiting for you. Reverting in {seconds} s.
            </span>
          </>
        ) : phase === 'kept' ? (
          <>
            <IconCheck className="h-4 w-4 shrink-0 text-accent" />
            <span className="truncate text-[12px] text-ink-soft sm:text-[13px]">
              Kept. DP-2 runs at 3840 × 2160 and the config was written.
            </span>
          </>
        ) : phase === 'reverted' ? (
          <>
            <IconCheck className="h-4 w-4 shrink-0 text-accent" />
            <span className="truncate text-[12px] text-ink-soft sm:text-[13px]">
              Put back. Nothing you did not confirm survived.
            </span>
          </>
        ) : (
          <>
            <IconCheck className="h-4 w-4 shrink-0 text-accent" />
            <span className="truncate text-[12px] text-ink-soft sm:text-[13px]">
              Saved. These 2 screens come back exactly like this.
            </span>
          </>
        )}
      </div>
    </div>
  )
}
