# Dynamic Type + contrast pass (2026-12-25)

## Dynamic Type

Root cause found: `TypeScale` used fixed `.system(size:)` points, which
ignore Dynamic Type entirely. Now text styles with identical default
sizes (title2 22 / headline 17 / callout 16 / subheadline 15 /
footnote-medium 13, was 14 / caption 12 / caption2 11), so everything
scales. Didot already used `relativeTo: .largeTitle`.

Fixed-layout surfaces cap growth instead of bursting; VoiceOver labels
carry full content at any size:

| Surface | Cap | Why |
|---|---|---|
| Tab bar | xxxLarge (existing) | 3 columns |
| Area spines | xxxLarge | rotated name, fixed height |
| Desk page | xxLarge | fixed 232pt page, Didot hero |
| Calendar pad | xxxLarge | 7-col grid, 28pt tiles |
| Notification B (rich) | xxxLarge | fixed date column + trio |
| Island expanded centre | xxxLarge | fixed island geometry, 44pt circles |

Notification/island title+context converted to text styles; they wrap
(2 lines) and truncate. Settings rows already wrap (no line limit);
icon badges are decorative/hidden. Remaining fixed sizes are icons,
mono stamps, badges, and timer numerals — intentional, spoken labels
exist. Verify at AX3/AX5 on device: spines, pad TODAY caption, desk
ring %, Settings value rows.

## Contrast (WCAG, computed)

Passing as-is: ink/paper 16.40, ink/card 17.87, secondary/paper 5.13,
secondary/card 5.59, secondary/cardHover 4.87, overdue/paper 6.03,
milestone/paper 6.51; AMOLED ink 18.77, secondary 7.94 (card 7.28),
overdue 9.20, milestone 12.58; selected tab 16.40/18.77. Area text
partners (`Color.text(hex:)`) adjust to >=4.5:1 on both themes for
every seed colour (verified computationally, e.g. #10B981 -> #0B7A55
4.91 light, raw 8.28 dark).

Fixed:
- Unselected tab label: ink 55% = 3.88:1 on warm paper -> 68% = 5.92:1
  (dark was already 5.70:1).
- White text on area fills (spine name/count/icon, chapter band,
  swatch check): 2.54-3.77:1 on most seeds. New `Color.onFill(hex:)`
  picks white or warm ink, whichever contrasts more; ink reaches
  >=4.5:1 on all seeds except #2563EB/#7C3AED where white wins
  (5.17/5.70). Count pill now onFill 18% behind onFill text (was
  white-on-white-24%, ~1.5:1).

Not text, exempt: dots/rings/glows (stored colour), hairlines, clips,
glass material itself (label ratio computed against page; blur over
spines only raises local contrast variance — check on device).
