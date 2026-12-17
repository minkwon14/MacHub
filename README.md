# MacHub

Local-only macOS menu bar app (Swift + SwiftUI) for a custom clipboard and a file vault.

## Requirements

- macOS 14+
- Xcode 16+ (open and run from Xcode)

## Open & run

```bash
open ~/Documents/Projects/MacHub/MacHub.xcodeproj
```

In Xcode: select the **MacHub** scheme → **My Mac** → Run (⌘R).

Or build from the terminal:

```bash
cd ~/Documents/Projects/MacHub
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  xcodebuild -scheme MacHub -configuration Debug \
  -derivedDataPath build/DerivedData build
open build/DerivedData/Build/Products/Debug/MacHub.app
```

The app is a menu bar accessory (`LSUIElement`): look for the shipping-box icon in the menu bar.

## Defaults

| Action | Hotkey |
| --- | --- |
| Clipboard panel | ⌃⌥⌘V |
| Vault panel | ⌃⌥⌘H |

Hotkeys are remappable in the Settings tab.

## Storage

| Data | Path |
| --- | --- |
| Clipboard | `~/Library/Application Support/MacHub/Clipboard/` |
| Vault | `~/Library/Application Support/MacHub/Vault/` |
| Settings | `~/Library/Application Support/MacHub/settings.json` |

Directories use `0700` permissions; payload/index files use `0600`. The vault folder includes `.metadata_never_index` so Spotlight skips it in normal search.

## MVP behavior

- **Menu bar**: click toggles the panel; right-click opens a small menu; drag-enter opens the panel.
- **Clipboard**: save text/images (drop, or “Save Clipboard”), list, edit text clips, delete, **Paste** copies to the system pasteboard for ⌘V.
- **Vault**: drop files with Copy/Move (segmented default + ⌥ Option to move when enabled); open/reveal/delete; open vault folder in Finder.
- **Settings**: remap hotkeys, vault transfer prefs, paths.

## Stubbed / not in this build

- Accessibility auto-paste (simulating ⌘V into the frontmost app) — items are pasteboard-ready instead.
- App Store packaging, sandboxing, cloud sync, encryption beyond filesystem permissions.
