import Link from 'next/link'
import { Mark } from './Mark'
import { IconGithub } from './icons'
import { GITHUB, KANSHI, LICENSE, SWAY_THINGS } from '@/lib/meta'

export function SiteFooter() {
  return (
    <footer className="border-t border-hairline bg-surface">
      <div className="mx-auto max-w-6xl px-5 py-12 sm:px-8">
        <div className="flex flex-col gap-8 sm:flex-row sm:items-start sm:justify-between">
          <div className="max-w-sm">
            <div className="flex items-center gap-2.5">
              <Mark className="h-5 w-5 text-accent" />
              <span className="font-mono text-[14px] font-semibold">
                kanshi_gui
              </span>
            </div>
            <p className="mt-3 text-[13px] leading-[1.6] text-ink-faint">
              A graphical front end for{' '}
              <a
                href={KANSHI}
                rel="noreferrer noopener"
                target="_blank"
                className="text-ink-soft underline decoration-hairline-strong underline-offset-4 transition-colors duration-[120ms] hover:text-accent hover:decoration-accent"
              >
                kanshi
              </a>
              . Built with Flutter, for Wayland.
            </p>
          </div>

          <nav className="flex flex-col gap-2.5 text-[13px] sm:items-end">
            <a
              href={GITHUB}
              rel="noreferrer noopener"
              target="_blank"
              className="inline-flex items-center gap-2 text-ink-soft transition-colors duration-[120ms] hover:text-accent"
            >
              <IconGithub className="h-4 w-4" />
              Source on GitHub
            </a>
            <a
              href={SWAY_THINGS}
              rel="noreferrer noopener"
              target="_blank"
              className="text-ink-soft transition-colors duration-[120ms] hover:text-accent"
            >
              Sway Things
            </a>
            <a
              href="https://apt.nurkert.de"
              rel="noreferrer noopener"
              target="_blank"
              className="text-ink-soft transition-colors duration-[120ms] hover:text-accent"
            >
              APT repository
            </a>
            <a
              href={LICENSE}
              rel="noreferrer noopener"
              target="_blank"
              className="text-ink-soft transition-colors duration-[120ms] hover:text-accent"
            >
              GPL-3.0
            </a>
            <Link
              href="/impressum"
              className="text-ink-soft transition-colors duration-[120ms] hover:text-accent"
            >
              Impressum
            </Link>
            <Link
              href="/datenschutz"
              className="text-ink-soft transition-colors duration-[120ms] hover:text-accent"
            >
              Datenschutz
            </Link>
          </nav>
        </div>

        <div className="mt-10 flex flex-col gap-2 border-t border-hairline pt-6 text-[12px] text-ink-faint sm:flex-row sm:items-center sm:justify-between">
          <span>© {new Date().getFullYear()} nurkert · GNU GPL v3.0</span>
          <a
            href="https://nurkert.de"
            rel="noreferrer noopener"
            target="_blank"
            className="transition-colors duration-[120ms] hover:text-accent"
          >
            nurkert.de
          </a>
        </div>
      </div>
    </footer>
  )
}
