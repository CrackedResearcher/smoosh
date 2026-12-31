# JellyTile

A tiling window manager for macOS where windows pull each other in like magnets, held together by glass.

Needs macOS 26 or later (it uses Apple's Liquid Glass) and the Swift 6.2 tools or newer.

## Try the demo

    scripts/build-app.sh
    open -n dist/JellyTile.app --args --demo

The demo uses its own stand-in windows and needs no permissions. After the short walkthrough you can drag everything yourself. Press "Close demo" to leave.

## Use it with your own windows

    open dist/JellyTile.app

macOS asks for Accessibility access, which it needs to move other apps' windows. The app then lives in the menu bar.

| To do this | Do this |
| --- | --- |
| Start a frame | Right-click an empty part of a title bar, then "Put in tiling frame" |
| Same, from anywhere in the window | Option + right-click |
| Same, from the keyboard | Control + Option + J |
| Add a window | Drag it close to the frame and let go |
| Throw a window in | Flick it towards the frame and let go |
| Swap two tiles | Drop one onto the middle of the other |
| Drag past without joining | Hold Option |
| Resize neighbours | Drag the gap between them. It clicks into halves and thirds |
| Make neighbours equal | Double-click the gap |
| Turn sounds off | Menu bar icon, then "Sounds" |
| Move the whole frame | Drag its glass edge |
| Take a window out | Drag it well outside the frame, or use the right-click menu |

The app is signed for your Mac only. After a rebuild, macOS may want Accessibility access switched off and on again.

## How the jelly works

- `Magnet.swift`: two bodies attract with an inverse-square pull while springs hold them back. That gives a tipping point: windows lean, then snap shut, and need a longer tug to separate. Momentum is shared on impact.
- `Engine.swift`: an impact squashes the glass and ripples through the tiles, nearest first.
- `Feel.swift`: the sounds and trackpad taps.
- `Layout.swift`: the split tree that decides where windows go.
- `Stage.swift`: draws the glass. macOS melts nearby pieces together.

## Known limits

- Apps with a large minimum size can overlap their neighbour.
- One frame at a time.
- Resizing a tiled window by its own edge snaps back. Drag the gap instead.
- Matching windows uses one private macOS call, so this can't go on the Mac App Store as is.

## Tests

    scripts/test.sh
