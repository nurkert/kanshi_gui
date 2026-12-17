'use client'

import { useState } from 'react'
import { CopyCommand } from './CopyCommand'
import { IconArrow } from './icons'
import type { InstallRoute } from '@/lib/content'

/**
 * Die Reiter mit den Installationswegen.
 *
 * Die Wege selbst kommen als Prop von der Seite (aus src/lib/content.ts) und
 * werden hier nicht importiert: sonst zöge diese Client-Komponente die ganze
 * Inhaltsdatei samt ihrer Icons in das Bündel, das der Browser lädt.
 */
export function InstallTabs({ routes }: { routes: InstallRoute[] }) {
  const [active, setActive] = useState(routes[0].key)
  const route = routes.find((r) => r.key === active) ?? routes[0]

  return (
    <div>
      <div
        role="tablist"
        aria-label="Installation routes"
        className="flex flex-wrap gap-1 border-b border-hairline"
      >
        {routes.map((r) => {
          const on = r.key === active
          return (
            <button
              key={r.key}
              role="tab"
              aria-selected={on}
              type="button"
              onClick={() => setActive(r.key)}
              className={[
                'relative px-3 py-2.5 text-[13px] font-medium transition-colors duration-[120ms] sm:px-4',
                on ? 'text-ink' : 'text-ink-faint hover:text-ink-soft',
              ].join(' ')}
            >
              {r.label}
              {/* Die aktive Kante liegt exakt auf der Haarlinie, statt daneben
                  zu schweben — sonst hat der Reiter zwei Unterkanten. */}
              <span
                aria-hidden="true"
                className={[
                  'absolute inset-x-0 -bottom-px h-[2px] transition-opacity duration-[120ms]',
                  on ? 'bg-accent opacity-100' : 'opacity-0',
                ].join(' ')}
              />
            </button>
          )
        })}
      </div>

      <div className="pt-5">
        <p className="max-w-2xl text-[14px] leading-[1.55] text-ink-soft">
          {route.note}
        </p>
        <div className="mt-4 space-y-3">
          {route.steps.map((s) => (
            <CopyCommand key={s.command} command={s.command} label={s.caption} />
          ))}
        </div>
        {route.after && (
          <p className="mt-4 max-w-2xl text-[13px] leading-[1.6] text-ink-faint">
            {route.after}
          </p>
        )}
        {route.links && (
          <p className="mt-4 flex flex-wrap gap-x-5 gap-y-1 text-[13px]">
            {route.links.map((l) => (
              <a
                key={l.href}
                href={l.href}
                rel="noreferrer noopener"
                target="_blank"
                className="inline-flex items-center gap-1.5 text-ink-soft underline decoration-hairline-strong underline-offset-4 transition-colors duration-[120ms] hover:text-accent hover:decoration-accent"
              >
                {l.label}
                <IconArrow className="h-3.5 w-3.5" />
              </a>
            ))}
          </p>
        )}
      </div>
    </div>
  )
}
