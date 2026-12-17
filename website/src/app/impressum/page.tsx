import type { Metadata } from 'next'
import Link from 'next/link'
import { SiteHeader } from '@/components/SiteHeader'
import { SiteFooter } from '@/components/SiteFooter'
import { IconArrow } from '@/components/icons'
import { GITHUB, SITE } from '@/lib/meta'
import { loadImprint } from '@/lib/imprint'

export const metadata: Metadata = {
  title: 'Impressum',
  description: 'Anbieterkennzeichnung für die Projektseite von kanshi_gui.',
  robots: { index: false, follow: true },
  alternates: { canonical: `${SITE}/impressum/` },
}

// Die Angaben selbst stehen nicht hier: sie werden beim Bauen von der Seite
// des Inhabers geholt (siehe lib/imprint.ts). Diese Datei trägt nur, was zu
// dieser Seite gehört und niemanden beim Namen nennt.
export default async function Impressum() {
  const imprint = await loadImprint()
  return (
    <>
      <SiteHeader />
      <main className="dotgrid min-h-[70vh]">
        <div className="mx-auto max-w-3xl px-5 py-16 sm:px-8 sm:py-24">
          <span className="eyebrow">Rechtliches</span>
          <h1 className="mt-4 text-[2.2rem] font-semibold leading-[1.05] tracking-[-0.03em] text-ink sm:text-[2.8rem]">
            Impressum
          </h1>

          <div className="mt-12 space-y-px bg-hairline">
            {imprint ? (
              <section
                className="bg-canvas px-5 py-7 text-[15px] leading-[1.7] text-ink sm:px-7 [&_h2]:mt-8 [&_h2]:text-[12px] [&_h2]:font-medium [&_h2]:uppercase [&_h2]:tracking-[0.12em] [&_h2]:text-ink-faint [&_h2:first-child]:mt-0 [&_h3]:mt-6 [&_h3]:font-medium [&_li]:mt-1 [&_p]:mt-4 [&_ul]:mt-4 [&_ul]:list-disc [&_ul]:pl-5"
                dangerouslySetInnerHTML={{ __html: imprint.html }}
              />
            ) : (
              <section className="bg-canvas px-5 py-7 sm:px-7">
                <h2 className="text-[12px] font-medium uppercase tracking-[0.12em] text-ink-faint">
                  Kein Impressum hinterlegt
                </h2>
                <p className="mt-4 text-[15px] leading-[1.7] text-ink-soft">
                  Diese Seite wurde aus einer Kopie (Fork) des Projekts
                  kanshi_gui gebaut. Wer sie öffentlich betreibt, braucht in
                  der Regel ein eigenes Impressum und setzt dafür die
                  Repository-Variable <span className="font-mono text-[14px] text-ink">IMPRINT_URL</span>.
                </p>
                <p className="mt-4 text-[15px] leading-[1.7] text-ink-soft">
                  <a
                    href={GITHUB}
                    rel="noreferrer noopener"
                    target="_blank"
                    className="text-ink underline decoration-hairline-strong underline-offset-4 transition-colors duration-[120ms] hover:text-accent hover:decoration-accent"
                  >
                    GitHub
                  </a>
                </p>
              </section>
            )}

            <section className="bg-canvas px-5 py-7 sm:px-7">
              <h2 className="text-[12px] font-medium uppercase tracking-[0.12em] text-ink-faint">
                Datenschutz
              </h2>
              <p className="mt-4 text-[15px] leading-[1.7] text-ink-soft">
                Diese Seite besteht aus statischen Dateien. Sie setzt keine
                Cookies, bindet keine Inhalte von fremden Servern ein und
                benutzt keine Analyse- oder Tracking-Dienste. Ausgeliefert
                wird sie von GitHub Pages; dabei verarbeitet GitHub die
                IP-Adresse und kann Zugriffe protokollieren.
              </p>
              <p className="mt-4 text-[15px] leading-[1.7] text-ink-soft">
                Was im Einzelnen anfällt und was ausdrücklich nicht, steht in
                der{' '}
                <Link
                  href="/datenschutz"
                  className="text-ink underline decoration-hairline-strong underline-offset-4 transition-colors duration-[120ms] hover:text-accent hover:decoration-accent"
                >
                  Datenschutzerklärung
                </Link>
                .
              </p>
            </section>

            <section className="bg-canvas px-5 py-7 sm:px-7">
              <h2 className="text-[12px] font-medium uppercase tracking-[0.12em] text-ink-faint">
                Software
              </h2>
              <p className="mt-4 text-[15px] leading-[1.7] text-ink-soft">
                kanshi_gui steht unter der GNU General Public License v3.0. Der
                Quelltext liegt auf{' '}
                <a
                  href="https://github.com/nurkert/kanshi_gui"
                  rel="noreferrer noopener"
                  target="_blank"
                  className="text-ink underline decoration-hairline-strong underline-offset-4 transition-colors duration-[120ms] hover:text-accent hover:decoration-accent"
                >
                  GitHub
                </a>
                .
              </p>
            </section>
          </div>

          <Link
            href="/"
            className="mt-12 inline-flex items-center gap-2 text-[14px] text-ink-soft transition-colors duration-[120ms] hover:text-accent"
          >
            <IconArrow className="h-4 w-4 rotate-180" />
            Zurück zur Startseite
          </Link>
        </div>
      </main>
      <SiteFooter />
    </>
  )
}
