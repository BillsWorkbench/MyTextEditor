set -eu
cd "$(dirname "$0")"
mkdir -p MyTextEditor.app/Contents/MacOS
mkdir -p MyTextEditor.app/Contents/Resources
cp AppIcon.icns MyTextEditor.app/Contents/Resources/
cp Info.plist MyTextEditor.app/Contents/
swiftc -target arm64-apple-macos14.0 -module-cache-path work/cache -swift-version 6 -O *.swift -o MyTextEditor.app/Contents/MacOS/MyTextEditor
xattr -cr MyTextEditor.app
codesign -fs - MyTextEditor.app || { xattr -cr MyTextEditor.app; codesign -fs - MyTextEditor.app; }
codesign --verify MyTextEditor.app
