<p align="center"><img src="Resources/icon.png" width="128" alt="Smoosh icon"></p>

# Smoosh

I wanted a tiling window manager for my Mac that felt nice to use. Most of them feel like filling in a spreadsheet. So in this one, windows are magnets wrapped in jelly.

Drag a window near another one and the glass reaches out for it. Get close enough and they snap together with a little thunk. Pull hard and they come apart again. Shake the whole thing and every window flies back to where it was.

It's early, and I use it on my own Mac. Expect a few rough edges.

## Try it

You need macOS 26, because it uses Apple's Liquid Glass, and Swift 6.2 or newer.

    scripts/build-app.sh
    open -n dist/Smoosh.app --args --demo

That opens a demo with pretend windows, so you can play with it before giving it any permissions. It shows you around for a bit, then it's all yours.

When you want it on your real windows:

    open dist/Smoosh.app

macOS will ask for Accessibility access, because that's the only way an app can move other apps' windows. After that, Smoosh lives in your menu bar.

## How to use it

**Start a frame.** Click a window and press `⌃⌥J`. Or right-click an empty bit of its title bar and pick "Put in tiling frame". If the app has its own menu there, hold `⌥` and right-click anywhere in the window.

**Add more windows.** Drag one close and let go. You can also throw it at the frame, which is more fun. Hold `⌥` while dragging if you just want to get past without joining.

**Move things around.**

- Drag the gap between two windows to resize them. It clicks into halves and thirds, and a double-click makes them even.
- Drop a window onto the middle of another to swap them.
- Drop it onto another window's title bar to stack them. Little bars appear on top, and you click those to switch.
- Drag the glass edge to move the whole frame.

**Get out.** Drag a window well away from the frame to free it, or shake the frame by its glass edge to break everything apart. Didn't mean to? `⌃⌥Z`.

**Save a setup.** Got your windows just right? Choose "Save this setup" from the menu bar. Next time, Smoosh opens those apps and puts them back.

### Shortcuts

| Keys | What happens |
| --- | --- |
| `⌃⌥J` | Put the front window in, or take it out |
| `⌃⌥` arrows | Move between windows |
| `⌃⌥⇧` arrows | Swap windows |
| `⌃⌥↩` | Fill the frame with one window, and back |
| `⌃⌥=` | Make everything even |
| `⌃⌥⇥` | Next window in the stack |
| `⌃⌥⌫` | Break apart |
| `⌃⌥Z` | Undo |
| `⌃⌥1` to `⌃⌥5` | Open a saved setup |

Too bouncy? Too loud? Magnet strength, wobble, gap size and sounds are all in Settings.

## Things that don't work yet

- You get one frame at a time.
- Saved setups only find windows on the desktop you're on.
- Some apps refuse to change size. Smoosh leaves them at the size they want and centres them, so you'll see some glass around them.
- If your windows all insist on being huge and don't fit on the screen together, they'll overlap.
- After you rebuild the app, macOS may stop trusting it. Turn Accessibility off and on again for Smoosh.

## How the jelly works

If you're curious, or want to mess with it:

The magnet is in `Magnet.swift`. The pull gets much stronger as two windows get closer, while springs try to hold them back. At some point the pull wins and they snap. That's also why it takes a proper tug to separate them.

When they hit, `Engine.swift` squashes the glass and sends a ripple through the other windows, nearest first. macOS does the actual melting of the glass, and `Stage.swift` tells it where. The sounds in `Feel.swift` are made with a bit of maths, so there are no audio files.

`Layout.swift` and `Arrangement.swift` decide who goes where.

To run the tests:

    scripts/test.sh

One warning if you plan to ship something based on this: it uses a private macOS call to match up windows, so the App Store won't take it.
