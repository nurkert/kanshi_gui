# Changelog

## 2.5.0

kanshi_gui is in maintenance mode from this release on: it keeps getting
fixes, and new work on screens under sway happens in
[Sway Things](https://sway-things.org). This release brings what was learned
there back here. On Hyprland, niri, Wayfire and other wlroots compositors
kanshi_gui remains the tool. On sway, Advanced says so in one quiet line.

### Added

- **Packages for every distribution.** Each release now carries a `.deb`, an
  `.rpm` (Fedora, openSUSE), an AppImage and a `.tar.gz` with an install
  script, for x86_64 and arm64, with a `SHA256SUMS` file. A `Makefile` builds
  and installs from source: `make && sudo make install`. The `.deb` keeps
  its name, so the APT repository goes on as before. The AppImage copies the
  workspace helper and the mirror launcher out to `~/.local/bin` with
  `--install-helpers`, because kanshi runs those from its config while the
  app is closed. Asked for in #27.

- **A screen alone comes back on.** A docked setup that switches the laptop
  panel off left it off when the dock went: no profile matched the panel on
  its own, so kanshi did nothing, and the session had no screen. The config
  now ends with a fallback profile for every screen of your setups that has
  no single-screen setup of its own, which switches it on when it is the only
  one connected. On by default, on every compositor; Advanced → Unknown
  desks.

- **A new screen asks once.** On sway, with the helper installed: plug a
  screen you have not set up into a desk you have, and one notification
  asks whether it shows the same picture or extends the desktop. The answer
  becomes a setup of its own in the kanshi config, so the next time kanshi
  applies it without asking — the mirror is started the way the app starts
  one, out of the pointer's reach. Nothing changes without an answer, the
  question is asked once per plug-in, and the app's own window takes over
  while it is open. If kanshi cannot apply the new setup, the file goes back
  to what it was. Needs `notify-send` with action buttons, `wl-mirror` and
  `kanshictl`. On by default; Advanced → Unknown desks.

- **The config says what the workspaces come to.** Each profile carries
  plain comment lines above the line that places them:

      # Workspaces 1 to 9: round robin, left to right
      #   1 4 7 on "eDP-1"
      #   2 5 8 on "Samsung Electric Company S34J55x H4LR500240"

### Changed

- **With the helper on, one line places the workspaces.** A profile used to
  carry nine `exec swaymsg workspace N output …` lines and the helper line
  beside them. It now carries `exec kanshi-gui-workspaced --from-kanshi`
  alone, and the helper does it the way Sway Things does:
  - Each workspace is declared with its own screen first and the others
    after it, for the screens that are on. One whose screen goes away moves
    to the next and comes back when the screen returns.
  - Only workspaces that are open and stand elsewhere are moved, in one
    message to sway. Every screen is handed back the workspace it showed,
    the focus goes back to where it was, and a screen that sway left showing
    another screen's empty workspace switches to one of its own. The old
    walk focused all nine numbers in turn, which created and destroyed
    workspaces nobody had open.
  - sway keeps the first screens it was told for a workspace until it reads
    its config again, so the desk a session started at went on deciding
    where a workspace opened at every desk after it. The helper notes what
    it told sway, and reloads sway when an older declaration would lead a
    workspace to the wrong screen — then has kanshi put the screens back. At
    most three times a minute, only where `kanshictl` is there to put the
    screens back, and `"workspaceReloadsSway": false` in
    `~/.config/kanshi-gui/settings.json` switches it off. A reload runs the
    `exec_always` lines of your sway config again.
  - The app asks the helper for a pass (`--once --move`) instead of placing
    the workspaces itself beside it.

  A config written by an earlier version keeps working as it did until the
  app has saved it once; the helper recognises the old lines and keeps to
  them. Without the helper nothing changes: the nine lines stay.

### Fixed

- **On compositors other than sway, a second save dropped what the app
  notes about your screens.** The `# kanshi_gui:port` and `# kanshi_gui:edid`
  lines of a profile with no `exec` line after them were written by the
  first save and lost at the next, and with them the link between a screen
  and its connector across ports.

- **Without the helper, each profile named only its own screens for a
  workspace** once the config existed, although the lists are meant to span
  every setup. That is the shape sway keeps for the whole session after the
  first dock.

## 2.4.1

### Fixed

- **Picking a refresh rate on wlroots compositors (Wayfire, river, labwc)
  could fail with "unknown mode".** A mode that the screen reports as
  143.996 Hz was sent to `wlr-randr` as "144", which names no mode. The exact
  value is sent now. The resolution list also shows 119.88 Hz and 120 Hz as
  two entries instead of two identical-looking "120 Hz" lines.

## 2.4.0

### Added

- **The laptop lid can switch the built-in screen off.** Advanced → Lid,
  off by default and only offered on a laptop running sway. kanshi cannot
  do this on its own: it picks a profile from the screens that are
  connected, and closing the lid disconnects nothing, so the dark panel kept
  its place in the layout, its workspaces and the pointer's way onto it.
  - With the lid closed, the panel is switched off while another screen is
    on, and sway moves its workspaces over. Opening the lid switches it back
    on. Only what the lid switched off comes back: a panel your setup itself
    switches off stays off.
  - A lid closed with no other screen leaves the panel on, so the session is
    never left without a screen. A panel mirrored onto a projector stays on
    too, or the projector would show nothing.
  - Switching it on shows two `bindswitch lid:…` lines and the sway config
    they go into, adds them, and binds them in the running sway. A lid
    binding you already have is named, because the new lines take its
    place. Switching it off takes the lines out again and switches the panel
    back on.
  - Every kanshi profile carries `exec kanshi-gui-workspaced --lid` (or the
    workspace helper's line, which now does the lid first). That covers the
    case a sway binding cannot: a screen plugged in, or a save in the app,
    with the lid already closed — kanshi re-applies its profile and switches
    the panel back on.
  - `kanshi-gui-workspaced --lid closed --dry-run` prints what it would do.
    Decisions go to `journalctl --user -t kanshi-gui-workspaced`.

### Fixed

- **A screen that is connected but switched off no longer gets
  workspaces.** The workspace plan, the app's own repair and the helper all
  counted it as there, and sent moves sway refused, then retried them.
- **A switched-off screen is no longer reported as moved.** Its position in
  sway's answer is meaningless, and "re-apply" on that report switched it
  back on — with automatic re-apply, over and over.

## 2.3.8

### Fixed

- **Switching a screen off always said "status unchanged".** The app sent
  the command, then read the outputs back once, straight away, and only
  believed a screen that was still listed and marked off. Three things broke
  that check:
  - The read itself could fail. The error was swallowed, the old list kept,
    and the check read "still on" from it. It now tells you the outputs
    could not be read back, and why.
  - Some compositors take a moment to report the change, and some stop
    listing an output once it is off. The app now asks again a few times,
    over about a second and a half, and counts an output that has left the
    list as off. A screen that has dropped out of the list can be switched
    back on.
  - On Sway, a non-desktop output such as a VR headset has no modes and no
    position, and parsing it failed every read. Such outputs are skipped
    now.

  When the compositor really does ignore the command, the message names the
  backend and the state it still reports.

## 2.3.7

### Added

- **Mirroring has settings of its own.** Advanced → Mirroring. "Kept up" is
  the mirror as before: saved with the setup, back after a reboot or a
  redock, restarted if it closes. "Just open it" starts wl-mirror on the
  other screen and leaves it alone — nothing is saved, nothing is restarted,
  no workspace is made for it, and closing the window ends it. It opens
  fullscreen on the destination, or, with Fullscreen off, as an ordinary
  window there. The scaling (Fit, Fill, Exact) was a setting without a
  control until now; it is in the same place.

### Fixed

- **Rotating from the settings under the canvas turned the screen but not
  its tile.** The tile kept its old shape, and a right-click afterwards
  turned it relative to that wrong shape, so the picture and the desk
  disagreed. Both ways of rotating now share one rule.

- **Dragging or right-clicking a tile quietly dropped part of it.** The tile
  was rebuilt field by field and lost its display identity, its mirror and
  its workspace rank on the way.

- **Switching workspace placement off left the helper service running.** It
  had nothing to do, and stayed behind after the window closed. Switching
  placement off now stops it and takes its line out of the kanshi config;
  a helper left enabled while placement is off is stopped at startup.

- **Long display names were cut through the middle of a line.** The tile
  now drops the region and legal form a display's maker name carries
  ("InfoVision Optoelectronics (Kunshan) Co. Ltd" becomes "InfoVision
  Optoelectronics") and shows only as many lines as fit, ending in "…".

## 2.3.6

### Added

- **kanshi places the workspaces itself when the helper is on.** kanshi runs
  a profile's `exec` lines once the compositor has confirmed every output —
  the moment the helper service has had to guess at with a settle timer
  after a dock. With "Keep this up with the app closed" switched on, every
  profile now also carries `exec kanshi-gui-workspaced --from-kanshi`. That
  run places the workspaces once and exits, and moves open ones only when
  the screens changed since its last run: kanshi also runs exec lines on
  every `kanshictl reload`, which the app sends after each save, and a save
  must not rearrange a desk. The line talks to sway's socket, so display
  names with brackets — which break any exec line that goes through the
  shell — are no problem here. The service keeps running beside it for this
  release; both take the same lock, so the second one finds the desk already
  right. What it did: `journalctl --user -t kanshi-gui-workspaced`.

- **"kanshi isn't running" says what to do about it.** The line used to
  open the general tips, which do not mention kanshi. It now opens a dialog
  that looks at what is set up to start kanshi — `exec` lines in the sway
  config and everything it includes, and a `kanshi.service` user unit — and
  offers the one step that fits: install it, start it, or add the lines that
  start it with sway. The lines are shown before anything is written, and
  appended at the end of the file (through a symlink, if the config is one)
  without touching the rest. Two things that both start kanshi are pointed
  out, since two copies apply profiles over each other.

### Fixed

- **Re-applying a profile restarted kanshi where a reload would have done.**
  Without `kanshictl` (Debian bookworm packages kanshi without it) the
  reload chain went straight to killing and restarting kanshi, which
  flickers every screen. kanshi 1.3 and later reload on `SIGHUP`, so that is
  tried first; kanshi 1.1 and 1.2 have no handler and are ended by the
  signal, which the chain notices and restarts, as before.

- **Two comments claimed the opposite of what kanshi does.** A kanshi started
  from the sway config does open its control socket (`kanshictl status`
  answers it on kanshi 1.9), and `kanshictl reload` does run every `exec`
  line again. Neither changed behaviour, but both would have misled the next
  change.

## 2.3.5

### Fixed

- **Mirroring two external screens left the copy on the wrong screen and
  the workspaces in disarray.** Tried at a docked desk: the left screen was
  to show the middle one. It showed an empty workspace "10" instead, the copy
  sat fullscreen on a workspace nobody was looking at, and the workspace
  placement fell apart around it.

  Root cause, from the helper's journal: wl-mirror's window lands on
  whatever workspace the destination has, sway had numbered that fresh
  workspace with the lowest free digit (4), the workspace rule assigns 4 to
  the laptop, and the next repair walk moved workspace 4 to the laptop with
  the mirror inside it. Two automations shared the destination's workspaces
  and neither knew about the other. Three things change that, at the root:

  The mirror gets a workspace of its own, named after what it shows
  (`⇄ DP-5`), created and shown on the destination before wl-mirror starts.
  Repairs and bindings only ever touch workspaces 1 to 9; a named one is
  outside everything that moves numbers. Evacuation and the "is the
  destination clear" check leave it alone.

  The watchdog checks the window's screen as well as its fullscreen state,
  and brings a window that was carried off back to its destination.

  The helper no longer reads the app's own repair — five workspaces moved in
  one second — as five decisions by the user. Moves that arrive while an
  apply holds the lock are software's, and its log now says where a
  hand-moved workspace went and where the rule wanted it.

- **The launcher was installed and never used.** The exec line for a mirror
  still called `wl-mirror` directly, so every kanshi reload started a second
  one. The launcher probe ran after the config writer had been handed its
  options; the writer now learns the result. The line is rewritten on the
  next save of the setup.

## 2.3.4

2.3.3 was tagged with everything below except the last two fixes and was
never published: the release pipeline died before building anything (see the
last item). The tag is gone; this is the release.

### Fixed

- **A mirror that switched itself off within minutes, and showed the wrong
  way round to begin with.** Reported from a talk: the laptop was to be
  mirrored onto a television so the room could follow a VM. The picture on
  the laptop was tiny, the pointer kept getting lost off the bottom-right
  corner, and after five minutes at most the mirror was gone and the two
  screens were separate again.

  Three things, all in the app.

  The direction was inverted. Dropping the laptop's tile on the television's
  asked "Mirror eDP-1 onto DP-1?", and that made the *laptop* the copy: every
  workspace went to the television, and the laptop showed the television's
  desktop shrunk to fit. The config from that day says so:
  `# kanshi_gui:mirror 'eDP-1'='DP-1'`. The drop now asks which screen should
  show the other, with the built-in panel proposed as the source; the tile
  menu offers both directions by name ("Show this screen on…", "Show another
  screen here…"); and the Mirror preset copies the built-in panel rather than
  whichever screen happened to be leftmost.

  The mirror was killed by its own backup. kanshi runs every `exec` line of a
  profile again on each reload, and the config carried a bare
  `exec wl-mirror …` line, so each reload started a second wl-mirror on the
  same output. Measured on sway 1.12: the newer window takes the fullscreen
  slot, the older one is demoted to a tiled window, and when the newer one is
  removed the survivor stays tiled — a 640 px wide box with the other
  screen's picture in it. Reloads happen on every edit, so the mirror lasted
  as long as the user left the app alone. The line now goes through
  `kanshi-gui-mirror`, a launcher shipped with the package that starts
  nothing when a wl-mirror already targets the destination (the guard cannot
  be written into the config line itself: kanshi hands exec lines to the
  shell with `||` and `|` bare). The runner also relaunches its own process
  whenever it finds a duplicate next to it, and while a mirror is up the app
  checks every four seconds that wl-mirror's window is still fullscreen and
  puts it back when it is not.

  The pointer could wander onto the copy. A mirror destination was applied
  flush against its source, so the pointer slid over to a screen that shows
  someone else's picture, took focus with it, and the next keystroke went
  nowhere visible. The destination is now applied two thousand logical
  pixels to the right of the independent screens; wlroots moves the pointer
  to the closest point of the layout, so it stays where the user can see it.
  The canvas keeps the screen's real position, and releasing the mirror puts
  a screen that was read back detached next to the others again.

  A mirror whose wl-mirror keeps exiting is now named in the screen's
  properties strip, with a Retry.

- **Two reviews of the above, folded in.** The runner waits for its own
  process's pid before judging the process table by it, so a second start in
  the moment after a spawn no longer kills the child it just started; a stop
  that lands while a relaunch is mid-flight wins, and nothing is spawned
  untracked; a late pid answer from a replaced process cannot overwrite its
  successor's. The fullscreen watch follows the runner's own changes too, so
  it ends when a mirror dies on its own and never starts after the app has
  shut it down. A screen that is already feeding a copy cannot be made a copy
  itself (a chain wl-mirror would not follow), in the menu and in the
  controller. The launcher escapes the connector name before it goes into
  `pgrep`'s pattern, checks the source as well as the destination, and
  replaces a stale mirror onto the destination instead of leaving it. The
  in-place save recognises the launcher line as its own, so repeated saves do
  not stack copies of it, and the parser reads it back when the annotation
  is missing. The workspace-position menu no longer counts a mirror
  destination as a screen that could own workspaces.

- **The workspace helper says what it decides, and checks that a repair
  took.** Reported as "it silently stopped working": for a week every dock
  put the workspaces where the setting says, then it did not, and
  `journalctl --user -u kanshi-gui-workspaces` had nothing to say, because
  the helper only spoke when started with `-v`. It now logs every decision
  by default (one line per dock, reload or correction; `-q` silences it).
  And a repair is a chain of `move workspace to output X`, which sway drops
  for a screen it has not switched on yet — exactly where a dock is a second
  and a half in, while kanshi is still setting modes. The helper now looks
  at the desk three seconds after a repair, says which workspace is still on
  the wrong screen, and repairs once more, at most twice per placement.

- **Release pipeline: bullseye's security repository is gone from the
  mirrors.** Debian 11 left LTS on 2026-08-31 and its `.deb` files under
  `bullseye-security` were removed from deb.debian.org while the index was
  left behind, expired. The build container could not install git. The
  container now uses the snapshot.debian.org sources its image was built
  from, which never move.

### Changed

- **Dragging a screen keeps it on top, and shows the mirror before the
  drop.** A screen picked up from the left used to slide under the ones to
  its right, so dropping it onto one of them to mirror meant aiming at a tile
  you could no longer see. The dragged tile now paints above every other. And
  once it covers another screen far enough that a drop would mirror, it
  takes that screen's place and shape in the mirror colour, with "Drop to
  mirror" on it — the move there and back is animated; ordinary dragging is
  not, because a tile that eases towards the pointer feels towed.

## 2.3.2

### Fixed

- **A repair left two of three screens showing empty workspaces.** Reported
  after a reboot at a docked desk: the screens came up on 1, 8 and 9 — or
  thereabouts — with every open window hidden behind the two blank ones, and
  pressing `$mod+2` and `$mod+3` put it right in a second.

  The repair chain puts each workspace on the screen the setup says it belongs
  to, and it does that by focusing the workspace and moving it, because
  focusing is the only way sway will relocate one. A screen shows whichever of
  its workspaces was focused last, so the walk also decides what every screen
  is left displaying — and walking 1 to 9 in order left each screen on the
  *highest* number it owns. Those are the numbers nobody has anything open on.
  Only the screen the trailing hand-back focus happened to land on came out
  right, which is exactly the "one screen fine, the other two blank" in the
  report.

  Measured on sway 1.12, three screens, the interleaved rule:

  ```text
  ascending  1..9, then focus 3  ->  eDP-1: 7   DP-1: 8   HDMI-A-2: 3
  descending 9..1, then focus 3  ->  eDP-1: 1   DP-1: 2   HDMI-A-2: 3
  ```

  The walk now runs from the highest number down. Empty high workspaces are
  garbage-collected as it passes them, so every screen is left on the lowest
  number it owns — which is where the windows are. Nothing else changed: the
  moves place each workspace independently of the others, so their order has
  never meant anything to where a workspace ends up, only to what is left on
  screen afterwards. A workspace with windows on it is still never collected,
  a workspace stranded on the wrong screen is still brought home, and passing
  a workspace to hand focus back to still has the last word.

## 2.3.1

### Fixed

- **A rotated screen came back upside down after every reboot.** Reported from
  a home-office dock: the portrait panel on the right stood on its head at
  every login, was righted by hand in the GUI, and was on its head again the
  next day.

  Sway and kanshi call the same orientation different names, and the app never
  translated. Measured on sway 1.12 with the panel in question:

  ```text
  swaymsg output HDMI-A-2 transform 270   ->  get_outputs reports 270
  wlr-randr --output HDMI-A-2 -t 270      ->  get_outputs reports  90
  kanshi config `transform 270`           ->  get_outputs reports  90
  ```

  Sway's own `output … transform` command is the outlier. Everything speaking
  the wlr-output-management protocol — kanshi, `wlr-randr` — means the opposite
  by `90` and `270`; `normal` and `180` are their own inverse and were never
  affected.

  The app read the rotation off sway's IPC and wrote that number straight into
  the config. Live preview through `swaymsg` was therefore right and the saved
  file wrong, by exactly 180°, and nothing could see it: the GUI read the same
  wrong number back out of the file, agreed with itself, and reported no drift.
  Rotating the screen in the GUI applied the right thing and saved the wrong
  thing again, which is why the fix never survived a reboot.

  Rotation is now stored in the wlr-output-management sense — a kanshi config's
  `transform` keyword is defined by kanshi, so a hand-written file has to be
  read the way kanshi will execute it — and the sway backend is the single
  place that converts, on the way in and on the way out. The `wlr-randr`
  backend, the config writer and the config parser pass the number through
  untouched. See `lib/domain/output_transform.dart`.

### Changed

- **Existing configs are repaired once, on launch.** A file written by an
  earlier release carries sway's names, so `90` and `270` are swapped back in
  every profile that carries this app's `# kanshi_gui:` annotations, and the
  file is stamped `# kanshi_gui:transform wlr-output-management` so it is never
  done twice. Profiles nobody but the user wrote are left exactly as they are —
  they always meant kanshi's names.

  Only a file that actually holds a rotated output is written to; opening the
  app against a config with nothing rotated still touches no disk. When
  something did flip, `kanshictl reload` follows, because the screens on the
  desk are now standing the way the file no longer asks for — the same
  self-healing the workspace pass at launch already does, out of the user's own
  file.

## 2.3.0

### Fixed

- **A saved setup could be re-pointed at a different room, and its identity
  overwritten.** Reported from the desk it happened on: the app insisted the
  user was at "Office - Titan Rain" while those screens were standing two doors
  away.

  `OutputMatcher.strength` ranks evidence — EDID descriptor, then connector
  name, then display label — but when two recorded descriptors *disagreed* it
  fell through to the connector instead of stopping. So a saved office whose
  two Samsung panels were recorded down to their EDID serials met a different
  dock, in a different room, holding two panels of the same model — different
  units — and that dock handed out the same connector names, `DP-4` and `DP-5`.
  Different serials, same ports, declared the same screens.

  Everything followed. The saved setup was applied to the room the user was
  actually in, and re-hydration wrote the observed identity back, overwriting
  the recorded serials with the new panels'. The setup for the other room was
  gone, unrecoverably, from one coincidence of port naming — and the config
  backups only go back to after the damage.

  Two descriptors that disagree now END the question. They are proof of two
  different screens, and no weaker signal is allowed to argue with proof. A
  connector name is the one piece of evidence `kanshi(5)` explicitly warns
  about; letting it speak over a recorded EDID inverted the whole strength
  order the function exists to express. Entries that never recorded a
  descriptor, and live outputs that report none, still match by port — that is
  the migration path, and it is unchanged.

- **Every workspace was born on the laptop panel after docking.** Reported as
  "workspace 2 always ends up on the third monitor on the far right, and the
  middle screen only ever gets workspace 8".

  Nothing was wrong with the config file. Measured against sway 1.12:
  `workspace N output X` **appends** to a workspace's output list and never
  clears it, and `workspace_get_initial_output` takes the **first** entry that
  resolves to a connected screen. Declare `workspace 5 output A`, then
  `workspace 5 output B`, then create workspace 5 — it is born on A. So boot
  undocked, kanshi activates the laptop-only setup and binds all nine
  workspaces to the panel; dock, kanshi switches setups and binds them to the
  external screens *behind* an entry that is still connected. Every workspace
  opened from then on lands on the laptop, for the rest of the session, and
  re-declaring is a silent no-op.

  Every binding now names **every screen that workspace could live on**, across
  all remembered setups, narrowest reach first — `workspace 2 output "middle"
  "panel"`. sway takes the first one that is plugged in, and because the list
  does not depend on what is connected, appending it again is a no-op instead
  of a trap. Verified on real sway: declared while a screen is unplugged, a
  workspace created after it appears still lands on it.

  The order is by reach and not by setup size, and that distinction is not
  cosmetic — it shipped the other way round for an hour and reintroduced the
  bug one layer up. A screen present at every desk makes every entry after it
  unreachable, so it has to go last.

- **The helper puts one workspace right when you switch to it.** The
  declarations cannot be correct for every desk at once — two setups with
  nested screens that disagree about one workspace each need to precede the
  other — and a session that started before this version has stale bindings in
  it that nothing short of logging out can clear. So when a workspace is
  focused on a screen the setup does not put it on, the helper sends exactly
  one `move workspace to output`, on the workspace already in front of the
  user.

  This is not the 2.1.4 behaviour returning. That reacted to a workspace being
  *born* by running the whole nine-step focus-and-move chain, and every step
  fed the next. Measured on sway 1.12: a bare `move workspace to output` emits
  `move`, an `empty`, and an `init` for the workspace sway auto-creates on the
  screen just vacated — and **not** a `focus`. The one event class it answers
  is the one class its own command cannot produce. Guarded further by a cached
  plan (no disk, no `swaymsg`, per event), a newest-focus-only rule so a repair
  chain's own nine focus events are ignored, a ten-second per-workspace
  cooldown, a separate ceiling, and the shared apply lock. Measured on a real
  desk: 200 workspace switches in a burst cost 0.11 s of CPU and produced zero
  commands.

- **The dashed drift ghosts were painted outside the canvas that fits them.**
  The ghosts show where a screen actually is when that disagrees with the
  setup, and they use the canvas projection — but were not part of what it
  fitted. With a setup describing a desk at x=0 while the screens were at
  x=10769, every ghost landed thousands of units past the right edge: yellow
  dashes trailing off the canvas and tiles shoved to one side of it. The fit
  now includes them, so tile and ghost are legible as the pair they are.

- **Grabbing a tile re-projected the whole canvas under the cursor.** The drag
  pin froze the fit against the tile cluster only, so on a drifted layout the
  ghosts were in the idle fit and out of the dragging one. Measured: the tile
  jumped from 121 px wide to 800 px the instant the pointer went down. Which is
  the other side of "it fixed itself after a lot of dragging".

- **A `scale 0` in a hand-edited config blanked the canvas while dragging.**
  `computeDisplay` has guarded that division since 2.0.0; `boundingBox` — which
  is what a drag pins to — divided anyway, so the offsets came out `-Infinity`
  and every tile was drawn nowhere.

- **Refreshing at an unrecognised desk showed someone else's setup.** Re-reading
  the config drops the in-memory capture of a desk nothing describes, and the
  loader then falls back to whatever setup happens to be first in the file —
  tiles for screens that are not plugged in, and a dashed ghost for the one
  that is. `reloadOnly`, `reloadAndApply` and the layout auto-revert now
  re-capture what is actually there, exactly as launching does.

- Opening the app rewrites a config still carrying one-screen-per-workspace
  bindings. Detected by the setups disagreeing with each other rather than by
  counting targets, so a config that is already right is never rewritten.

- The helper's own dock-repair chain was the last path still declaring one
  screen per workspace: the chain's first half IS a declaration, and it did not
  carry the preference list. It ran on every dock — the exact moment the trap
  is set.

- A correction during a dock answered from the previous desk's plan, dragging
  workspaces back onto the screen just unplugged. Corrections are held for the
  whole settle window now.

- Moving a workspace yourself is respected: the helper stops placing that one
  for the rest of the session. It tells its own moves, sway's hotplug
  relocations and the app's repair chain apart from a real decision by only
  counting moves that land a workspace somewhere the plan does *not* put it —
  a first pass counted sway's own dock relocation as the user's and stood down
  from a workspace nobody had touched.

- Switching setups left the previous one's drift comparison in place, so
  clicking through saved setups at a desk the app got wrong showed each of them
  without ghosts — an arrangement that might have nothing to do with the
  screens in front of you, presented as if it fitted.

- A launch where the compositor reports no outputs at all — `swaymsg` not up
  yet, the socket busy — captured a setup with no screens in it, made it
  active, and put an empty canvas over the profile that had just loaded
  correctly. A desk whose screens are all switched *off* is still that desk and
  is unaffected.

### Changed

- The fake sway the helper's tests run against now models sway's append-only,
  first-resolving workspace bindings, and answers a focus and a move with the
  events each really produces. It could not previously express the bug above;
  now a test reproduces it.

### Fixed (found by review, after the fixes above)

- **The helper could go silent for a whole session.** The file watcher and the
  hotplug path shared one debounce timer. A settings write landing inside the
  1.5 s dock settle cancelled the replan — and the replan is what clears the
  flag holding corrections back, so it stayed held and nothing was ever put
  right again. Two timers now, and the flag is cleared when a session ends.
  Reproduced and re-checked against a real sway.

- A move the helper sent that never reached the compositor left its "this one
  was mine" mark set, and the next genuine move of that workspace was swallowed
  as ours. The mark now expires after three seconds.

- The "you moved this yourself" memory was keyed on the setup's *name*. The app
  can change where a workspace belongs without renaming anything, so its own
  repair chain moving that workspace to its new screen looked like a decision
  by the user — and the helper stopped placing it. Keyed on the placement now.

- `findBestProfileSuggestion` still scored a connector-name hit as a perfect
  match and never looked at the recorded EDID, so the room `profileMatchInfo`
  had just refused could still be offered as the setup to switch to.

- A saved screen whose serial the compositor once reported as `Unknown` was
  treated as a *different* display once a real serial appeared — both
  descriptors non-empty, so the connector fallback was refused and the setup
  was dropped. That case is now a label-strength match: the same display
  introducing itself properly, ranked below anything that can prove more.

- Deduplicating a screen proposed by several setups kept the first proposer's
  size, which is what the ordering tie-break reads — so a one-screen fallback
  could sort ahead of the desk that actually needs the screen. The largest
  proposer's size wins.

### Known

- Two remembered setups where one's screens are a subset of the other's **and
  they share at least two screens** cannot both get their way from one
  declaration: each needs its answer to precede the other's. Measured, four of
  the nine numbers come out wrong at one of the two desks, and the tie-break
  decides which desk carries them — the larger one wins, so the smaller pays.
  Reversing it moves the same four rather than removing any.

  A setup nested inside another sharing exactly ONE screen — the laptop-only
  fallback inside a docked desk, the common shape and the one this was reported
  from — comes out right at both, all nine, measured on the config it was found
  on.

  The background helper closes the residue: it moves the workspace when you
  switch to it. The helper is opt-in and ships switched off, so without it
  those numbers stay where sway put them until the app is next opened, which
  runs the same repair for workspaces that already exist.

- A setup's hand-made workspace map is stored against connector names, so
  plugging the same screens into a different dock — new port names — drops it
  back to the pattern. Only affects "my own"; the rules are unaffected.

### Verified

- `swaymsg reload` **does** discard sway's accumulated workspace bindings —
  recorded as unverified in 2.2.0, now measured. It is still not usable as a
  repair: the same measurement shows it **also throws away every output
  position and scale the compositor was given over IPC** and re-arranges the
  desk from scratch. Curing a workspace binding by scrambling the monitors is
  not a cure, and nothing in the app calls it.

## 2.2.0

### Added

- **The test that was missing.** Seven hundred tests did not catch the helper
  feeding itself, and none of them could have: every one asserted on the
  strings the code produced, and that bug lived in what the compositor did
  with them afterwards. The deciding half of the helper now sits behind a
  small interface, and the tests drive it with a **sway that answers commands
  with the events the real one answers them with** — the exact churn captured
  from the incident. The assertions are on the only thing that matters for
  this class of bug: how many commands come back out.

  Proven to work by putting the old behaviour back: three tests fail, the loud
  one being *"one hotplug produces one command, not a storm"*. This is the
  same discipline the kanshi quoting harness uses, and for the same reason —
  twice now, a serious bug has hidden behind tests that checked what the code
  said instead of what the world did with it.

### Fixed

- **The app took your screen away too.** The repair pass walked the workspaces
  and left you on workspace 1. The helper was taught to hand focus back in
  2.1.5; the app was not, so opening the window while working on workspace 6
  moved you to 1 for no visible reason.

- **Two helpers could run at once**, each answering the same events with its
  own idea of the right moment. A second one now steps aside.

- **The app and the helper could walk the workspaces at the same time.** A
  hotplug while the window was open had both doing it, and two interleaved
  walks end wherever the last one happened to land. Both now take the same
  advisory lock and whoever arrives second leaves it to the first — they are
  on their way to the same end state anyway. Locking failures are ignored on
  purpose: it is an optimisation, not a correctness requirement.

## 2.1.6

### Fixed

- **The helper advertised something it no longer does.** Its `--help` and the
  switch in the app both promised placement "as each workspace opens" — the
  behaviour removed in 2.1.4 because it fed itself. Text that describes a
  feature which is gone is worse than no text.

- **The tie-break between two setups for the same screens never worked.** The
  helper compared `~/.current_kanshi_profile` literally against the setup
  name, but that file is written by a shell `echo`, so a name a shell cannot
  be trusted with goes in reduced to its printable part. Anyone whose setup is
  named with an apostrophe had a tie-break that silently did nothing. Both
  sides are now reduced the same way before comparing.

- **A kanshi config in a custom location was not watched.** The helper honours
  the path in `settings.json` when it reads, but only ever watched the default
  directory — so an edit there was noticed on the next hotplug and not before.

- **An event the helper does not understand no longer means "rearrange the
  desk".** It replanned on anything without a `current` field; now it replans
  only on the two shapes sway actually sends. A future sway release, or one
  corrupt line, should mean *do nothing*.

## 2.1.5

### Fixed

- **The helper no longer takes your screen away.** Relocating a workspace in
  sway means focusing it — there is no other way — so the repair pass walked
  workspaces 1 to 9 in turn and then left you on workspace 1. Removing the
  runaway loop in 2.1.4 removed the *trigger* for that walk but not the walk
  itself: it still ran whenever the live layout disagreed with the plan, from
  a background service, while you were working.

  It now needs both a reason and permission. The layout has to actually
  disagree, **and** the trigger has to be one where a flicker is expected
  anyway — a screen being plugged in. A settings change, a config rewrite or
  the service simply starting never move anything that is already open; they
  only say where things belong from now on. And when it does run, it hands
  focus back to the workspace you were on instead of dropping you on 1.

### Measured

  On a three-screen desk, 40 workspace switches in 13 seconds: **one command
  at startup, none after, no measurable CPU, 10 MB resident.**

## 2.1.4

### Fixed

- **The helper fed itself and made the desktop unusable.** It reacted to a
  workspace being created by moving it — and moving a workspace in sway means
  focusing it, focusing away leaves the previous one empty, sway
  garbage-collects an empty workspace, and the next command recreates it.
  Measured on a real desk: **975 workspace events in three seconds**, a third
  of a core burnt continuously, focus yanked between screens faster than a
  cursor could be moved, workspaces landing in the wrong places, and windows
  appearing to vanish as the workspace under them was destroyed and remade.

  The lesson is not "add a guard" — it is that a helper must not issue
  commands in response to events its own commands produce, and the only way to
  be sure is not to react to that class of event at all. The helper now
  answers only what the outside world does: the screens changing, sway
  throwing its workspace configs away, and the app changing its mind.

  Nothing is lost by it. Placing a workspace as it was born was a workaround
  for `workspace N output X` bindings that never reached sway — which is the
  bug 2.1.1 actually fixed. sway does this itself now.

- **A runaway can no longer take the machine with it.** The helper stands down
  if it finds itself applying more than a dozen times a minute, whatever the
  cause. Docking produces one; a reload one; a settings change one.

## 2.1.3

### Fixed

- **The app could disagree with its own settings file about where your
  workspaces go.** Dragging a number in the grid switches the running app to
  *My own* — and the setting on disk was written by the sheet, at each of the
  places that can change a mode, one of which could be reached without it.
  The result on a real desk: the kanshi config carried the user's own
  arrangement while `settings.json` still said `interleaved`, both written in
  the same second. Nothing looks wrong until the next launch, when the setting
  wins and nine hand-placed numbers snap back onto a pattern.

  The mode is now derived in one place and persisted from that same place, so
  a caller can no longer forget — there is nothing left for a caller to
  remember. Dragging a workspace also moves the fallback rule with it, which
  it previously left behind.

## 2.1.2

### Fixed

- **The helper never picked up its own upgrade.** 2.1.1 taught it to exit when
  its binary is replaced or removed, so systemd can start the new one — and
  put that check at the top of the main loop, which sounds right and never
  runs: the loop body blocks inside the sway event subscription for the entire
  length of a session, so the top of the loop is reached about once per login.
  Installing 2.1.1 over 2.1.0 left the previous process running with the
  previous bugs, and the only thing that showed it was looking at the pid
  afterwards. The check is on a timer of its own now. Verified by replacing
  the binary under a running helper and watching it exit.

## 2.1.1

### Fixed

- **The workspace placement in the config file never ran on kanshi 1.9 or
  newer.** kanshi stopped reading `exec` lines as raw text in 1.9: it parses
  the config with scfg and then re-escapes exactly five characters — space,
  tab, backslash and the two quotes — before handing the line to `/bin/sh`
  (`config.c:270-276`, `main.c:118`). Everything else arrives at the shell
  meaning what the shell says it means. So the `; `-joined chain this app had
  written for four releases was split into shell commands: workspace 1 was
  bound and the other eight were looked up as programs. And on a desk whose
  display reports a bracket in its EDID — `InfoVision Optoelectronics
  (Kunshan) Co.,Ltd China 0x057D Unknown`, a perfectly ordinary laptop panel —
  the shell refused the whole line with `Syntax error: "(" unexpected` and
  **nothing at all** was bound. That is the "$mod+9 opens under the cursor"
  complaint, in the file, unnoticed, since the feature shipped.

  The bindings are now one `exec swaymsg workspace N output '"…"'` per line,
  with no separator to be eaten and no character a shell would act on; where
  an EDID description cannot survive a shell, the connector name is used for
  that line while the `output` directive keeps the stable description that
  kanshi matches profiles on. The nested quoting is the form `kanshi(5)`
  documents, and now the form the app actually writes.

  `test/support/kanshi_exec.dart` reproduces scfg, kanshi's re-escaping and a
  real `/bin/sh`, so exec lines are measured rather than argued about. On the
  desk this was found on: 4 profiles, 36 of 36 bindings now reach sway.

- **The helper service never noticed a hotplug.** sway's output event is
  `{ "change": "unspecified" }` and carries nothing else; the code looked for
  an `output` key that has never existed, so the replan branch was dead. The
  helper planned once at session start and then ignored docking entirely.

- **A `#` in a display's name made the screen disappear.** The config's
  comment stripper tracked single quotes only, so a hash inside a
  double-quoted `output "Acme #1 24"` looked like the start of a comment and
  the rest of the directive was discarded on the next read.

- **Shell injection through EDID and setup names.** A display reporting
  `Acme $(…) Corp`, or a setup named with the same, executed on every profile
  activation. Quoting cannot fix this — scfg removes our quotes before the
  shell sees them — so unsafe values are declined rather than escaped: an
  output falls back to its connector name, a setup name is reduced to its
  printable part, and a binding that cannot be expressed safely is not
  written at all.

- **Choosing a pattern no longer destroys a hand-made arrangement.** The map
  is storage and the mode is policy: a pattern takes precedence while it is
  selected, and *My own* finds the nine choices still there afterwards.

- **The mirror command never ran either**, for the same reason — its `pgrep`
  guard was a shell pipeline. It is a direct invocation now; duplicates are
  handled by the mirror runner, which can actually see them.

- The app leaked one `swaymsg -t subscribe` process per launch: the watcher is
  a child process, and closing the window does not take children with it.

- The helper: no timeout on `swaymsg` (a hung compositor queued subprocesses
  forever), an unguarded `Process.start` that turned a missing `swaymsg` into
  a crash loop, a hot spin against a stale socket file left by a crashed sway,
  overlapping applies, and a focus jump when a placement command landed after
  the user had already moved on.

- The helper now exits when its own binary is replaced or removed, so an
  upgrade takes effect and an `apt remove` does not leave the old one running
  until logout. `ConditionPathExists` keeps a left-over per-user enable from
  turning into a failed unit at every login.

### Changed

- Turning workspace placement on now brings the helper service with it, once,
  with the switch still one tap from off. Placement that stops working when
  the window closes is half a feature.
- The helper's switch says whether the service is actually *running*, not just
  whether it is switched on, and names the command that explains it when the
  two disagree.
- The helper follows a change made in the app immediately, by watching the two
  config files, instead of waiting for the next sway event.
- `PartOf=graphical-session.target` is gone from the unit: a target that never
  properly started took the helper down with it and nothing brought it back.
- The package now recommends `sway`, and the README's removal instructions name
  the actual package (`kanshi-gui`, with a hyphen) and mention switching the
  per-user service off first.

## 2.1.0

### Added

- **The workspaces are a picture of your desk now, not a dropdown.** A new
  Workspaces sheet, one tap from the main window, draws your screens in their
  real left-to-right order and proportions with the number keys sitting on
  them. Drag a number to another screen, or tap it to send it one screen
  right. There is nothing to understand first: the four patterns above the
  screens are shortcuts, and choosing one moves the numbers where you can
  watch them go.

- **Any arrangement you like, not just the two patterns.** Moving a single
  number switches to a new *My own* mode that keeps all nine exactly where the
  grid shows them, per set of screens. It is the same overlay the "keep them
  where I put them" mode uses — the difference is that nothing writes to it
  behind your back, so one window opening in an odd place cannot undo nine
  deliberate choices.

- **An optional helper service, shipped with the .deb and installed switched
  off.** `kanshi-gui-workspaces.service` places your workspaces at login, on
  every hotplug, and — the part no config file can do — the instant a
  workspace is created, so `$mod+9` lands on the right screen even the first
  time you press it in a session. Turn it on under Workspaces → *Keep this up
  with the app closed*; it is enabled per user with `systemctl --user`, never
  system-wide, and it does nothing at all while workspace placement is off.

  It exists because two gaps are not closable from a config file.
  `kanshi(5)` runs `exec` commands asynchronously "and their order may not be
  preserved", so on a cold boot the placement chain races sway's output
  discovery and the target it cannot resolve is dropped without an error. And
  sway's `cmd_workspace` appends to a workspace's output list and takes the
  first entry that resolves, so a workspace bound to the laptop panel before
  you docked keeps it for the rest of the session. Something that is *there*,
  watching, fixes both.

  `kanshi-gui-workspaced --dry-run` prints what it would do and changes
  nothing.

### Changed

- **Advanced keeps a summary of where the numbers are and a way through to the
  grid.** The dropdown it used to hold asked people to choose between
  "interleaved" and "grouped"; the question they actually have is which screen
  a number key takes them to, and that is a picture, not a list.

- The helper and the app are compiled from the same domain code, so they
  cannot disagree about where a workspace belongs. `AppSettings` no longer
  reaches `dart:ui` through the config writer, which is what made a Flutter-free
  build of that code possible.

### Fixed

- **A hand-made arrangement can no longer be lost to a crash mid-save.** The
  mode was written to `settings.json` only after the kanshi config write had
  finished. In the window between the two, the file on disk carried the custom
  map while the settings still said `interleaved` — and on the next launch the
  rule would win and the edit would be discarded without a word.

## 2.0.3

### Fixed

- **Workspaces above the number of screens had no home.** On a three-screen
  desk, `$mod+4` through `$mod+9` opened wherever the cursor happened to be.
  Since M9 a setup that had ever been observed used its recorded
  workspace map *instead of* the distribution rule — but sway only reports the
  workspaces that currently exist, so what got recorded was whatever was open
  at that moment. Three workspaces up meant three homes written, and the other
  six had no `workspace N output X` line anywhere in the config. sway puts an
  unbound workspace on the focused output, and the next observation then wrote
  that accident down as a preference. The rule now covers 1–9 unconditionally
  and an observation only overlays it, so a hole is no longer expressible.

- **The workspace layout is declared on every launch.** The startup repair pass
  compared the live mapping against the intended one and did nothing when they
  agreed — but a workspace that has no home *and* does not exist yet is
  invisible to that comparison, which is exactly the case that was broken.
  The `workspace N output X` half of the chain is silent and idempotent, so it
  now runs unconditionally; the focus-and-move half still only runs on a real
  mismatch, and still never steals the focus on a quiet launch.

### Added

- **The workspace setting is reachable again**, under Advanced → Workspaces,
  on sway. Four choices: leave them alone, let the number keys walk left to
  right (1 4 7 · 2 5 8 · 3 6 9 on three screens), give each screen one
  contiguous block, or keep them where you put them. Underneath the choice the
  sheet spells out what it does to *your* screens, because the question people
  actually have is where `$mod+9` takes them.

### Changed

- **Learning where you put your workspaces is now one of those four choices,
  not the behaviour underneath all of them.** M9 applied it to everyone,
  including users who had explicitly asked for a distribution; the setting kept
  saying `interleaved` while the app did something else. A config still
  carrying `# kanshi_gui:ws` annotations while a rule is selected is corrected
  on the next launch — the annotations are an observation, not your data, and
  the "keep them where I put them" mode records the setup you are on again the
  moment you pick it.

### Fixed (found by review, after the fixes above)

- **The helper could go silent for a whole session.** The file watcher and the
  hotplug path shared one debounce timer. A settings write landing inside the
  1.5 s dock settle cancelled the replan — and the replan is what clears the
  flag holding corrections back, so it stayed held and nothing was ever put
  right again. Two timers now, and the flag is cleared when a session ends.
  Reproduced and re-checked against a real sway.

- A move the helper sent that never reached the compositor left its "this one
  was mine" mark set, and the next genuine move of that workspace was swallowed
  as ours. The mark now expires after three seconds.

- The "you moved this yourself" memory was keyed on the setup's *name*. The app
  can change where a workspace belongs without renaming anything, so its own
  repair chain moving that workspace to its new screen looked like a decision
  by the user — and the helper stopped placing it. Keyed on the placement now.

- `findBestProfileSuggestion` still scored a connector-name hit as a perfect
  match and never looked at the recorded EDID, so the room `profileMatchInfo`
  had just refused could still be offered as the setup to switch to.

- A saved screen whose serial the compositor once reported as `Unknown` was
  treated as a *different* display once a real serial appeared — both
  descriptors non-empty, so the connector fallback was refused and the setup
  was dropped. That case is now a label-strength match: the same display
  introducing itself properly, ranked below anything that can prove more.

- Deduplicating a screen proposed by several setups kept the first proposer's
  size, which is what the ordering tie-break reads — so a one-screen fallback
  could sort ahead of the desk that actually needs the screen. The largest
  proposer's size wins.

### Known limitation

- Within a running sway session, a workspace that already has the *wrong* home
  keeps it. sway appends each `workspace N output X` to a list and uses the
  first entry that resolves, so a later declaration can fill a missing binding
  but never replace one (`sway/commands/workspace.c`,
  `workspace_get_initial_output`). Workspaces that never had a home — the ones
  that were opening under the cursor — are fixed immediately; a stale one
  clears on the next login.

  > **Corrected in 2.3.0.** This entry used to end "or right away with
  > `swaymsg reload && kanshictl reload`". Do not run that. Measured since:
  > `swaymsg reload` does discard the workspace bindings, and it also throws
  > away every output position and scale the compositor was given over IPC and
  > re-arranges the desk from scratch. It trades a workspace on the wrong
  > screen for the monitor arrangement this app exists to keep. 2.3.0 removes
  > the need for it: the bindings no longer go stale, and the helper puts a
  > workspace right when you switch to it.

## 2.0.2

### Added

- **Setups can be renamed.** `renameProfile` had existed on the controller
  with no caller since M8 deleted the profile rail that used to reach it, so a
  setup the app captured for you stayed called `Setup 1` forever. The setups
  popover now offers **Rename** and **Forget** as words rather than as two
  unlabelled icons — a name you cannot change is not a default, it is a
  constraint, and guessing which pictogram means "rename" is the same problem
  one step later. Duplicate and unusable names are refused with the reason,
  and a rename is undoable.

### Changed

- **Clicking empty canvas closes the screen settings.** Selecting a screen
  opens the settings strip at the foot of the window; dismissing it required
  finding its ✕. Clicking away from a thing is what dismisses it everywhere
  else. Clicking a *different* screen still just moves the selection.

### Notes

- A profile literally named `Current Setup` — written by versions before
  2.0.1, which reused that one name for every captured setup and so
  overwrote the previous desk — is treated as an ordinary profile of yours.
  Nothing re-points it, and new captures take their own number beside it.
  There is now a test for exactly that, because the old behaviour is the
  reason those profiles are in people's configs at all.

## 2.0.1

A repair release. 2.0.0 shipped with a canvas that did not draw, which made
the app unusable — everything below follows from that and from what looking
into it turned up.

### Fixed

- **The screens are visible again.** The canvas rendered at zero height, so
  every tile was scaled by a factor of 0 and the area where the monitors
  belong was simply empty. Nothing threw and nothing was logged: the Scaffold
  hands its body a loose height, every child of the canvas Stack is a
  `Positioned.fill`, and a Stack with no non-positioned child takes no height
  from that. Until 2.0.0 the title bar sat inside that Stack and gave it a
  height by accident; promoting it to a real `appBar` removed the accident.
  There are now widget tests that measure the rendered boxes rather than
  merely assert the widgets exist — the whole test suite passed while the app
  showed nothing, and only a measured test can tell those two apart.
- **A setup captured for you gets its own name.** When no saved profile fits
  the connected screens, the app captures them so there is always something
  to arrange. That capture was always called "Current Setup" and reused by
  name, so a second desk overwrote the first desk's capture. Captures are now
  numbered — `Setup 1`, `Setup 2`, taking the lowest free number — and a
  capture is only ever re-pointed while you have not edited it. Once you
  arrange it, it is yours and the next unknown desk gets its own.
- **Pressing "remember the screens I have now" twice no longer creates two
  profiles with the same name.** Names are the key the config file is edited
  by, so two profiles sharing one collapsed into a single block when saved.
- **Docking into an unknown arrangement re-points the captured setup** instead
  of leaving you editing a layout that is not in front of you. A profile you
  chose or edited yourself is never taken away from you.
- **A screen you switch off stays on the canvas.** Disabled screens are parked
  in a lane beside the arrangement, and that lane was projected outside the
  visible area — so "use only this screen" made the others vanish, taking
  their "Enable display" menu with them and leaving no way back. The fit now
  includes them: a little smaller, but there.
- **The canvas can no longer be scaled to nothing.** A zero-height viewport or
  a `scale 0` typo in the config made the projection factor zero, which draws
  every screen at 0x0 — visually identical to the 2.0.0 bug, and reachable
  from a file this app does not own. The projection has a floor, a
  non-positive scale is treated as 1, and the window now requests a minimum
  size instead of only a default one.
- **The presets pill no longer sits on top of your screens.** It is painted
  above the tiles and takes clicks, so on a short window it covered them and
  swallowed drags, resize grips and the three-dot menu. The arrangement is
  fitted above it now.
- **The title bar's buttons reach the right edge.** A `Flexible` and a
  `Spacer` were splitting the free space between them, so Identify and
  Advanced were stranded near the middle of the bar with a few hundred pixels
  dead to their right — on every launch, at every window size.

### Packaging

- The release page carries the changelog section for its version instead of an
  empty body.
- A build whose package glob matches nothing now fails instead of publishing an
  empty release marked "latest" under a tag that cannot be reused.
- `wlr-randr` is recommended, so the app finds a backend on wlroots
  compositors other than sway rather than falling back to doing nothing.

## 2.0.0

A major version. The short version: it no longer loses your layout, it no
longer loses your config, and it stopped asking you questions it can answer
itself.

### Fixed — the reported bug

- **Your arrangement and your workspaces survive a reboot and a redock.**
  Profiles were addressed by connector name (`DP-1`), which `kanshi(5)`
  explicitly warns "may change across reboots … or creation order (typically
  for USB-C docks)". The stable EDID identity was already in the file, but in
  a comment only this app could read. Profiles are now written as
  `output "Make Model Serial"`, which kanshi matches natively, and the sway
  workspace chain uses the same identity. Migration is evidence-based: a
  descriptor is only ever written after a backend actually reported it, never
  guessed.
- The hotplug path had no debounce at all. Docking is a salvo of events, and
  every one of them ran the full pipeline against a half-connected set.
- `reapplyActiveProfile` shelled out to a bare `kanshictl reload`, which does
  nothing on a machine that starts kanshi from the sway config and so has no
  socket. It goes through the full reload chain now.

### Fixed — data loss

- **Saving no longer rewrites your config file.** It used to re-render the
  whole file from the model, so anything the model could not express was
  deleted on the first save: `include`, `alias`, global `output` defaults,
  hand-written `exec` lines, braced `output { … }` blocks, `adaptive_sync`,
  and every comment. A hand-written config could be emptied outright. There
  is a real scfg parser now, and the save edits the document in place.
- Configs using `include`, and configs with syntax the model cannot read, are
  editable again — they were blocked only because rewriting them was unsafe.
- The mode of a rotated output oscillated between `1920x1080` and
  `1080x1920` on every save, so every second save asked the panel for a
  resolution it does not have.
- Two concurrent saves could clobber each other and roll the file back to the
  state before the edit.
- "Restore backup" restored the file and then immediately overwrote it with
  the in-memory profiles.
- A profile name containing an apostrophe produced a config kanshi refuses to
  parse, which stops display management entirely.

### Fixed — the safety net

- Setting the countdown to 0, labelled "Off", made every mode change and
  every disable revert *instantly* instead of not at all.
- Revert closures wrote into a detached list, so the compositor turned a
  screen back on while the model and the config kept saying `disable`.
- A revert could restore into the wrong profile if you switched during the
  countdown, and a failing revert was silent and unretryable.
- The lockout guard counted disconnected outputs, so on the train you could
  switch off the only screen you actually had.

### Changed — the interface

- One status line replaces the health banner, the drift banner, the
  safety-net bar and seven toasts, which could all appear at once. Its green
  check is rendered from a comparison that actually ran; when something could
  not be verified, the sentence gets weaker rather than quieter.
- The safety-net countdown is a card over a dimmed canvas, mirrored onto
  every screen via swaynag — the window asking the question may itself be on
  the screen that just went black. Enter keeps, Escape reverts, and nothing
  else does either.
- Drift is drawn instead of described: your screen stays where the setup
  wants it and a dashed outline shows where it actually is.
- A title bar and a setups list replace the 248px rail; a bottom strip that
  is zero-height at rest replaces the 300px inspector. The canvas gets both
  back.
- A design-token layer, applied centrally — including to menus, dropdowns and
  dialogs, which render in their own overlay and had been left on Material
  defaults. The light theme now reaches the whole app instead of a third of
  it.
- The corner grip no longer deforms the screen it represents.
- Switching a screen off no longer shrinks the ones you are still using.

### Removed

- Twelve preferences, the settings screen and the first-run wizard. Snap
  distance, countdown lengths, toast toggles, backup count and the accent
  override are derived, fixed, or read from sway. Where the workspaces go is
  learned from where you put them, per setup, rather than chosen from
  "interleaved or grouped".

### Internal

- CI now runs `flutter analyze --fatal-infos` and the test suite on every
  push and pull request; releases are cut from tags rather than from every
  commit to main. Neither was true before.
- 358 → 558 tests, including the project's first widget tests and a golden
  corpus of real kanshi configs.
- `KanshiController` lost eleven collaborators (2,793 → ~2,650 lines despite
  everything added), and the config, geometry and identity logic moved into a
  Flutter-free `lib/domain/`.

## 1.6.2 — 2026-05-29

### Fixed

- **Drift banner now surfaces after a drag, not just on hotplug.** 1.6.1 only
  recomputed drift on hotplug events / explicit reloads, so a drag whose live
  apply succeeded at the IPC level but got silently auto-arranged by Sway
  (e.g. a sibling shifted to resolve an overlap) left the cached output
  snapshot stale and the banner never appeared. `pushLiveApply` now
  schedules a `refreshConnectedMonitors()` ~200 ms after the apply returns,
  which re-reads Sway's actual post-apply state and recomputes drift.

## 1.6.1 — 2026-05-28

### Fixed

- **Hotplug "layout drift" is now detected and fixable in one click.** When a
  monitor is re-plugged, kanshi-daemon occasionally re-matches the profile
  but silently drops a `position X,Y` directive — Sway then parks the
  re-appearing output at its hotplug-default spot and the live layout no
  longer matches the active profile (the GUI's preview is right, the screens
  aren't). The controller compares the active profile against the live
  output positions on every hotplug event and surfaces an orange banner with
  the per-output mismatch; "Re-apply" runs `kanshictl reload` (the manual
  fix). Tolerance 2 px to absorb scale rounding; disabled outputs and mirror
  destinations are excluded from the check. The check is **snapshot-based**,
  not live: dragging a tile mutates the profile coords ahead of the
  compositor, which would otherwise flap the banner every frame; the cached
  snapshot only refreshes when the live layout actually changes.
- **Optional auto re-apply on drift** (Settings → Behavior, off by default):
  fires `kanshictl reload` automatically ~1.5 s after a hotplug if the live
  layout drifted. The banner still surfaces while we wait, so dismissing it
  also dismisses the queued auto-reapply for that hotplug cycle.

## 1.6.0 — 2026-05-22

### Fixed

- **Live apply is the default again (opt-out).** Edits go straight to the
  compositor as you make them and there is no Apply button; the "unapplied"
  indicator is therefore always accurate (nothing is ever pending). Turn it
  off in Settings → Behavior to stage changes behind an explicit Apply.
- **Performance: dropped the real-time blur and isolated static layers.**
  The frosted `BackdropFilter`s were recomputed every drag frame; they're
  gone (translucent fills instead), and the dot-grid backdrop, profile rail
  and header now live in their own `RepaintBoundary`s so dragging a monitor
  only re-rasterises the canvas. Snappy again.
- **Opening the app no longer touches your config — or your screens.**
  Previously every launch silently re-rendered and rewrote your kanshi
  config (even with zero edits); combined with kanshi auto-reload that could
  re-apply a layout where outputs ended up *overlapping* — in the worst case
  a screen landed on top of the GUI. Now a fresh launch captures your setup
  in memory only and writes nothing until you make a deliberate edit.
- **The tool can never emit an overlapping layout.** A new overlap guard
  (`LayoutMath.resolveOverlaps`, idempotent) runs before every config write:
  if any enabled outputs would overlap, they're repacked flush, left-to-
  right. Sway happily stacks outputs that share coordinates, so this is the
  load-bearing fix against the "screen on top of the GUI" disaster. Explicit
  reload/apply additionally validates the layout up front and auto-arranges
  before applying.
- **Apply has an optional auto-revert safety net.** When enabled (Settings →
  Behavior, *off by default* so routine applies don't nag), applying a layout
  snapshots the previously-applied config and arms a countdown; if you can't
  see the new layout to click "Keep", it rolls back to the last working
  config automatically. Apply always refuses to leave you with no enabled
  output (lockout guard).

### Changed

- **Reworked UI into a "dark editor" look.** The draggable monitor canvas
  you know stays — everything around it grew up: a frosted top bar showing
  the active profile, a persistent left profile rail (with active-glow,
  hover actions and live match dots) replacing the slide-in sidebar, a
  dot-grid canvas backdrop, and redesigned monitor tiles (rounded, soft
  status glow, status dot + glyph, fact chips, a proper resize grip). The
  whole app now derives its colours from a Material 3 scheme seeded from
  your accent, so buttons, sliders and switches finally feel of-a-piece.
- **Workspace management is now opt-in.** Previously, launching kanshi_gui
  on Sway immediately redistributed workspaces 1–9 across your monitors —
  great if you wanted it, jarring for a new user who didn't. It now
  defaults to **off**: a fresh install never touches your workspaces until
  you turn it on, either in a new first-run wizard step or via the settings
  menu. Existing installs are migrated to keep their previous always-on
  (interleaved) behaviour, so nothing changes for current users.

### Added

- **Two workspace distribution modes.** When management is enabled you can
  choose *interleaved* (the historical layout — 1/3/5… on the left screen,
  2/4/6… on the right) or *grouped* (contiguous bands — e.g. 1–5 left, 6–9
  right). Selectable in the wizard and the settings page; switching applies
  immediately.
- **Dedicated settings page** replacing the cramped gear dropdown, with
  grouped sections and a pile of new options:
  - *Behavior* — toggle hotplug notifications and profile-match suggestions;
    tune the safety-net countdown (0 disables it) and the custom-mode
    auto-revert delay.
  - *Layout & editing* — adjustable snap distance; toggle scale snapping.
  - *Appearance* — Light / Dark / System theme, an accent-colour override
    (or auto-from-Sway), and identify-banner duration.
  - *Mirror (Sway)* — wl-mirror scaling mode (fit / cover / exact).
  - *Advanced* — backup-retention count, a kanshi-config path override, and
    a "reset all settings to defaults".
- **Properties inspector.** Click a monitor to open a side panel with proper
  controls for resolution/refresh, scale, rotation, mirror and enable —
  replacing the cramped right-click submenus. The selected tile gets a
  brighter ring + glow.
- **Quick-layout presets.** A floating bar with one-click *Extend* (all
  outputs side-by-side), *Mirror* (everything onto the leftmost), and
  *Single* (use one output, disable the rest). Presets preview into the
  layout; you still hit Apply to push them live.
- **Explicit Apply button + "unapplied changes" indicator** in the header,
  and a **startup health banner** that warns when kanshi isn't installed/
  running or wl-mirror is missing.

## 1.5.13 — 2026-05-15

### Fixed

- **Reverted the 1.5.12 `mirror (<dst>)` named-workspace claim.** It
  swapped one annoyance (an unreachable auto-numbered ws like "10")
  for another (an unreachable named ws "mirror (eDP-1)" in the bar).
  Orphan workspaces are now displaced through the regular numeric
  chain re-run instead.
- **`_verifyAndFixWorkspacePlacement` now also fires when a workspace
  outside the 1..maxWorkspaces range is alive on any output.** The
  earlier mismatch check only looked at workspaces in the desired
  map, so a leftover ws 10 from an earlier session — visible on the
  output but not part of the desired 1..9 set — slipped through. The
  re-run cycles focus through every numeric workspace, displacing
  the orphan; sway then garbage-collects the now-empty workspace.
- **`setMirror` force-applies the workspace chain.** `kanshictl
  reload` does NOT re-fire its `exec swaymsg "…"` line for a still-
  active profile, which left sway's binding table out of sync with
  the GUI's in-memory model after every `setMirror(null)` /
  set-mirror toggle. The chain is idempotent enough that an
  unconditional re-run is cheap, and the live state finally matches
  what the rank ordering says it should.

## 1.5.12 — 2026-05-15

### Fixed

- **Mirror destinations no longer leave an unreachable orphan
  workspace in the bar.** Sway enforces "one workspace per active
  output", so a mirror destination — which the rank-based ws 1..9
  distribution deliberately skips — gets an auto-numbered workspace
  on activation (typically 10 on a default 1..9 keybind setup). The
  user sees that 10 in the bar but can't `$mod+0` it. Writer now
  emits a `workspace 'mirror (<dst>)' output '<dst>'; workspace
  'mirror (<dst>)'` claim at the tail of the Sway exec chain so the
  output is filled by a named workspace instead. The auto-numbered
  orphan is empty + not focused once the named workspace becomes
  visible → Sway garbage-collects it on the next focus event.
- Boot-time guarded `exec wl-mirror` line now also passes
  `--scaling fit` (parity with the GUI's MirrorRunner — a 1.5.11
  oversight where the flag was added on the Dart side only).

## 1.5.11 — 2026-05-15

### Fixed

- **Mirror no longer triggers an infinity-cascade when wl-mirror is
  running.** The 1.5.7 fix had stacked the mirror destination onto
  the source's rectangle in sway coordinates to keep the cursor from
  wandering into a "dead zone" on the dest output. That's fine when
  wl-mirror isn't running, but the moment it is: wl-mirror creates a
  fullscreen layer-shell surface on the dest output, sway happily
  paints that same surface onto every output whose geometry overlaps
  the dest's rect (the source rect, in this case), wl-mirror then
  re-captures the source — which now contains its own surface — and
  projects that onto the dest. Two outputs at identical coords plus
  one screen-capture process = an 1980s-VCR-style infinity mirror.
  Writer no longer overrides the destination's position; mirrors now
  occupy their own rectangle. The cursor-routing concern (the
  original motivation for stacking) is left to the GUI's placement
  layer.
- **`pgrep`-guarded mirror exec no longer self-matches.** 1.5.10's
  guard used `pgrep -f "wl-mirror --fullscreen-output X"` to skip a
  duplicate spawn, but `pgrep -f` matches against the FULL argv of
  every process — including the very shell running the guard, whose
  argv contains the pattern verbatim. The guard always found itself,
  always reported "already running", and so wl-mirror never started
  at boot. The replacement filters by process *name* with
  `pgrep -x wl-mirror -a` (the guard shell's process name is `sh`,
  not `wl-mirror`) and then `grep -qF -- "--fullscreen-output <dst> "`
  for the destination match — literal substring, trailing-space
  pinned so e.g. `eDP-1` can't match a hypothetical `eDP-10`.
- **wl-mirror now spawns with `--scaling fit` explicitly.** It's the
  documented default, but a user-visible crop ("bottom edge of the
  source missing on the destination") was reported anyway when
  source and destination had different logical sizes. Setting the
  flag pins the behaviour against any ambient default and is harmless
  when fit was already in effect.

## 1.5.10 — 2026-05-15

### Fixed

- **Mirrors actually mirror at boot now.** The 1.5.7 fix had stacked
  the mirror destination onto the source's position so Sway didn't
  treat it as a separate interactive zone — but the wl-mirror process
  itself was only spawned by the GUI's MirrorRunner. When kanshi
  applied a mirror profile at session start (before any GUI was
  running), both outputs ended up overlapping at the same coords with
  no content-mirroring at all, just two independent outputs fighting
  for the same rectangle. Workspaces leaked onto the destination, the
  user saw the wrong content, and opening the GUI from that state
  buried the leftover windows under wl-mirror's fullscreen layer.

  Two changes together close the gap:

  1. **Guarded `exec wl-mirror`.** The writer now emits a
     `pgrep`-guarded shell exec for each mirror destination, e.g.
     `exec sh -c 'pgrep -f "wl-mirror --fullscreen-output eDP-1"
     >/dev/null || wl-mirror --fullscreen-output "eDP-1" "DP-1" &'`.
     This spawns the mirror at session start when no GUI is running,
     and the pgrep guard prevents `kanshictl reload` from stacking
     duplicate wl-mirror processes — the exact failure mode that got
     the old `exec wl-mirror` line removed in the first place. The
     GUI's MirrorRunner still takes ownership at runtime by killing
     the kanshi-spawned instance and replacing it with a managed one
     (single owner while the GUI is up; best-effort owner via kanshi
     for the boot window).

  2. **Reconcile evacuates new mirrors.** `_doReconcileMirrors` now
     runs the same evacuation pipeline `setMirror` uses — move
     workspaces off the destination, wait for the output to clear —
     before asking the MirrorRunner to spawn. This fires when init
     finds a mirror profile already active (kanshi applied it before
     the GUI launched) or when a hotplug brings a new mirror partner
     online. Without it, workspaces sitting on the destination from
     before the mirror started ended up buried under wl-mirror's
     fullscreen layer, unreachable until the user manually moved
     them. `setMirror` still does its own evacuation up front and
     now tells reconcile to skip the second pass (`evacuateNewMirrors:
     false`), so the IPC chain doesn't run twice on the same path.

  Parser updated to ignore the new guarded-exec form (the `pgrep -f
  "wl-mirror …"` substring would otherwise be misread as the actual
  mirror invocation); the canonical `# kanshi_gui:mirror` annotation
  stays in charge of mirror-state hydration.

## 1.5.9 — 2026-05-12

### Fixed

- **Profile-suggestion banner no longer pesters with strictly worse
  alternatives.** `findBestProfileSuggestion` always returned the
  best non-active profile that cleared the 0.5 confidence floor —
  but never compared it against the active profile's own score. The
  result: a user on a 3-of-3-output profile was nagged "Setup matches
  profile 'Mobile' (2 of 3 outputs)" every hotplug, because the
  alternative cleared the floor even though it was a strict
  regression. The function now also scores the active profile and
  suppresses the suggestion unless the candidate strictly beats it.
  Tied candidates also no longer trigger — switching sideways between
  two equivalent profiles produces no user-visible improvement.

## 1.5.8 — 2026-05-12

### Fixed

- **Workspaces above N (3 on a 3-monitor setup, 2 on a dual-monitor
  setup) no longer land on whichever output the cursor happens to
  be on.** The Sway workspace-distribution chain was emitting the
  output bindings with the `number` keyword:

      workspace number 5 output 'DP-5'

  Sway parses this and returns `success: true`, but the binding never
  takes effect — `workspace_outputs` is keyed by workspace name, and
  the `number` variant stores under a key sway never looks up at
  workspace creation time. With no binding in force, `$mod+5` from
  a different output created ws 5 on the focused output rather than
  its assigned home, exactly as users had been reporting.

  Phase 1 of the chain (the persistent output binding) now emits
  the no-`number` form:

      workspace 5 output 'DP-5'

  Empirically verified against sway 1.11: the binding survives
  workspace destruction + recreation, so every `$mod+N` from then on
  goes to the assigned monitor regardless of which output is currently
  focused. Phase 2 (the focus + force-move pass that relocates
  pre-existing workspaces) still uses `workspace number N` so the
  rename-safety guarantee for users who renamed their workspaces
  (e.g. `1: code`) is preserved.

  As a side effect, the workspace layout now self-applies at session
  start without the GUI being open: kanshi runs the `exec swaymsg
  "…"` line on every profile match, and the bindings it lays down are
  persistent for the rest of the sway session.

## 1.5.7 — 2026-05-12

### Fixed

- **Mirror destination no longer leaves an input dead-zone.** The 1.5.6
  mirror fix kept the destination output at its original position in
  Sway's coordinate space, which meant the user could still move the
  cursor onto the (now-empty) destination and "lose" interactivity —
  `wl-mirror` paints the source's pixels there but Sway routes input
  to whichever output the cursor is over. The writer now emits the
  mirror destination at the *source's* `position` so the rectangles
  overlap; cursor at the shared coords stays on the source and
  `wl-mirror` keeps painting the destination because it targets by
  output name, not by position.
- **Drag-then-cancel and undo/redo cycles no longer spam the backup
  directory.** `ConfigService.saveProfiles` now short-circuits when
  the rendered output is byte-identical to the live config: no
  backup, no atomic write, no prune. Eliminates the "wall of
  near-duplicate `config.bak.<unix-ms>` files within minutes" pattern
  reported by users who fiddle with layouts.

### Changed

- **Backups moved out of `~/.config/kanshi/` into `~/.config/kanshi/
  backups/`.** Default `backupPrefix` now lands timestamped backups in
  a dedicated sub-directory so the main config directory stays tidy.
  Existing `config.bak.<ts>` files are relocated lazily on the first
  save by the new release, and the orphaned pre-1.3.1 single-file
  `config.bak` (which no rotation logic ever cleaned up) is removed
  in the same migration pass. Idempotent; the migration runs once per
  process.

## 1.5.6 — 2026-05-12

### Fixed

- **Mirror toggle no longer buries windows under `wl-mirror`.** Setting
  a mirror via the GUI used to spawn `wl-mirror` on the destination
  output without first relocating the workspaces that already lived
  there. The `kanshictl reload` triggered by the save does NOT
  guarantee that kanshi re-runs its `exec swaymsg "…workspace number
  …"` chain (same matched profile name → kanshi can skip the
  re-apply), so any workspace whose home was on the about-to-be-mirror
  output stayed put and got visually covered by the new `wl-mirror`
  fullscreen — including kanshi_gui's own window, leaving the GUI
  unreachable until the user killed the process.

  `setMirror` now actively evacuates the destination before
  `wl-mirror` spawns:

  - Reads the live `swaymsg -t get_workspaces` mapping and moves every
    workspace currently on the mirror destination — numeric AND named,
    including slots > 9 that the writer's 1..9 chain does not cover —
    to one of the remaining non-mirror outputs (round-robin),
    refocusing whatever workspace the user was on at the end.
  - Waits up to 400 ms for the destination to actually report empty
    before handing it to `wl-mirror`.
  - Runs the standard verify-and-fix workspace placement pass
    afterwards, so the normal interleaved distribution also kicks in
    when releasing a mirror.

## 1.5.5 — 2026-05-10

### Fixed

- **Scale changes propagate through edge-snap chains and to the
  compositor.** Two bugs combined to leave the layout in a state where
  the GUI showed monitors flush but sway had a gap (mouse couldn't
  cross) and a downstream tile visually overlapped its neighbour:
  - `scaleMonitor` only nudged the *direct* edge-snapped neighbours of
    the scaled tile. In a chain A → B → C, scaling A pushed B but left
    C anchored to its old position, so C ended up overlapping B in
    the canvas. Replaced with a BFS over the pre-change edge graph so
    every transitively-snapped tile follows.
  - `onScaleCommit` only pushed the scaled tile's new state to sway.
    Neighbour positions that `scaleMonitor` had moved stayed at their
    old compositor values — the GUI looked fine but sway opened a gap
    between the scaled monitor and its neighbour. The commit now
    live-applies every tile whose `x`, `y`, or `scale` actually
    changed in the same step.

## 1.5.4 — 2026-05-10

### Fixed

- **Rotated outputs render vertically again.** The Sway and wlr-randr
  backends populated `MonitorTileData.width/height` straight from the
  compositor's `current_mode`, which is reported in the panel's native
  (unrotated) orientation. The rest of the app — config parser, writer,
  in-GUI rotation handler — already stores width/height post-rotation,
  so a 90°/270° monitor came back as a landscape tile with a "portrait"
  label until the user rotated it through the GUI. Both backends now
  swap on portrait transforms so the layout matches what Sway's `rect`
  reports.

## 1.5.3 — 2026-05-08

### Fixed

- **Backend detection no longer misfires on non-Sway compositors.**
  `MonitorService.detect` used to pick `SwayBackend` whenever `swaymsg`
  was anywhere in `PATH`, which broke users on niri / river / Hyprland
  who keep the sway package installed for tooling reasons. Detection
  now requires a *running* sway IPC socket (`SWAYSOCK` env var pointing
  at an existing path); without it, the wlr-randr fallback takes over,
  giving non-Sway users basic monitor management (position / mode /
  scale / rotate / enable-disable) instead of a dead UI. The Sway-only
  features (mirror via wl-mirror, swaynag identify-banners, automatic
  workspace placement, sway-accent theming) stay gated behind their
  capability flags. Reported in #26.
- **Verify-and-fix workspace pass short-circuits on non-Sway backends.**
  The post-init self-heal added in 1.5.2 would still pay an IPC
  round-trip on backends that don't emit the workspace `exec` chain
  in the first place. Gated explicitly on
  `writeOptions.injectSwayWorkspaceExec`.

## 1.5.2 — 2026-05-08

### Fixed

- **Workspace placement self-heals on app start.** On a cold boot
  with a docking station already attached, kanshi's `exec swaymsg
  "…"` chain — emitted once per profile activation — could lose its
  race against sway's output discovery. If an output was not yet
  known by name when the chain ran, sway silently dropped the
  affected `output 'X'` targets and workspaces ended up wherever
  they were first created (typically the reverse of left-to-right,
  e.g. 3 / 2 / 1). The GUI now verifies the live `workspace_number
  → output_name` mapping after `init()` against the desired ranks
  computed from the active profile's enabled, non-mirror outputs and
  reapplies the chain only on mismatch. Idempotent — no extra
  swaymsg call when sway is already in the desired state. The chain
  builder is now a top-level helper (`buildSwayWorkspaceChain`) so
  the writer's embedded `exec` line and the controller's recovery
  path stay byte-identical.

## 1.5.1 — 2026-05-07

### Fixed

Audit-driven robustness pass over the freshly-landed 1.5.0 surface.
Four parallel read-only audits (concurrency, workspace-writer,
persistence, UI-reactivity) found the issues below; each fix lands
as its own commit with focused tests.

- **`_reconcileMirrors` now serialises concurrent calls.** The five
  call sites — three of them fire-and-forget (hotplug listener,
  `setActiveProfile`, `_restoreSnapshot`) — could interleave inside
  the non-reentrant `MirrorRunner`. A second concurrent call for
  the same destination would read the first's half-installed
  `_entries[dst]` state and `await stop(dst)` on the just-spawned
  wl-mirror process. Symptom in the wild: flapping mirrors during
  rapid hotplug or hotplug-meets-undo events. Fix is a
  per-controller `Future`-chain lock plus inner `try`/`catch` that
  logs but doesn't poison the chain.
- **Hotplug listener no longer fires after `dispose()`.**
  `_outputSubscription?.cancel()` doesn't abort an in-flight
  handler. The body would call `notifyListeners` on the disposed
  `ChangeNotifier` (asserts in debug) and trigger fire-and-forget
  `_reconcileMirrors` against a torn-down listener registration.
  Added a `_isDisposed` flag set first in `dispose()` and checked
  at the listener entry.
- **Mirror destinations are excluded from workspace-rank
  distribution.** The 1.5.0 chained-exec workspace block built
  `enabledMons` from `mons.where((m) => m.enabled)` only —
  destinations leaked in. wl-mirror's fullscreen surface occludes
  anything sway draws on a destination, so workspaces landing
  there were invisible. The 1.5.0 imperative `move workspace to
  output` form made the misassignment durable across reloads.
  Added the `m.mirrorOf == null` predicate matching
  `LayoutMath.computeDisplay`.
- **HomePage callbacks are cleared on dispose.** `c.onHotplugToast`,
  `c.onProfileSuggestion`, `c.onAutoSwitchedProfile`,
  `c.autoSwitchProfileEnabled`, plus the new `c.onConfigSaveBlocked`
  are all nulled in `HomePage.dispose()`. Without this the closures
  pinned the disposed `State` and pointed the controller at stale
  `widget.settings` on wizard re-entry.
- **EDID manufacturer round-trips losslessly via `\'` escape.** The
  pre-fix writer stripped apostrophes from manufacturer before
  emitting, but the matcher byte-compared against the unstripped
  live data — manufacturers like `L'Hôtel` would silently drop out
  of manufacturer-fallback matching after a save+load. Switched to
  escape-and-unescape; backwards-compatible with 1.5.0-pre-fix
  configs (which never contained apostrophes).
- **GUI refuses to overwrite a kanshi config that uses `include`
  directives.** kanshi's DSL supports splitting profiles across
  files via `include <pattern>`. The GUI parses only the main file,
  so a save would render-and-overwrite without preserving the
  include line — orphaning every profile in the included files.
  `ConfigService` now detects includes at first read and throws
  `ConfigHasIncludesException` from `saveProfiles`. Both controller
  save paths (`_flushSaveAndReload`, `_scheduleSave`) short-circuit
  on the flag. HomePage shows a persistent SnackBar explaining
  why edits aren't landing on disk.

## 1.5.0 — 2026-05-07

### Added

- **Auto-switch to a matching profile on hotplug.** When a known
  monitor set is plugged in, the GUI now switches to the matching
  profile automatically and surfaces a toast with an Undo button
  (Ctrl+Z also works). The behaviour is gated by a new toggle in
  the AppBar gear menu (Settings → "Auto-switch profile on
  hotplug"), default on. Persisted in
  `~/.config/kanshi-gui/settings.json` via an atomic
  write-tmp-then-rename so a crash can't half-write the file.
  Mirror restoration comes for free: the active profile's
  `# kanshi_gui:mirror` annotation triggers `_reconcileMirrors`
  on every profile switch, so re-plugging a beamer that was set
  up for mirroring brings the mirror back without user action.
- **Settings dropdown in the AppBar.** A new gear icon hosts
  GUI-private toggles, starting with the auto-switch flag. Adding
  more knobs later is a matter of dropping another `SwitchListTile`
  into the popup menu.
- **Sidebar active-profile highlight follows the user's sway
  accent.** The hard-coded teal of the active profile row now
  reads `~/.config/sway/config`'s `client.focused` border colour
  at startup (resolving `set $name #color` variables and
  following `include` directives). The drag-time snap guides on
  the layout canvas pick up the same accent. If sway isn't
  installed or the config has no usable colour, both surfaces
  fall back to their historical defaults — the reader is
  best-effort and never errors the app.
- **Snap threshold is no longer absurd.** The default snap
  distance dropped from `500` to `60` logical pixels — the
  former was effectively "always snap" (a quarter of a 1920-wide
  monitor), making intentional small offsets impossible. Free
  placement at e.g. 100 px away now stays free; snapping engages
  only when the dragged tile is genuinely close to alignment.
- **Profile-match dot in the sidebar.** Each profile row now
  shows a small coloured dot at the start: green when every
  profile output is connected (auto-switch would fire here),
  amber for partial matches, grey when nothing matches. Tooltip
  spells out the count and which outputs are missing. The data
  was already computed for the suggestion-toast and auto-switch
  logic; surfacing it makes the sidebar readable at a glance
  instead of forcing the user to mentally map profile names to
  physical setups.

### Fixed

- **Workspaces now relocate reliably across hotplug.** Three
  coupled bugs were leaking windows onto the wrong output after
  docking: (1) multiple `exec swaymsg "..."` lines raced against
  each other because kanshi spawned each in its own fork/exec
  (sway processed them out-of-order); (2) `workspace N output X`
  is passive — it only specifies where workspace N is *created*,
  never relocates one that already exists with windows; (3) bare
  `workspace N` is matched by *name*, so a user with a named
  workspace like `1: code` would silently get a fresh empty `1`
  alongside their existing one. The writer now emits a single
  chained `exec swaymsg "..."` invocation that declares every
  workspace's home up front (using `workspace number N output X`
  to target the numeric slot), then walks 1..9 issuing
  `workspace number N; move workspace to output X` to actively
  relocate each one. Final command is `workspace number 1` so
  focus lands on the leftmost-rank monitor (typically the user's
  primary attention area after docking).

### Improved

- **Profile matching is more robust against port reassignment.**
  Manufacturer/model/serial info from EDID is now persisted in
  the kanshi config as a
  `# kanshi_gui:edid '<port>'='<manufacturer>'` comment
  annotation. Previously the on-disk profile only knew the port
  id, so plugging the same physical monitor into a different
  port (e.g. HDMI-A-1 → HDMI-A-2) broke matching across
  restarts. Within a single session, EDID rehydrates from live
  outputs; the annotation extends that robustness across app
  restarts.
- **`_findProfileMatchingCurrent` now uses claim-based two-pass
  matching.** A profile with a single Samsung output can no
  longer spuriously match a desk with two physically identical
  Samsungs (the old any-match logic let one profile slot claim
  both connected outputs and trip a false-positive auto-switch).
- **Undo against an auto-switch arms the suggestion cooldown.**
  If the user undoes the auto-switch (toast button or Ctrl+Z), a
  flaky cable wiggle that re-emits the same connected set will
  not yank them back into the profile they just walked away from
  for at least 30 seconds.

## 1.4.3 — 2026-05-06

### Fixed

- Mirroring no longer leaves orphan `wl-mirror` processes alive
  after the user clicks "Stop mirroring", and no longer cycles
  into the recursive picture-in-picture state observed in the
  wild on a 2x Samsung + 1x InfoVision setup. Three coordinated
  changes:

  1. **Mirror state is now persisted as a `# kanshi_gui:mirror`
     annotation, not an `exec wl-mirror` hook.** The exec hook
     made kanshi a second lifecycle owner of every wl-mirror
     process: every `kanshictl reload` re-ran the line and
     spawned an additional wl-mirror window on the destination,
     producing duplicates and — when two mirrors targeted each
     other through different paths — recursive PIP. The
     annotation pattern keeps kanshi blissfully ignorant of
     mirroring; the GUI's MirrorRunner is the sole owner.
  2. **`setMirror` and `setWorkspaceRank` now flush the save
     synchronously before triggering `kanshictl reload`.**
     Previously the 600 ms debounce meant the reload could read a
     stale config (with the *previous* mirror's exec hook still
     in it) and respawn the mirror we were about to tear down.
  3. **`MirrorRunner.start` and `.stop` now scan the live
     process table via `pgrep -fa wl-mirror` and kill any
     external instance targeting the same destination.** Combined
     with a new `purgeExternalNotMatching` sweep run from
     `_reconcileMirrors`, this catches orphans left behind by
     older releases, hand-edited kanshi configs that still hold
     `exec wl-mirror` lines, or any GUI session that crashed
     before its `dispose` could fire.

  The parser still accepts the legacy `exec wl-mirror` form for
  backward compatibility — old configs migrate silently on the
  next save.

## 1.4.2 — 2026-05-06

### Fixed

- `deleteProfile` now correctly shifts `_activeProfileIndex` down
  when the deleted profile sat at a lower index than the active
  one. Previously the active index pointed past the end of the
  list (or at a different profile) → `RangeError` on the next
  `activeProfile` access.
- `undo` / `redo` now persist the restored snapshot to disk
  immediately (bypassing the 600 ms debounce) and trigger
  `kanshictl reload` so the live compositor catches up. Before
  this fix the GUI showed the rolled-back layout while the
  compositor still ran the post-mutation one — visually confusing
  and easy to miss.
- `undo` / `redo` cancel any pending custom-mode auto-revert
  timer and any active SafetyNet guard on the way through. Without
  this an `applyCustomMode` that was undone seconds before its
  15-second auto-revert window expired would still fire its
  revert callback and re-apply the pre-custom mode the user no
  longer expected.
- `setActiveProfile`, `renameProfile`, `deleteProfile` now bounds-
  check their `index` argument: out-of-range calls are no-ops (or
  return an `OpResult.err` for `renameProfile`) instead of throwing
  `RangeError`.

### Internal

- Cleaned up dead branch and redundant pre-loop in the hotplug
  listener: the per-id session removal that was duplicating
  `_cancelInFlightDrags`'s work, plus the empty `if (hadActiveDrags)`
  branch that did nothing.
- New `test/end_to_end_smoke_test.dart` (12 tests) exercises a
  realistic user journey through drag + mirror + undo + redo +
  multi-profile flows with cross-feature invariant checks.
- New `test/hardening_edges_test.dart` (17 tests) targets the
  out-of-range guards, mirror-lifecycle/undo interactions,
  layout-math zero-cases, config-write robustness on missing
  directories, identify-on-fully-mirrored setups, and drag pipeline
  edges (snapAndCommit without beginDragSession, no-movement
  drags). 213 tests total, `flutter analyze` clean.

## 1.4.1 — 2026-05-05

### Added

- **Undo / redo with `Ctrl+Z` and `Ctrl+Shift+Z`** (`Ctrl+Y` also
  works as a redo alias). Every mutation that touches profile state
  pushes a deep snapshot onto the undo stack before applying its
  change: drag commits, scale commits, mode changes, custom modes,
  enable/disable, mirror set/clear, workspace-rank changes,
  rearrange-layout, profile create/rename/delete, and profile
  switches. Drags are recorded against the **pre-drag rollback**
  (not the last mid-drag frame) so undo always returns to where the
  layout was when the drag started. The stack is capped at 30
  entries; redo lives only until the next mutation, at which point
  the forward path is invalidated. A drag cancelled by hotplug or
  profile-switch leaves no undoable entry — the rollback is silent
  by design.

## 1.4.0 — 2026-05-05

### Added

- **Drag-to-mirror**: drop a monitor tile substantially on top of
  another (≥70% area coverage) and a confirmation dialog asks
  whether to set up a mirror. Confirming reverts the drag-position
  and calls `setMirror`; declining continues with the regular
  snap-and-commit position drag. The detection lives as a pure
  geometry helper (`LayoutMath.detectMirrorDropTarget`) so it has
  no extra coupling to the gesture pipeline; it runs only after
  `onPanEnd` so the existing snap/alignment math is untouched
  during the drag itself. Disabled tiles and mirror destinations
  are skipped as drop targets — the latter are filtered out of the
  layout entirely, so a drop on their phantom rect would feel
  arbitrary. Available only on backends that support mirroring AND
  when wl-mirror is installed; otherwise the menu-based
  "Mirror onto…" path remains the only way in.

## 1.3.6 — 2026-05-05

### Added

- Hotplug events now surface a "Setup matches profile X (N of M
  outputs). Switch?" SnackBar when the connected output set fits a
  non-active profile better than the currently active one. The
  controller never auto-switches — kanshi already does its own
  matching and we don't fight it — so the toast is purely
  informational with a "Switch" action that activates the
  suggestion. Suggestions are suppressed for 30 seconds after a
  manual profile switch so the user isn't nagged into reverting
  what they just chose. Confidence is `matchedScore /
  max(profileEnabled, currentEnabled)`, where each match
  contributes 1.0 (id-exact) or 0.7 (manufacturer-only fallback);
  the default floor is 0.5.

## 1.3.5 — 2026-05-05

### Added

- "Identify Displays" now also reports the physical screens hidden
  behind a mirror. Mirror destinations are filtered out of the GUI
  layout entirely (their pixels belong to the source), so they used
  to be invisible during identify. The controller now numbers all
  enabled outputs — sources, regular tiles, and destinations — and
  the source tile renders small cyan `+N` chips next to its main
  identify number, one per destination it occupies. The swaynag
  banner spawn keeps skipping destinations: their physical screens
  already display the source's number via wl-mirror, and printing a
  second banner on a hidden workspace would just be noise.

## 1.3.4 — 2026-05-05

### Internal

- Audited the coordinate-system contract for mixed-scale (1× + 2×)
  layouts. The codebase is already internally consistent: tile
  `x`/`y` are logical (post-scale) layout coordinates — the same
  space Sway's `output position X Y` IPC and kanshi's config syntax
  consume — while `width`/`height` are the physical panel mode
  dimensions, with `scale` tying them together. A 4K display at
  scale 2.0 placed flush-right of a 1080p neighbour sits at
  `x = 1920`, not `x = 3840`. Locked the contract in place with
  golden tests (`test/hidpi_mixed_scale_test.dart`) and a
  load-bearing doc-comment on `MonitorTileData`.

## 1.3.3 — 2026-05-05

### Fixed

- A monitor unplugged or replugged in the middle of a tile-drag no
  longer leaves the canvas in a half-committed state. The controller
  now exposes a monotonically increasing `dragCancelEpoch`; the
  Sway-style hotplug listener and `setActiveProfile` bump it whenever
  they invalidate in-flight drags. Each tile snapshots the epoch at
  `onPanStart` and aborts subsequent `onPanUpdate` / `onPanEnd`
  events when the value advances — the dragged tile snaps back to
  its pre-drag origin and no commit is sent. The pre-drag rollback
  is also stored inside the controller's drag session so the rollback
  is applied to the active profile, not just the visual position.

## 1.3.2 — 2026-05-05

### Fixed

- Subprocess calls (`swaymsg`, `wlr-randr`, `kanshictl`, …) can no
  longer hang the apply pipeline indefinitely. `ProcessRunner.run`
  now enforces a default 5-second timeout: if the child is still
  alive when the timer fires it gets `SIGTERM`, then `SIGKILL`
  500ms later, and the call returns a synthetic non-zero
  `ProcessResult` whose `stderr` reads `"<exe>: timed out after 5s"`.
  Streaming subscriptions (`swaymsg -t subscribe -m`) are
  unaffected — they're long-running by design.

## 1.3.1 — 2026-05-05

### Changed

- Saving the kanshi config is now crash-safe and keeps a rolling
  history of the last 10 versions. Each save first snapshots the
  current live config to `~/.config/kanshi/config.bak.<unix-ms>`,
  then writes the new content to a temporary sibling and renames
  it over the live file (atomic on POSIX). Older backups beyond the
  newest 10 are pruned. Previously a single `config.bak` was
  overwritten on every save and the live file was rewritten in
  place, so a crash mid-write — or a writer regression — could
  leave an unrecoverable half-written config and clobber the only
  rollback point.
- `restoreBackupAndApply` now picks the newest timestamped backup,
  not a fixed `config.bak` path.

### Internal

- `ConfigService.backupPath` constructor argument renamed to
  `backupPrefix`. The default value is unchanged
  (`~/.config/kanshi/config.bak`), but new backups are written as
  `<prefix>.<unix-ms>` instead of overwriting the prefix itself.

## 1.3.0 — 2026-05-05

### Added

- "Workspace position" submenu on each monitor tile's three-dot menu.
  Pick `Position 1`/`Position 2`/… to override which slot this monitor
  occupies in the left-to-right workspace distribution, or `Auto
  (left-to-right)` to clear the override and fall back to X-position.
  Choosing a slot that another monitor already holds swaps with that
  monitor so all positions stay unique. Overrides are persisted in the
  kanshi config as `# kanshi_gui:rank '<id>'=<n>` annotations and read
  back on the next app start / `kanshictl reload`.

### Changed

- Workspace numbering on the Sway backend is now **interleaved
  left-to-right**, not ascending in blocks. With N enabled outputs,
  workspace `w` lands on the monitor whose left-to-right rank equals
  `(w - 1) mod N`. So two screens give the left one workspaces
  1/3/5/7/9 and the right one 2/4/6/8; three screens give 1/4/7,
  2/5/8, 3/6/9. The number-keys 1..9 thus walk left-to-right across
  the displays and loop back as you press higher numbers, matching
  what most users perceive as "workspace 1 = first screen".

  Previous releases (≤1.2.2) numbered ascending from the leftmost
  monitor and only assigned one workspace per screen; 1.2.3 (skipped)
  briefly tried right-to-left blocks of three. Both turned out to be
  the wrong default — the interleaved scheme keeps the keys 1..N
  walking the displays in physical order regardless of how many
  monitors are attached.

## 1.2.2 — 2026-05-05

### Changed

- Mirror layout now collapses both physical screens into a single tile
  in the GUI, with cyan accent + "⇄ Mirrors to <dst>" label, instead of
  parking a separate ghost destination tile in a side lane. Two
  monitors that show the exact same pixels were rendering as two
  independent tiles, which suggested they had separate roles in the
  layout — they don't. The "Stop mirroring to X" item moved to the
  source tile's three-dot menu so the mirror can be released without
  reaching for an absent destination tile.

## 1.2.1 — 2026-05-05

### Fixed

- Mirror feature now actually mirrors. The previous release built the
  `wl-mirror` invocation in the wrong order (`wl-mirror SRC
  --fullscreen-output DST --fullscreen`), which wl-mirror rejected with
  "unexpected trailing arguments after output name" — the user saw a
  blank blue window appear on a random workspace. Both the live spawn
  and the kanshi-config exec hook now use the correct order:
  `wl-mirror --fullscreen-output DST SRC`. Parser accepts both orders
  for forward compatibility.

### Added

- "Identify displays" lightbulb now also flashes the number on the
  physical screen via `swaynag` (Sway only) — not just inside the GUI
  canvas. Disabled and mirrored tiles are skipped (the latter would
  otherwise paint twice on the source's pixels). On wlr-randr-based
  compositors the in-GUI overlay remains the only identify aid.

## 1.2.0 — 2026-05-05

### Added

- **Display mirroring** on the Sway backend. Open a tile's three-dot menu
  → "Mirror onto…" → pick another enabled output to make this monitor
  show the same content. The relationship is per-profile; switching
  profiles tears down the mirrors of the previous profile and brings up
  the new ones. "Stop mirroring" releases the bond again.

  Sway 1.11 has no native `output mirror` IPC, so the engine is the
  external `wl-mirror` tool. The Debian package now `Recommends:
  wl-mirror`, so a default `apt install kanshi-gui` pulls it in
  automatically; users who don't need mirroring can opt out with
  `--no-install-recommends`. On other backends (wlr-randr, noop) the
  menu entries are hidden entirely; on Sway without wl-mirror
  installed, they are also hidden until the binary is in `$PATH`.

  Mirrored tiles render with a cyan border + "⇄ Mirror of <src>" badge
  and are parked in their own lane beside the active cluster — so the
  layout never visually overlaps an independent monitor with one that
  inherits its content. Drag, resize and mode change are disabled on a
  mirror tile (those properties are inherited from the source).

  Mirror state survives kanshi-gui restart via an `exec wl-mirror …`
  hook injected into the relevant Sway profile in the kanshi config.

  Cycles (A→B + B→A) and chains (A→B then B→C) are rejected at the
  controller; the runner auto-respawns wl-mirror up to 3 times in 30s
  when its window is closed accidentally and surfaces a "give up"
  state when the budget is exhausted.

## 1.1.5 — 2026-05-05

### Changed

- Disabled monitors no longer render on top of the active layout. Sway
  parks disabled outputs at (0, 0), which previously stacked them on
  whichever monitor occupied origin — looking like a dirty grey overlap.
  The canvas now parks each disabled tile in a vertical column to the
  right of the active cluster (display-only; the stored coords stay
  intact so re-enabling brings the monitor back to its real position).
- Snap and overlap detection ignore disabled monitors: they were never
  visible at the snap target's coordinates anyway, so they no longer
  produce phantom snap targets when dragging an active tile.

## 1.1.4 — 2026-05-05

### Fixed

- A monitor disconnected while the user was dragging it left the layout
  canvas pinned to a bounding box that no longer existed; the next drag
  projected against stale coordinates. Hotplug now releases the pin and
  closes the drag session for any vanished output.
- Profile re-hydration matched on `id` *or* manufacturer string with
  short-circuiting: with two physically identical monitors (same EDID on
  two ports) both profile entries silently collapsed onto whichever live
  output was first in the list, swapping mode lists between the two
  screens. Re-hydration now runs in two passes — exact `id` match first,
  manufacturer fallback only on the still-unclaimed live outputs.
- The "revert last custom mode" memory was global and persisted across
  profile switches; reverting after a switch could replay an unrelated
  prior mode. Switching profiles now clears the cache and cancels any
  pending auto-revert timer.

## 1.1.3 — 2026-05-05

### Fixed

- Stop the layout canvas from reflowing under the cursor while a drag is in
  progress. Dragging a monitor above (or left of) origin pushed the
  bounding box outward, which re-scaled and re-offset every other tile
  every frame — the visible result was tiles "jumping", overlapping and
  leaving ghost imprints. The canvas now snapshots the bounding box at
  drag start and only releases the pin on drag end, so non-dragged tiles
  stay put and the dragged one follows the cursor pixel-perfectly even
  into negative coordinates.

## 1.1.2 — 2026-05-04

### Fixed

- Live apply no longer fails with `swaymsg: invalid option -- '4'` when a
  monitor is stacked above origin (negative Y position). `swaymsg` runs its
  argv through `getopt` before joining the message, so `"-1440"` was parsed
  as the option flags `-1`/`-4`/`-4`/`-0`. The apply call now prepends `--`
  to stop option scanning before the message starts.

## 1.1.1 — 2026-04-29

### Fixed

- Release `.deb`s are now built inside a Debian Bullseye container so the
  binaries link against glibc 2.31 instead of the runner's glibc
  (2.35 on `ubuntu-22.04-arm`, 2.39 on `ubuntu-latest`). The 1.1.0 packages
  failed to start on Pi OS Bullseye, Debian 11 and Ubuntu 20.04 with
  `version 'GLIBC_2.34' not found`. Both architectures now run on anything
  glibc ≥ 2.31.

## 1.1.0 — 2026-04-29

### Added

- **Live apply on release** — drag, scale or rotate a monitor and the change
  is pushed to the running compositor immediately, no more "Save & restart"
  click for every layout tweak.
- **Safety-net for risky ops** — mode changes and output-disables get a
  15-second countdown banner with Keep / Revert buttons; chained changes
  share a single banner that always reverts to the pre-chain state.
- **Hard block** against disabling the last enabled output.
- **Snap guides à la Figma** — visible cyan lines while dragging show
  exactly which edge or alignment is engaging.
- **Corner snap with axis alignment** — when an edge snaps, the orthogonal
  axis additionally rasters onto top / bottom / center of the neighbour.
- **Smarter alignment magnet** — after the user pulls out of an alignment
  twice in the same drag, that axis stays free for the rest of the grab;
  a fresh grab restores the full snap help.
- **Scale snap reform** — sensible target values (1.0 / 1.25 / 1.333 / 1.5
  / 1.75 / 2.0 / 2.5 / 3.0), commit-on-release only, direction-aware so
  you never feel "glued" to integer scales.
- **Hotplug listener** — the app reacts to monitor connects/disconnects
  without a manual refresh and shows a toast.
- **`kanshictl reload`** is preferred over `pkill kanshi` when available
  — no flicker on save & restart.
- **Identify Displays** button (light-bulb icon) flashes pulsing numbers
  on each tile for three seconds.
- **First-run wizard** — three-step onboarding that detects the backend,
  lists outputs and proposes a sensible profile name.
- Compositor-agnostic backend abstraction (Sway, wlr-randr, Noop) with
  auto-detection at startup.
- Headless probe tool: `dart run tool/probe_outputs.dart`.

### Changed

- `swaymsg output … position` now correctly receives space-separated X Y
  arguments (was comma-joined, which Sway rejected).
- `apply()` picks the mode that matches the current width/height/refresh
  rather than blindly using the largest mode in the list.
- `kanshi config` writer makes the Sway-specific `exec swaymsg "workspace …"`
  injection opt-in based on the active backend (kept on for Sway, off for
  wlr-randr-based compositors).
- The compositor support matrix in the README is now honest: Sway full,
  Hyprland / Wayfire / other wlroots via wlr-randr, GNOME on Wayland not
  yet supported.

### Fixed

- `withOpacity()` deprecation warnings on newer Flutter SDKs.
- `library_private_types_in_public_api` lint in `createState()` overrides.
- Sidebar animation icon out-of-sync with the sidebar state at startup.
- `_buildAndSave` no longer mutates fields inside `setState`.
- Sway literal `"Unknown"` strings no longer leak into the manufacturer
  display label.
- `dpkg-deb` warning about file ownership in `scripts/build_deb.sh`
  (now passes `--root-owner-group`).

### Internals

- 1573-line god widget refactored into a `KanshiController`
  (`ChangeNotifier`), pulled `LayoutMath`, `KanshiConfigParser`,
  `KanshiConfigWriter` and the backend layer out of the page.
- Test suite grew from 0 → 79 tests covering layout, parser, writer,
  Sway / wlr-randr backends, controller, safety-net, drag-session
  alignment escapes, scale snap and the first-run helpers.

## 1.0.2

- Initial release with manual save / restart workflow.
