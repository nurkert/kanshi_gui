import type { MetadataRoute } from 'next'
import { BASE_PATH } from '@/lib/meta'

// Für `output: 'export'` nötig, siehe robots.ts.
export const dynamic = 'force-static'

export default function manifest(): MetadataRoute.Manifest {
  return {
    name: 'kanshi_gui — multi-monitor setup GUI for Wayland',
    short_name: 'kanshi_gui',
    description:
      'Project site for kanshi_gui, a desktop GUI for arranging multi-monitor ' +
      'setups under Wayland and sway.',
    // Die einzigen Pfade der Seite, die Next nicht selbst um den Basispfad
    // ergänzt: das Manifest ist für Next eine Datei mit beliebigem Inhalt.
    start_url: `${BASE_PATH}/`,
    scope: `${BASE_PATH}/`,
    display: 'browser',
    background_color: '#0f1114',
    theme_color: '#0f1114',
    icons: [
      { src: `${BASE_PATH}/icon.svg`, sizes: 'any', type: 'image/svg+xml' },
      { src: `${BASE_PATH}/apple-icon.png`, sizes: '180x180', type: 'image/png' },
    ],
  }
}
