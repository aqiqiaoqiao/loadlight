#!/bin/bash
set -e
cd "$(dirname "$0")"

echo "🔨 Building..."
swift build -c release 2>&1

echo "📦 Bundling..."
# Clean previous build completely, then create fresh bundle
rm -rf dist/LoadLight.app
mkdir -p dist/LoadLight.app/Contents/MacOS
mkdir -p dist/LoadLight.app/Contents/Resources
cp .build/release/LoadLight dist/LoadLight.app/Contents/MacOS/
cp Info.plist dist/LoadLight.app/Contents/
if [ -f Resources/AppIcon.icns ]; then
    cp Resources/AppIcon.icns dist/LoadLight.app/Contents/Resources/
else
    echo "⚠️  Resources/AppIcon.icns missing — run: swift Scripts/generate_icon.swift"
fi

echo ""
echo "✅  dist/LoadLight.app ready"
echo "    open dist/LoadLight.app"

if [ "$1" = "--run" ]; then
    echo "🚀 Launching..."
    # Kill any existing instance by bundle identifier or process name
    pkill -f "LoadLight" 2>/dev/null || true
    sleep 1
    open dist/LoadLight.app
    echo "    Check menu bar for 🟢"
fi
