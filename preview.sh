set -eu
cd "$(dirname "$0")"
target=MyTextEditor-Beta.app
mkdir -p "$target/Contents/MacOS" "$target/Contents/Resources"
cp MyTextEditor.app/Contents/MacOS/MyTextEditor "$target/Contents/MacOS/"
cp AppIcon.icns "$target/Contents/Resources/"
sed 's/com.billsworkbench.MyTextEditor/com.billsworkbench.MyTextEditor.beta/' Info.plist > "$target/Contents/Info.plist"
xattr -cr "$target"
codesign -fs - "$target"
codesign --verify "$target"
