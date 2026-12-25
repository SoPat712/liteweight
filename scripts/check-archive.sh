#!/bin/zsh
# Looks inside a Release archive for the things App Store Connect rejects or that shouldn't ship.
# Usage: scripts/check-archive.sh <path to .xcarchive>
emulate -L zsh
setopt null_glob
archive=${1:?path to .xcarchive}
app=($archive/Products/Applications/*.app)
[[ -d $app[1] ]] || { echo "no app in $archive"; exit 1 }
app=$app[1]
failed=0
fail() { echo "FAIL  $1"; failed=1 }
pass() { echo "ok    $1" }

bundles=($app $app/PlugIns/*.appex $app/Watch/*.app $app/Watch/*.app/PlugIns/*.appex $app/Frameworks/*.framework)
version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" $app/Info.plist)
build=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" $app/Info.plist)
echo "liteweight $version ($build)"

for bundle in $bundles; do
  name=${bundle#$app/}; [[ $bundle == $app ]] && name=${app:t}
  if [[ $bundle != *.framework ]]; then
    v=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" $bundle/Info.plist 2>/dev/null)
    b=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" $bundle/Info.plist 2>/dev/null)
    [[ $v == $version && $b == $build ]] && pass "$name has the app's version" || fail "$name is $v ($b)"
    [[ -f $bundle/PrivacyInfo.xcprivacy ]] && pass "$name has a privacy manifest" || fail "$name has no PrivacyInfo.xcprivacy"
  fi
  executable=$bundle/$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" $bundle/Info.plist 2>/dev/null)
  if [[ -f $executable ]]; then
    # Launch arguments and the bug log are for Debug builds only.
    leftovers=$(strings -a $executable | grep -E -- "-liteweight[A-Z]|BugRecorder|HitchRecorder" | sort -u | head -5)
    [[ -z $leftovers ]] && pass "$name has no debug switches" || fail "$name contains debug code: ${leftovers//$'\n'/, }"
  fi
done

for key in NSHealthShareUsageDescription NSHealthUpdateUsageDescription; do
  /usr/libexec/PlistBuddy -c "Print :$key" $app/Info.plist >/dev/null 2>&1 && pass "$key" || fail "$key is missing"
done
[[ $(/usr/libexec/PlistBuddy -c "Print :ITSAppUsesNonExemptEncryption" $app/Info.plist 2>/dev/null) == false ]] \
  && pass "export compliance answered" || fail "ITSAppUsesNonExemptEncryption is missing"
# GitHub's test build has no key; a build for people must have one, or the import quietly isn't offered.
if [[ -n $(/usr/libexec/PlistBuddy -c "Print :LiteweightHevyWebKey" $app/Info.plist 2>/dev/null) ]]; then
  pass "routines can be imported from Hevy links"
elif [[ -n $CI ]]; then
  echo "skip  no key for Hevy links in the test build"
else
  fail "LITEWEIGHT_HEVY_WEB_KEY isn't set, so routines can't be imported from Hevy links"
fi
for text in LICENSE THIRD_PARTY_NOTICES.md; do
  [[ -f $app/$text ]] && pass "$text is bundled" || fail "$text isn't bundled"
done

exit $failed
