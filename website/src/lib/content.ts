import {
  IconBell,
  IconBolt,
  IconBulb,
  IconCast,
  IconCheck,
  IconGrid,
  IconLaptop,
  IconLayers,
  IconMagnet,
  IconMonitor,
  IconPlug,
  IconPower,
  IconShield,
  IconTerminal,
} from '@/components/icons'
import {
  INSTALL,
  INSTALL_SCRIPT,
  INSTALL_SOURCE,
  GITHUB,
  RELEASES,
  SWAY_THINGS,
  SWAY_THINGS_SOURCE,
} from './meta'

/**
 * Was die Seite über die App behauptet — an einer Stelle.
 *
 * page.tsx und InstallTabs.tsx legen nur noch fest, wie etwas aussieht; was
 * dort steht, steht hier. Wer eine Formulierung ändern will, ändert sie in
 * dieser Datei und nirgends sonst. Die einzige Ausnahme sind die Fragen: die
 * liegen in seo.ts, weil dieselben Texte dort auch den JSON-LD-Graphen
 * füllen.
 */

type Icon = (props: { className?: string }) => React.ReactNode

export type TextLink = { label: string; href: string }

/* ── Stand des Projekts ──────────────────────────────────────────────────── */

/**
 * Der Hinweis unter der Kopfleiste. Ruhig formuliert, weil er nichts
 * Beunruhigendes sagt: die App funktioniert und bekommt Korrekturen. Er sagt
 * nur, wohin die neuen Funktionen gehen — und für wen sich nichts ändert.
 */
export const STATUS = {
  label: 'Maintenance mode',
  text: [
    'kanshi_gui gets fixes, no new features.',
    'Its successor for sway users is Sway Things, a settings app for the ' +
      'sway Wayland compositor and SwayFX that covers displays, display ' +
      'profiles with kanshi, workspace placement and mirroring among much ' +
      'else.',
    'Sway Things is sway and SwayFX only. On Hyprland, niri, Wayfire and ' +
      'other wlroots compositors kanshi_gui remains the tool and keeps ' +
      'working.',
  ],
  links: [
    { label: 'sway-things.org', href: SWAY_THINGS },
    { label: 'Sway Things source', href: SWAY_THINGS_SOURCE },
  ] satisfies TextLink[],
}

/* ── Die drei Zusagen ────────────────────────────────────────────────────── */

export const CLAIMS: { icon: Icon; title: string; body: string }[] = [
  {
    icon: IconBolt,
    title: 'The compositor moves while you drag',
    body:
      'Position, scale, rotation and mode go into the running session the ' +
      'moment you change them. What you are looking at is not a preview of ' +
      'the result — it is the result.',
  },
  {
    icon: IconShield,
    title: 'A change that can black out a screen has 15 seconds',
    body:
      'It is only kept if you say so. A click elsewhere, a focus change or ' +
      'simply waiting are not a yes. The timeout always puts it back, ' +
      'because the person who cannot see anymore cannot answer either.',
  },
  {
    icon: IconCheck,
    title: 'It comes back exactly like this',
    body:
      'The arrangement is written into your kanshi config by a real scfg ' +
      'parser that edits the file in place — your comments, your other ' +
      'profiles and anything it does not recognise survive the save.',
  },
]

/* ── Features ────────────────────────────────────────────────────────────── */

/**
 * `tags` sagt, wofür eine Karte gilt: „sway" heißt, die Funktion gibt es nur
 * unter sway; „opt-in" heißt, sie ist aus, bis man sie einschaltet. Karten
 * ohne Tags gelten überall und immer.
 *
 * Zwölf Karten, weil das Raster vier Spalten hat (und zwei auf schmalen
 * Bildschirmen): eine Anzahl, die nicht durch vier teilbar ist, hinterlässt
 * unten rechts ein leeres Feld in der Farbe der Haarlinie.
 */
export const FEATURES: {
  icon: Icon
  title: string
  body: string
  tags?: string[]
}[] = [
  {
    icon: IconMagnet,
    title: 'Smart snapping',
    body:
      'Guide lines like a design tool, corner alignment on top, bottom and ' +
      'centre — and a magnet that backs off once you have escaped it twice ' +
      'in the same drag.',
  },
  {
    icon: IconPlug,
    title: 'Hotplug aware',
    body:
      'Plug a screen in or pull it out and the canvas refreshes itself. A ' +
      'drag that a hotplug invalidated is cancelled, never committed to the ' +
      'wrong output.',
  },
  {
    icon: IconLayers,
    title: 'Setups, not config blocks',
    body:
      'Capture the screens you have now, rename them, forget them. ' +
      'Re-applying a setup reloads kanshi instead of restarting it where ' +
      'kanshi allows that, so the screens do not flicker.',
  },
  {
    icon: IconShield,
    title: 'It will not lock you out',
    body:
      'The last enabled output cannot be disabled. Not a warning dialog, not ' +
      'a preference — the app simply refuses, because there is no good ' +
      'reason to allow it.',
  },
  {
    icon: IconPower,
    title: 'A screen alone comes back on',
    body:
      'The config carries a fallback: a laptop panel you switched off at ' +
      'the dock is switched on again when it is the only screen left. ' +
      'Pulling the cable does not leave you in front of a dark laptop.',
  },
  {
    icon: IconBell,
    title: 'A new screen asks once',
    body:
      'Plug a screen the desk does not know into a setup it does, and one ' +
      'notification asks: Mirror or Extend. The answer is remembered, so ' +
      'it asks once and not every time you plug in.',
    tags: ['sway'],
  },
  {
    icon: IconCast,
    title: 'Mirror onto another output',
    body:
      'Point one screen at another through wl-mirror. Kept up — saved with ' +
      'the setup, back after a redock, restarted if it closes — or just ' +
      'opened and left alone. Fit, fill or exact size.',
    tags: ['sway'],
  },
  {
    icon: IconGrid,
    title: 'Workspaces on a picture of your desk',
    body:
      'Drag the numbers onto the screens they belong to. kanshi runs a ' +
      'small helper once it has applied a profile, so this works with the ' +
      'app closed, and each profile says in plain comment lines which ' +
      'workspace goes where.',
    tags: ['sway', 'opt-in'],
  },
  {
    icon: IconLaptop,
    title: 'The lid switches the panel off',
    body:
      'With the lid closed, the built-in screen is switched off while ' +
      'another screen is on, and comes back when you open it. Closed with ' +
      'no other screen attached, it stays on.',
    tags: ['sway', 'opt-in'],
  },
  {
    icon: IconBulb,
    title: 'Identify displays',
    body:
      'One button flashes a large pulsing number onto every screen, so you ' +
      'know which rectangle on the canvas is the panel on your left.',
    tags: ['sway'],
  },
  {
    icon: IconTerminal,
    title: 'It says when kanshi is not running',
    body:
      'And offers the one step that fits: install it, start it, or add the ' +
      'lines that start it with your session. The lines are shown before ' +
      'anything is written.',
  },
  {
    icon: IconMonitor,
    title: 'Light, dark, and your accent',
    body:
      'The theme follows the system, and the accent colour is read from ' +
      "sway's client.focused so the app agrees with the window manager it " +
      'sits next to.',
  },
]

/* ── Compositor-Matrix ───────────────────────────────────────────────────── */

export const MATRIX = [
  {
    compositor: 'sway',
    backend: 'swaymsg',
    live: true,
    rich: 'Everything',
    richOn: true,
  },
  {
    compositor: 'Hyprland · Wayfire · niri · other wlroots',
    backend: 'wlr-randr',
    live: true,
    rich: 'Layout only',
    richOn: false,
  },
  {
    compositor: 'GNOME on Wayland',
    backend: 'not supported yet',
    live: false,
    rich: 'Offline editor',
    richOn: false,
  },
]

/* ── Installation ────────────────────────────────────────────────────────── */

export type InstallRoute = {
  key: string
  label: string
  note: string
  steps: { caption?: string; command: string }[]
  after?: string
  links?: TextLink[]
}

const LATEST_RELEASE: TextLink = { label: 'Latest release on GitHub', href: RELEASES }

/**
 * Die Wege, die App zu installieren.
 *
 * Die Befehle nennen Dateien mit `*` statt mit Versionsnummer: ein Name, der
 * hier ausgeschrieben steht, ist nach der nächsten Veröffentlichung falsch,
 * und ein Befehl, der dann „Datei nicht gefunden" meldet, ist schlechter als
 * einer, der von Anfang an sagt, dass die heruntergeladene Datei gemeint ist.
 */
export const INSTALL_ROUTES: InstallRoute[] = [
  {
    key: 'any',
    label: 'One command',
    note:
      'Finds your distribution and installs the newest release the way that ' +
      'distribution does it: apt on Debian and Ubuntu, dnf on Fedora, ' +
      'zypper on openSUSE, a pacman package on Arch, and the release ' +
      'archive into ~/.local anywhere else. It shows every step and asks ' +
      'before it changes anything.',
    steps: [
      { command: INSTALL },
      {
        caption: 'See what it would do, without doing it',
        command: `${INSTALL} -s -- --dry-run`,
      },
      {
        caption: 'Remove it again',
        command: `${INSTALL} -s -- --uninstall`,
      },
    ],
    after:
      'Every download is checked against the SHA256SUMS of the release. ' +
      'sudo is only called for the package step, after everything is ' +
      'downloaded and checked. Then launch it with kanshi_gui — or from ' +
      'your application menu.',
    links: [
      { label: 'Read the script', href: INSTALL_SCRIPT },
      { label: 'Its source on GitHub', href: INSTALL_SOURCE },
    ],
  },
  {
    key: 'apt',
    label: 'Debian / Ubuntu',
    note:
      'By hand: a .deb for x86_64 and arm64 from the latest release. The ' +
      'one command above installs the same file and also registers ' +
      'apt.nurkert.de as a package source, so kanshi_gui updates with the ' +
      'rest of the system.',
    steps: [{ command: 'sudo apt install ./kanshi-gui_*_amd64.deb' }],
    after:
      'On an arm64 machine the file says arm64 where this command says ' +
      'amd64.',
    links: [LATEST_RELEASE],
  },
  {
    key: 'rpm',
    label: 'Fedora / openSUSE',
    note:
      'Download the .rpm for your architecture from the latest release, ' +
      'then install it from the folder you saved it to.',
    steps: [
      { caption: 'Fedora', command: 'sudo dnf install ./kanshi-gui-*.x86_64.rpm' },
      {
        caption: 'openSUSE',
        command: 'sudo zypper install ./kanshi-gui-*.x86_64.rpm',
      },
    ],
    after:
      'On an arm64 machine the file says aarch64 where these commands say ' +
      'x86_64.',
    links: [LATEST_RELEASE],
  },
  {
    key: 'appimage',
    label: 'AppImage',
    note:
      'One file that runs on any distribution, without installing anything. ' +
      'Download the AppImage for your architecture from the latest release.',
    steps: [
      { command: 'chmod +x kanshi-gui-*.AppImage' },
      { command: './kanshi-gui-*.AppImage' },
      {
        caption:
          'Optional: copy the workspace helper and the mirror launcher into ' +
          '~/.local/bin, so kanshi can run them with the app closed',
        command: './kanshi-gui-*.AppImage --install-helpers',
      },
    ],
    links: [LATEST_RELEASE],
  },
  {
    key: 'tarball',
    label: 'Tarball',
    note:
      'A .tar.gz with the built app and an install.sh, for distributions ' +
      'that have neither a .deb nor an .rpm. Download the one for your ' +
      'architecture from the latest release.',
    steps: [
      { command: 'tar -xzf kanshi-gui-*.tar.gz' },
      {
        caption: 'Into /usr/local',
        command: 'cd kanshi-gui-*/ && sudo ./install.sh',
      },
      {
        caption: 'Or into your home directory, without root',
        command: 'cd kanshi-gui-*/ && PREFIX="$HOME/.local" ./install.sh',
      },
    ],
    after:
      'An uninstall.sh sits next to it and takes the same PREFIX. The ' +
      'README in the archive lists what the app needs installed.',
    links: [LATEST_RELEASE],
  },
  {
    key: 'source',
    label: 'From source',
    note:
      'Needs the Flutter SDK. make builds as you, sudo make install only ' +
      'copies the result to /usr/local.',
    steps: [
      { command: `git clone ${GITHUB}` },
      { command: 'cd kanshi_gui && make && sudo make install' },
    ],
  },
]
