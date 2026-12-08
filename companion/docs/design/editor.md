# Editor design reference

Date: 2026-11-18. This is the reference the native editor and companion are
compared against. The mockups in [editor/](editor/) are hand-written SVG
studies with illustrative data, not DVUI screenshots. Each has a PNG render
next to it; screens 18 to 20 exist only as PNG renders of the chosen study.

The goal is an editor a new user understands without documentation. Keys show
symbols rather than words, every layer has one color that appears wherever the
layer does, and the top bar follows the order of work: open, build, flash.

## Screens

| # | Screen | Mockup | Native code |
|---|---|---|---|
| 1 | Editor, keys view, dark | [01-editor-dark](editor/01-editor-dark.svg) | `editor_frame.zig`, `toolbar_ui.zig`, `layer_ui.zig`, `keyboard_ui.zig`, `host_palette_ui.zig`, `key_editor_ui.zig` |
| 2 | Editor, keys view, light | [02-editor-light](editor/02-editor-light.svg) | same |
| 3 | Keycap anatomy, symbols and layer palette | [03-keycaps](editor/03-keycaps.svg) | `labels.zig`, `keycap_symbols.zig`, `icon_resources.zig`, `ui.zig` |
| 4 | Companion overlay, dark and light | [04-companion](editor/04-companion.svg) | `companion_ui.zig` |
| 5 | Combos (the sheet is superseded by combo caps in the keymap, issue #81) | [05-combos](editor/05-combos.svg) | `combo_caps_ui.zig`, `combo_caps.zig`, `combo_edit.zig` |
| 6 | Encoders | [06-encoders](editor/06-encoders.svg) | `encoder_ui.zig` |
| 7 | Callbacks | [07-callbacks](editor/07-callbacks.svg) | `callback_ui.zig` |
| 8 | Open / Export | [08-open-export](editor/08-open-export.svg) | `paths_ui.zig` |
| 9 | Build and Flash activity | [09-build-flash](editor/09-build-flash.svg) | `toolbar_ui.zig`, `flash_ui.zig` |
| 10 | My Keyboards (superseded by 13) | [10-keyboards](editor/10-keyboards.svg) | `onboarding_ui.zig` |
| 11 | Editor head: Keyboard › Layout breadcrumb and layout menu | [11-editor-head](editor/11-editor-head.svg) | `toolbar_ui.zig`, `layout_menu.zig` |
| 12 | Export Zig source | [12-export](editor/12-export.svg) | `paths_ui.zig` |
| 13 | My Keyboards: hardware and its layouts | [13-my-keyboards](editor/13-my-keyboards.svg) | `onboarding_ui.zig`, `keyboards_ui.zig`, `library.zig` |
| 14 | First launch, no keyboards yet | [14-first-launch](editor/14-first-launch.svg) | `keyboards_ui.zig`, `keyboard_preview.zig` |
| 15 | New layout with preview | [15-new-layout](editor/15-new-layout.svg) | `new_layout_ui.zig`, `new_layout.zig`, `layout_transfer.zig` |
| 16 | Import from Git with comparison | [16-import-compare](editor/16-import-compare.svg) | `import_ui.zig`, `import_compare.zig`, `layout_transfer.zig` |
| 17 | Add keyboard from the catalog | [17-add-keyboard](editor/17-add-keyboard.svg) | `catalog_ui.zig` |
| 18 | Key halves and the tap and hold editors (chosen variant A) | [18-key-tap](editor/18-key-tap.png), [19-key-hold](editor/19-key-hold.png), [20-keycap-halves](editor/20-keycap-halves.png) | `keyboard_ui.zig`, `key_editor_ui.zig`, `labels.zig` |

## Canvas and grid

The editor draws on a fixed 1536 × 1056 design canvas that is scaled to fit
the window (`geometry.fitScale`). All coordinates below are canvas units.

- Outer margin 16, gap between panels 12, panel corner radius 12, panel
  padding 20.
- Top bar: 0–64. Status row: 64–100, separated by a 1-unit border line.
- Columns from y = 112 to 1044: layers 16–256 (240 wide), keyboard 268–1520
  (1252, wider in wider windows). There is no inspector column (2026-11-19).
- Keyboard column: keyboard panel 112–692 (580 high) with a 76 high strip at
  its bottom that explains the primary key, OS keyboard 704–1044 (340).
  Keys on the canvas grow until the geometry fills the panel.
- Layers column: layer list on top; the Try it out and Callbacks cards sit at
  the bottom of the same column (87 high each), so the center column belongs
  to the keyboard.
- Content inside a panel is centered on both axes; the keyboard canvas uses
  the full panel width minus padding, and keys keep their geometry's aspect.

## Tokens

| Token | Dark | Light | Use |
|---|---|---|---|
| bg | `#15171B` | `#EEF0F3` | Window background |
| panel | `#1E2126` | `#FFFFFF` | Panels, cards |
| control | `#2A2E35` | `#F2F4F7` | Buttons, inputs, list rows |
| border | `#383D46` | `#D8DDE4` | Panel and control borders |
| keycap | `#272B32` | `#F8F9FB` | Keycap faces |
| text | `#EDEFF2` | `#1F2329` | Primary text and legends |
| muted | `#9AA3B0` | `#667180` | Secondary text, hold legends |
| accent | `#3B82F6` | `#2563EB` | Primary actions, selection outside the keyboard |
| danger | `#F06B73` | `#DC2626` | Failures and destructive actions |

Text uses Inter (embedded): regular for body text, SemiBold for headings.
Sizes: panel title 19, body 14, secondary 12, keycap legend 22 (fitted).

### Layer palette

Each layer position has one color. It appears as the key borders on the
canvas, the layer row chip, the key preview in the strip below the keyboard,
layer-hold indicators (`▤2`), the companion's key borders and title dot, and
the fill of pressed keys in the companion.

| Layer | Dark | Light |
|---|---|---|
| 0 (base) | `#EF4444` red | `#DC2626` |
| 1 | `#3B82F6` blue | `#2563EB` |
| 2 | `#F59E0B` amber | `#D97706` |
| 3 | `#22C55E` green | `#16A34A` |
| 4 | `#A855F7` purple | `#9333EA` |
| 5 | `#14B8A6` teal | `#0D9488` |
| 6 | `#EC4899` pink | `#DB2777` |
| 7 | `#A16207` brown | `#854D0E` |
| 8 | `#94A3B8` slate | `#475569` |

Tests keep borders at about 3:1 contrast on keycaps and panels and keep any
two layer colors at least CIE76 ΔE 30 apart.

## Keycaps

- Face: `keycap`; border 1.5 in the edited layer's color mixed 65 % into the
  face. Corner radius 12 % of the key width.
- Selected: border 2.5 in the full layer color and the face tinted 22 % toward
  it. Focus outside the canvas uses `accent`.
- Every key has two halves. The upper 62 % shows the tap legend, 24 units
  before fitting; the lower part is a slightly darker band below a hairline
  with the hold legend in `muted`. An autofire key shows the repeat icon and
  its interval there. There is no "Hold" word on the canvas: the position
  says it, and the strip below the keyboard spells it out.
- Transparent keys draw the legend they fall through to, in `muted`, on a
  `panel` face with a faint border.
- Keyboard symbols are icons, never font glyphs: ⌫ ⌦ ⎋ ⇥ ⇪ ↩ ␣ ⇧ ⌃ ⌥ ⌘,
  Windows, arrows, ↖ ↘ ⇞ ⇟, print screen, pause, menu, power, media, mouse
  buttons and wheel, and the companion signals. Insert and Scroll Lock stay
  `ins` and `scr`. Letters stay uppercase; other layout output is text.
- Layer holds draw the layers icon and the layer number in that layer's color.
- Modifier order follows the host: `⌃⌥⇧⌘` on macOS, `Ctrl+⇧+Alt+⊞` elsewhere.

## Editor (screens 1 and 2)

Top bar, left to right: the Zigmkay wordmark; the breadcrumb
**Keyboard › Layout ▾** (the keyboard opens My Keyboards, the layout opens the
layout menu of screen 11); the save state ("Saved", "Edited", "Saving…" or
"Save failed"); then the work flow **Build › Flash**; then Undo, Redo, the
theme toggle and a gear that opens the editor settings popover, laid out like
the Tutor's (view preferences that are still being tried out). Saving is
automatic, so there is no Save button. Export Zig source moved into the layout
menu (screen 12).

Build and Flash show where the work stands (`build_flash_state.zig` derives
it, `toolbar_ui.zig` draws it). At rest both are plain `control` buttons. The
step to take next is filled with `accent` and glows: Build after a change with
Auto-build off, Flash after a build that is not on the keyboard yet. The glow
pulses for about seven seconds after the state changes, then stays as a steady
highlight. A step that works ("Building…", "Flashing…") is tinted with
`accent`, and a soft light sweeps across it; while the build caches are
prepared Build carries a slower orange sweep and Flash looks disabled. Both
still take a click, which queues it ("Queued…"). Finished steps turn green
("Built", "Flashed" for five seconds), failed ones red ("Build failed",
"Flash failed"). Motion runs at about 30 frames per second, only while the
window is shown and focused, and only while something works or a glow
pulses; otherwise the head redraws once a second at most for its counters.

Status row: a mark (green dot at rest, `accent` dot when a step waits, spinner
while working, pulsing orange dot while preparing caches, warning mark on
failures), the message, a progress bar during the cache warm-up, a muted
hint, the connection, the Auto-build switch and Details on the right.
"Ready · the keyboard runs this layout" appears only when the connected
keyboard verified exactly the editor's layout.

Details: the current state with its explanation, the steps Caches › Build ›
Flash › Reconnect, and two tabs. **Activity** is this session's timeline
(start, cache cleanup, warm-up, every build with what started it, its
duration and UF2 size, Flash steps, errors). **Compiler output** is the last
build's output (the last 64 KB of stderr and stdout), opened by itself when a
build fails. **Copy details** copies both.

Layers: one 48-high row per layer with a colored number badge and the name.
The selected row is tinted with its color and outlined in it. Duplicate and
delete appear as icon buttons on the row. Renaming happens in place below the
list for the selected layer. Six rows show before the list scrolls.

Variables (issue #80, below the layers): one row per timing variable with its
name, value and use count, and a + button that adds one. Hovering a row, or
selecting it, outlines every key on the shown layer that uses it in `accent`.
The selected variable's name and value are edited below the list (Enter or
leaving the field applies); renaming keeps every use, a new value reaches every
use, and deleting turns each use into the variable's current number. Each is
one undo step. A layout without variables offers **Add base variables**:
`tapping_term`, `autofire_delay`, `autofire_repeat` and `combo_timeout`, each
with the most common value of its kind, bound to every field with that value.
New layouts start with them.

Timing fields (tapping term, autofire start and repeat, combo timeout and the
timings of a combo's action) take a number or a variable. A bound field shows
an `fx` chip with the variable's name and its value in `muted`. Typing digits
makes a plain number and replaces the binding; letters list matching variables;
an unknown name offers **+ New variable**, which opens a small panel with the
field's previous value to create it. The document stores the variable's id
next to the number of each bound field, and the exported keymap spells bound
fields as `vars.<name>`.

Keyboard panel: the edited layer as a chip in its color, the board name and
the layer's combo count in `muted`, and a **Combos** toggle and **+ Combo** on
the right. The geometry fidelity note moves to a small muted line at the
bottom.

Encoder knobs (issue #89): a board with encoder slots draws one round knob per
encoder in the gap between the halves, stacked top to bottom in editor order
(knob 1 on top) and at most one key wide. A knob is split like a keycap: the
upper half shows the clockwise action, the lower half the counter-clockwise
one, each as a muted turn arrow and the action's keycap caption; an empty
direction shows only a fainter arrow. A short notch in the layer color marks
it as a knob. Encoder actions apply on every layer, so every layer shows the
same. Hovering a knob rings it in the layer color and shows a card that spells
out both directions; clicking a half opens the Encoders sheet on that
direction. Knobs lie over combo caps anchored in the same gap and take the
pointer there; the parts of a cap outside the knob stay clickable. If the
split knob proves too small to read, the fallback is a plain knob with the
two directions as small marks above and below it.

Combo caps (issue #81, after keymap-drawer): every combo of the shown layer
is a keycap of its own in the combo color (layer palette 4, the Tutor's combo
purple); combos of other layers are hidden, and the Combos toggle hides them
all. A cap has the two halves of a key: the upper half opens the same tap
popover, the lower half the same hold popover, titled "Combo J + K · layer".
By default a cap is anchored small (half a key) on the gap between its two
trigger keys and grows to key size under the pointer, so both halves stay easy
to hit. Dragging it away detaches it: it is drawn full size, linked to its
trigger keys by leader lines. Dropping it within 0.6 keys of the gap anchors it
again. Drops stay inside the keyboard area. An empty half shows **+ Tap** or
**+ Hold** on hover, as an empty key does.

Leader lines aim at the centres of the trigger keys but start where they leave
a key (outside its outline, if it has one), so they do not cover the legends of
the keys they link; in front of the keys they can still cross other keys. The
selected combo's lines are drawn in the combo color, those of other combos
thin and muted. By default they run over the keys they cross; the editor
settings (the gear at the right end of the head, like the Tutor's) can draw
them behind the keys instead, so they show only in the gaps. This setting is
an experiment for layouts with many combos and is not saved.

- Selecting a combo outlines its trigger keys in the combo color. The strip
  below the keyboard then shows the combo instead of the key: its action as a
  keycap, its trigger keys with **Change**, its layer (choosing another layer
  moves the combo and shows that layer), its timeout as a timing field
  ("Within", variables allowed), **Reset position** and **Delete**. Reset
  position anchors a detached cap on its gap again; it is disabled while the
  cap is anchored.
- **+ Combo** waits for two key clicks; an empty cap appears on the gap
  between them. **Change** picks two new keys the same way. The strip says
  which key to click; Escape or Cancel ends it, and clicking the first key
  again lets go of it.
- Creating, changing keys, layer, timeout, moving and deleting are one undo
  step each. Cap positions are stored in the layout (`Combo.cap`, the centre
  in hundredths of a key unit; left out while anchored, so older layouts save
  byte for byte as before). They are editor metadata: lowering, the firmware
  identity and the generated keymap ignore them.

OS keyboard: a compact host keyboard whose keys draw the same symbols as the
canvas; Shift and third-level toggles on the right of its header. The
third level is Option on macOS (`left_alt`) and AltGr on Windows and Linux
(`right_alt`), since Left Alt types no characters there. Linux reads the
session's keymap from SDL, so the AltGr level follows the active layout.
A key that types nothing on the third level stays blank and offers no chord.
Dead keys show their accent on Windows and macOS; on Linux SDL has no
character for them, so they show the US character.

Key halves and editors (screen 18, decided 2026-11-19, issue daf47e9): a
click on the upper half of a key selects it and opens the tap editor as a
popover below the key; the lower half opens the hold editor. There is no mode
to choose: the key type follows from what is set (only the tap: tap, only the
hold: hold, both: tap and hold, the tap with Autofire on the lower half:
autofire). Every change applies at once and undo reverts it.

- Tap editor: "Press a key on your keyboard" captures the next key press,
  found on the OS keyboard so it follows the host layout; the parts of the
  tap as removable chips; search with category chips and result tiles; the
  modifiers sent with the key as four toggles in host order with Left /
  Right; dead key; one-shot layer and modifiers and callback IDs when set.
- Hold editor: modifier while held (four toggles and Left / Right), layer
  while held as chips in their colors, a callback or signal while held, the
  tapping term ("Counts as held after") and retro tapping ("Send the tap if
  released alone"), and the Autofire card with its start delay and repeat
  interval. Autofire replaces the hold action because the firmware has no
  tap, hold and autofire type; it needs a tap.
- Both end with Remove tap or Remove hold and close with × or Escape.
- The strip below the keyboard shows the primary key, what it does in plain
  words ("Tap: F. Hold: L ⇧ Shift after 200 ms."), and Copy, Paste, Inherit
  and No action. A pending request or close question replaces the actions.
- Dragging an OS keyboard key onto the lower half of a key sets a hold
  modifier; any other key dropped there, or anything dropped on the upper
  half, becomes the tap. While the tap editor is open the OS keyboard header
  says that a click sets the tap.

## Companion (screen 4)

A transparent, borderless overlay. Every key has an opaque face (`keycap` at
93 % alpha) and a 2-unit border in the shown layer's color, so text behind the
overlay never competes with legends. Pressed keys fill with the layer color
and draw white legends. A pill at the top left shows a dot in the layer color,
the layer name and the label source ("Verified running profile" or "Draft ·
device offline"). Tutor guidance keeps its amber target and cyan hold fills.

## Secondary screens (5–10)

Encoders (opened from a knob), Callbacks and Open / Export open as centered
modal drawers on a dimmed editor, 900 to 960 wide with 28 padding, with a
title, one sentence of explanation, the content and a footer with the primary
action on the right.
Encoder actions are grouped per knob and labeled clockwise or
counter-clockwise: every board wires slot 2n to knob n + 1 clockwise and slot
2n + 1 counter-clockwise. A knob's push button is a matrix key, edited on the
keyboard. Combos are edited in the keymap (see Combo caps). Build and Flash
activity opens from Details below the status row. My Keyboards replaces the
editor with a full-window collection view.

## Keyboards, layouts and onboarding (decided 2026-11-18)

Two flows were studied ([option A](editor/flow/option-a-keyboard-layouts.png),
[option B](editor/flow/option-b-layout-first.png)). **Option A is chosen**,
plus the import comparison step (B3) from option B. Screens 11 to 17 draw the
result in the editor style; screen 10 is superseded.

- Abstraction: a **keyboard** is hardware (catalog board and PCB revision,
  with its geometry); it holds several **layouts**. Today each collection
  project is one board plus one layout; the home screen groups projects by
  board and revision, so the project schema does not need to change.
- Home screen "My Keyboards" (A1): hardware list on the left with geometry
  thumbnails, the selected keyboard's layouts as cards with a base-layer
  preview on the right, a badge for the layout running on the connected
  keyboard, "+ New layout", "+ Keyboard" (catalog) and "Import from Git".
  On first launch, with no keyboards, the three entry cards of B1 (start from
  scratch, import from Git, open folder) fill the empty state.
- New layout (A2): one page, not a wizard. Start from a template, a duplicate
  of an existing layout, blank, or Git import; a live preview shows the result
  on exactly this keyboard with key, layer and combo counts.
- Import (B3): after analysis, the found keymap and the target keyboard are
  shown side by side. Keys without a counterpart are outlined dashed red, and a
  summary lists differences in keys, layers, combos, callbacks and encoders
  before anything is created. This matters for moving layouts between
  Leonardo Keycaprio revisions (for example 0.4 → 0.7, which differ in keys).
- Editor head (A3): a breadcrumb **Keyboard › Layout ▾** replaces the
  Keyboards button, the profile dropdown and Open / Export. The layout menu
  switches layouts and offers New, Duplicate, Rename, Export Zig source and
  Show in folder. Build › Flash stays; saving is automatic with undo.
- The legacy profile dropdown (four built-in LK7 templates with per-profile
  project folders) becomes "New layout from template".
- Key placement (2026-11-19): every catalog board is drawn on a schematic
  layout from its PCB in `src/catalog/schematic/`: equal keys, finger keys
  upright one key apart with the PCB's column stagger in quarter keys, one
  upright thumb key per hand with the others fanned in 10-degree steps,
  labels turned with their key. Revisions that differ by a few millimetres
  share a layout, and the catalog lists one Leonardo Keycaprio with PCB
  revisions 0.1 to 0.8 instead of separate Keycaprio and LK entries. See
  [Key placement](../keyboard-projects.md#key-placement).

## Status

Implemented (2026-11-18): symbol icons on every keycap, Inter, the layer
palette with colored key borders, transparent-key fall-through, the companion
faces and title pill, the top bar work flow, the status row, the layers column
with the Try it out and Callbacks cards, the keyboard panel header and
segmented control, the enlarged OS keyboard and the inspector header with its
keycap preview and spelled-out action.

Implemented (2026-11-18, screens 11–17): the Keyboard › Layout breadcrumb with
its layout menu and automatic saving, the Export Zig source sheet, My
Keyboards with hardware and layout cards, the first-launch entry cards, the
catalog page, New layout with its preview, and the Git import comparison.

Implemented (2026-11-29, issue #81): combo caps in the keymap replace the
Combos sheet and the Combos segment.

Implemented (2026-11-18, screens 5–7 and 9): Combos, Encoders and Callbacks
as centered sheets with a title, one sentence of explanation and a footer
with the primary action on the right. Combos list each combo as keycaps with
its layer and edit the selected one with a live preview, a clickable
keyboard, key lists, a layer picker and a timeout. The shared action form
uses a segmented behaviour control, Tap and Hold cards, modifier toggles in
host order and "+" buttons for optional parts. Encoders show numbered action
slots as cards. Callbacks show one card per source with its IDs and the
Check mirror, Edit externally and Refresh snapshot actions. The Build and
Flash activity has a state line, a Build › Flash › Reconnect tracker and a
log box; the flash panel uses the editor theme. Status colors come from the
theme's `danger`, `success` and `warning` tokens (light: `#DC2626`,
`#15803D`, `#B45309`), and onboarding pages are centered in windows wider
than the canvas.

Implemented (2026-11-19, screen 18): key halves, the tap and hold popovers
with immediate apply, the explanation strip below the keyboard and drops by
half replace the inspector column; the keyboard and OS keyboard panels span
the width it freed.

Open: typing a number into a timing field applies every valid keystroke as
its own undo step. Encoder slots are
numbered because board definitions do not name knobs or directions yet.
Flashing shows no percentage: the transfer takes about a second. Copying an outside project into the collection
has no control on My Keyboards yet. Revision transfers still match by key
index.

Compare screenshots against these mockups when changing them. Every fixture
below writes BMP files to `.zig-cache/` without capturing the desktop:

- `--offline-status-frames 68` renders editor scenes to
  `.zig-cache/editor-status/` (the list is in `statusScene` of
  `src/app/fixtures.zig`): scene 2 shows the export sheet, scene 3 the layout
  menu and the flash panel of a failed build, scene 4 the Build and Flash
  activity, scene 6 the plain editor. Scenes 7 to 16 show the Build and Flash
  states in the dark and the light theme (`<scene>-dark.bmp`,
  `<scene>-light.bmp`): preparing caches, a changed layout, building, built,
  a failed build, Details on the activity and on the compiler output, a queued
  Build, a keyboard that runs the layout, and Details at content scale 2.
  Moving parts are drawn at a fixed time, mid-sweep and at the glow's peak.
- `--offline-drawers-frames 36` renders combos in the keymap (one combo
  selected with its tap editor open, one dragged free), then the Callbacks
  and Encoders sheets, then the encoder knobs of a two-knob board with the
  pointer on the first knob, each dark and then light, to
  `.zig-cache/editor-drawers/`. A last dark scene clicks the second knob's
  lower half, where a combo cap lies under it, and checks that the Encoders
  sheet opens on that knob's counter-clockwise slot.
- `--offline-onboarding-frames 24` renders first launch, My Keyboards, the
  catalog, New layout, the import source and the import comparison.

The software renderer of the offline modes draws text without blending, so
glyph boxes show on light and colored surfaces. The `--native-status-frames`,
`--native-drawers-frames` and `--native-onboarding-frames` variants render
the same scenes with the platform renderer in a hidden window (the
onboarding variant draws each page twice dark, then twice light). They need
a native video driver rather than `SDL_VIDEODRIVER=dummy`.
