import type { Metadata } from 'next'
import Link from 'next/link'
import { SiteHeader } from '@/components/SiteHeader'
import { SiteFooter } from '@/components/SiteFooter'
import { IconArrow, IconCheck } from '@/components/icons'
import { SITE } from '@/lib/meta'

export const metadata: Metadata = {
  title: 'Datenschutz',
  description:
    'Datenschutzerklärung für die Projektseite von kanshi_gui: keine ' +
    'Cookies, kein Tracking, keine nachgeladenen Inhalte von Dritten.',
  robots: { index: false, follow: true },
  alternates: { canonical: `${SITE}/datenschutz/` },
}

/**
 * Die Seite beschreibt den Zustand, in dem sie ausgeliefert wird: als
 * statische Dateien von GitHub Pages. Wer daran etwas ändert — ein anderer
 * Hoster, ein CDN davor, ein Analysewerkzeug, eine Schrift von einem fremden
 * Server —, macht Aussagen hier falsch und muss sie mit ändern.
 */
const GITHUB_PRIVACY =
  'https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement'
const GITHUB_PAGES_DATA =
  'https://docs.github.com/en/pages/getting-started-with-github-pages/what-is-github-pages#data-collection'

const A =
  'text-ink underline decoration-hairline-strong underline-offset-4 transition-colors duration-[120ms] hover:text-accent hover:decoration-accent'

/** Ein Abschnitt der Erklärung. */
function S({
  title,
  children,
}: {
  title: string
  children: React.ReactNode
}) {
  return (
    <section className="bg-canvas px-5 py-7 sm:px-7">
      <h2 className="text-[12px] font-medium uppercase tracking-[0.12em] text-ink-faint">
        {title}
      </h2>
      <div className="mt-4 space-y-4 text-[15px] leading-[1.7] text-ink-soft [&_strong]:font-medium [&_strong]:text-ink">
        {children}
      </div>
    </section>
  )
}

const LI = 'relative pl-5 before:absolute before:left-0 before:top-[10px] before:h-[3px] before:w-[3px] before:bg-accent'

export default function Datenschutz() {
  return (
    <>
      <SiteHeader />
      <main className="dotgrid min-h-[70vh]">
        <div className="mx-auto max-w-3xl px-5 py-16 sm:px-8 sm:py-24">
          <span className="eyebrow">Rechtliches</span>
          <h1 className="mt-4 text-[2.2rem] font-semibold leading-[1.05] tracking-[-0.03em] text-ink sm:text-[2.8rem]">
            Datenschutz
          </h1>

          {/* Die Kurzfassung zuerst. Wer eine Datenschutzerklärung öffnet,
              will meistens genau drei Dinge wissen. */}
          <div className="mt-8 border border-accent-line bg-accent-soft/40 px-5 py-5 sm:px-7">
            <ul className="space-y-2.5 text-[15px] leading-[1.6] text-ink">
              {[
                'Keine Cookies, kein Local Storage, kein Service Worker.',
                'Kein Tracking, keine Analyse, keine Werbung.',
                'Keine nachgeladenen Inhalte von Dritten — auch die Schriften gehören zur Seite.',
                'Kein Formular, kein Konto, kein Login.',
              ].map((t) => (
                <li key={t} className="flex items-start gap-3">
                  <IconCheck className="mt-[3px] h-4 w-4 shrink-0 text-accent" />
                  <span>{t}</span>
                </li>
              ))}
            </ul>
            <p className="mt-4 border-t border-accent-line pt-4 text-[14px] leading-[1.6] text-ink-soft">
              Ausgeliefert wird die Seite von GitHub Pages. Beim Abruf
              verarbeitet GitHub Ihre IP-Adresse — was das heißt, steht unten.
            </p>
          </div>

          <div className="mt-10 space-y-px bg-hairline">
            <S title="Verantwortlicher">
              <p>
                Verantwortlich für diese Seite ist die im{' '}
                <Link
                  href="/impressum"
                  className="text-ink underline decoration-hairline-strong underline-offset-4 transition-colors duration-[120ms] hover:text-accent hover:decoration-accent"
                >
                  Impressum
                </Link>{' '}
                genannte Person. Dort steht auch, wie sie zu erreichen ist.
              </p>
            </S>

            <S title="Was beim Aufruf dieser Seite passiert">
              <p>
                <strong>Die Seite wird von GitHub Pages ausgeliefert.</strong>{' '}
                Sie besteht aus statischen Dateien. Ruft Ihr Browser sie ab,
                geht die Anfrage an Server von GitHub und nicht an einen Server
                des Verantwortlichen. GitHub verarbeitet dabei Ihre IP-Adresse,
                denn ohne sie lässt sich die Antwort nicht zustellen.
              </p>
              <p>
                Technisch bedingt übermittelt Ihr Browser mit jedem Abruf:
              </p>
              <ul className="space-y-1.5">
                {[
                  'IP-Adresse',
                  'Datum und Uhrzeit der Anfrage',
                  'angefragte Adresse und HTTP-Methode',
                  'Referrer, sofern der Browser einen sendet',
                  'Browser- und Betriebssystemkennung (User-Agent)',
                ].map((t) => (
                  <li key={t} className={LI}>
                    {t}
                  </li>
                ))}
              </ul>
              <p>
                <strong>GitHub kann diese Zugriffe protokollieren.</strong>{' '}
                Nach eigener Angabe speichert GitHub beim Besuch einer
                GitHub-Pages-Seite die IP-Adresse des Besuchers zu
                Sicherheitszwecken, unabhängig davon, ob der Besucher bei GitHub
                angemeldet ist. Welche der genannten Angaben GitHub darüber
                hinaus speichert und wie lange, bestimmt GitHub und nicht der
                Verantwortliche.
              </p>
              <p>
                GitHub Pages stellt dem Betreiber einer Seite weder diese
                Protokolle noch Besucherstatistiken zur Verfügung. Der
                Verantwortliche wertet die Zugriffe nicht aus und führt sie
                nicht mit anderen Daten zusammen.
              </p>
              <p>
                Rechtsgrundlage ist Art. 6 Abs. 1 lit. f DSGVO. Das berechtigte
                Interesse ist die sichere und störungsfreie Bereitstellung
                dieser Seite.
              </p>
              <p>
                Näheres steht bei GitHub selbst: im{' '}
                <a
                  href={GITHUB_PRIVACY}
                  rel="noreferrer noopener"
                  target="_blank"
                  className={A}
                >
                  GitHub General Privacy Statement
                </a>{' '}
                und im Abschnitt{' '}
                <a
                  href={GITHUB_PAGES_DATA}
                  rel="noreferrer noopener"
                  target="_blank"
                  className={A}
                >
                  „Data collection“ der Dokumentation zu GitHub Pages
                </a>
                .
              </p>
            </S>

            <S title="Cookies und warum es kein Banner gibt">
              <p>
                Diese Seite setzt <strong>keine Cookies</strong>. Sie legt auch
                nichts im Local Storage oder Session Storage ab und registriert
                keinen Service Worker. Es wird auf Ihrem Gerät also nichts
                gespeichert und nichts ausgelesen.
              </p>
              <p>
                Eine Einwilligung ist nach § 25 TDDDG genau dann erforderlich,
                wenn Informationen auf dem Endgerät gespeichert oder aus ihm
                abgerufen werden. Da hier beides nicht stattfindet, gibt es
                nichts, worin eingewilligt werden könnte —{' '}
                <strong>und deshalb kein Einwilligungsbanner</strong>. Das ist
                keine Lücke, sondern das Ergebnis.
              </p>
            </S>

            <S title="Keine Inhalte von Dritten">
              <p>
                Es werden keine Schriften, Skripte, Bilder, Karten oder Videos
                von weiteren Servern nachgeladen. Die beiden verwendeten
                Schriften — Inter und JetBrains Mono — werden zusammen mit der
                Seite ausgeliefert. Über den Abruf bei GitHub Pages hinaus baut
                Ihr Browser beim Betrachten dieser Seite also keine Verbindung
                zu anderen Anbietern auf, und es kann folglich auch keine
                IP-Adresse dorthin übertragen werden.
              </p>
              <p>
                Abgesichert ist das zusätzlich durch eine Content-Security-Policy,
                die dem Browser Verbindungen zu fremden Hosts technisch
                untersagt.
              </p>
            </S>

            <S title="Kein Tracking, kein Profiling">
              <p>
                Es gibt keine Reichweitenmessung, keine Analysewerkzeuge, keine
                Werbenetzwerke und keine Social-Media-Einbindungen. Es findet
                keine automatisierte Entscheidungsfindung einschließlich
                Profiling im Sinne von Art. 22 DSGVO statt.
              </p>
              <p>
                Die beiden interaktiven Elemente auf der Startseite — die
                Bildschirme, die sich anordnen lassen, und der Countdown des
                Sicherheitsnetzes — laufen vollständig in Ihrem Browser. Dabei
                werden keine Daten an den Server gesendet und keine gespeichert.
              </p>
            </S>

            <S title="Hosting">
              <p>
                Die Seite wird bei <strong>GitHub Pages</strong> gehostet, einem
                Dienst der GitHub, Inc., 88 Colin P. Kelly Jr. Street, San
                Francisco, CA 94107, USA. Für die Europäische Union nennt GitHub
                die GitHub B.V., Prins Bernhardplein 200, 1097 JB Amsterdam,
                Niederlande.
              </p>
              <p>
                Die oben genannten Daten können dabei in den USA und in anderen
                Ländern außerhalb der Europäischen Union verarbeitet werden.
                GitHub erklärt, das EU-U.S. Data Privacy Framework einzuhalten,
                und stützt Übermittlungen in Drittländer nach eigenen Angaben
                auf die Standardvertragsklauseln der Europäischen Kommission.
              </p>
            </S>

            <S title="Verschlüsselung">
              <p>
                Die Verbindung ist mit TLS verschlüsselt. Das Zertifikat stellt
                GitHub als Hoster bereit.
              </p>
            </S>

            <S title="Links auf andere Seiten">
              <p>
                Diese Seite verlinkt unter anderem auf GitHub, auf die
                kanshi-Projektseite bei SourceHut und auf das Paket-Repository
                unter apt.nurkert.de. Diese Verbindungen entstehen erst, wenn Sie
                einen solchen Link anklicken und damit diese Seite verlassen. Ab
                dann gelten die Datenschutzbestimmungen des jeweiligen Anbieters.
              </p>
            </S>

            <S title="Ihre Rechte">
              <p>Ihnen stehen gegenüber dem Verantwortlichen zu:</p>
              <ul className="space-y-1.5">
                {[
                  'Auskunft über die verarbeiteten Daten (Art. 15 DSGVO)',
                  'Berichtigung unrichtiger Daten (Art. 16 DSGVO)',
                  'Löschung (Art. 17 DSGVO)',
                  'Einschränkung der Verarbeitung (Art. 18 DSGVO)',
                  'Datenübertragbarkeit (Art. 20 DSGVO)',
                  'Widerspruch gegen die Verarbeitung (Art. 21 DSGVO)',
                ].map((t) => (
                  <li key={t} className={LI}>
                    {t}
                  </li>
                ))}
              </ul>
              <p>
                Der Ehrlichkeit halber: der Verantwortliche selbst speichert
                keine Daten, die sich Ihnen zuordnen ließen; die oben
                beschriebenen Zugriffsdaten fallen bei GitHub an. Eine Auskunft
                wird deshalb in aller Regel ergeben, dass hier nichts zu Ihnen
                gespeichert ist. Fragen Sie trotzdem gern — die Adresse steht
                oben.
              </p>
            </S>

            <S title="Beschwerderecht">
              <p>
                Sie können sich bei einer Datenschutz-Aufsichtsbehörde
                beschweren. Zuständig ist:
              </p>
              <address className="not-italic">
                Der Landesbeauftragte für den Datenschutz und die
                Informationsfreiheit Baden-Württemberg
                <br />
                Lautenschlagerstraße 20
                <br />
                70173 Stuttgart
              </address>
            </S>

            <S title="Stand">
              <p>
                Diese Erklärung gilt ab dem 17. Dezember 2026. Sie wird angepasst,
                wenn sich an der Seite etwas ändert, das hier beschrieben ist.
              </p>
            </S>
          </div>

          <div className="mt-12 flex flex-wrap items-center gap-x-6 gap-y-3">
            <Link
              href="/"
              className="inline-flex items-center gap-2 text-[14px] text-ink-soft transition-colors duration-[120ms] hover:text-accent"
            >
              <IconArrow className="h-4 w-4 rotate-180" />
              Zurück zur Startseite
            </Link>
            <Link
              href="/impressum"
              className="text-[14px] text-ink-soft transition-colors duration-[120ms] hover:text-accent"
            >
              Impressum
            </Link>
          </div>
        </div>
      </main>
      <SiteFooter />
    </>
  )
}
