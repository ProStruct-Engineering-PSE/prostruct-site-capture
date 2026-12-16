# Layout review (B7)

Review of every SwiftUI screen under `ios/App/Screens` and `ios/App/Capture` for the iPad (the product) and the
iPhone 14 Pro Max (dev builds), 2026-12-16. Done by reading the code: the app does not compile on Linux and nothing
here was run on a device, so every item is **NEEDS DEVICE TEST**.

What was checked: text that can be cut off (fixed sizes, `lineLimit`, rows of long labels side by side), tap targets
under 44 x 44 pt (Apple's minimum for a finger), actions only reachable by hover or long press, steps that are hard
to find, Dynamic Type (the user's text size setting) and accessibility labels (what VoiceOver reads) on icon-only
buttons.

Terms: `ViewThatFits` shows the first of its layouts that fits the width, so a row of buttons can switch to a column
on a narrow screen. A "bordered" button draws its own rounded background and is its own tap target inside a list row;
a plain button in a list row turns the whole row into that button.

## Found and changed

| # | Screen (file) | Problem | Change |
|---|---|---|---|
| L-1 | Every step (`Screens/VisitScreen.swift`, `StepContainer`) | The voice note button sat in the navigation bar. It is a large capsule plus a status line ("Saved NOTE_003. Transcribing...") plus the screen-capture warning: the bar is about 44-50 pt high, so the status and the warning were cut off, and on iPhone the capsule crowded out the step title | Moved to a full-width strip at the bottom of every step (`safeAreaInset`), always visible, nothing cut off |
| L-2 | Checklist rows (`VisitScreen.swift`, `ChecklistItemRow`, also on Review) | "Mark done", "Close with a reason" and "Take photo" side by side in caption-size bordered buttons: too wide for an iPhone row (labels cut off) and about 28 pt high. The "Required if present" label next to the title squeezed long titles | Buttons side by side when they fit, stacked otherwise (`ViewThatFits`), callout text, large control size (about 50 pt high). The required label is under the title. Status icons read "Done", "Closed with a reason", "To do" to VoiceOver |
| L-3 | Every form value row (`Screens/FormKit.swift`, `CantCheckControls`) | "Can't check" was a plain button-style toggle in the same form row as the value field: a plain button makes the whole row its tap area, so a tap meant for the field could switch "Can't check" on. It and the "Method" menu were caption size, well under 44 pt. The reason-preset menu was an icon only, with no label for VoiceOver | Both are bordered (own tap targets), callout size, about 44 pt high. The icon menu is 44 x 44 pt and reads "Pick a reason" |
| L-4 | Record forms, evidence section (`FormKit.swift`, `EvidenceSection`) | "Take photo" and the voice note shared one row: the photo button made the whole row a button (holding the voice note could also open the camera) and the two did not fit side by side on iPhone | One row each; the voice note spans the row |
| L-5 | Framing member form (`Screens/RecordForms.swift`, `MemberFormView`) | Seven nominal-size buttons (2x4 ... 4x6) in one row: about 400 pt wide, more than an iPhone form row, and caption size (about 28 pt high) | One row when it fits, otherwise two rows (`ViewThatFits`); each button about 44 pt high |
| L-6 | Visit list (`Screens/VisitListScreen.swift`) | Up to three buttons in one row ("View", "Start a correction", "Free up space") are wider than an iPhone row | Side by side when they fit, stacked otherwise; large control size |
| L-7 | Project list (`Screens/ProjectListScreen.swift`) | Job type and offline status on one line; "Download failed: ..." or "Ready offline (2 drawings missing)" squeezed the job type at iPhone width or with larger text | One line when it fits, otherwise the status goes under the job type |
| L-8 | Stand-in banner (`AppShell/StandInBanner.swift`) | `lineLimit(2)`: the list of eight stand-in names is cut off with "..." on iPhone | Up to 4 lines, centred |
| L-9 | Room scan, while scanning (`Capture/RoomScanScreen.swift`, layout only) | "Cancel", "Photo" and "Done scanning Living room / Dining room" in one row do not fit an iPhone in portrait; no side margin | "Done scanning ..." moves to its own line when needed; large buttons; side margin |
| L-10 | Rooms step (`Screens/StepViews.swift`) | Room name and ceiling height side by side; an open-space name left little room | Name above ceiling height |
| L-11 | Feet-inches and inches fields (`Capture/MeasurementFields.swift`, layout only) | A long label ("Actual depth (measured)") and the text field competed for the row width; the field could get too narrow to show a value | The label wraps first (`layoutPriority`); the field keeps at least 110 pt (feet) / 90 pt (inches) |

## Checked, no change

- **Dynamic Type:** every screen uses text styles (`.body`, `.callout`, `.caption`, `.headline`, `.title2`); there is
  no fixed font size. The only fixed frames are the plan preview (320 pt high, inside a scrolling form) and a 120 pt
  number field.
- **Hover / long press:** no action needs hover, a context menu or a swipe. The voice note is "hold to talk" by design
  (label "Hold to talk", VoiceOver label "Voice note. Hold to record, release to save.").
- **Steps:** on iPhone the visit opens on the step list (the split view collapses); every step can be opened at any
  time; "Still to do (n)" is under each step's help text; Review is the last step and lists every open item.
- **Photo screen** (`PhotoCaptureView.swift`): the shutter is a large prominent button; "Keep dark photo" / "Retake"
  fit side by side. No change (logic file).
- **Icon-only buttons:** the only one was the reason-preset menu (L-3). Other icons sit next to text.

## Not changed (for the owner or for later)

- **Voice note for VoiceOver users** (`VoiceNoteButton.swift`, logic): hold-to-talk has no tap alternative. With
  VoiceOver on, "double-tap and hold" should work as a pass-through gesture, but a "tap to start, tap to stop"
  accessibility action would be clearer (Agent B).
- **Pickers with long values** (room picker "Redo R1 (Living room / Dining room)", wall pickers): iOS shows the chosen
  value at the right of the row and shortens it with "..." on iPhone. Readable when opened; a navigation-link picker
  style would show it in full.
- **Settings rows** (`LabeledContent`): a long value (the server address in Debug builds) may wrap or shorten on
  iPhone. Debug only.
- The visit list title says "Visits on this iPad" also on the iPhone (dev builds only).

## For Talha on the iPhone 14 Pro Max (NEEDS DEVICE TEST)

1. Open any step of a visit: the "Hold to talk" strip is at the bottom, the status line ("Saved NOTE_...") shows in
   full under it, and the step title is not crowded. Record one note and check it saves.
2. Review step, portrait: the "Mark done" / "Close with a reason" / "Take photo" buttons are stacked, none cut off,
   each easy to hit with a thumb. Rotate to landscape: they go side by side.
3. Open a form (e.g. Building setup, a framing member): tap inside a value field and check "Can't check" does **not**
   switch on; tap "Can't check" and "Method" and check each works on its own. Member form: the size buttons sit in
   two rows and fill the field when tapped.
4. In a form's "photos and notes" section: holding the voice note does not open the camera.
5. Visits tab with an uploaded visit: "View", "Start a correction", "Free up space" all readable.
6. Projects tab: a project row with "Ready offline (n drawings missing)" or a failed download reads in full.
7. The orange/yellow stand-in banner shows every stand-in name (up to 4 lines).
8. Room scan, portrait: during a scan with a long room name, "Done scanning ..." is on its own line and not cut off.
9. Settings > Accessibility > Display & Text Size > Larger Text, a few steps up: repeat 2, 3 and 6; nothing should
   overlap or be cut off.
