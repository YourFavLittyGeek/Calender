# Design system

Phase UI-0, for review. Nothing here is implemented.

Contrast values were calculated with the WCAG formula. Everything visual still has to be judged on real screens.

## Approach

- **Use Apple's components** for bars, sidebars, sheets, menus, switches, fields and dialogs. They bring the current system look, accessibility and future changes with them. On OS 26 and later this includes [Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass), and on iOS 18 and macOS 15 the earlier materials.
- **Design our own** only where Apple has nothing: task row, calendar block, routine marks, progress ring, suggestion card, timeline.
- **Content is opaque.** Translucent material is left to bars and floating controls. Rows and cards do not imitate it.
- Names describe a purpose, such as `textSecondary`, not a look, such as `gray3`.

## Typography

The system font and Apple's text styles only, so that text follows your size setting. No fixed sizes.

| Use | Text style | Weight |
|---|---|---|
| Screen title | `largeTitle` on iPhone and iPad, `title2` on Mac | Bold |
| Task title in its detail | `title2` | Semibold |
| Section heading | `headline` | Semibold |
| Row title | `body` | Regular |
| Row details | `subheadline` | Regular |
| Block text in the calendar | `caption` | Medium |
| Numbers that change or align | The same style, with equal-width digits | |

- Section headings use normal capitalization, not capitals. The sketches use capitals only because they are plain text.
- Titles wrap to two lines in lists, and fully in details. Text is never cut when a larger size is set.
- Notes have a reading width of at most 680 points.

## Spacing and grid

A base of 4 points.

| Token | Points | Use |
|---|---|---|
| `xs` | 4 | Icon to text |
| `s` | 8 | Inside rows and chips |
| `m` | 12 | Between rows of a card |
| `l` | 16 | Screen margin on iPhone, card padding |
| `xl` | 24 | Between sections, screen margin on iPad and Mac |
| `xxl` | 32 | Above a main title |

System margins and safe areas come first. Widths are never tied to a device.

| Column | Minimum | Preferred | Maximum |
|---|---|---|---|
| Sidebar | 200 | 240 | 320 |
| Task list | 320 | 400 | 720 |
| Inspector | 280 | 320 | 400 |

## Corners and elevation

| Element | Radius |
|---|---|
| Chip, calendar block | 6 |
| Field, small card | 10 |
| Card | 14 |
| Sheet, window, button | System |

Corners are continuous. A shape inside another has a smaller radius than its container.

| Level | Used for | Light | Dark |
|---|---|---|---|
| 0 | Page, lists | None | None |
| 1 | Cards | Background difference, no shadow | Lighter background |
| 2 | Add button, undo message | Soft shadow: 8 blur, 2 down, 12% | Lighter background and a hairline |
| 3 | An item being dragged | 16 blur, 6 down, 18% | The same, and a hairline |

Shadows only mean "this floats". Nothing else has one.

## Colors

### Semantic colors

System colors for backgrounds, separators, fills and text wherever they exist. Our additions:

| Token | Light | Dark | Use |
|---|---|---|---|
| `accent` | #1D4ED8 | #7AA7FF | Buttons, selection. One accent for the app |
| `overdue` | #B42318 | #FF8A80 | Overdue, over budget, permanent deletion |
| `suggestion` | #4F46C8 | #ABA6FF | Anything waiting for approval |
| `textSecondary` | #5B5B61 | #B0B0B8 | Details |

Red means overdue or destructive, and nothing else. Priorities therefore do not use it.

### Category and project colors

**The built-in colors on `main` cannot be used for text.** Against white, six of nine are below the 4.5:1 needed for normal text, and one is even below the 3:1 needed for icons:

| Built-in color | Contrast on white | Text (4.5) | Icon (3.0) |
|---|---|---|---|
| Personal `#10B981` | 2.54 | No | **No** |
| Learning `#D97706` | 3.19 | No | Yes |
| Routines `#EC4899` | 3.53 | No | Yes |
| Household `#EA580C` | 3.56 | No | Yes |
| Travel `#0891B2` | 3.68 | No | Yes |
| Financial `#059669` | 3.77 | No | Yes |
| Administrative `#64748B` | 4.76 | Yes | Yes |
| Professional `#2563EB` | 5.17 | Yes | Yes |
| Research `#7C3AED` | 5.70 | Yes | Yes |

Personal and Financial are also two similar greens. The proposal is a palette of pairs. The lowest value was measured against the page and card backgrounds of each theme (#FFFFFF and #F2F2F7, then #000000, #1C1C1E and #2C2C2E):

| Name | Light | Lowest | Dark | Lowest | Built-in category |
|---|---|---|---|---|---|
| Blue | #1D4ED8 | 6.01 | #7AA7FF | 5.84 | Professional |
| Violet | #6D28D9 | 6.37 | #B79CFF | 6.11 | Research |
| Green | #0B7A4B | 4.83 | #4ADE9C | 8.11 | Personal |
| Olive | #5B6B00 | 5.30 | #C2D34A | 8.44 | Financial |
| Amber | #975A00 | 4.98 | #F2B544 | 7.61 | Learning |
| Slate | #475569 | 6.79 | #A9B6C8 | 6.78 | Administrative |
| Teal | #0B6E85 | 5.25 | #56CFE6 | 7.61 | Travel |
| Pink | #BE185D | 5.41 | #FF8FBE | 6.59 | Routines |
| Orange | #B23A06 | 5.38 | #FF9B63 | 6.72 | Household |

- Custom categories and projects choose from these nine or no color. A free color picker is left out, because it cannot guarantee readable text.
- The data stores one color. The interface finds its pair in this table (D8). An unknown color from an import is used only for a small swatch, never for text.
- **Category and project must not be confused.** A category is a colored **icon**. A project is a colored **ring** that shows progress.
- If a block has room for one color, the order is project, category, neutral.

### Icons for built-in categories

Two current icons clash with the interface: `magnifyingglass` (Research) means search, and `folder` (Administrative) means project. Candidates are `text.book.closed` and `tray.full`. Final icons are chosen in Apple's SF Symbols app, which needs a Mac.

## Six things that must never look alike

Each differs in **shape and icon**, so that color is never the only sign.

| Thing | In a list | In a calendar | Icon |
|---|---|---|---|
| **Task** | Round checkbox and a title | Not shown by itself | `circle` |
| **Planned day** | Sun and day in the second line, "☼ Thu", in neutral text. Never red | **Not in the hours.** A count in the strip, and the tray | `sun.max` |
| **Deadline** | Flag and day at the end of the row | A flag in the all-day strip, or a thin line at its time. **Has no height,** because it takes no time | `flag` |
| **Work block** (scheduled time) | Filled square and time in the second line | **Filled** block in the project color, with the task's checkbox | `square.fill` |
| **Event** | Colored bar at the start, no checkbox | **Outlined** block, light fill, a bar in its calendar's color, no checkbox | `calendar` |
| **Reminder** | Bell and time in the details | A small bell beside the hours | `bell` |

Two more appear beside them:

| Thing | Look | Icon |
|---|---|---|
| **Routine occurrence** | Double ring instead of a checkbox | `repeat` |
| **Suggestion** | **Dashed** outline, no fill, and the word "Suggested" | `sparkles` or `bolt` |

A free or declined event has a lighter outline and does not count as busy.

## Priority

| Priority | Mark | In lists |
|---|---|---|
| Urgent | Two exclamation marks on a filled shape | Always shown |
| High | One exclamation mark | Always shown |
| Medium | No mark | Nothing |
| Low | Arrow down | Only in details and when grouped by priority |

If every row has a mark, none stands out. Medium is the default and needs none. Spoken labels name all four.

## Status

| Status | Sign | Words |
|---|---|---|
| To do | Empty circle | |
| In progress | Half-filled circle | In progress |
| Completed | Filled circle with a check, struck through, dimmed | Completed 3 May |
| Overdue | `overdue` text and the day. Only for a passed deadline | Due yesterday |
| Planned day passed | The sun, in neutral text | Planned Tuesday |
| Blocked | Chain icon | Waiting for [task] |
| Paused | Two bars | Paused until 20 May |
| Completed during a pause | Filled circle with a ring | Completed, during a pause |
| Missed | Cross | Missed |
| Skipped | Short line | Skipped |
| On hold | Two bars in a circle, projects only | On hold |
| Archived | Box | Archived |
| In Trash | Trash can | 12 days left |
| Sensitive | Lock | |

Strikethrough is only for completed. A skipped or deleted item is never struck through.

## Themes and density

- **Theme:** follow the system, light or dark. High contrast and reduced transparency settings of the device always win.
- Dark uses the system's dark grays, with the lighter color of each pair.

| Density | Row on iPhone and iPad | Row on Mac | Second line |
|---|---|---|---|
| Comfortable | 60 | 44 | Always, if there is something |
| Standard | 52 | 36 | If important |
| Compact | 44 | 28 | On selection |

These are minimum heights in points. Text size always wins over density. Apple lists [44 points for iPhone and iPad and 28 for Mac](https://developer.apple.com/design/human-interface-guidelines/accessibility) as default control sizes. Rows never go below them.

## Components

| Component | Rules |
|---|---|
| **Buttons** | One prominent button for each screen or sheet. Labels say what happens: "Move to Trash", not "OK". Icon-only buttons have a name for VoiceOver and a tooltip on Mac |
| **Add button** | Round, 56 points, `plus`, level 2. On Mac it is a toolbar button |
| **Checkbox** | 22 points to see, at least 44 to touch (28 on Mac). Fills in 0.2 s, with a light tap on iPhone |
| **Card** | Only for a group that acts as one: suggestion, project, planning. Lists are not made of cards |
| **Chip** | One value that can be changed or removed. A filter chip shows its state with a check, not only a fill |
| **Calendar block** | At least 20 points high. Below 30 minutes only the title. Overlapping blocks share the width |
| **Progress ring** | Always with a number beside it, or in its spoken label |
| **Navigation** | System tab bar, sidebar and toolbars, not redrawn. Selection uses the accent |
| **Forms** | System form style. Label and value on one line, or stacked with large text. Problems are written below the field |
| **Sheets** | One task for each sheet. A sheet never opens another one. Cancel at the start, the action at the end |
| **Dialogs** | Only for a question. Information uses a message in the page |
| **Messages** | One at a time, at the bottom, with Undo where possible |

## Motion and sound

- Movement explains where something went: a completed row slides down, a scheduled task moves to its time. At most 0.3 s.
- With Reduce Motion, things fade.
- A light tap on completing, dropping and snapping to a time. No sounds, confetti or scores.

## Icons

SF Symbols in the text's weight, outlined by default and filled when selected. One meaning for each symbol throughout the app. Every symbol must exist in the version that ships with iOS 18 and macOS 15. That check needs a Mac.
