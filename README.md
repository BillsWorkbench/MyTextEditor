# MyTextEditor

Lightweight native macOS plain-text editor in Swift 6 and AppKit. Local release candidate 1.0.0 RC2.

Run `sh build.sh` with Xcode installed, then open MyTextEditor.app. Run `sh preview.sh` after building to package a separate beta bundle. Both builds use the same draft location, so run one 0.9 instance at a time. Run `sh test.sh` in a Mac desktop session for editing and synthetic layout checks. Timings exclude disk reads and process startup.

## Quick start

- Use Finder → Open With → MyTextEditor, or drop files and folders on the Dock icon or editing area. Finder also offers Services → Open in MyTextEditor for folders. The app registers as an alternate handler and does not request default status.

- Command-Option-W closes all tabs after reviewing unsaved edits. Command-Option-S saves all modified tabs. Unsaved files appear in bold in the folder tree. Right-click for File commands. Line numbers appear on the left except in Markdown.

- Command-N opens a tab. Command-O opens files. Single-click a file in the left tree to open it. Command-Shift-O pins a folder. File → Follow Current File’s Folder resumes automatic browsing. Command-B hides the tree.
- Select a word, then Command-Shift-L to edit every match. Command-D adds the next match. Option-click adds cursors. Option-drag selects a column. Escape returns to one cursor.
- Tab and Shift-Tab adjust selected lines. Command-/ toggles comments. See Code for line commands.
- Edit includes regex replacement, transforms, encoding and line endings. View includes syntax colors, invisible characters, zoom and live split Markdown preview (Command-Shift-V).
- Quit preserves drafts by default. Command-W closes a tab and prompts for unsaved changes. Settings controls session recovery and indentation.

## Beta limitations

Drafts are stored locally as plain text in ~/Library/Application Support/MyTextEditor/session.json. Session restoration and file reading are synchronous. Large files, large match sets and offline network volumes can cause delays. Highlighting uses visible-range regex rules. Markdown preview supports basic formatting. Mixed line endings are normalized on save. Test encoding conversions on copies first. External changes are checked on app activation for the current file and before writing.
