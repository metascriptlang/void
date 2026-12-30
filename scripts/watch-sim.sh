#!/usr/bin/env bash
# Runs a program in the SwiftUI shell of src/platform/watchos on the Apple Watch simulator of a Mac.
#
#   bash scripts/watch-sim.sh pattern | <entry.ms> [msc flags...]
#     builds here, installs and launches there, and saves out/watch/<name>.png
#   bash scripts/watch-sim.sh input pattern | <entry.ms> [msc flags...]
#     then taps, drags and turns the crown through XCTest, and saves out/watch/<name>-<step>.png
#   bash scripts/watch-sim.sh stop
#
# VOID_WATCH_HOST is the ssh name of the Mac, m1m when unset. The device is made on first use.
set -eu

die() { echo "watch-sim: $*" >&2; exit 1; }

host="${VOID_WATCH_HOST:-m1m}"
device="void-watch 46mm"
model=com.apple.CoreSimulator.SimDeviceType.Apple-Watch-Series-11-46mm
bundle=dev.void.watch
shell=src/platform/watchos
out=out/watch
target=arm64-apple-watchos10.0-simulator
sdk=$(xcrun -sdk watchsimulator --show-sdk-path)
frameworks=$(xcrun -sdk watchsimulator --show-sdk-platform-path)/Developer

deviceId() { ssh "$host" xcrun simctl list devices | sed -n "s/^ *$device (\([0-9A-F-]*\)) .*/\1/p" | head -1; }

if [ "${1:-}" = stop ]; then
	ssh "$host" xcrun simctl shutdown "$(deviceId)"
	exit
fi

input=0
if [ "${1:-}" = input ]; then input=1; shift; fi
entry="${1:?usage: watch-sim.sh [input] pattern | <entry.ms> [msc flags...], or stop}"
shift
name=$(basename "$entry" .ms)
build=$out/$name
app=$build/VoidWatch.app
mkdir -p "$app"

# The watchOS SDK declares no Metal, though the system has it. With -d:voidWatchMetal a program draws
# with it: headers and link stub come from the iPhone simulator's SDK, retargeted.
metalC=
metalLink=
useMetal() {
	local phone from=$PWD/$out/frameworks
	phone=$(xcrun -sdk iphonesimulator --show-sdk-path)/System/Library/Frameworks
	mkdir -p "$from"
	rsync -a "$phone/Metal.framework" "$phone/IOSurface.framework" "$from/"
	sed 's/-ios-simulator/-watchos-simulator/g' "$phone/Metal.framework/Metal.tbd" > "$from/Metal.framework/Metal.tbd"
	metalC=" -F$from"
	metalLink="-F $from -framework Metal -framework QuartzCore"
}

buildProducer() {
	if [ "$entry" = pattern ]; then
		xcrun -sdk watchsimulator clang -target $target -O2 -Wall -Wextra -c $shell/patternProducer.c -o "$build/program.a"
		return
	fi
	msc build "$entry" --release --lto=off --os=ios --cpu=arm64 --app=staticlib "$@" "--cc=$(xcrun --find clang)" \
		"--passC=-target $target -isysroot \"$sdk\"$metalC" "--output=$build/program.a" "--depfile=$PWD/$build/program.d" \
		> "$build/build.log" 2>&1 || die "$entry does not build, see $build/build.log"
}

buildApp() {
	xcrun -sdk watchsimulator swiftc -target $target -O -parse-as-library -import-objc-header $shell/watchProducer.h \
		$shell/watchApp.swift "$build/program.a" -framework CoreText $metalLink -lc++ -o "$app/VoidWatch"
	cp $shell/Info.plist "$app/"
	if [ "$entry" != pattern ]; then
		msc run --release src/loader/shipAssets.ms -- "$build/program.d" "$app/VoidWatch" "$build/shipped" >> "$build/build.log" 2>&1 \
			|| die "$entry does not package its files, see $build/build.log"
		rsync -a --delete "$build/shipped/assets" "$app/"
	fi
	codesign --force --sign - "$app" 2> /dev/null
}

buildRunner() {
	local runner=$out/runner/watchInput-Runner.app
	local tests=$runner/PlugIns/watchInput.xctest
	if [ "$tests/watchInput" -nt $shell/watchInputTest.swift ]; then return; fi
	rm -rf "$runner"
	mkdir -p $out/runner
	cp -R "$frameworks/Library/Xcode/Agents/XCTRunner.app" "$runner"
	mv "$runner/XCTRunner" "$runner/watchInput-Runner"
	plutil -replace CFBundleExecutable -string watchInput-Runner "$runner/Info.plist"
	plutil -replace CFBundleName -string watchInput-Runner "$runner/Info.plist"
	plutil -replace CFBundleIdentifier -string $bundle.input.runner "$runner/Info.plist"
	mkdir -p "$tests"
	xcrun -sdk watchsimulator swiftc -target $target -parse-as-library -module-name watchInput -emit-library -Xlinker -bundle \
		-F "$frameworks/Library/Frameworks" -I "$frameworks/usr/lib" -L "$frameworks/usr/lib" \
		$shell/watchInputTest.swift -o "$tests/watchInput"
	plutil -create xml1 "$tests/Info.plist"
	plutil -insert CFBundleExecutable -string watchInput "$tests/Info.plist"
	plutil -insert CFBundleIdentifier -string $bundle.input "$tests/Info.plist"
	plutil -insert CFBundlePackageType -string BNDL "$tests/Info.plist"
	codesign --force --sign - "$tests" 2> /dev/null
	codesign --force --sign - "$runner" 2> /dev/null
	cp $shell/watchInput.xctestrun $out/runner/
}

case "$*" in *voidWatchMetal*) useMetal ;; esac
buildProducer "$@"
buildApp
[ "$input" = 0 ] || buildRunner

id=$(deviceId)
[ -n "$id" ] || id=$(ssh "$host" "xcrun simctl create '$device' $model")
ssh "$host" "mkdir -p void-watch; xcrun simctl bootstatus $id -b > /dev/null"
rsync -a --delete "$app" "$host:void-watch/"
ssh "$host" xcrun simctl install "$id" void-watch/VoidWatch.app

if [ "$input" = 0 ]; then
	ssh "$host" "xcrun simctl launch --terminate-running-process $id $bundle && sleep 5
		xcrun simctl spawn $id launchctl list | grep -q $bundle" || die "$name does not stay up, see ~/Library/Logs/DiagnosticReports on $host"
	ssh "$host" "xcrun simctl io $id screenshot --mask=ignored void-watch/screen.png" > /dev/null 2>&1
	rsync "$host:void-watch/screen.png" "$out/$name.png"
	echo "$out/$name.png"
	exit
fi

rsync -a --delete $out/runner "$host:void-watch/"
ssh "$host" "cd void-watch; rm -rf input.xcresult shots
	xcodebuild test-without-building -xctestrun runner/watchInput.xctestrun -destination id=$id -resultBundlePath input.xcresult
	xcrun xcresulttool export attachments --path input.xcresult --output-path shots" > "$build/input.log" 2>&1
grep -q 'TEST EXECUTE SUCCEEDED' "$build/input.log" || die "the input test failed, see $build/input.log"
rsync -a --delete "$host:void-watch/shots" "$build/"
for step in start tap drag crown; do
	file=$(tr -d '\n' < "$build/shots/manifest.json" | grep -oE "\"exportedFileName\" : \"[^\"]*\",[^}]*\"suggestedHumanReadableName\" : \"${step}_" | tail -1 | cut -d'"' -f4)
	cp "$build/shots/$file" "$out/$name-$step.png"
	echo "$out/$name-$step.png"
done
