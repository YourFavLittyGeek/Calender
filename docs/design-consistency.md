# Design consistency (Step 3, local)

One token source: `App/Shared/DesignTokensShared.swift`, compiled
into exactly six targets by explicit `PBXBuildFile` entries in
`project.pbxproj` — Calender, CalenderWidgets,
CalenderNotificationContent, CalenderShare, CalenderWatch,
CalenderWatchWidgets (not CalenderUITests). It is not in a
file-system-synchronized folder, so membership cannot drift by
dropping a file in a folder. App-only components/motion/tuning stay
in `App/Calender/Design.swift` (reads `AppSettings`).

Moved there verbatim from `Design.swift`: colour tokens + `RGB`
contrast maths, `TypeScale`, `Spacing`, `Radius`, `TokenShadow`.
Added: lamp/lampRoom/warmWhite, ringGreen, tomorrow, swipe action
palette, wrist palette, clip metal stops. Deleted restatements:
widget `Paper`, Live Activity `Lamp`, FocusView lamp pair,
notification/share local palettes, watch palette + complications'
amber/green literals. On watchOS the adaptive colours resolve to
their dark partner (no `UIColor` trait colours; face is always
dark). Stored identifiers unchanged: bundle IDs, accessibility
identifiers, per-area stored `iconName` values, widget kinds.

## Rules

- **Didot**: one spelling `"Didot"`, always
  `relativeTo: .largeTitle`, via `TypeScale.display/displayBold`.
  Display only, **≥ 28pt floor** (clamped in the token). Leaks
  fixed: focus pill timer 19 → mono headline; history day 22 →
  SF title; repetition preview 24 → displayBold 28; compact
  Dynamic Island timer 15 → mono (expanded/lock stay Didot);
  `Didot-Bold` (widgets, watch) → `displayBold`.
- **Mono**: `TypeScale.mono` / `monoText` only (watch:
  `watchMono`, same design, ScaledMetric). No ad-hoc
  `design: .monospaced` outside the token definitions.
- **Icon sizes by role** (`IconRole`): badge 15, tab 20,
  swipe 24, row 17. Applied at Settings/history/routine badges,
  room tab, both swipe layers (26 and 20 → 24, per
  ui-gestures.md), menu gear, editor/notification row glyphs,
  icon pickers. Raw `icon(_:)` remains for documented one-offs:
  hero/empty-state glyphs, tile-scaled icons, inline caption
  glyphs, watch/widget fixed-layout glyphs.
- **Icon weight**: explicit light everywhere custom-drawn.
  Exceptions: inline glyphs in their adjacent label's
  size/weight (chevrons, checkbox tick, pill dismiss, TagPill,
  sparkles/status marks) for legibility at caption sizes;
  system-rendered surfaces (menus, Control Center/accessory
  gauges, `Label` in system lists) inherit platform weight.
- **Filled glyphs**: status marks only — warning triangle,
  success check, streak flame, literal `circle.lefthalf.filled`
  appearance glyph, diamond ornament dot. Actions/navigation are
  outline: `trash.fill`/`play.fill`/`xmark.circle.fill` →
  outline forms.
- **Glyph semantics** (`Glyph`): settings `gearshape` (incl.
  open-iOS-Settings rows, was `gear`); area `square.grid.2x2`
  (Manage Areas, editor Area, default area, @Area pill incl.
  unknown, no-area fallback — was `tag`/`folder`); project
  `folder`; tag `tag` (+tags only); rooms `square.stack.3d.up`
  (Start room row, Areas tab — was conflated with area).
- **Type weights**: named variants (`bodyMedium`,
  `calloutSemibold`, `captionSemibold`, …) replace call-site
  re-weighting; redundant overrides (token already that weight)
  removed. Remaining `.weight(...)`: 3 state-conditional
  (selected/displayed) + 5 explicit-light caption glyphs.

## Share extension identity

Display name `Calender` (target build settings, both configs),
bundle `com.yourfavlittygeek.calender.share`, principal class
`ShareViewController`, activation text/one web URL/one web page —
unchanged. The slip now draws entirely from shared tokens
(page/ink/secondary/paper gradient, TypeScale, mono link, light
outline glyph, ink Add pill, radius 12 matching the in-app slip),
so it is the same paper slip as in-app capture, in both themes.

## Verification (local, uncompiled)

No Swift toolchain on this machine; nothing here is compiled or
device-proven. Checked mechanically: brace/paren balance in every
Swift file; pbxproj 133 objects, all IDs unique, no undefined
references, braces/parens balanced; Sources-phase → target mapping
shows DesignTokensShared in exactly the six UI targets; no
duplicate token type definitions; no `Didot-Bold`, no local
palettes, no `.fill` action glyphs, no `gear`. Needs CI/device:
dynamic `UIColor` token resolution inside widget/notification/
share rendering, watchOS compilation of the shared file, Didot
bold via weight on watch, 24pt swipe icon and 28pt repetition
preview layout.

## Spiral clips through the paper (STEP 5, local)

One shared `SpiralClips` in `DesignTokensShared.swift` for desk
page (8), calendar pad month/week/year (11), day sheet (11, new
paper header — it had no clips; count = the pad's), widgets
(3/3/5/7) and notification rich view + in-app preview (2). The
app-only copy in `Design.swift` and the widget/notification
capsule copies are deleted. Counts and clip footprints are each
surface's existing ones.

Geometry by construction: each clip is one cell, front leg and
punch hole share its centre line, and
`holeCentreY = clipOffsetY + clipHeight - clipWidth/2` below the
top edge — the centre of the leg's rounded end cap IS the hole
centre (leg centre = hole centre, x and y). Loop above the
edge, back leg behind the paper (`.behindPaper` / `.overPaper`
sandwich where the surface owns its paper; widgets use
`.complete`, back leg edge-clipped, because their paper is the
WidgetKit container background), front leg over the paper into
the hole, hole inner-shadow top rim + lit lower rim, paper-lift
crescents, one small tight dark contact shadow. Layout height
stays `clipHeight`; the rise above the edge is a visual offset,
so no surface budget moves. Widget `horizontalPadding` is now
edge-to-first/last-centre (old padding + half the old capsule),
so centres stay put; the large pad's centres now sit exactly
over the grid columns. Icon generator mirrors the geometry
(7 clips, centres unchanged, back leg drawn before the sheet)
and the three PNGs were regenerated. Local only, uncompiled
(no Swift toolchain here); needs CI/device visual check.
