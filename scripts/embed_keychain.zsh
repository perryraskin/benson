#!/bin/zsh
set -euo pipefail
app="$1"
identity="$2"
root="$(cd "$(dirname "$0")/.." && pwd)"
fingerprint="$(security find-identity -p codesigning | awk -F'"' -v name="$identity" '$2 == name {split($1,a," "); print a[2]}')"
if ! [[ "$fingerprint" =~ '^[A-Fa-f0-9]{40}$' ]]; then
    echo "Expected one local Benson code signing certificate." >&2
    exit 1
fi
name="BensonKeychain"
identifier="com.kenveroworks.benson.keychain"
target="$app/Contents/XPCServices/$name.xpc"
installed="/Applications/Benson.app/Contents/XPCServices/$name.xpc"
sources=("$root"/Sources/Jarvis/Security/Keychain{Bridge,Store}.swift "$root"/Sources/BensonKeychain/main.swift)
digest="$(cat "$0" "${sources[@]}" | shasum -a 256 | cut -d' ' -f1)"
requirement="identifier \"$identifier\" and certificate leaf = H\"$fingerprint\""
mkdir -p "$app/Contents/XPCServices"
if [[ -d "$installed" ]] && codesign --verify --strict -R="$requirement" "$installed" &&
    [[ "$(plutil -extract BensonSourceDigest raw "$installed/Contents/Info.plist")" == "$digest" ]]; then
    ditto "$installed" "$target"
else
    mkdir -p "$target/Contents/MacOS"
    cat > "$target/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>$identifier</string>
  <key>CFBundleExecutable</key><string>$name</string>
  <key>CFBundleName</key><string>$name</string>
  <key>CFBundlePackageType</key><string>XPC!</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>BensonKeychainSigner</key><string>$fingerprint</string>
  <key>BensonSourceDigest</key><string>$digest</string>
  <key>XPCService</key><dict><key>JoinExistingSession</key><true/><key>ServiceType</key><string>Application</string></dict>
</dict></plist>
EOF
    swiftc -swift-version 6 -O -target arm64-apple-macos15.0 -module-name BensonKeychain "${sources[@]}" -o "$target/Contents/MacOS/$name"
    codesign --force --options runtime --sign "$fingerprint" "$target"
fi
codesign --verify --strict -R="$requirement" "$target"
plutil -insert BensonKeychainSigner -string "$fingerprint" "$app/Contents/Info.plist"
