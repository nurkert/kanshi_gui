import { SiteHeader } from '@/components/SiteHeader'
import { SiteFooter } from '@/components/SiteFooter'
import { LayoutCanvas } from '@/components/LayoutCanvas'
import { SafetyNetDemo } from '@/components/SafetyNetDemo'
import { CopyCommand } from '@/components/CopyCommand'
import { InstallTabs } from '@/components/InstallTabs'
import { Faq } from '@/components/Faq'
import { structuredData } from '@/lib/seo'
import { IconArrow, IconGithub, IconTerminal } from '@/components/icons'
import {
  CLAIMS,
  FEATURES,
  INSTALL_ROUTES,
  MATRIX,
  STATUS,
} from '@/lib/content'
import { GITHUB, INSTALL, KANSHI, VERSION } from '@/lib/meta'

// Was die Seite über die App sagt, steht in src/lib/content.ts. Diese Datei
// legt nur fest, wo es steht und wie es aussieht.

const UNDERLINE =
  'underline decoration-hairline-strong underline-offset-4 transition-colors duration-[120ms] hover:text-accent hover:decoration-accent'

export default function Home() {
  return (
    <>
      {/* SoftwareApplication, FAQPage und WebSite in einem Graphen. Steht auf
          der Startseite und nicht im Layout, weil die FAQ zu dieser Seite
          gehört und nicht zum Impressum. */}
      <script
        type="application/ld+json"
        // eslint-disable-next-line react/no-danger
        dangerouslySetInnerHTML={{ __html: JSON.stringify(structuredData()) }}
      />
      <SiteHeader />
      <main>
        {/* ── Stand des Projekts ────────────────────────────────────────── */}
        {/* Ein Streifen in der Farbe der Flächen, kein Warnbalken: er sagt,
            wohin neue Funktionen gehen, und nicht, dass etwas kaputt wäre.
            Er steht vor dem Hero, weil die Antwort auf „ist das noch das
            richtige Programm für mich?" vor dem Installationsbefehl kommen
            muss und nicht danach. */}
        <aside
          aria-label="Project status"
          className="border-b border-hairline bg-surface"
        >
          <div className="mx-auto flex max-w-6xl flex-col gap-2.5 px-5 py-4 sm:px-8 md:flex-row md:items-baseline md:gap-5">
            <span className="chip chip-quiet shrink-0 self-start md:self-auto">
              {STATUS.label}
            </span>
            <div className="min-w-0 text-[13px] leading-[1.65] text-ink-soft">
              <p>{STATUS.text.join(' ')}</p>
              <p className="mt-1.5 flex flex-wrap gap-x-5 gap-y-1">
                {STATUS.links.map((l) => (
                  <a
                    key={l.href}
                    href={l.href}
                    rel="noreferrer noopener"
                    target="_blank"
                    className={`text-ink ${UNDERLINE}`}
                  >
                    {l.label}
                  </a>
                ))}
              </p>
            </div>
          </div>
        </aside>

        {/* ── Hero ──────────────────────────────────────────────────────── */}
        <section className="dotgrid relative overflow-hidden">
          {/* Der eine erlaubte Verlauf der Seite: das Glühen des Statuspunkts
              auf dem Tile, nur groß. Alles andere setzt sich durch Farbe ab,
              nicht durch Licht. */}
          <div
            aria-hidden="true"
            className="pointer-events-none absolute -top-40 left-1/2 h-[520px] w-[820px] -translate-x-1/2 opacity-60"
            style={{
              background:
                'radial-gradient(closest-side, rgba(63,191,127,0.14), transparent 72%)',
            }}
          />

          <div className="relative mx-auto max-w-6xl px-5 pb-16 pt-16 sm:px-8 sm:pb-20 sm:pt-24">
            <div className="max-w-3xl">
              <div className="flex flex-wrap items-center gap-2">
                <span className="chip">Wayland</span>
                <span className="chip chip-quiet">sway</span>
                <span className="chip chip-quiet">wlroots</span>
                <span className="chip chip-quiet">v{VERSION}</span>
              </div>

              {/* Zwei Block-Spans statt eines <br>: optisch identisch, aber
                  wer den Text ohne Markup ausliest — Suchmaschinen, Vorschau-
                  Scraper, Screenreader — bekommt zwei Sätze und nicht
                  „monitor.It". */}
              <h1 className="mt-6 text-[2.4rem] font-semibold leading-[1.02] tracking-[-0.03em] text-ink sm:text-[3.4rem] lg:text-[4.1rem]">
                <span className="block">Drag a monitor.</span>
                <span className="block text-accent">It is already applied.</span>
              </h1>

              <p className="mt-6 max-w-2xl text-[16px] leading-[1.6] text-ink-soft sm:text-[18px]">
                kanshi_gui arranges multi-display setups under Wayland by hand
                instead of by config file. Move a screen and the running
                compositor moves with you — no save, no restart, no reload.
                Save the arrangement once and it comes back exactly like this,
                every time you dock.
              </p>

              <div className="mt-8 flex flex-col gap-3 sm:flex-row sm:items-stretch">
                <CopyCommand command={INSTALL} className="min-w-0 flex-1" />
                <a
                  href={GITHUB}
                  rel="noreferrer noopener"
                  target="_blank"
                  className="inline-flex shrink-0 items-center justify-center gap-2 border border-hairline-strong px-5 text-[13.5px] font-medium text-ink-soft transition-colors duration-[120ms] hover:border-accent-line hover:bg-accent-soft hover:text-ink max-sm:py-3.5"
                  style={{ borderRadius: 2 }}
                >
                  <IconGithub className="h-4 w-4" />
                  Source
                </a>
              </div>
              {/* Ein Befehl für jede Distribution. Was er tut und die Wege
                  von Hand stehen weiter unten. */}
              <p className="mt-3 text-[12.5px] text-ink-faint">
                Works on any distribution, shows every step and asks first.{' '}
                <a href="#install" className={`text-ink-soft ${UNDERLINE}`}>
                  What it does, and the packages by hand
                </a>{' '}
                are further down.
              </p>
            </div>

            {/* Die Anordnung selbst — anfassbar, weil das Versprechen der App
                sich nicht behaupten lässt. */}
            <div className="mt-14 sm:mt-16">
              <LayoutCanvas />
              <p className="mt-3 text-[12px] text-ink-faint">
                A working piece of the app, running in your browser. In the real
                thing, every one of these moves reaches the compositor.
              </p>
            </div>
          </div>
        </section>

        {/* ── Die drei Zusagen ──────────────────────────────────────────── */}
        <section className="border-t border-hairline bg-surface">
          <div className="mx-auto grid max-w-6xl gap-px bg-hairline sm:grid-cols-3">
            {CLAIMS.map(({ icon: Icon, title, body }) => (
              <div key={title} className="bg-surface px-5 py-10 sm:px-8 sm:py-14">
                <Icon className="h-5 w-5 text-accent" />
                <h2 className="mt-5 text-[17px] font-semibold leading-[1.3] tracking-[-0.01em] text-ink">
                  {title}
                </h2>
                <p className="mt-3 text-[14px] leading-[1.6] text-ink-soft">
                  {body}
                </p>
              </div>
            ))}
          </div>
        </section>

        {/* ── Sicherheitsnetz ───────────────────────────────────────────── */}
        <section id="safety-net" className="border-t border-hairline scroll-mt-14">
          <div className="mx-auto max-w-6xl px-5 py-20 sm:px-8 sm:py-28">
            <div className="grid min-w-0 gap-12 lg:grid-cols-[minmax(0,0.85fr)_minmax(0,1.15fr)] lg:items-center lg:gap-16">
              <div className="min-w-0">
                <span className="eyebrow">The safety net</span>
                <h2 className="mt-4 text-[1.9rem] font-semibold leading-[1.1] tracking-[-0.025em] text-ink sm:text-[2.5rem]">
                  The question you can only answer if it worked
                </h2>
                <p className="mt-5 text-[15px] leading-[1.65] text-ink-soft sm:text-[16px]">
                  Changing a mode or switching an output off can leave a screen
                  black — and someone who sees nothing cannot take it back. So
                  the app asks, on the screen, and waits.
                </p>
                <p className="mt-4 text-[15px] leading-[1.65] text-ink-soft sm:text-[16px]">
                  Only a positive answer keeps the change. Not a click on the
                  dimmed canvas, not a focus change, and above all not the clock
                  running out. Doing nothing is the safe move — which is the
                  whole point, because doing nothing is exactly what happens
                  when you cannot see the question.
                </p>
                <p className="mt-6 text-[13px] text-ink-faint">
                  Try it: keep it, put it back, or just let the countdown finish.
                </p>
              </div>
              <SafetyNetDemo />
            </div>
          </div>
        </section>

        {/* ── Features ──────────────────────────────────────────────────── */}
        <section id="features" className="border-t border-hairline bg-surface scroll-mt-14">
          <div className="mx-auto max-w-6xl px-5 pt-20 sm:px-8 sm:pt-28">
            <span className="eyebrow">Everything else</span>
            <h2 className="mt-4 max-w-2xl text-[1.9rem] font-semibold leading-[1.1] tracking-[-0.025em] text-ink sm:text-[2.5rem]">
              Small app, decided details
            </h2>
            <p className="mt-5 max-w-2xl text-[15px] leading-[1.65] text-ink-soft sm:text-[16px]">
              Arranging screens needs no settings at all. What reaches further
              into your system — workspace placement, the laptop lid — is off
              until you switch it on, and shows what it is about to change
              before it changes it.
            </p>
          </div>
          <div className="mx-auto mt-14 max-w-6xl border-t border-hairline sm:mt-16">
            <div className="grid gap-px bg-hairline sm:grid-cols-2 lg:grid-cols-4">
              {FEATURES.map(({ icon: Icon, title, body, tags }) => (
                <div key={title} className="bg-surface px-5 py-8 sm:px-8">
                  <Icon className="h-[18px] w-[18px] text-accent" />
                  <h3 className="mt-4 text-[15px] font-semibold leading-snug tracking-[-0.01em] text-ink">
                    {title}
                  </h3>
                  <p className="mt-2.5 text-[13.5px] leading-[1.6] text-ink-soft">
                    {body}
                  </p>
                  {/* Für wen die Karte gilt — „sway" und „opt-in" stehen als
                      Chip da und nicht im Fließtext, damit man sie beim
                      Überfliegen findet. */}
                  {tags && (
                    <div className="mt-4 flex flex-wrap gap-1.5">
                      {tags.map((t) => (
                        <span key={t} className="chip chip-quiet">
                          {t}
                        </span>
                      ))}
                    </div>
                  )}
                </div>
              ))}
            </div>
          </div>
        </section>

        {/* ── Compositor-Matrix ─────────────────────────────────────────── */}
        <section id="compositors" className="border-t border-hairline scroll-mt-14">
          <div className="mx-auto max-w-6xl px-5 py-20 sm:px-8 sm:py-28">
            <span className="eyebrow">Compositors</span>
            <h2 className="mt-4 max-w-2xl text-[1.9rem] font-semibold leading-[1.1] tracking-[-0.025em] text-ink sm:text-[2.5rem]">
              It picks its backend at startup
            </h2>
            <p className="mt-5 max-w-2xl text-[15px] leading-[1.65] text-ink-soft sm:text-[16px]">
              swaymsg where sway is actually running, wlr-randr everywhere else
              in the wlroots family. If neither is there, it stays useful as an
              offline profile editor rather than refusing to start.
            </p>

            <div className="mt-10 overflow-x-auto border border-hairline">
              <table className="w-full min-w-[640px] border-collapse text-left">
                <thead>
                  <tr className="border-b border-hairline bg-surface">
                    <th className="px-5 py-3.5 text-[11px] font-medium uppercase tracking-[0.12em] text-ink-faint">
                      Compositor
                    </th>
                    <th className="px-5 py-3.5 text-[11px] font-medium uppercase tracking-[0.12em] text-ink-faint">
                      Backend
                    </th>
                    <th className="px-5 py-3.5 text-[11px] font-medium uppercase tracking-[0.12em] text-ink-faint">
                      Live apply
                    </th>
                    <th className="px-5 py-3.5 text-[11px] font-medium uppercase tracking-[0.12em] text-ink-faint">
                      Mirror · identify · workspaces
                    </th>
                  </tr>
                </thead>
                <tbody>
                  {MATRIX.map((row) => (
                    <tr
                      key={row.compositor}
                      className="border-b border-hairline last:border-b-0"
                    >
                      <td className="px-5 py-4 text-[14px] font-medium text-ink">
                        {row.compositor}
                      </td>
                      <td className="px-5 py-4 font-mono text-[12.5px] text-ink-soft">
                        {row.backend}
                      </td>
                      <td className="px-5 py-4">
                        {row.live ? (
                          <span className="chip">yes</span>
                        ) : (
                          <span className="chip chip-quiet">no</span>
                        )}
                      </td>
                      <td className="px-5 py-4">
                        <span className={row.richOn ? 'chip' : 'chip chip-quiet'}>
                          {row.rich}
                        </span>
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>

            <p className="mt-5 max-w-3xl text-[13px] leading-[1.7] text-ink-faint">
              sway needs a <span className="font-mono text-ink-soft">SWAYSOCK</span>{' '}
              that points at a live socket — having the sway tools installed is
              not enough, so a non-sway session with them lying around lands on
              the wlr-randr path on purpose. Mirroring, identify banners,
              workspace placement, the lid rule and the new-screen question are
              sway-specific because they rely on sway&rsquo;s IPC and config,
              swaynag and wl-mirror.
            </p>
          </div>
        </section>

        {/* ── Installation ──────────────────────────────────────────────── */}
        <section id="install" className="border-t border-hairline bg-surface scroll-mt-14">
          <div className="mx-auto max-w-6xl px-5 py-20 sm:px-8 sm:py-28">
            <div className="grid min-w-0 gap-12 lg:grid-cols-[minmax(0,0.8fr)_minmax(0,1.2fr)] lg:gap-16">
              <div className="min-w-0">
                <span className="eyebrow">Install</span>
                <h2 className="mt-4 text-[1.9rem] font-semibold leading-[1.1] tracking-[-0.025em] text-ink sm:text-[2.5rem]">
                  A package for your distribution
                </h2>
                <p className="mt-5 text-[15px] leading-[1.65] text-ink-soft sm:text-[16px]">
                  You need a Wayland session and{' '}
                  <a
                    href={KANSHI}
                    rel="noreferrer noopener"
                    target="_blank"
                    className="text-ink underline decoration-hairline-strong underline-offset-4 transition-colors duration-[120ms] hover:text-accent hover:decoration-accent"
                  >
                    kanshi
                  </a>{' '}
                  with a working config at{' '}
                  <span className="font-mono text-[13px] text-ink-soft">
                    ~/.config/kanshi/config
                  </span>
                  . Everything else the app brings along.
                </p>
                <div className="mt-8 flex items-start gap-3 border border-hairline bg-canvas p-4">
                  <IconTerminal className="mt-0.5 h-[18px] w-[18px] shrink-0 text-accent" />
                  <p className="text-[13px] leading-[1.6] text-ink-soft">
                    On Debian and Ubuntu the one command also registers the
                    APT repository, so the app keeps updating by itself.
                    Everywhere else it installs the latest GitHub release,
                    built for x86_64 and arm64; for a newer version, run it
                    again.
                  </p>
                </div>
              </div>
              <InstallTabs routes={INSTALL_ROUTES} />
            </div>
          </div>
        </section>

        {/* ── Fragen ────────────────────────────────────────────────────── */}
        <Faq />

        {/* ── Abschluss ─────────────────────────────────────────────────── */}
        <section className="dotgrid border-t border-hairline">
          <div className="mx-auto max-w-6xl px-5 py-20 text-center sm:px-8 sm:py-28">
            <h2 className="mx-auto max-w-2xl text-[1.9rem] font-semibold leading-[1.1] tracking-[-0.025em] text-ink sm:text-[2.6rem]">
              <span className="block">Arrange the screens once.</span>
              <span className="block text-accent">
                Then stop thinking about it.
              </span>
            </h2>
            <div className="mx-auto mt-9 max-w-2xl text-left">
              <CopyCommand command={INSTALL} />
            </div>
            <div className="mt-5 flex flex-wrap items-center justify-center gap-x-7 gap-y-3">
              <a
                href="#install"
                className="inline-flex items-center gap-2 text-[13.5px] text-ink-soft transition-colors duration-[120ms] hover:text-accent"
              >
                <IconArrow className="h-4 w-4 -rotate-90" />
                Other distributions
              </a>
              <a
                href={GITHUB}
                rel="noreferrer noopener"
                target="_blank"
                className="inline-flex items-center gap-2 text-[13.5px] text-ink-soft transition-colors duration-[120ms] hover:text-accent"
              >
                <IconGithub className="h-4 w-4" />
                Read the source, open an issue
              </a>
            </div>
          </div>
        </section>
      </main>
      <SiteFooter />
    </>
  )
}
