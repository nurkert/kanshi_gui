import type { MetadataRoute } from 'next'
import { SITE } from '@/lib/meta'

// Für `output: 'export'` nötig, siehe robots.ts.
export const dynamic = 'force-static'

/**
 * Eine Seite. /impressum steht bewusst nicht drin — was nicht in den Index
 * soll, gehört auch nicht in die Sitemap, sonst widersprechen sich die
 * beiden Signale.
 *
 * `lastModified` kommt aus der Buildzeit: die Seite ist vollständig
 * vorgerendert, ihr Inhalt ändert sich also genau dann, wenn neu gebaut und
 * ausgerollt wird.
 */
const BUILT_AT = new Date()

export default function sitemap(): MetadataRoute.Sitemap {
  return [
    {
      url: `${SITE}/`,
      lastModified: BUILT_AT,
      changeFrequency: 'monthly',
      priority: 1,
    },
  ]
}
