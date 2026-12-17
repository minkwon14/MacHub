# MacHub

Local-only macOS menu bar app (Swift + SwiftUI) for a custom clipboard and a file vault.

## Requirements

- macOS 14+
- Xcode 16+ (to build)

## Launch (no Xcode needed after build)

**Always launch via one script:** `./scripts/open-macHub.sh` → `~/Applications/MacHub.app`. Xcode Run, `dist/`, or DerivedData copies create duplicate Accessibility / Device Control TCC rows.

```bash
cd ~/Documents/Projects/MacHub
./scripts/build-app.sh          # installs + signs with a stable Developer identity when available
./scripts/open-macHub.sh        # only supported launch path
```

| Role | Path |
| --- | --- |
| **Canonical (use this)** | `~/Applications/MacHub.app` |
| Project shortcut | `~/Documents/Projects/MacHub/dist/MacHub.app` → symlink to canonical |
| Launch | `./scripts/open-macHub.sh` only |

Menu bar accessory (`LSUIElement`). Install is re-signed with **Apple Development** (or a local “MacHub Local Code Signing” cert) when available so Accessibility trust survives rebuilds better than ad-hoc.

### Accessibility permission (⌃⌥⌘C selection save)

MacHub shows the **system** Accessibility sheet at most **once per signed install (CDHash)**. Hotkeys never re-open it. Settings → Accessibility lists trust, CDHash, signer, and duplicate installs.

If prompts return or System Settings shows MacHub ON but capture fails:

1. `pkill -x MacHub`
2. System Settings → Privacy & Security → **Accessibility** (and Device Control / Input Monitoring if listed)
3. Remove **all duplicate / stale MacHub** rows
4. Toggle **on** only for `~/Applications/MacHub.app`
5. `./scripts/open-macHub.sh` (never Xcode Run for daily use)

Check Settings → Accessibility in the app for “Other MacHub installs”.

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
