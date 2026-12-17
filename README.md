# MacHub

Local-only macOS menu bar app (Swift + SwiftUI) for a custom clipboard and a file vault.

## Requirements

- macOS 14+
- Xcode 16+ (to build)

## Launch (no Xcode needed after build)

**Always run one copy:** `~/Applications/MacHub.app` (canonical). Ad-hoc rebuilds change the code signature; launching `dist/`, DerivedData, or Xcode Run creates extra TCC entries and Accessibility prompts.

```bash
cd ~/Documents/Projects/MacHub
./scripts/build-app.sh          # installs ~/Applications/MacHub.app; dist/ symlinks to it
./scripts/open-macHub.sh        # quits other instances, opens the canonical app
# or:
open -a MacHub
open ~/Applications/MacHub.app
```

| Role | Path |
| --- | --- |
| **Canonical (use this)** | `~/Applications/MacHub.app` |
| Project shortcut | `~/Documents/Projects/MacHub/dist/MacHub.app` → symlink to canonical |

Menu bar accessory (`LSUIElement`); ad-hoc signed (`codesign -`).

### Accessibility permission (⌃⌥⌘C selection save)

MacHub prompts **at most once per launch** if not trusted. If System Settings already shows MacHub ON but hotkeys still nag:

1. Quit all MacHub processes (`pkill -x MacHub`)
2. System Settings → Privacy & Security → Accessibility
3. Remove **duplicate / stale MacHub** rows (old paths or unsigned copies)
4. Toggle MacHub **off**, then **on** for `~/Applications/MacHub.app`
5. Open **only** `~/Applications/MacHub.app` (use `./scripts/open-macHub.sh`)

After a rebuild, you may need steps 3–5 once (new ad-hoc signature). You should **not** get a prompt on every ⌃⌥⌘C.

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
