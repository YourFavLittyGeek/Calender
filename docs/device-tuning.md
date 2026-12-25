# Device tuning checklist

All constants live in `Tuning` (App/Calender/Design.swift) — change
there only. Run on a real iPhone, one hand, thumb only. For each:
do the script 5x, report "good / too X" in those words; values get
adjusted from that, not guessed here.

## Swipe (72 / 128 / 10, resistance .35, projection .35, settle .32/.82)
- Short: slow-drag a Today card left until icon pops, release.
  Report: did Complete fire easily, or did you have to travel far?
- Long: drag further to Focus; right-long to Delete (undo after).
  Report: reachable without regripping? Ever fired by accident?
- Boundary: hover exactly at each threshold, wiggle ±2pt.
  Report: icon/haptic flicker? (hysteresis 10)
- Flick: quick short flicks both ways; flick-back from past short.
  Report: commits/cancels match intent? (projection .35)
- Scroll: fast vertical scroll starting on cards; page rooms by
  swiping on cards vs header. Report: any accidental swipe/page?
- Peek: fresh install / reset hints, open Today. Report: nudge
  noticed, understood, annoying? (peek -34)

## Tab capsule (220ms)
- Swipe rooms repeatedly, watch capsule. Report: follows late,
  early (fights page), or glued? First candidate if late: 160ms.
- Tap tabs: capsule must move instantly, no delay.

## Calendar peel (.75s, commit 35%, curl 56)
- Slow drag up 10/25/40% and release each. Report: spring-back vs
  commit boundary feels where expected?
- Flick up/down fast. Report: flip completes, no stuck half-page?
- Drag starting on a day tile / Upcoming row. Report: peel vs
  scroll/tap conflicts?

## Haptics (semantic: selection / success / impact)
- Tab change, tier change, commit, delete, threshold tick.
  Report per event: too strong / too weak / missing / double.
  Fix = swap semantic at call site (grep appSensoryFeedback).

## Also eyeball while there
- AX3 text size: spines, pad, desk page, Settings (caps in
  docs/accessibility-pass.md).
- Glass tab over bright spines, light + AMOLED.
- Island 44pt circles: tappable without opening app?
- Notification B expanded: trio tap targets, date column.
