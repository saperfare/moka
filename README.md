# CaffeineBar

Menu bar toggle for macOS that keeps the Mac running with the lid closed (`pmset disablesleep`).

- Cup icon in the menu bar: filled = awake with lid closed, empty = normal sleep
- Native glass panel with a switch
- Optional: brightness to 0 when the lid closes, restored when it opens (no display sleep, no lock screen)
- Launch at login switch

## Install

1. Download `CaffeineBar.zip` from Releases, unzip, move `CaffeineBar.app` to Applications.
2. The app is not notarized: right click on it, **Open**, confirm. Or:
   ```sh
   xattr -dr com.apple.quarantine /Applications/CaffeineBar.app
   ```
3. One-time setup so the switch works without a password (allows only these two exact commands):
   ```sh
   echo "$USER ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1" | sudo tee /etc/sudoers.d/pmset >/dev/null && sudo chmod 440 /etc/sudoers.d/pmset && sudo visudo -cf /etc/sudoers.d/pmset
   ```

## Build from source

```sh
./build.sh   # compiles with swiftc, installs to ~/Applications and launches
```

Requires macOS 14+ and Xcode command line tools. Brightness uses the private DisplayServices framework, so a future macOS update may break it.
