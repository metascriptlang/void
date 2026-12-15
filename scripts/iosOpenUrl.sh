#!/usr/bin/env bash
# Runs an app that opens its own URL while running, on a simulator made for the run, and reads back
# that voidIosSetUrlHandler's handler got it. The app opens it because iOS asks before it lets
# another program do so: bash scripts/iosOpenUrl.sh
set -eu

id=dev.void.openurl
app=out/ios/openUrl.app
log=out/ios/openUrl.log
mkdir -p "$app"
rm -f "$log"
sdk=$(xcrun -sdk iphonesimulator --show-sdk-path)
clang=$(xcrun --find clang)
target=arm64-apple-ios15.0-simulator
MSC_NO_GLOBAL_CACHE=1 msc build tests/integration/iosOpenUrl.ms --os=ios --cpu=arm64 --cc="$clang" \
	"--passC=-target $target -isysroot \"$sdk\"" "--passL=-target $target -isysroot \"$sdk\"" \
	--output="$app/openUrl" > out/ios/openUrl.build.log 2>&1 \
	|| { echo "FAIL iosOpenUrl.ms does not build — see out/ios/openUrl.build.log"; exit 1; }
cp -R assets "$app/"
cat > "$app/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$id</string>
<key>CFBundleExecutable</key><string>openUrl</string>
<key>CFBundleName</key><string>openUrl</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>MinimumOSVersion</key><string>15.0</string>
<key>UILaunchScreen</key><dict/>
<key>CFBundleURLTypes</key><array><dict>
<key>CFBundleURLName</key><string>$id</string>
<key>CFBundleURLSchemes</key><array><string>voidopenurl</string></array>
</dict></array>
</dict></plist>
EOF
codesign -s - -f "$app" 2> /dev/null

type=$(xcrun simctl list devicetypes | sed -n 's/^iPhone.*(\(com.apple[^)]*\))$/\1/p' | head -1)
sim=$(xcrun simctl create void-openurl "$type")
trap 'xcrun simctl shutdown "$sim" > /dev/null 2>&1 || true; xcrun simctl delete "$sim"' EXIT
xcrun simctl bootstatus "$sim" -b > /dev/null
xcrun simctl install "$sim" "$app"
xcrun simctl launch --stderr="$PWD/$log" "$sim" "$id" > /dev/null
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
	grep -qF "opened voidopenurl:" "$log" 2> /dev/null && break
	sleep 1
done
for want in "opened https://void.dev/duel/7" "took web 1 other 0" "opened voidopenurl://duel/42?from=running"; do
	grep -qF "$want" "$log" || { echo "FAIL the running app did not log '$want' — see $log"; exit 1; }
done
echo "PASS a URL and a web link reach the handler of a running app"
