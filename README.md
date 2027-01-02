# Ragnarock - FlatSongSearch Mod

The VR version of Ragnarock has a song search, the Flat version does not. This mod adds one.

# Features

- Search songs by title, artist or both with your keyboard (`Ctrl + F`), for example `artist title`
- Searches the current folder including all subfolders
- Fast: songs are searched in memory instead of on disk
- Live folders: selected folders (e.g. song requests) are read from disk, new songs show up right away
- Rescan all songs without restarting the game (`F6`)
- Deleted songs are removed from the song list when you open a folder or press `F6`

# Screenshots

![Screenshots](assets/screenshots.jpg)

# Prerequisites

[UE4SS](https://github.com/UE4SS-RE/RE-UE4SS/releases/tag/experimental-latest) (UE4SS_v3.0.1-1028-gd7e7826d.zip) must be installed.<br />
A [backup](UE4SS/UE4SS_v3.0.1-1021-g1c1a1497.zip) of this version is kept in a sub-directory of this repository.<br />
Contents from UE4SS zip go into your Win64 directory of your Ragnarock installation, for example<br />
```C:\Program Files (x86)\Steam\steamapps\common\Ragnarock\Ragnarock\Binaries\Win64```

# Installing Mod

1. Extract [FlatSongSearch](FlatSongSearch.zip) and place into the Mods-directory of UE4SS, for example:<br />
```C:\Program Files (x86)\Steam\steamapps\common\Ragnarock\Ragnarock\Binaries\Win64\ue4ss\Mods```

2. Activate Mod<br />
Add "**FlatSongSearch : 1**" to mods.txt (right before the line "**; Built-in keybinds, do not move up!**")<br />
It is located in the same directory as above. Use **0** instead of **1** to disable the mod.

3. Restart the game

# Usage

Open the song selection and press `Ctrl + F`.

<table>
<tr><th>Key</th><th>Action</th></tr>
<tr><td><code>Ctrl + F</code></td><td>Open the search. Press again to close it and show the whole folder.</td></tr>
<tr><td><code>Enter</code></td><td>Search. The search box stays open, so you can type the next search right away.</td></tr>
<tr><td><code>Enter</code> again</td><td>If nothing was found: search again on disk.</td></tr>
<tr><td><code>Enter</code> (empty box)</td><td>Close the search and show the whole folder.</td></tr>
<tr><td><code>Escape</code></td><td>Close the search and show the whole folder.</td></tr>
<tr><td><code>Arrow Down</code></td><td>Move to the song list and keep the results.</td></tr>
<tr><td><code>F6</code></td><td>Rescan all songs of the current category, e.g. after adding or deleting songs.</td></tr>
</table>

You can also click a song with the mouse. While the search box is visible, the menu keys of the game are disabled.

**When do new songs show up?**<br />

<table>
<tr><th>Location of the new song</th><th>Found by the search</th></tr>
<tr><td>Live folder</td><td>Right away. Recommended for stream chat requests.</td></tr>
<tr><td>Any other folder</td><td>After opening that folder, pressing <code>F6</code> or restarting the game</td></tr>
</table>

# Configuration

Edit the FlatSongSearch.cfg in the Scripts directory of the mod to your liking and restart the game.<br />

**Options** are:<br />

<table>
<tr><th>Option</th><th>Default</th><th>Description</th></tr>
<tr><td><code>live_folders</code></td><td><code>Requests</code></td><td>Folders that are read from disk on every search, separated by commas. Large folders make the search slower.</td></tr>
<tr><td><code>show_shortcut_hint</code></td><td><code>true</code></td><td>Show the hotkeys at the bottom left of the song selection.</td></tr>
</table>

# Known Issues

- **Songs do not start if the folder name contains an underscore**, for example `_artists`. This is a "bug" in the game and also happens without this mod. Rename the folder, for example to `Artists`.
- The game freezes for a moment while it reads songs from disk (`F6` or a search on disk). The more songs you have, the longer it takes. You should use `F6` either if you have downloaded a lot of songs and do not want to restart the game or if you have a low amount of songs (like under 500)
- Deleted songs with special characters in their path (like umlauts or Japanese characters) may not be detected. They disappear after restarting the game.

---

# Project Support

For issues related to this Mod:
- Discord: @xoanon
- GitHub: https://github.com/Xoanon80
