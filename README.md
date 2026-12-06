# quicknote

A lightweight macOS menu bar notes app. Press ⌥Q for a floating quicknote or ⇧⌥Q for the full notepad, from any desktop.

## Download and install

Download the **v2.0 installer ZIP** from the [GitHub Releases page](https://github.com/waynetay/quicknote/releases/latest).

1. Download the installer ZIP asset.
2. Double-click the ZIP to extract `quicknote-macOS.dmg`.
3. Open the DMG.
4. Drag `quicknote.app` onto the **Applications** shortcut in the installer window.
5. Eject the disk image, then launch quicknote from Applications.


**Requirements:** macOS 13 Ventura or later.


## Features

- **Text formatting:** bold, italic, bullet lists, and underline in both Notepad and the floating Quick Note. Active styles use a quiet charcoal highlight; the slim controls have roomier click targets for easier use. The list control adds or removes bullets for the current paragraph or selected paragraphs. Enter continues a list; Enter on an empty bullet ends it.
- **Paste without imported styling:** regular paste preserves text emphasis while standardizing font and color; use **⌘⇧V** to paste plain text.
- **quicknote:** press **Option–Q** to open a focused floating note over other apps, including full-screen Spaces.
- **notepad:** press **Shift–Option–Q** or choose notepad from the menu bar.
- **Menu bar app:** quicknote stays available in the menu bar without keeping the notepad window open. Use **Open at Login** to start it automatically.
- **Independent notes:** the main notepad and quicknote save different text.
- **Autosave:** notes and rich formatting persist locally after quitting and reopening.
- **Offline-first:** notes are stored on this Mac and are not uploaded to GitHub or a server.

## Notes

Notes are stored locally in macOS UserDefaults under separate keys for the main Notepad and floating Quick Note. Uninstalling the app does not necessarily remove saved preferences.

## License

MIT
