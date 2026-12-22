# MyTextEditor
A quick editor for MacOS that has the features I use from VS Code and Notepad++

## Swift 6 prototype

Build on macOS with Xcode using `sh build.sh`, then open MyTextEditor.app.
Run `MyTextEditor.app/Contents/MacOS/MyTextEditor --test` from a desktop Terminal for editing checks and synthetic layout timings. These exclude disk reads and process startup.

This single-window prototype edits UTF-8 text. Select a word and press Command-Shift-L to edit matches. Tab and Shift-Tab indent and outdent selected lines. Command-/ toggles comments based on the filename extension. Unknown extensions default to //.

Large files are experimental. The line index is rebuilt on each edit.
