/**
 * Die Wortmarke der App als Zeichnung: drei Bildschirme, der mittlere mit
 * Zahnrad. Dasselbe Motiv wie assets/kanshi_gui.png, nur auf Strichstärke 1.5
 * heruntergebrochen, damit es bei 20px noch lesbar ist.
 */
export function Mark({ className = '' }: { className?: string }) {
  return (
    <svg
      viewBox="0 0 24 24"
      fill="none"
      aria-hidden="true"
      className={className}
      strokeLinecap="square"
      strokeLinejoin="miter"
    >
      {/* Seitliche Bildschirme, leicht kleiner — die Staffelung ist das, was
          das Motiv auf einen Blick als „mehrere Monitore" lesbar macht. */}
      <rect
        x="0.75"
        y="6.75"
        width="5.5"
        height="6"
        stroke="currentColor"
        strokeWidth="1.5"
        opacity="0.55"
      />
      <rect
        x="17.75"
        y="6.75"
        width="5.5"
        height="6"
        stroke="currentColor"
        strokeWidth="1.5"
        opacity="0.55"
      />
      {/* Der mittlere Bildschirm trägt das Zahnrad. */}
      <rect
        x="7.75"
        y="3.75"
        width="8.5"
        height="9.5"
        stroke="currentColor"
        strokeWidth="1.5"
      />
      <circle cx="12" cy="8.5" r="1.6" stroke="currentColor" strokeWidth="1.5" />
      <path
        d="M12 4.9v1.2M12 10.9v1.2M8.6 8.5h1.2M14.2 8.5h1.2"
        stroke="currentColor"
        strokeWidth="1.5"
      />
      {/* Fuß und Tastatur. */}
      <path
        d="M12 13.25v2.25M8.5 15.5h7"
        stroke="currentColor"
        strokeWidth="1.5"
      />
      <path
        d="M5.5 18.5h13"
        stroke="currentColor"
        strokeWidth="1.5"
        opacity="0.55"
      />
    </svg>
  )
}
