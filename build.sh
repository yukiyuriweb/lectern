#!/bin/sh
# Builds Lectern.app into ./build
#   ./build.sh            build only
#   ./build.sh --install  also copy it to ~/Applications and relaunch it
set -e
cd "$(dirname "$0")"
swift build -c release
APP=build/Lectern.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Lectern "$APP/Contents/MacOS/Lectern"

# App icon
ICONSET=.build/AppIcon.iconset
rm -rf "$ICONSET" && mkdir -p "$ICONSET"
swift scripts/make-icon.swift .build/icon_1024.png
for s in 16 32 128 256 512; do
    sips -z $s $s .build/icon_1024.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
    sips -z $((s * 2)) $((s * 2)) .build/icon_1024.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

# UI strings are English in code; other languages live in Localization/*.lproj
cp -R Localization/*.lproj "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Lectern</string>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleLocalizations</key><array><string>en</string><string>ja</string></array>
    <key>CFBundleIdentifier</key><string>local.lectern</string>
    <key>CFBundleExecutable</key><string>Lectern</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.books</string>
    <key>LSMinimumSystemVersion</key><string>26.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSAppTransportSecurity</key>
    <dict><key>NSAllowsLocalNetworking</key><true/></dict>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key><string>Book</string>
            <key>CFBundleTypeRole</key><string>Viewer</string>
            <key>LSHandlerRank</key><string>Alternate</string>
            <key>LSItemContentTypes</key>
            <array>
                <string>org.idpf.epub-container</string>
                <string>net.daringfireball.markdown</string>
                <string>public.plain-text</string>
            </array>
        </dict>
    </array>
</dict>
</plist>
PLIST

# Quick Look extensions: the preview (Space in Finder) and the Finder thumbnail (the cover).
# Built with swiftc rather than SwiftPM, because an .appex starts at _NSExtensionMain, not main.
# They read EPUBs with LecternCore's sources, compiled into each extension.
build_extension() {  # <name> <bundle id> <extension point> <principal class> <extra attributes> <sources...>
    NAME=$1 ID=$2 POINT=$3 CLASS=$4 ATTRIBUTES=$5
    shift 5
    EXT="$APP/Contents/PlugIns/$NAME.appex"
    mkdir -p "$EXT/Contents/MacOS" "$EXT/Contents/Resources"
    swiftc -O -parse-as-library -application-extension -module-name "$NAME" \
        -target "$(uname -m)-apple-macos26.0" \
        -Xlinker -e -Xlinker _NSExtensionMain \
        Sources/LecternCore/*.swift "$@" -o "$EXT/Contents/MacOS/$NAME"
    cp -R Localization/*.lproj "$EXT/Contents/Resources/"
    cat > "$EXT/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>$NAME</string>
    <key>CFBundleDisplayName</key><string>Lectern</string>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleIdentifier</key><string>$ID</string>
    <key>CFBundleExecutable</key><string>$NAME</string>
    <key>CFBundlePackageType</key><string>XPC!</string>
    <key>CFBundleShortVersionString</key><string>0.1</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>26.0</string>
    <key>NSExtension</key>
    <dict>
        <key>NSExtensionPointIdentifier</key><string>$POINT</string>
        <key>NSExtensionPrincipalClass</key><string>$NAME.$CLASS</string>
        <key>NSExtensionAttributes</key>
        <dict>
            <key>QLSupportedContentTypes</key><array><string>org.idpf.epub-container</string></array>
            $ATTRIBUTES
        </dict>
    </dict>
</dict>
</plist>
PLIST
    codesign --force --sign - --entitlements Extensions/Extension.entitlements "$EXT"
}
build_extension LecternPreview local.lectern.preview com.apple.quicklook.preview PreviewProvider \
    '<key>QLIsDataBasedPreview</key><true/><key>QLSupportsSearchableItems</key><false/>' \
    Extensions/Preview/*.swift
build_extension LecternThumbnail local.lectern.thumbnail com.apple.quicklook.thumbnail ThumbnailProvider \
    '<key>QLThumbnailMinimumDimension</key><integer>0</integer>' \
    Extensions/Thumbnail/*.swift

# Sign the app last: its signature covers the already-signed extensions.
codesign --force --sign - "$APP"
echo "Built $APP"

if [ "$1" = "--install" ]; then
    DEST=~/Applications/Lectern.app
    if pgrep -x Lectern >/dev/null; then
        osascript -e 'quit app "Lectern"' 2>/dev/null || true
        # Wait for it to exit, or open would hand the new copy to the one still quitting.
        for _ in $(seq 50); do pgrep -x Lectern >/dev/null || break; sleep 0.1; done
    fi
    mkdir -p ~/Applications
    rm -rf "$DEST"
    ditto "$APP" "$DEST"
    open "$DEST"
    echo "Installed $DEST"
fi
