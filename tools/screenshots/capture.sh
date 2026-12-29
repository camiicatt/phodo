#!/bin/zsh
# Raw app screens for the App Store -> build/shots/<device>-<screen>.png
#   tools/screenshots/capture.sh iphone <simulator id>
#   tools/screenshots/capture.sh ipad <simulator id>
#   add one screen name at the end to redo just that one
# One device at a time: a fresh simulator is busy enough by itself.
# Needs a debug build in build/dd, and the simulator booted.
cd "$(dirname "$0")/../.."; mkdir -p build/shots
name=$1; id=$2
xcrun simctl install $id build/dd/Build/Products/Debug-iphonesimulator/phodo.app || exit 1
xcrun simctl status_bar $id override --time 9:41 --batteryState discharging --batteryLevel 100 --wifiBars 3 --cellularBars 4
for s in ${=3:-feed today recap scrapbooks profile}; do
  extra=(); [[ $s == recap ]] && extra=(-showRecap)
  [[ $name == ipad && $s == feed ]] && extra=(-feedStyle list)   # two columns look empty on a big screen
  xcrun simctl launch --terminate-running-process $id app.phodo -demo -demoSignedIn -shot $s $extra >/dev/null
  sleep 7
  xcrun simctl io $id screenshot build/shots/$name-$s.png 2>/dev/null && echo "$name $s"
done
