const fs = require('node:fs')
const path = require('node:path')

/**
 * Die Version der App, wie sie auf der Seite steht.
 *
 * Sie kommt aus der pubspec.yaml eine Ebene höher und nicht aus einer
 * Konstante: eine Zahl, die an zwei Stellen gepflegt wird, stimmt an einer
 * davon nicht. `version: 2.4.1+63` wird zu `2.4.1` — die Buildnummer hinter
 * dem Plus ist eine Angabe für Paketmanager, nicht für Leser.
 *
 * Findet sich keine Version, bricht der Build ab. Eine Seite, die „v0.0.0"
 * oder gar nichts anzeigt, wäre der leisere und damit der schlechtere Fehler.
 */
function appVersion() {
  const pubspec = path.join(__dirname, '..', 'pubspec.yaml')
  let text
  try {
    text = fs.readFileSync(pubspec, 'utf8')
  } catch (err) {
    throw new Error(
      `website: ${pubspec} ist nicht lesbar (${err.code ?? err.message}). ` +
        'Die Seite liest die App-Version von dort; sie muss im Repo neben ' +
        'der pubspec.yaml gebaut werden.',
    )
  }
  const match = text.match(/^version:\s*['"]?(\d+\.\d+\.\d+)/m)
  if (!match) {
    throw new Error(`website: keine "version: x.y.z"-Zeile in ${pubspec}.`)
  }
  return match[1]
}

/**
 * Der Pfad, unter dem die Seite liegt: `/kanshi_gui` als Projektseite auf
 * nurkert.github.io, leer unter einer eigenen Domain. Der Workflow reicht
 * ihn aus `actions/configure-pages` durch; lokal ist er leer, und die Seite
 * liegt auf `/`.
 *
 * Normalisiert wird, weil Next genau eine Form annimmt (führender Slash,
 * kein abschließender) und bei `/` oder `kanshi_gui/` mit einer Meldung
 * abbricht, die nicht auf die Umgebungsvariable zeigt.
 */
function basePath() {
  const raw = (process.env.PAGES_BASE_PATH ?? '').trim().replace(/^\/+|\/+$/g, '')
  return raw ? `/${raw}` : ''
}

/**
 * Die öffentliche Adresse der Seite, *mit* Basispfad und ohne Slash am Ende.
 * Canonical, Sitemap, robots.txt, Open Graph und JSON-LD brauchen absolute
 * URLs, und die lassen sich aus dem Basispfad allein nicht bilden.
 */
function siteUrl() {
  const raw = (process.env.SITE_URL ?? '').trim().replace(/\/+$/, '')
  return raw || 'https://nurkert.github.io/kanshi_gui'
}

const BASE_PATH = basePath()

/** @type {import('next').NextConfig} */
const nextConfig = {
  // Statischer Export nach `out/`: GitHub Pages liefert Dateien aus und führt
  // nichts aus. Die Seite war schon vorher vollständig vorgerendert, der
  // Node-Server im Container hat also nur Dateien gereicht.
  output: 'export',

  // `/impressum/index.html` statt `/impressum.html`. Pages liefert zwar auch
  // die zweite Form unter `/impressum` aus, aber nur die erste funktioniert
  // bei jedem statischen Server gleich — auch bei dem, mit dem man `out/`
  // lokal prüft.
  trailingSlash: true,

  basePath: BASE_PATH,

  reactStrictMode: true,

  // Der Export hat keinen Bildoptimierer; ohne diese Zeile bricht der Build
  // ab, sobald jemand `next/image` benutzt. Die Seite liefert ohnehin nur
  // eine Handvoll fertiger Bilder aus.
  images: { unoptimized: true },

  // Zur Bauzeit in den Code eingesetzt; gelesen wird alles drei an genau
  // einer Stelle, in src/lib/meta.ts.
  env: {
    NEXT_PUBLIC_APP_VERSION: appVersion(),
    NEXT_PUBLIC_BASE_PATH: BASE_PATH,
    NEXT_PUBLIC_SITE_URL: siteUrl(),
  },

  // Kein `headers()` mehr: mit `output: 'export'` gibt es keinen Server, der
  // sie setzen könnte, und GitHub Pages erlaubt keine eigenen Antwort-Header.
  // Was sich als <meta> ausdrücken lässt (CSP ohne frame-ancestors,
  // Referrer-Policy), steht jetzt in src/app/layout.tsx; was dabei verloren
  // geht, steht in der README unter „Sicherheit".
}

module.exports = nextConfig
