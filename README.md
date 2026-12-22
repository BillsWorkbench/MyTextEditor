# MyTextEditor

Lightweight native macOS plain-text editor in Swift 6 and AppKit. Release candidate 1.0.0 RC3.

Run `sh build.sh` with Xcode installed, then open MyTextEditor.app. Run `sh preview.sh` after building to package a separate beta bundle. Both builds use the same draft location, so run one instance at a time. Run `sh test.sh` in a Mac desktop session for editing and synthetic layout checks. Timings exclude disk reads and process startup.

## Quick start

- Use Finder → Open With → MyTextEditor, or drop files and folders on the Dock icon or editing area. Finder also offers Services → Open in MyTextEditor for folders. The app registers as an alternate handler and does not request default status.

- Command-Option-W closes all tabs after reviewing unsaved edits. Command-Option-S saves all modified tabs. Unsaved files appear in bold in the folder tree. Right-click for File commands. Line numbers appear on the left except in Markdown.

- Command-N opens a tab. Command-O opens files. Single-click a file in the left tree to open it. Command-Shift-O pins a folder. File → Follow Current File’s Folder resumes automatic browsing. Command-B hides the tree.
- Select a word, then Command-Shift-L to edit every match. Command-D adds the next match. Option-click adds cursors. Option-drag selects a column. Escape returns to one cursor.
- Tab and Shift-Tab adjust selected lines. Command-/ toggles comments. See Code for line commands.
- Edit includes regex replacement, transforms, encoding and line endings. View includes syntax colors, invisible characters, zoom and live split Markdown preview (Command-Shift-V).
- Quit preserves drafts by default. Command-W closes a tab and prompts for unsaved changes. Settings controls session recovery and indentation.

## RC3

RC3 adds quick notes and file management, and fixes the extra closing single quote after a path ending in digits.

### Try it
- Right-click the running Dock icon and choose New Text File. Enable Control-Option-N in the app menu for global quick notes while the editor is running.
- Right-click a tab to pin, duplicate, close others, revert, reveal or copy its path. Close All keeps pinned tabs. Untitled tabs use their first line.
- Press Command-Shift-F to search a folder. Use Edit → Compare Files for a side-by-side line comparison.
- Right-click the folder tree to create, rename, duplicate, move to Trash, filter, refresh, collapse, reveal or show hidden items.
- Drag the sidebar and Markdown dividers. Preview scrolling follows the editor. Cursor, scroll and preview state are remembered.
- Try current-line highlighting, trailing whitespace, natural sorting, word and character counts, and date/time insertion.
- Check for updates manually from the application menu.

### Reliability
Unreadable files are skipped without a dialog. Save errors still prompt. The editor checks the active file for external edits and keeps a previous session backup when recovery is enabled. Restoring files under /Volumes and /Network runs in the background.

### Installation and limits
Apple silicon only. Built with a macOS 14 deployment target, tested on macOS 27.3 only. Quit earlier versions before opening this build. Unzip the application and move it to Applications. Ad hoc signed and not notarized. macOS may block opening it.

Session data includes plain-text drafts on disk. Search skips hidden files, packages, and files over 16 MiB and returns up to 5,000 matching lines. Large file comparisons may use positional alignment. Markdown scroll sync is proportional. Test network files and large drafts on copies.
