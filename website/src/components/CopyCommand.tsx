'use client'

import { useEffect, useRef, useState } from 'react'
import { IconCopy } from './icons'

/**
 * Ein Befehl zum Mitnehmen.
 *
 * Der Knopf sagt nach dem Klick „Copied" und fällt nach 1.6s zurück — lang
 * genug, um gelesen zu werden, kurz genug, um nicht als Zustand zu wirken.
 * Wenn die Zwischenablage nicht darf (kein sicherer Kontext, verweigerte
 * Rechte), wird der Text stattdessen markiert: dann liegt der Befehl
 * wenigstens unter Strg+C.
 */
export function CopyCommand({
  command,
  label,
  className = '',
}: {
  command: string
  label?: string
  className?: string
}) {
  const [copied, setCopied] = useState(false)
  const codeRef = useRef<HTMLElement>(null)
  const timer = useRef<number | undefined>(undefined)

  useEffect(() => () => window.clearTimeout(timer.current), [])

  const copy = async () => {
    try {
      await navigator.clipboard.writeText(command)
      setCopied(true)
    } catch {
      const el = codeRef.current
      if (el) {
        const range = document.createRange()
        range.selectNodeContents(el)
        const sel = window.getSelection()
        sel?.removeAllRanges()
        sel?.addRange(range)
      }
      setCopied(true)
    }
    window.clearTimeout(timer.current)
    timer.current = window.setTimeout(() => setCopied(false), 1600)
  }

  return (
    <div className={className}>
      {label && (
        <div className="mb-2 text-[12px] text-ink-faint">{label}</div>
      )}
      <div className="group flex items-stretch border border-hairline bg-surface transition-colors duration-[120ms] focus-within:border-accent-line hover:border-hairline-strong">
        {/* Der Befehl bricht um, statt abgeschnitten zu werden. Ein zur
            Hälfte sichtbares `curl … | sudo sh` ist genau die Zeile, bei der
            niemand raten sollte, wie sie weitergeht. */}
        <div className="flex min-w-0 flex-1 items-baseline gap-2.5 px-3 py-3 sm:px-4">
          <span aria-hidden="true" className="shrink-0 select-none font-mono text-[13px] text-accent">
            $
          </span>
          <code
            ref={codeRef}
            className="min-w-0 whitespace-pre-wrap break-words font-mono text-[12px] leading-[1.55] text-ink sm:text-[13px]"
          >
            {command}
          </code>
        </div>
        <button
          type="button"
          onClick={copy}
          aria-label={copied ? 'Copied' : `Copy: ${command}`}
          className="flex shrink-0 items-center gap-1.5 border-l border-hairline px-3 text-[12px] font-medium text-ink-soft transition-colors duration-[120ms] hover:bg-accent-soft hover:text-accent sm:px-4"
        >
          <IconCopy className="h-3.5 w-3.5" />
          <span className="hidden w-[46px] text-left sm:inline">
            {copied ? 'Copied' : 'Copy'}
          </span>
        </button>
      </div>
    </div>
  )
}
