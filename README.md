<img src="docs/icon.png" width="128" alt="Glimpse icon">

# Glimpse

Screenshots, screen recording and annotation for the macOS menu bar. Native Swift (AppKit + SwiftUI), no third-party
dependencies.

![Annotation editor](docs/editor.png)

[![Watch the Glimpse launch video](docs/launch-poster.png)](docs/launch.mp4)

▶ **[Watch the 25-second launch video](docs/launch.mp4)** — the interface in it is rendered from the app's own windows.

## What it does

- Capture an area, a window or the whole screen; repeat the previous area; self-timer.
- Recognise text in any part of the screen (OCR, English + Russian) straight to the clipboard.
- Record an area of the screen to MP4, optionally with click highlights and a webcam bubble; trim it and export a GIF.
- Annotate: arrows, shapes, pencil, highlighter, text, numbered counters, pixelation, gradient backgrounds.
- Every capture waits in a scrollable list in the corner until you close it — copy, save, drag out, pin or edit.
- Pin a screenshot on top of all windows; hide desktop icons for a clean shot.

## Requirements

- macOS 15 or later
- Xcode or the Xcode command line tools (Swift 5.9+)

## Download

**[Download Glimpse (.dmg)](https://github.com/X6TXY/glimpse/releases/latest)** — universal, runs on Apple Silicon and Intel Macs.

1. Open the `.dmg` and drag **Glimpse** into **Applications**.
2. Launch it. The app is not notarized by Apple, so the first time macOS says it *"cannot be opened because Apple
   could not verify it"*. Click **Done**, then open **System Settings → Privacy & Security**, scroll down and click
   **Open Anyway** next to Glimpse. This is needed only once.
3. Grant the permission it asks for (see *First launch* below).

Prefer the terminal? This does the same as step 2:

```bash
xattr -dr com.apple.quarantine /Applications/Glimpse.app
```

## Build from source

```bash
git clone https://github.com/X6TXY/glimpse.git
cd glimpse
./Scripts/setup-signing.sh   # once, recommended — see below
./build.sh                   # produces build/Glimpse.app
open build/Glimpse.app
```

Leave the app in `build/` or copy it to `/Applications`.

### Why `setup-signing.sh`

macOS ties privacy permissions to an app's code signature. An unsigned local build gets a new signature every time it
is rebuilt, and macOS then silently forgets the Screen Recording permission. The script creates a self-signed
certificate in a private keychain in `.signing/` (git-ignored) and adds that keychain to your keychain search list so
`codesign` can use it. Your login keychain is not modified. macOS shows the certificate as "not trusted"; for local use
that does not matter.

To undo: delete `.signing/` and run

```bash
security list-keychains -d user -s $(security list-keychains -d user | grep -v glimpse-signing | tr -d '"')
```

## First launch

The first capture brings up a dialog asking for **Screen Recording**:

1. Click **Open System Settings** (Privacy & Security → Screen & System Audio Recording).
2. Turn Glimpse on.
3. Back in the dialog, click **Relaunch Glimpse** — the permission only applies after a restart.

If the toggle is on but the dialog keeps coming back, remove Glimpse from the list with "–", add it again and relaunch.

**Camera** is requested only if you turn on *Show Webcam in Recordings*.

## Capturing

Everything is in the menu-bar menu; the global shortcuts can be changed in **Settings…**.

| Shortcut | Action |
| --- | --- |
| ⇧⌘S | Capture area |
| ⌥⇧⌘2 | Capture window |
| ⌥⇧⌘3 | Capture fullscreen |
| ⌥⇧⌘4 | Capture text (OCR) |
| ⌥⇧⌘5 | Record screen / stop recording |
| ⌥⇧⌘6 | Capture previous area |

⇧⌘S is "Save As…" in many apps — rebind it if that gets in your way.

![Shortcut settings](docs/settings.png)

**Selecting an area.** The screen is frozen the moment you press the shortcut, so menus, popovers and photo viewers
that close on the next click still end up in the shot. Drag to select; the size is shown next to the selection and a
loupe next to the pointer shows the pixels under it with their coordinates. A plain click takes the whole screen, Esc
or right-click cancels.

**Capture Text** also reads QR codes and barcodes: if the area holds one, its contents are copied instead of the text.

![Area selection](docs/selector.png)

## The capture list

Screenshots and recordings stack up in the bottom-left corner and stay until you press ✕. The list scrolls.

<img src="docs/list.png" width="272" alt="Capture list">

| Button | Action |
| --- | --- |
| Copy | Copy the image (or the video file) |
| Save | Save to the Desktop |
| Pencil / scissors | Open the editor; the card comes back, updated, when the editor closes |
| Pin | Float the screenshot above all windows |
| ✕ | Remove from the list |

Drag a card into any app to drop the file there. Double-click opens the editor. **Drop one screenshot onto another**
to combine them: the editor opens with the dropped one placed next to it (right-click → *Combine with All Screenshots*
takes every screenshot in the list). Right-click for *Close All* and, on
recordings, *Save as GIF*. Screenshots are also copied to the clipboard automatically (can be turned off in the menu).

## Annotation editor

| Key | Tool |
| --- | --- |
| V | Select and move shapes (arrows nudge, ⇧ arrows nudge by 10, ⌫ deletes) |
| A | Arrow |
| R / O | Rectangle / ellipse (⇧ for square / circle) |
| L | Line (⇧ for straight) |
| P | Pencil |
| H | Highlighter |
| T | Text |
| C | Numbered counter |
| F | Filled rectangle (redact) |
| S | Spotlight: dims everything outside the rectangles |
| B / U | Pixelate / blur |
| K | Crop (Esc in the crop tool removes the crop) |

Pick a colour and thickness in the toolbar; with a shape selected they restyle that shape. The **Background** menu
wraps the screenshot in a gradient with padding, rounded corners and a shadow:

![Export with background](docs/export.png)

**Combining images.** Drop any image onto the canvas (from Finder, the capture list or another app), or use the
*add image* button in the toolbar. It is placed where you drop it; the canvas grows to fit. Select it with V to move it,
drag its corner knob to resize it. Pixelate and blur work across the combined images, and the background frames each one.

![Two screenshots combined](docs/combine.png)

⌘Z / ⇧⌘Z undo and redo · ⌘C copy · ⌘S save to Desktop · ↩ copy and close · Esc close.

## Recording

Press ⌥⇧⌘5 and pick an area. The menu-bar icon becomes a red stop button with a timer — click it (or press ⌥⇧⌘5 again)
to stop. The recording appears in the capture list.

Options live in **Recording Options** in the menu:

- **Highlight Clicks** (on by default): a ripple at every click.
- **Show Webcam**: a round camera bubble in the corner of the recorded area; drag it wherever you like.
- **Show Keyboard Shortcuts**: shortcuts you press (⌘, ⌥, ⌃ combinations, arrows, Return…) appear in a pill at the
  bottom of the video. **Show Every Key** also shows ordinary typing — leave it off if you type passwords on camera.
  Both need the Accessibility permission.
- **Record Microphone** / **Record Computer Audio**: sound in the video (macOS asks for microphone access once).
- **Show Cursor** (on by default).
- **Recording editor** (double-click the card): trim the start and end, then *Save MP4*, *Save GIF* or *Copy*.

## Other things

- **Pinned screenshots:** drag to move, arrow keys nudge (⇧ by 10), scroll to resize, ⌥-scroll or right-click →
  *Opacity* to fade it, right-click → *Lock* to let clicks pass through to the app underneath (*Unlock Pinned
  Screenshots* in the menu brings them back), double-click or Esc to close.
- **Hide Desktop Icons:** covers the icons with a copy of the wallpaper; nothing is changed in Finder.
- **Capture History:** every screenshot and recording of the last 30 days, filterable, in its own window.
  *Restore Closed Capture* brings back the last card you closed.

## New in 0.3

- **All-in-One (⌥⇧⌘1):** one panel with every mode, plus a locked aspect ratio (1:1, 4:3, 16:9, 9:16) or a fixed
  pixel size for the next area selection. ⇧ while dragging forces a square.
- **Scrolling capture (⌥⇧⌘7):** select an area, scroll (or turn on auto-scroll), click Done — the frames are stitched
  into one tall image; sticky headers and footers are kept once.
- **Window screenshots:** shadow on/off and an optional background (Capture Options).
- **Crosshair guides** and **freeze screen** while selecting (Capture Options).
- **Backgrounds:** 14 gradients, plain colours, the desktop wallpaper or your own picture; padding, aspect ratio,
  position, corner radius, shadow, and *Use These Settings by Default*.
- **Editor:** curved and double-headed arrows, outlined / label / shadow text, smoothed pencil, colour picker
  (eyedropper), crop proportions and edge snapping, rotate / flip / half / double size, and *Save Project…*
  (`.glimpse` files keep every annotation editable — open them with *Open…*).
- **Recording:** Record Fullscreen, Record Window, Record GIF, 30/60 fps, hide desktop icons while recording,
  large or rounded-square webcam bubble, keystroke overlay.
- **Studio:** in the recording editor, *Studio* re-renders the video with automatic zooms on your clicks,
  a gradient background, rounded corners and a 16:9, 1:1 or 9:16 format.
- **OCR** recognises every language macOS supports and reads QR codes.
- **Check for Updates…** in the menu; Russian interface.
- **Open With → Glimpse** on any image opens it in the annotation editor.

## Limitations

- Recording, the webcam bubble, click highlights and the recording editor have had little real-world testing.
- Audio, keystrokes and the combine/crop/blur tools are new and have only been checked in offscreen renders.
- Scrolling capture, Studio, All-in-One and the new editor tools are new; Studio and stitching were checked with
  test files, the rest in offscreen renders.
- No cloud upload, no drawing on top of videos.
- Window and fullscreen stills go through the system `screencapture` tool.
- The update check uses the public GitHub API, so it only works while this repository is public.
- English and Russian interface.

## Development

```
Sources/Common    global hotkeys, rebindable shortcuts, motion helpers, toast
Sources/Glimpse   capture, capture list, annotation editor, recorder, recording editor
```

`./build.sh` builds and bundles. To check UI changes without Screen Recording access, render the UI offscreen:

```bash
"$(swift build -c release --show-bin-path)/Glimpse" --selftest /tmp/out   # writes PNGs with sample content
```
