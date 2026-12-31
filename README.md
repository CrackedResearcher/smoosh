<p align="center"><img src="Resources/icon.png" width="128" alt="Smoosh icon"></p>

# Smoosh

**The tiling manager the Mac should have had built in.**

Put a window in a glass frame, then drag another one near it and the glass reaches out. Get close enough and they snap together with a little thunk. Pull hard and they come apart again. Shake the whole thing and every window flies back to where it was.

## Install

    curl -fsSL https://raw.githubusercontent.com/CrackedResearcher/smoosh/main/install.sh | bash

You need macOS 26 and a Mac with Apple silicon. Smoosh asks for Accessibility access the first time, so it can move your windows.

## Features

- **Snap together:** drag windows close and they join
- **Stack:** keep several windows in one spot and flip between them
- **Resize together:** drag the gap and both sides follow
- **Break apart:** shake the frame and everything goes back
- **Saved setups:** reopen your apps right where you had them
- **Undo:** take back the last move
- **Make it yours:** change the magnet, wobble, gaps and sounds

## Start

Click a window and press `⌃⌥J`. Then drag another window next to it.

| Keys | What it does |
| --- | --- |
| `⌃⌥J` | Add or remove a window |
| `⌃⌥` arrows | Move between windows |
| `⌃⌥⇧` arrows | Swap windows |
| `⌃⌥↩` | Make one window fill the frame |
| `⌃⌥Z` | Undo |
| `⌃⌥⌫` | Break apart |

## Build it yourself

You need Swift 6.2 or newer, which comes with Apple's Command Line Tools.

    git clone https://github.com/CrackedResearcher/smoosh
    cd smoosh
    scripts/build-app.sh
    open dist/Smoosh.app
