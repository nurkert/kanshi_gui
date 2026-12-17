import type { MetadataRoute } from 'next'
import { SITE } from '@/lib/meta'

// Ohne diese Zeile bricht `output: 'export'` ab: eine Route ohne feste
// Angabe gilt als dynamisch, und dynamisch gibt es im Export nicht.
export const dynamic = 'force-static'

export default function robots(): MetadataRoute.Robots {
  return {
    // Bewusst kein Disallow für /impressum: die Seite trägt ein noindex im
    // Kopf, und ein Crawler, der sie nicht abrufen darf, kann dieses noindex
    // auch nicht lesen. Gesperrte Seiten landen dann trotzdem im Index —
    // nur ohne Beschreibung. Crawlen lassen, nicht indexieren lassen.
    rules: [{ userAgent: '*', allow: '/' }],
    // Kein `host` mehr: die Zeile erwartet einen Hostnamen, und SITE ist als
    // Projektseite eine Adresse mit Pfad.
    //
    // Als Projektseite liegt diese Datei unter /kanshi_gui/robots.txt, und
    // dort sucht kein Crawler — robots.txt zählt nur an der Wurzel des
    // Hosts. Das schadet nicht (sie erlaubt ohnehin alles), aber die Sitemap
    // wird dann nicht über diese Zeile gefunden. Unter einer eigenen Domain
    // liegt die Datei an der Wurzel und gilt.
    sitemap: `${SITE}/sitemap.xml`,
  }
}
