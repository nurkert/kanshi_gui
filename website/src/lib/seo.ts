import {
  INSTALL,
  GITHUB,
  LICENSE,
  RELEASES,
  SITE,
  SWAY_THINGS,
  SWAY_THINGS_SOURCE,
  VERSION,
} from './meta'

/**
 * Die Fragen, die vor der Seite da waren.
 *
 * Sie stehen hier und nicht in page.tsx, weil sie zweimal gebraucht werden:
 * einmal sichtbar als Abschnitt und einmal als FAQPage-Auszeichnung. Zwei
 * Kopien wären zwei Wahrheiten — und eine strukturierte Auszeichnung, die
 * etwas anderes behauptet als der sichtbare Text, ist bei Google ein Verstoß
 * und nicht bloß eine Schlamperei.
 *
 * `links` gehört nicht zur Antwort, sondern steht darunter: die Antwort ist
 * reiner Text, weil die Auszeichnung reinen Text verlangt, und eine Adresse
 * im Fließtext lässt sich nicht anklicken. In den JSON-LD-Graphen gehen nur
 * `q` und `a`.
 */
export const FAQ: {
  q: string
  a: string
  links?: { label: string; href: string }[]
}[] = [
  {
    q: 'Is kanshi_gui still maintained, and what is Sway Things?',
    a:
      'kanshi_gui is in maintenance mode: it gets fixes, but no new ' +
      'features. Its successor for sway users is Sway Things, a settings ' +
      'app for the sway Wayland compositor and SwayFX that covers displays, ' +
      'display profiles with kanshi, workspace placement and mirroring among ' +
      'much else. Sway Things is sway and SwayFX only. On Hyprland, niri, ' +
      'Wayfire and other wlroots compositors kanshi_gui remains the tool ' +
      'and keeps working.',
    links: [
      { label: 'sway-things.org', href: SWAY_THINGS },
      { label: 'Sway Things source', href: SWAY_THINGS_SOURCE },
    ],
  },
  {
    q: 'Does kanshi_gui work on Hyprland, niri or Wayfire?',
    a:
      'Yes. On any wlroots-style compositor it drives wlr-randr, which covers ' +
      'position, resolution, refresh rate, scale, rotation and enabling or ' +
      'disabling an output — live, the same as on sway. Mirroring, the ' +
      'identify banners, workspace placement, the lid rule and the question ' +
      'a new screen asks stay sway-only, because they rely on sway itself, ' +
      'swaynag and wl-mirror.',
  },
  {
    q: 'Do I need kanshi installed to use kanshi_gui?',
    a:
      'Yes. kanshi_gui is a front end for kanshi, so kanshi has to be ' +
      'installed with a config file at ~/.config/kanshi/config. The GUI ' +
      'reads that file, edits it, and lets kanshi keep doing the work of ' +
      'reapplying your profiles when displays change.',
  },
  {
    q: 'Will it overwrite my existing kanshi config?',
    a:
      'No. Since version 2.0 the app parses your config with a real scfg ' +
      'parser and edits it in place. Comments, profiles you wrote by hand ' +
      'and any directive the GUI does not understand are kept exactly as ' +
      'they were. Backups are written before each save. Lines of its own — ' +
      'the one that runs the workspace helper, the comments that say which ' +
      'workspace goes where — are only added once you switch that feature on.',
  },
  {
    q: 'What happens if a monitor stays black after a mode change?',
    a:
      'Nothing you did not confirm survives. Mode changes and output-disables ' +
      'arm a 15-second countdown with a card asking whether you can still ' +
      'read it. Only a positive answer keeps the change — a click elsewhere, ' +
      'a focus change or the timer running out all put the layout back.',
  },
  {
    q: 'Does kanshi_gui run on GNOME or KDE Wayland?',
    a:
      'Not for live changes. GNOME and KDE do not expose the wlroots output ' +
      'management protocol that kanshi_gui uses, so neither swaymsg nor ' +
      'wlr-randr can reach them. The app still starts and works as an ' +
      'offline profile editor, with the apply actions disabled.',
  },
  {
    q: 'How do I install kanshi_gui on Debian, Ubuntu, Fedora or openSUSE?',
    a:
      `On any of them, run ${INSTALL}. ` +
      'The script finds your distribution, shows every step and asks before ' +
      'it changes anything. On Debian and Ubuntu it installs the .deb and ' +
      'registers apt.nurkert.de as a package source, so later versions ' +
      'arrive with your regular system updates; on Fedora and openSUSE it ' +
      'installs the .rpm, on Arch it builds a pacman package, and anywhere ' +
      'else it unpacks the release archive into ~/.local. You can also take ' +
      'the files yourself: the latest GitHub release carries a .deb, an ' +
      '.rpm, an AppImage and a .tar.gz, each for x86_64 and arm64. With the ' +
      'Flutter SDK you can build it from source: make && sudo make install.',
    links: [{ label: 'Latest release on GitHub', href: RELEASES }],
  },
  {
    q: 'Does workspace placement work when the app is closed?',
    a:
      'Yes, on sway, once you have switched it on. After kanshi has applied ' +
      'a profile it runs a small helper that puts each workspace on the ' +
      'screen you chose, so docking and undocking sort the workspaces ' +
      'without kanshi_gui being open. Each profile in the kanshi config ' +
      'says in plain comment lines which workspaces go on which screen. ' +
      'With the AppImage, run it once with --install-helpers so that kanshi ' +
      'can find the helper.',
  },
  {
    q: 'Can it mirror one monitor onto another?',
    a:
      'On sway, yes, through wl-mirror: pick "Mirror onto…" in a screen\'s ' +
      'menu and it takes its picture from the output you choose. A mirror ' +
      'can be kept up — saved with the setup, back after a redock, restarted ' +
      'if it closes — or just opened once and left alone, and it scales to ' +
      'fit, to fill or at exact size.',
  },
  {
    q: 'Is kanshi_gui free?',
    a:
      'Yes. kanshi_gui is free software under the GNU General Public License ' +
      'v3.0, with the full source on GitHub. There is no paid tier, no ' +
      'account and no telemetry.',
  },
]

/**
 * SoftwareApplication + FAQPage + WebSite in einem Graphen.
 *
 * Ein Graph statt dreier einzelner Blöcke, damit die Knoten aufeinander
 * zeigen können (@id) und Suchmaschinen die Seite, das Programm und dessen
 * Autor als eine Sache und nicht als drei zufällige Funde lesen.
 */
export function structuredData() {
  return {
    '@context': 'https://schema.org',
    '@graph': [
      {
        '@type': 'WebSite',
        '@id': `${SITE}/#website`,
        url: `${SITE}/`,
        name: 'kanshi_gui',
        description:
          'Project site for kanshi_gui, a desktop GUI for arranging ' +
          'multi-monitor setups under Wayland.',
        inLanguage: 'en',
        publisher: { '@id': `${SITE}/#author` },
      },
      {
        '@type': 'Person',
        '@id': `${SITE}/#author`,
        name: 'nurkert',
        url: 'https://nurkert.de',
        sameAs: ['https://github.com/nurkert'],
      },
      {
        '@type': 'SoftwareApplication',
        '@id': `${SITE}/#app`,
        name: 'kanshi_gui',
        alternateName: ['kanshi GUI', 'kanshi-gui'],
        applicationCategory: 'UtilitiesApplication',
        applicationSubCategory: 'Display configuration',
        operatingSystem: 'Linux (Wayland: sway, Hyprland, Wayfire, niri, wlroots)',
        softwareVersion: VERSION,
        description:
          'A Flutter desktop GUI for kanshi. Arrange multiple monitors under ' +
          'Wayland by dragging them, with changes applied to the running ' +
          'compositor immediately and a 15-second safety net for anything ' +
          'that could black out a screen.',
        url: `${SITE}/`,
        downloadUrl: RELEASES,
        installUrl: `${SITE}/#install`,
        codeRepository: GITHUB,
        license: LICENSE,
        isAccessibleForFree: true,
        author: { '@id': `${SITE}/#author` },
        maintainer: { '@id': `${SITE}/#author` },
        screenshot: `${SITE}/og.png`,
        softwareRequirements:
          'A Wayland session and kanshi with a config at ~/.config/kanshi/config',
        featureList: [
          'Live apply — position, scale, rotation and mode reach the running compositor immediately',
          'Safety net — a 15-second countdown reverts any change you do not confirm',
          'Edge snapping with alignment guides',
          'Hotplug aware — the canvas refreshes when displays are connected or removed',
          'Identify displays with on-screen numbers (sway)',
          'Mirror one output onto another via wl-mirror, kept up or opened once (sway)',
          'Optional workspace placement that kanshi applies with the app closed (sway)',
          'Optional lid rule — a closed lid switches the built-in screen off while another screen is on (sway)',
          'A fallback that switches a lone laptop panel back on after undocking',
          'A new screen asks once whether to mirror or extend (sway)',
          'Edits the kanshi config in place with an scfg parser',
          'Packages for Debian, Ubuntu, Fedora and openSUSE, an AppImage and a tarball, for x86_64 and arm64',
        ],
        offers: {
          '@type': 'Offer',
          price: '0',
          priceCurrency: 'EUR',
          availability: 'https://schema.org/InStock',
        },
      },
      {
        '@type': 'FAQPage',
        '@id': `${SITE}/#faq`,
        isPartOf: { '@id': `${SITE}/#website` },
        mainEntity: FAQ.map((f) => ({
          '@type': 'Question',
          name: f.q,
          acceptedAnswer: { '@type': 'Answer', text: f.a },
        })),
      },
    ],
  }
}
