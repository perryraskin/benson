#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
fixture=$(mktemp -d)
trap 'rm -rf "$fixture"' EXIT
mkdir -p "$fixture"/{Sources/Jarvis/Security,Sources/BensonKeychain,scripts}
cp Sources/Jarvis/Security/Keychain{Bridge,Store}.swift "$fixture/Sources/Jarvis/Security/"
cp Sources/BensonKeychain/main.swift "$fixture/Sources/BensonKeychain/"
cp scripts/embed_keychain.zsh "$fixture/scripts/"
cd "$fixture"
id="local.benson.fixture.$(uuidgen)"
sed -i '' "s/com.kenveroworks.benson/$id/g;s/com.jarvis.desktop/$id.legacy/g;s|/Applications/Benson.app|$fixture/First.app|g" scripts/embed_keychain.zsh Sources/Jarvis/Security/*.swift
cat >template.swift <<'EOF'
import Foundation
import Security

switch CommandLine.arguments[1] {
case "First":
    guard KeychainStore.save("fixture", for: .openAI) else { exit(1) }
case "Unrelated":
    guard KeychainBridge.request(.load, .openAI).0 == errSecNotAvailable else { exit(2) }
case "Updated":
    guard KeychainStore.load(.openAI) == "fixture", KeychainStore.delete(.openAI),
          KeychainStore.availability(.openAI) == .missing else { exit(3) }
default:
    exit(4)
}
EOF
for name in First Unrelated Updated; do
    app="$fixture/$name.app"
    mkdir -p "$app/Contents/MacOS"
    bundle="$id"
    if [[ "$name" == Unrelated ]]; then bundle="$id.other"; fi
    cat >"$app/Contents/Info.plist" <<EOF
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Test</string>
<key>CFBundleIdentifier</key><string>$bundle</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
</dict></plist>
EOF
    cp template.swift main.swift
    echo "print(\"$name passed\")" >>main.swift
    swiftc -suppress-warnings -swift-version 6 -target arm64-apple-macos15.0 Sources/Jarvis/Security/*.swift main.swift -o "$app/Contents/MacOS/Test"
    zsh scripts/embed_keychain.zsh "$app" "Benson Local Dev"
    codesign -f -o runtime -s 'Benson Local Dev' "$app"
    if [[ "$name" != First ]]; then
        diff -qr First.app/Contents/XPCServices "$app/Contents/XPCServices"
    fi
    "$app/Contents/MacOS/Test" "$name"
done
