# Changelog

## 2.2.0 (2026-12-15)
- Al buio turns external monitors off through DDC (VCP 0xD6), back on when leaving dark
- Monitors that do not answer DDC fall back to display sleep (`pmset displaysleepnow`)
- New panel setting "Monitor esterni": Spegni (default), Sospendi schermi, Solo nero, Lascia accesi

## 2.1.0 (2026-12-15)
- Al buio also blacks out external monitors (gamma table, works on any monitor), restored when leaving dark or quitting the app; monitors plugged in while dark go black within 3 seconds

## 2.0.1 (2026-12-14)
- Hover gurgle fades in (0.45 s) and out (0.6 s) in the app and on the site; re-entering during the fade out resumes without restarting

## 2.0.0 (2026-12-14)
- Engine split from the interface: `Sources/Core.swift` holds every system call, the app, CLI and MCP server sit on top of it
- New CLI: `mokabar awake | dark | rest | toggle | status [--json] | version`, linked into PATH by build.sh
- Raycast script commands in `raycast/`: Sveglio, Al buio, Riposo, Accendi o spegni, Stato
- MCP server moved to `Sources/MCP.swift`, same tools (`moka_status`, `moka_set`), reports the real version

## 1.9.0 (2026-12-13)
- Hover sound loops while the pointer stays on the moka and stops when it leaves
- Closed moka (Riposo) plays its own short sound
- Landing page redesigned: mode scenes (starry sky for Al buio), features, sound toggle, credits to Gennaro Giordano and aho

## 1.8.2 (2026-12-13)
- Hover sound is now a real moka pot gurgling (CC0 recording, BigSoundBank #0469) instead of the synthetic one

## 1.8.1 (2026-12-13)
- Coffee gurgle sound when the pointer reaches the moka, in the app and on the site (`art/sfx.py` makes `art/gurgle.wav`)

## 1.8.0 (2026-12-13)
- Renamed to mokabar: mokabar.app, executable `mokabar`, bundle id unchanged so settings are kept
- Static landing page in `site/`, hosted on Vercel

## 1.7.1 (2026-12-12)
- "Buio quando chiudi" is shown only in Sveglio

## 1.7 (2026-12-12)
- Al buio: night sky behind the moka, with twinkling stars, crescent moon and a shooting star; night falls during the countdown
- Sveglio: breathing stove glow and sparks
- Selection slides between modes, icons bounce, buttons react to the press, ring around Annulla during the countdown, the moka hops on hover

## 1.6 (2026-12-12)
- MCP server built into the app (`Moka --mcp`): tools `moka_status` and `moka_set` (rest, awake, dark), no dependencies

## 1.5 (2026-12-12)
- "Al buio" waits 5 seconds before dimming: countdown in the panel, click again to cancel; the Mac is kept awake from the first second

## 1.4 (2026-12-12)
- Soft 3D moka, modelled and rendered in Blender (`art/moka.py`): lid bouncing, steam, coffee and flames in a 2 s loop
- Hops on every mode change; same 3D moka in the app icon

## 1.3.1 (2026-12-12)
- "Buio quando chiudi" is active only in Sveglio, the one mode where it has an effect

## 1.3 (2026-12-12)
- Moka pot icon, drawn in vectors: menu bar (outline, full, full with moon) and app icon
- New panel: status card with animated steam, three modes (Riposo, Sveglio, Al buio) instead of overlapping switches
- Hover states, pointer cursor, light and dark look, Reduce Motion respected

## 1.2 (2026-12-12)
- Renamed from CaffeineBar to Moka
- Dark mode switch (awake plus brightness 0 now, previous brightness restored when off)
- Starts at login by default

## 1.1 (2026-10-20)
- Brightness to 0 when the lid closes in awake mode, restored on open (no display sleep, no lock screen)

## 1.0 (2026-10-20)
- Menu bar toggle with status icon, 3s polling, launch at login
