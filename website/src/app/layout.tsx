import type { Metadata, Viewport } from 'next'
import localFont from 'next/font/local'
import { SITE } from '@/lib/meta'
import './globals.css'

/**
 * Beide Schriften liegen im Repo (src/fonts, latin-Subset, zusammen ~91 KB)
 * statt bei einem CDN. Das ist keine Vorsicht, sondern eine Bedingung: die
 * CSP dieser Seite erlaubt keinen fremden Host, und eine Schrift, die von
 * woanders kommt, macht aus jedem Seitenaufruf einen Besuch bei Dritten.
 *
 * Inter für die Oberfläche — die Zielgruppe sitzt vor Linux, und dort ist
 * `system-ui` je nach Distribution DejaVu Sans, was die Überschriften breit
 * und weich macht. JetBrains Mono überall dort, wo Zahlen in Spalten stehen
 * oder Befehle abgetippt werden.
 */
const inter = localFont({
  src: './../fonts/inter-latin-wght-normal.woff2',
  weight: '100 900',
  style: 'normal',
  display: 'swap',
  variable: '--font-inter',
  fallback: ['ui-sans-serif', 'system-ui', 'Roboto', 'Helvetica Neue', 'Arial'],
})

const mono = localFont({
  src: [
    { path: './../fonts/jetbrains-mono-latin-400-normal.woff2', weight: '400' },
    { path: './../fonts/jetbrains-mono-latin-600-normal.woff2', weight: '600' },
  ],
  style: 'normal',
  display: 'swap',
  variable: '--font-jetbrains',
  fallback: ['ui-monospace', 'SFMono-Regular', 'Menlo', 'monospace'],
})

/**
 * Die Content-Security-Policy als <meta>, weil GitHub Pages keine eigenen
 * Antwort-Header zulässt. Inhaltlich dieselbe wie vorher in next.config.js:
 * kein fremder Host, für nichts.
 *
 * Was als <meta> nicht geht und deshalb fehlt: `frame-ancestors` (Browser
 * ignorieren es dort ausdrücklich), ebenso `report-uri` und `sandbox`. Die
 * Seite lässt sich damit von jeder fremden Seite einbetten — hinnehmbar,
 * weil es hier nichts gibt, wozu man jemanden per Clickjacking verleiten
 * könnte: kein Login, kein Formular, kein Zustand.
 *
 * 'unsafe-inline' bleibt nötig: Next bettet kritische Styles inline ein und
 * übergibt die Daten für die Hydration in Inline-Skripten.
 */
const CSP = [
  "default-src 'self'",
  "base-uri 'self'",
  "img-src 'self' data:",
  "style-src 'self' 'unsafe-inline'",
  // Nur `next dev` braucht eval (React baut damit Aufrufstapel nach). Im
  // Export steht es nicht.
  process.env.NODE_ENV === 'production'
    ? "script-src 'self' 'unsafe-inline'"
    : "script-src 'self' 'unsafe-inline' 'unsafe-eval'",
  "font-src 'self'",
  "connect-src 'self'",
  "form-action 'none'",
  "object-src 'none'",
  'upgrade-insecure-requests',
].join('; ')

// 148 Zeichen. Google schneidet das Snippet bei rund 155 ab, und der
// abgeschnittene Teil ist immer der, in dem stand, was das Programm kann.
const DESCRIPTION =
  'kanshi_gui is a desktop GUI for kanshi: arrange multiple monitors on ' +
  'Wayland and sway, apply changes live, keep them across docks. Free, GPL-3.0.'

const TITLE = 'kanshi_gui — multi-monitor setup GUI for Wayland & sway'

export const metadata: Metadata = {
  metadataBase: new URL(`${SITE}/`),
  title: {
    default: TITLE,
    template: '%s · kanshi_gui',
  },
  description: DESCRIPTION,
  applicationName: 'kanshi_gui',
  authors: [{ name: 'nurkert', url: 'https://nurkert.de' }],
  keywords: [
    'kanshi',
    'kanshi gui',
    'kanshi config gui',
    'wayland monitor configuration',
    'sway multi monitor',
    'wayland display manager',
    'wlroots',
    'hyprland',
    'niri',
    'wayfire',
    'wlr-randr',
    'linux dual monitor setup',
  ],
  // Wie der Referrer-Policy-Header, den es auf GitHub Pages nicht mehr gibt.
  referrer: 'strict-origin-when-cross-origin',
  // Absolute Adressen statt `/…`: SITE enthält den Basispfad schon, und so
  // hängt nichts davon ab, wie Next relative Angaben gegen eine metadataBase
  // mit Pfad auflöst.
  alternates: { canonical: `${SITE}/` },
  openGraph: {
    type: 'website',
    url: `${SITE}/`,
    siteName: 'kanshi_gui',
    title: TITLE,
    description: DESCRIPTION,
    locale: 'en',
    images: [
      {
        url: `${SITE}/og.png`,
        width: 1200,
        height: 630,
        alt:
          'kanshi_gui: three monitor tiles — two 2560 × 1440 and one ' +
          '1920 × 1080 — arranged side by side on a dark dot grid',
      },
    ],
  },
  twitter: {
    card: 'summary_large_image',
    title: TITLE,
    description: DESCRIPTION,
    images: [`${SITE}/og.png`],
  },
  robots: {
    index: true,
    follow: true,
    googleBot: {
      index: true,
      follow: true,
      'max-image-preview': 'large',
      'max-snippet': -1,
    },
  },
}

export const viewport: Viewport = {
  themeColor: '#0f1114',
  colorScheme: 'dark',
}

export default function RootLayout({
  children,
}: {
  children: React.ReactNode
}) {
  return (
    <html lang="en" className={`${inter.variable} ${mono.variable}`}>
      <head>
        <meta httpEquiv="Content-Security-Policy" content={CSP} />
        {/* Wie der frühere Header X-DNS-Prefetch-Control: keine
            Namensauflösung für Links, die niemand angeklickt hat. */}
        <meta httpEquiv="x-dns-prefetch-control" content="off" />
      </head>
      <body className="min-h-screen bg-canvas text-ink">{children}</body>
    </html>
  )
}
