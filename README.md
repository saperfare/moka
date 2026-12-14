# mokabar

Menu bar toggle for macOS that keeps the Mac running with the lid closed (`pmset disablesleep`).

- Moka pot icon in the menu bar: outline = normal sleep, full = awake with lid closed, full with moon = dark mode
- Native panel with three modes: Riposo (sleep), Sveglio (awake), Al buio (awake, brightness 0)
- Optional: brightness to 0 when the lid closes, restored when it opens (no display sleep, no lock screen)
- Dark mode: awake right away, brightness 0 after a 5 second countdown (click again to cancel); pick another mode or press the brightness keys to get the screen back
- Starts at login by default, with a switch to turn it off

## Install

1. Download `mokabar.zip` from Releases, unzip, move `mokabar.app` to Applications.
2. The app is not notarized: right click on it, **Open**, confirm. Or:
   ```sh
   xattr -dr com.apple.quarantine /Applications/mokabar.app
   ```
3. One-time setup so the switch works without a password (allows only these two exact commands):
   ```sh
   echo "$USER ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1" | sudo tee /etc/sudoers.d/pmset >/dev/null && sudo chmod 440 /etc/sudoers.d/pmset && sudo visudo -cf /etc/sudoers.d/pmset
   ```

## Architecture

One engine, several interfaces, all in the same executable:

| File | Role |
|---|---|
| `Sources/Core.swift` | the engine: `pmset`, lid state, brightness, current mode, and `Remote` (requests to the running app) |
| `Sources/App.swift` | menu bar app (SwiftUI): panel, countdown, lid dimming, sounds |
| `Sources/CLI.swift` | `mokabar <command>` in the terminal |
| `Sources/MCP.swift` | `mokabar --mcp`, MCP server over stdio |
| `Sources/Main.swift` | picks the interface: launched by macOS = app, anything else = CLI or MCP |
| `raycast/` | Raycast script commands, they call the CLI |

The app owns the state (dark countdown, brightness restore). The CLI, MCP and Raycast never change
the mode themselves: they ask the app (launching it in the background if needed), then read the
real state back from the system.

## Terminal

`build.sh` links the CLI into the first writable folder of your PATH. With the downloaded app:

```sh
sudo ln -sf /Applications/mokabar.app/Contents/MacOS/mokabar /usr/local/bin/mokabar
mokabar awake | dark | rest | toggle | status [--json] | version
```

## Raycast

Raycast, Settings, Extensions, Script Commands, Add Directories: pick the `raycast/` folder
(or unzip `mokabar-raycast.zip` from the landing page). Commands: Sveglio, Al buio, Riposo,
Accendi o spegni, Stato.

## Use it from Claude (MCP)

The app is also an MCP server over stdio, with two tools: `moka_status` and `moka_set` (`rest`, `awake`, `dark`).

```sh
claude mcp add --scope user moka -- ~/Applications/mokabar.app/Contents/MacOS/mokabar --mcp
```

## Build from source

The animation frames are in `art/frames`. To redo them: `blender -b -P art/moka.py -- "$PWD/art/frames"`.

```sh
./build.sh   # compiles with swiftc, installs to ~/Applications and launches
```

Requires macOS 14+ and Xcode command line tools. Brightness uses the private DisplayServices framework, so a future macOS update may break it.

## Sound

Hover sounds: `art/gurgle.wav` loops while the pointer is on a lit moka, `art/closed.wav` plays once on the closed one (Riposo). Both are cut from CC0 recordings by BigSoundBank. The first version was a 1.5 s cut of a real moka pot on a gas stove, "Italian coffee maker" #0469 by BigSoundBank (CC0): https://bigsoundbank.com/italian-coffee-maker-s0469.html

```sh
ffmpeg -ss 58 -t 1.5 -i 0469.wav -af "afade=t=in:d=0.03,afade=t=out:st=1.15:d=0.35,loudnorm=I=-20:TP=-2:LRA=7" -ar 44100 -ac 1 art/gurgle.wav
```

## Landing page

`site/` is the static download page, hosted on Vercel (account saperfare, project `moka`): https://mokabar.vercel.app

```sh
ditto -c -k --keepParent ~/Applications/mokabar.app site/mokabar.zip   # zip is not in git
cd site && vercel deploy --prod --yes
```
