# Numpad Hotkeys

Per-application keypad remapper for Windows and macOS, written in PureBasic 6.x.

## Files

| File | What it is |
|---|---|
| `NumpadHotkeys.pb` | Main file: compile this one. GUI, configs, JSON, hotkey parsing. |
| `platform_windows.pbi` | Windows keyboard hook, SendInput, .exe detection. |
| `platform_macos.pbi` | macOS event tap, CGEventPost, bundle-ID detection. |

Keep all three in the same folder. The right platform file is included automatically.

## Building on macOS

1. Open `NumpadHotkeys.pb` in the PureBasic IDE.
2. **Compiler > Create Executable…** and save it as `NumpadHotkeys.app`
   (for example in `/Applications`).
3. Run the app once. macOS shows an Accessibility prompt.
4. Open **System Settings > Privacy & Security > Accessibility** and switch
   NumpadHotkeys on. If it also appears under **Input Monitoring**, switch it on there too.
5. Quit and reopen the app.

If you rebuild the app, macOS may stop recognising it. If the keypad stops
working after a rebuild, remove NumpadHotkeys from the Accessibility list,
add it again, then reopen the app.

A MacBook has no keypad, so use an external USB or Bluetooth numeric keypad.

## Config files

- Windows: `%APPDATA%\NumpadHotkeys\`
- macOS: `~/Library/Application Support/NumpadHotkeys/`

One JSON file per application:

```json
{
  "name": "Zoom",
  "processes": ["us.zoom.xos", "zoom.us"],
  "blockUnmapped": false,
  "mappings": [
    { "key": "Num1", "send": "Cmd+Shift+A", "description": "Mute / unmute" }
  ]
}
```

`processes` matches `.exe` names on Windows. On macOS it matches bundle IDs,
app names or executable names. Use `"*"` for a catch-all config.

### Keys
`Num0`–`Num9`, `NumDecimal`, `NumAdd`, `NumSubtract`, `NumMultiply`,
`NumDivide`, `NumEnter`, plus `NumClear` and `NumEquals` (Mac keypads only).

### What a key can send
- `Cmd+Shift+A`: a chord. Modifiers are `Ctrl`, `Shift`, `Alt`/`Option`, and `Cmd`/`Win`.
- `Mod+Z`: `Mod` means Ctrl on Windows and Cmd on macOS, so one config works on both.
- `Cmd+K, Cmd+C`: a sequence of chords.
- `text:Hello\n`: types text (`\n` presses Return).
- `run:Zoom.us`: opens an app, file or URL.

On Windows, `Cmd` is treated as Ctrl. On macOS, `Ctrl` is the real Control key,
so Windows-style `Ctrl+Z` configs need `Cmd+Z` (or `Mod+Z`) on the Mac.

Start with `/tray` to open hidden in the tray / menu bar.
