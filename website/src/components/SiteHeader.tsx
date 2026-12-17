import Link from 'next/link'
import { Mark } from './Mark'
import { IconGithub } from './icons'
import { BASE_PATH, GITHUB, VERSION } from '@/lib/meta'

/**
 * Die Sprungmarken zeigen auf die Startseite und nicht bloß auf `#install`:
 * die Leiste steht auch über Impressum und Datenschutz, und dort gibt es
 * diese Abschnitte nicht. Auf der Startseite selbst ändert sich dadurch
 * nichts — eine Adresse, die sich nur im Teil hinter dem `#` unterscheidet,
 * lädt der Browser nicht neu, er rollt hin.
 *
 * Bewusst <a> und nicht <Link>: es ist ein Sprung im Dokument, keine
 * Navigation, und der Basispfad steht deshalb von Hand davor.
 */
const HOME = `${BASE_PATH}/`

/**
 * 56px — dieselbe Höhe wie Sp.titleBar in der App. Durchscheinend, damit das
 * Punktraster darunter weiterläuft: die Seite steht auf einer Fläche, und
 * eine deckende Leiste würde sie in zwei zerschneiden.
 */
export function SiteHeader() {
  return (
    <header className="sticky top-0 z-50 h-14 border-b border-hairline bg-canvas/80 backdrop-blur-md">
      <div className="mx-auto flex h-full max-w-6xl items-center gap-3 px-5 sm:px-8">
        <Link
          href="/"
          className="flex items-center gap-2.5 text-ink transition-opacity duration-[120ms] hover:opacity-80"
        >
          <Mark className="h-5 w-5 text-accent" />
          <span className="font-mono text-[14px] font-semibold tracking-[-0.01em]">
            kanshi_gui
          </span>
        </Link>
        <span className="chip chip-quiet hidden sm:inline-flex">v{VERSION}</span>

        <nav className="ml-auto flex items-center gap-1 sm:gap-2">
          <a
            href={`${HOME}#safety-net`}
            className="hidden rounded-chip px-3 py-2 text-[13px] text-ink-soft transition-colors duration-[120ms] hover:text-ink md:inline-block"
          >
            Safety net
          </a>
          <a
            href={`${HOME}#features`}
            className="hidden rounded-chip px-3 py-2 text-[13px] text-ink-soft transition-colors duration-[120ms] hover:text-ink md:inline-block"
          >
            Features
          </a>
          <a
            href={`${HOME}#compositors`}
            className="hidden rounded-chip px-3 py-2 text-[13px] text-ink-soft transition-colors duration-[120ms] hover:text-ink lg:inline-block"
          >
            Compositors
          </a>
          <a
            href={`${HOME}#faq`}
            className="hidden rounded-chip px-3 py-2 text-[13px] text-ink-soft transition-colors duration-[120ms] hover:text-ink lg:inline-block"
          >
            FAQ
          </a>
          <a
            href={GITHUB}
            rel="noreferrer noopener"
            target="_blank"
            aria-label="kanshi_gui on GitHub"
            className="rounded-chip p-2 text-ink-soft transition-colors duration-[120ms] hover:text-ink"
          >
            <IconGithub className="h-[18px] w-[18px]" />
          </a>
          <a
            href={`${HOME}#install`}
            className="rounded-chip bg-accent px-3 py-2 text-[13px] font-medium text-[#08130d] transition-[filter] duration-[120ms] hover:brightness-110 sm:px-4"
          >
            Install
          </a>
        </nav>
      </div>
    </header>
  )
}
