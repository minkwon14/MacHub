# MacHub

Local-only macOS menu bar app (Swift + SwiftUI) for a custom clipboard and a file vault.

## Requirements

- macOS 14+
- Xcode 16+ (to build)

## Launch (no Xcode needed after build)

```bash
cd ~/Documents/Projects/MacHub
./scripts/build-app.sh          # Release by default; pass Debug for faster builds
open ~/Documents/Projects/MacHub/dist/MacHub.app
# or:
open -a MacHub                  # installs a copy to ~/Applications/MacHub.app
```

Stable install paths after `./scripts/build-app.sh`:

| Copy | Path |
| --- | --- |
| Project | `~/Documents/Projects/MacHub/dist/MacHub.app` |
| User Applications | `~/Applications/MacHub.app` |

The app is a menu bar accessory (`LSUIElement`): look for the shipping-box icon. Ad-hoc signed for local use (`codesign -`).

### Xcode (optional)

```bash
open ~/Documents/Projects/MacHub/MacHub.xcodeproj
```

## Defaults

| Action | Hotkey |
| --- | --- |
| Save selection / pasteboard → custom clipboard | ⌃⌥⌘C |
| Load last clip to pasteboard + open picker | ⌃⌥⌘V |
| Vault panel | ⌃⌥⌘H |

Hotkeys are remappable in Settings. Save prefers focused-app **selected text** when Accessibility allows it; otherwise uses the system pasteboard (text or image).

## Storage

| Data | Path |
| --- | --- |
| Clipboard | `~/Library/Application Support/MacHub/Clipboard/` |
| Vault | `~/Library/Application Support/MacHub/Vault/` |
| Settings | `~/Library/Application Support/MacHub/settings.json` |

Directories use `0700` permissions; payload/index files use `0600`. The vault folder includes `.metadata_never_index` so Spotlight skips it in normal search.

## Behavior

- **Menu bar**: click toggles the panel; right-click menu; drag-enter opens the panel.
- **Clipboard**: save via hotkey (silent) / drop / “Save Clipboard”; list **Copy** to pasteboard; **Space** Quick Look for full text/image; load hotkey opens picker.
- **Vault**: browse folders (Back / breadcrumbs); drop in (copy/move into current folder); **drag out**; **thumbnails**; **Space** Quick Look; open/reveal/delete.
- **Panel**: freely resizable (size remembered); hotkey opens near the **mouse pointer**; menu-bar click still anchors under the icon.
- **Settings**: remap hotkeys, vault transfer prefs, paths.

## Stubbed / deferred

- Accessibility auto-paste (synthesize ⌘V into the frontmost app) — load puts content on the pasteboard instead.
- App Store packaging, sandboxing, cloud sync, encryption beyond filesystem permissions.
