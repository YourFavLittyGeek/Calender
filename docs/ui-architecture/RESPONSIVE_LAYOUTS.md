# Responsive layouts

Phase UI-0, for review. Nothing here is implemented. All widths have to be tried on real devices.

## Width decides, not the device

An iPad window can be as narrow as a phone. The foldable iPhone Duo has a [compact outer and a regular inner display](https://developer.apple.com/design/human-interface-guidelines/designing-for-iphone-duo). Layouts therefore follow Apple's size classes and the available width.

| Layout | When | Typically |
|---|---|---|
| **Compact** | Compact width | iPhone in portrait, a narrow iPad window, iPhone Duo closed |
| **Compact, tall text** | Compact width and accessibility text sizes | Any iPhone with very large text |
| **Medium** | Regular width, below about 1,000 points | iPad in portrait, iPhone Duo open, large iPhone in landscape |
| **Wide** | Regular width, from about 1,000 points | iPad in landscape, Mac |

"Large iPhone" in portrait is still compact. It gets more room, not another layout.

## Structure

```mermaid
flowchart LR
    subgraph Compact
        A1[Tab bar] --> A2[List] --> A3[Detail, full screen]
    end
    subgraph Medium
        B1[Sidebar, slides over] --> B2[List] --- B3[Detail beside it]
    end
    subgraph Wide
        C1[Sidebar, stays] --- C2[Content] --- C3[Inspector]
    end
```

| Element | Compact | Medium | Wide |
|---|---|---|---|
| Sections: Today, Tasks, Calendar, Projects, Routines (D11) | Tab bar | Sidebar that slides in, or a tab bar on top | Permanent sidebar |
| Inbox | First row in Tasks, and a row in Today when not empty | Sidebar row below Today. With a tab bar on top, as in compact | Sidebar row below Today |
| Correcting a past day | Sheet, half then full height | Popover | Popover |
| Task detail | Pushed, full screen | Second column | Inspector on the right, or its own window on Mac |
| Capture | Sheet above the keyboard | Centered sheet | Small floating window on Mac, centered sheet on iPad |
| Schedule a task | Sheet, half then full height | Popover | Popover |
| Filters and layout | Menu and sheet | Popover | Toolbar menu |
| Approving a suggestion | Full screen | Large sheet | Large sheet |
| Assistant | Sheet | Right column | Right column, instead of the inspector |
| Settings | Pushed | Sheet with two columns | Settings window on Mac |
| Selection actions | Bar at the bottom | Bar at the bottom | Toolbar |
| Undo message | Above the tab bar | Bottom center | Bottom center |

**The inspector shows details of the selection.** It never holds something that exists nowhere else. When it is hidden, Return or a double click opens the same details.

**On a change of width,** the app keeps the selected item, the scroll position, open drafts and typed text. An open detail stays open. This happens often on iPad and when opening an iPhone Duo.

## Each screen

"Large iPhone" lists only what differs from a small one. iPad means regular width. A narrow iPad window behaves like an iPhone.

| Screen | Compact iPhone | Large iPhone | iPad | Mac |
|---|---|---|---|---|
| **S1 Today** | One column. Schedule as a list of times | More rows. Second line shown more often | Two columns: to do on the left, hours of the day on the right. In portrait the hours are narrower | Same as iPad, plus the inspector. Sections can be half width |
| **S2 Planning and review** | Full screen, one step at a time | Same | Steps on the left, calendar on the right. Tasks can be dragged onto it | Same as iPad, inside the main window |
| **S3 Inbox** | List with a quick row below the selection | Same | List and detail side by side | List and inspector. Whole processing by keyboard |
| **S4 Capture** | Sheet above the keyboard | Same | Centered sheet | Floating window, also from the menu bar later |
| **S5 List** | One column | Second line shown more often | List and detail | List and inspector. Rows are lower |
| **S5 Board** | **One column at a time**, swipe between them, "Move to…" in the menu | Next column visible at the edge | Three or more columns | As many as fit |
| **S5 Timeline** | List by date | Chart in landscape | Chart | Chart with a list of tasks at its left |
| **S6 Task detail** | Full screen | Same | Second column | Inspector, or its own window with two columns |
| **S7 Projects** | List | Same | Cards in two or three columns, or a list | List with columns that can be sorted |
| **S8 Project** | Header, then a menu for the tabs | Tabs that scroll | Tabs. Overview in two columns | Tabs, and the inspector for tasks |
| **S9 Calendar** | Day and Agenda. Week shows three days. Month with a list below | Same | Week by default. Calendars and "To schedule" in a side panel | Week by default. Side panel, and the inspector |
| **S10 Schedule** | Sheet | Same | Popover beside the calendar, slots shown in it | Same as iPad |
| **S11 Routines** | Today, then a week grid of short marks | More days fit | Table: routines by days, up to four weeks | Table, up to eight weeks |
| **S12 Routine** | One column | Same | History and statistics side by side | Same as iPad, schedule in the inspector |
| **S13 Search** | Full screen | Same | Panel over the content | Panel in the center of the window |
| **S14 Archive** | List | Same | List and detail | List with columns, inspector |
| **S15 Trash** | List | Same | List and detail, read only | Same as iPad |
| **S16 Settings** | Pushed pages | Same | Sheet, two columns | Settings window |
| **S17 Suggestions** | List, then full screen | Same | List and comparison side by side | Same as iPad |
| **S18 Assistant** | Sheet | Same | Right column | Right column |
| **S19 Activity** | List | Same | List and details | List with columns |
| **S20 Automation** | List, then a page with three steps | Same | List and rule side by side | Same as iPad |
| **S21 First run** | Full screen | Same | Centered | Centered in the window |

## Today on a wide screen

```
┌───────────┬──────────────────────┬───────────────────┬────────────┐
│ Sidebar   │ To do                │ Schedule          │ Inspector  │
│           │ Workload             │ all day  ⚑ [task] │ [selected  │
│ Today     │ Overdue              │ 09 ▏[event]       │  task]     │
│ Inbox  3  │ Suggestions          │ 10 ■[work block]  │            │
│ Calendar  │ No time yet     ───drag───►              │            │
│ …         │ Coming up            │ 12 ── now ──      │            │
└───────────┴──────────────────────┴───────────────────┴────────────┘
```

When space runs out, the inspector goes first, then the sidebar. The two middle columns stay until the layout becomes compact.

## More than a larger iPhone

| Platform | What is added |
|---|---|
| **iPad** | Dragging between columns and windows, several windows, keyboard shortcuts, pointer. Pencil needs nothing special, since handwriting works in every field |
| **Mac** | Menu bar with every command, several windows, a window for one task or project, sortable columns, right click, tooltips, smaller controls, and quick capture later |
| **iPhone** | One hand: main actions at the bottom, swipes, sheets that close with a swipe |

- **iPhone in landscape** has a use only for the timeline and the calendar week. Everything else still works.
- **iPhone Duo, half folded:** no custom layout. Nothing important sits on the fold, because standard columns keep away from it.
- **Moving between devices** keeps the open screen only once sync exists. It is not promised here.
