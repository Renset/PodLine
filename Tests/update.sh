#!/bin/zsh
# Checks the updater on copies of a LAB build: OUT=<folder with PodLine.app> Tests/update.sh
here=${0:A:h}; app=${OUT:-$here/../build}/PodLine.app
# An ordinary build has no `update` command and would open as a second PodLine.
[[ $(/usr/libexec/PlistBuddy -c "Print CFBundleIdentifier" $app/Contents/Info.plist) == *.lab ]] || { print "needs a build made with LAB=1"; exit 1 }
t=$(mktemp -d); trap 'rm -rf $t' EXIT
id=$(security find-identity -v -p codesigning | awk '/Developer ID Application/{print $2; exit}'); failed=0
version() { /usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" $1/Contents/Info.plist }
make() { # <folder> <version> <identity>
  mkdir -p $t/$1; cp -R $app $t/$1/; /usr/libexec/PlistBuddy -c "Set CFBundleShortVersionString $2" $t/$1/PodLine.app/Contents/Info.plist
  codesign --force --options runtime --timestamp=none --entitlements $here/../PodLine.entitlements --sign $3 $t/$1/PodLine.app 2>/dev/null || { print "could not sign $1"; exit 1 }
}
try() { # <name> <folder with the update> <tag> <expected version afterwards>
  ditto -ck --keepParent $t/$2/PodLine.app $t/PodLine-$3.zip; mkdir -p $t/now; rm -rf $t/now/PodLine.app; cp -R $app $t/now/
  print "{\"tag_name\":\"v$3\",\"assets\":[{\"name\":\"PodLine-$3.zip\",\"browser_download_url\":\"file://$t/PodLine-$3.zip\"}]}" > $t/feed.json
  said=$(PODLINE_FEED=file://$t/feed.json $t/now/PodLine.app/Contents/MacOS/podline update 2>/dev/null | tr '\n' ' '); sleep 0.6
  got=$(version $t/now/PodLine.app); codesign --verify --strict --deep $t/now/PodLine.app 2>/dev/null || got="$got, broken signature"
  [[ $got == $4 ]] && print "  ok   $1: $got | $said" || { print "FAILED $1: $got | $said"; failed=1 }
}
old=$(version $app)
make good 9.1.0 $id; make other 9.2.0 -; make bent 9.3.0 $id; echo x >> $t/bent/PodLine.app/Contents/Resources/en.lproj/Localizable.strings
try "a newer version is installed" good 9.1.0 9.1.0
try "a foreign signature is refused" other 9.2.0 $old
try "a changed file is refused" bent 9.3.0 $old
try "a version that does not match the release is refused" good 9.4.0 $old
try "the same version is not offered" good $old $old
exit $failed
