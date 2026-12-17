import { FAQ } from '@/lib/seo'

/**
 * Die Fragen als <details>, nicht als React-Zustand.
 *
 * Ein aufklappbares Element, das der Browser selbst kann, ist ohne
 * JavaScript bedienbar, in der Seitensuche (Strg+F) auffindbar und für
 * Screenreader von Haus aus richtig ausgezeichnet. Der Inhalt steht im
 * HTML, auch wenn er zugeklappt ist — Suchmaschinen lesen ihn also
 * vollständig, und die FAQPage-Auszeichnung behauptet nichts, was hier
 * nicht sichtbar zu öffnen wäre.
 */
export function Faq() {
  return (
    <section id="faq" className="scroll-mt-14 border-t border-hairline">
      <div className="mx-auto max-w-6xl px-5 py-20 sm:px-8 sm:py-28">
        <div className="grid gap-10 lg:grid-cols-[minmax(0,0.72fr)_minmax(0,1.28fr)] lg:gap-16">
          <div className="min-w-0">
            <span className="eyebrow">Questions</span>
            <h2 className="mt-4 text-[1.9rem] font-semibold leading-[1.1] tracking-[-0.025em] text-ink sm:text-[2.5rem]">
              What people ask before installing
            </h2>
            <p className="mt-5 text-[15px] leading-[1.65] text-ink-soft sm:text-[16px]">
              Mostly about compositors, and mostly about whether it is going to
              touch a config file they spent an evening on. The short answers
              are: probably yes, and no.
            </p>
          </div>

          <div className="min-w-0 border-t border-hairline">
            {FAQ.map(({ q, a, links }) => (
              <details key={q} className="group border-b border-hairline">
                <summary className="flex cursor-pointer list-none items-start gap-4 py-5 text-[15px] font-medium leading-snug text-ink transition-colors duration-[120ms] hover:text-accent sm:text-[16px] [&::-webkit-details-marker]:hidden">
                  <span className="flex-1">{q}</span>
                  {/* Ein Plus, das sich beim Öffnen zum Minus dreht: eine
                      Linie rotiert, die andere bleibt. */}
                  <span
                    aria-hidden="true"
                    className="relative mt-[7px] h-[10px] w-[10px] shrink-0 text-accent"
                  >
                    <i className="absolute left-0 top-[4px] block h-[2px] w-[10px] bg-current" />
                    <i className="absolute left-[4px] top-0 block h-[10px] w-[2px] bg-current transition-transform duration-[180ms] ease-standard group-open:rotate-90" />
                  </span>
                </summary>
                <div className="pb-5 pr-8 text-[14px] leading-[1.65] text-ink-soft sm:text-[15px]">
                  <p>{a}</p>
                  {links && (
                    <p className="mt-3 flex flex-wrap gap-x-5 gap-y-1 text-[13.5px]">
                      {links.map((l) => (
                        <a
                          key={l.href}
                          href={l.href}
                          rel="noreferrer noopener"
                          target="_blank"
                          className="text-ink underline decoration-hairline-strong underline-offset-4 transition-colors duration-[120ms] hover:text-accent hover:decoration-accent"
                        >
                          {l.label}
                        </a>
                      ))}
                    </p>
                  )}
                </div>
              </details>
            ))}
          </div>
        </div>
      </div>
    </section>
  )
}
