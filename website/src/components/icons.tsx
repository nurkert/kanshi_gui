/**
 * Die Icons, die die App benutzt — als Inline-SVG nachgezeichnet.
 *
 * Kein Icon-Paket: die Seite braucht elf Glyphen, und ein Paket dafür wäre
 * 300 KB, ein weiterer externer Host in der CSP und eine zweite Quelle für
 * Strichstärken, die nicht zu denen der App passen. Alle hier zeichnen auf
 * 24×24 mit Strichstärke 1.6 und eckigen Enden — dieselbe Sprache wie die
 * 2px-Fasen im Rest der Seite.
 */
type IconProps = { className?: string }

function Svg({
  className = '',
  children,
}: IconProps & { children: React.ReactNode }) {
  return (
    <svg
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth="1.6"
      strokeLinecap="square"
      strokeLinejoin="miter"
      aria-hidden="true"
      className={className}
    >
      {children}
    </svg>
  )
}

export function IconMonitor({ className }: IconProps) {
  return (
    <Svg className={className}>
      <rect x="2.75" y="4.75" width="18.5" height="12.5" />
      <path d="M9 20.25h6M12 17.25v3" />
    </Svg>
  )
}

export function IconCheck({ className }: IconProps) {
  return (
    <Svg className={className}>
      <circle cx="12" cy="12" r="9.25" />
      <path d="M8 12.2l2.8 2.8L16 9.8" />
    </Svg>
  )
}

export function IconBolt({ className }: IconProps) {
  return (
    <Svg className={className}>
      <path d="M13.5 2.75L4.75 13.5h6l-.5 7.75 8.75-10.75h-6l.5-7.75Z" />
    </Svg>
  )
}

export function IconShield({ className }: IconProps) {
  return (
    <Svg className={className}>
      <path d="M12 2.75l7.25 3v6.5c0 4.2-3 7.4-7.25 9-4.25-1.6-7.25-4.8-7.25-9v-6.5l7.25-3Z" />
      <path d="M9 12.2l2.2 2.2L15.4 10" />
    </Svg>
  )
}

export function IconMagnet({ className }: IconProps) {
  return (
    <Svg className={className}>
      <path d="M5.75 3.75v8.5a6.25 6.25 0 0 0 12.5 0v-8.5h-4v8.5a2.25 2.25 0 0 1-4.5 0v-8.5h-4Z" />
      <path d="M5.75 8.25h4M14.25 8.25h4" />
    </Svg>
  )
}

export function IconPlug({ className }: IconProps) {
  return (
    <Svg className={className}>
      <path d="M9 2.75v5M15 2.75v5" />
      <path d="M5.75 7.75h12.5v3a6.25 6.25 0 0 1-6.25 6.25A6.25 6.25 0 0 1 5.75 10.75v-3Z" />
      <path d="M12 17v4.25" />
    </Svg>
  )
}

export function IconBulb({ className }: IconProps) {
  return (
    <Svg className={className}>
      <path d="M12 2.75a6.25 6.25 0 0 0-3.6 11.36V16.5h7.2v-2.39A6.25 6.25 0 0 0 12 2.75Z" />
      <path d="M9.6 19.25h4.8M10.4 21.25h3.2" />
    </Svg>
  )
}

export function IconGrid({ className }: IconProps) {
  return (
    <Svg className={className}>
      <rect x="2.75" y="2.75" width="7.5" height="7.5" />
      <rect x="13.75" y="2.75" width="7.5" height="7.5" />
      <rect x="2.75" y="13.75" width="7.5" height="7.5" />
      <rect x="13.75" y="13.75" width="7.5" height="7.5" />
    </Svg>
  )
}

export function IconCast({ className }: IconProps) {
  return (
    <Svg className={className}>
      <rect x="2.75" y="4.75" width="18.5" height="12.5" />
      <path d="M6.5 20.25a3.75 3.75 0 0 0-3.75-3.75M10.5 20.25A7.75 7.75 0 0 0 2.75 12.5" />
    </Svg>
  )
}

export function IconLayers({ className }: IconProps) {
  return (
    <Svg className={className}>
      <path d="M12 2.75L2.75 7.5 12 12.25 21.25 7.5 12 2.75Z" />
      <path d="M2.75 12.5L12 17.25l9.25-4.75M2.75 17.25L12 22l9.25-4.75" />
    </Svg>
  )
}

export function IconTerminal({ className }: IconProps) {
  return (
    <Svg className={className}>
      <rect x="2.75" y="3.75" width="18.5" height="16.5" />
      <path d="M6.75 9l3 2.75-3 2.75M12.75 15.25h4.5" />
    </Svg>
  )
}

export function IconGithub({ className }: IconProps) {
  return (
    <svg
      viewBox="0 0 24 24"
      fill="currentColor"
      aria-hidden="true"
      className={className}
    >
      <path d="M12 1.5a10.5 10.5 0 0 0-3.32 20.47c.53.1.72-.23.72-.5v-1.96c-2.92.63-3.54-1.25-3.54-1.25-.48-1.21-1.17-1.54-1.17-1.54-.95-.65.07-.64.07-.64 1.06.07 1.61 1.09 1.61 1.09.94 1.6 2.46 1.14 3.06.87.1-.68.37-1.14.67-1.4-2.33-.27-4.78-1.17-4.78-5.19 0-1.15.41-2.08 1.08-2.82-.11-.27-.47-1.34.1-2.79 0 0 .88-.28 2.89 1.08a10 10 0 0 1 5.26 0c2-1.36 2.88-1.08 2.88-1.08.58 1.45.22 2.52.11 2.79.68.74 1.08 1.67 1.08 2.82 0 4.03-2.45 4.92-4.79 5.18.38.33.72.97.72 1.96v2.9c0 .28.19.61.73.5A10.5 10.5 0 0 0 12 1.5Z" />
    </svg>
  )
}

export function IconCopy({ className }: IconProps) {
  return (
    <Svg className={className}>
      <rect x="8.75" y="8.75" width="12.5" height="12.5" />
      <path d="M15.25 5.75h-12v12.5" />
    </Svg>
  )
}

export function IconDot({ className }: IconProps) {
  return (
    <svg viewBox="0 0 24 24" aria-hidden="true" className={className}>
      <circle cx="12" cy="12" r="4.5" fill="currentColor" />
    </svg>
  )
}

export function IconArrow({ className }: IconProps) {
  return (
    <Svg className={className}>
      <path d="M4.75 12h14M13.5 6.75L18.75 12l-5.25 5.25" />
    </Svg>
  )
}

export function IconLaptop({ className }: IconProps) {
  return (
    <Svg className={className}>
      <rect x="4.75" y="4.75" width="14.5" height="10.5" />
      <path d="M1.75 19.25h20.5" />
    </Svg>
  )
}

export function IconBell({ className }: IconProps) {
  return (
    <Svg className={className}>
      <path d="M6.25 16.75v-6.25a5.75 5.75 0 0 1 11.5 0v6.25" />
      <path d="M3.75 16.75h16.5M10.25 20.25h3.5" />
    </Svg>
  )
}

export function IconPower({ className }: IconProps) {
  return (
    <Svg className={className}>
      <path d="M12 2.75v8.5" />
      <path d="M7.4 6.4a7.25 7.25 0 1 0 9.2 0" />
    </Svg>
  )
}
