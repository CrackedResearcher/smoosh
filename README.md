# Smoosh

A tiling window manager for macOS where windows pull each other in like magnets, held together by glass.

Needs macOS 26 or later (it uses Apple's Liquid Glass) and the Swift 6.2 tools or newer.

## Try the demo

    scripts/build-app.sh
    open -n dist/Smoosh.app --args --demo

The demo uses its own stand-in windows and needs no permissions. After the short walkthrough you can drag everything yourself. Press "Close demo" to leave.

## Use it with your own windows

    open dist/Smoosh.app

macOS asks for Accessibility access, which it needs to move other apps' windows. The app then lives in the menu bar.

| To do this | Do this |
| --- | --- |
| Start a frame | Right-click an empty part of a title bar, then "Put in tiling frame". Option + right-click works anywhere in the window |
| Add a window | Drag it close and let go, throw it at the frame, or click it in the bar that appears |
| Drag past without joining | Hold Option |
| Stack windows in one spot | Drop one on another's title bar. Click the small bars above to switch |
| Swap two tiles | Drop one onto the middle of the other |
| Resize | Drag the gap, or any window's own edge. Gaps click into halves and thirds; double-click one to even it out |
| Move the whole frame | Drag its glass edge |
| Take a window out | Drag it well outside the frame, or use the right-click menu |
| Break everything apart | Shake the frame by its glass edge. Windows fly back to where they were |
| Save a setup | Menu bar icon, then "Save this setup". Smoosh reopens those apps and puts them in place |

| Shortcut | Action |
| --- | --- |
| Control + Option + J | Put the front window in or out |
| Control + Option + arrows | Move between windows (add Shift to swap them) |
| Control + Option + Return | Fill the frame with one window, and back |
| Control + Option + = | Even sizes |
| Control + Option + Tab | Next window in a stack |
| Control + Option + Delete | Break apart |
| Control + Option + Z | Undo |
| Control + Option + 1 to 5 | Open a saved setup |

Magnet strength, wobble, gap size, sounds and open at login are in Settings.

The app is signed for your Mac only. After a rebuild, macOS may want Accessibility access switched off and on again.

## How the jelly works

- `Magnet.swift`: two bodies attract with an inverse-square pull while springs hold them back. That gives a tipping point: windows lean, then snap shut, and need a longer tug to separate. Momentum is shared on impact.
- `Engine.swift`: an impact squashes the glass and ripples through the tiles, nearest first.
- `Feel.swift`: the sounds and trackpad taps.
- `Layout.swift`: the split tree that decides where windows go. `Arrangement.swift` adds stacks and saved setups.
- `Stage.swift`: draws the glass. macOS melts nearby pieces together.

## Known limits

- One frame at a time.
- Apps with a fixed size sit in the middle of their space, with glass around them.
- Windows overlap only when their minimum sizes together are bigger than the screen.
- Saved setups only find windows on the current desktop.
- Matching windows uses one private macOS call, so this can't go on the Mac App Store as is.

## Tests

    scripts/test.sh
