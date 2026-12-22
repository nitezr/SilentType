# SilentType design system

The main window follows a few rules so every page reads the same. The tokens live in
`Sources/SilentTypeApp/Theme.swift`.

## Layout

- **One surface.** No toolbar and no window title: the sidebar runs up under the window buttons,
  and each page draws its own title (`PageHeader`).
- **Page edge:** 32 pt left and right, 8 pt above the title, content up to 760 pt wide.
- **Spacing is on a 4 pt grid** (`Space`): 2 title → description, 8 heading → card,
  12 inside rows, 16 row inset, 24 between sections, 32 page edge. No other numbers.

## Type (`Typo`)

| Style | Font | Use |
|---|---|---|
| `pageTitle` | 22 bold | One per page |
| `sectionTitle` | 13 semibold | Above a card |
| `rowTitle` | 13 medium | A setting's name |
| `body` | 13 | Page subtitles, plain text |
| `help` | 12, secondary | What a setting does |
| `caption` | 11 | Small labels |
| `reading` | 24 medium | The sentence to read in reading practice, nowhere else |

## Components

- `PageHeader(title:subtitle:)`: the title, an optional line, actions on the right.
- `PageTabs`: text tabs under a title (Settings, Models, Vocabulary). Selected = bold label on a
  soft capsule. Use instead of segmented controls for switching views.
- `SectionTitle`: a plain heading plus one quiet line. No uppercase, no gradient.
- `Card`: white on light, lifted grey on dark (`Theme.cardFill`), 10 pt corners, hairline border.
  `Card(rows: true)` for a stack of `OptionRow`s split by `Divider()`s.
- `OptionRow`: name and help on the left, the control on the right at small size, 44 pt minimum.
- Tables (Models, Vocabulary) use the same card surface and border.

## Colour

- The violet → pink gradient is for the brand mark and the one primary action on a screen.
  Controls use violet as their tint. Headings and labels stay neutral.
- Every view works in light and dark. Check both: `defaults write SilentTypeApp debugAppearance dark`.

## Checking a change

Run the debug build with `debugMain`, `debugPage`, `debugSettingsTab`, `debugModelsTab`,
`debugMinSize` and `debugAppearance` set, and screenshot only the SilentType window. Check every
page you touched at the 860 pt minimum width, in light and dark.
