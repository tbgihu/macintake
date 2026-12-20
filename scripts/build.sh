#!/bin/zsh
# Builds build/Macintake.app from this checkout: the app, and the recorder it runs as a launch agent.
#   SIGN_ID   codesign identity. Default: Macintake's own (scripts/identity.sh) if it exists, else ad-hoc.
#   DEBUG=1   a debug build (unoptimised, with symbols and `DEBUG` defined); not for installing.
#   RELEASE=1 a release build, as `make dmg` makes one: signed ad hoc, with no clone to update from (it updates from
#             GitHub releases), and with no path of this checkout in it, so the same commit builds the same app.
#   MACINTAKE_SOURCE  the clone updates come from. Default: this checkout (update.sh sets it when building in a
#             worktree).
set -euo pipefail
cd "${0:A:h}/.."
source scripts/lib.sh

readonly built=build/Macintake.app
readonly plist=$built/Contents/Info.plist
readonly minimum=27.0

# Use Macintake's own identity (identity.sh) if it exists. Its keychain is unlocked with the password file, so
# codesign runs without prompting. Otherwise sign ad-hoc.
sign_args=()
[[ ${RELEASE-} == 1 ]] && SIGN_ID=-
if [[ -z ${SIGN_ID-} && -f $signing/password ]] \
   && security unlock-keychain -p "$(<$signing/password)" $keychain 2>/dev/null; then
  SIGN_ID=$identity
  sign_args=(--keychain $keychain)
fi
readonly sign_id=${SIGN_ID:--}
# Updates compare against the commit, with "+" for local changes. A folder that isn't a git clone (a downloaded
# ZIP) still builds, just without updates.
if git rev-parse --git-dir >/dev/null 2>&1 && git rev-parse HEAD >/dev/null 2>&1; then
  # The build number is the commit count, which a shallow clone gets wrong (1).
  [[ $(git rev-parse --is-shallow-repository) == false ]] \
    || { print -u2 "  this clone is shallow: \`git fetch --unshallow\` fetches its history, then build again"; exit 1 }
  readonly commit=$(git rev-parse --short=12 HEAD)$(git diff --quiet HEAD 2>/dev/null || print +)
  readonly version=$(git rev-list --count HEAD)
  if [[ ${RELEASE-} == 1 ]]; then readonly origin=; else readonly origin=${MACINTAKE_SOURCE:-$PWD}; fi
else
  readonly commit=source version=1 origin=
fi

print "  building  Macintake $(plutil -extract CFBundleShortVersionString raw Support/Info.plist)${DEBUG:+ (debug)}"

flags=(-Osize -wmo)
[[ ${DEBUG-} == 1 ]] && flags=(-Onone -g -D DEBUG)
[[ ${RELEASE-} == 1 ]] && flags+=(-file-prefix-map "$PWD=.")
target="$(uname -m)-apple-macos$minimum"

rm -rf build
mkdir -p $built/Contents/{MacOS,Resources}
# The app, and the recorder: a separate executable of its own (a top-level-code main.swift, so not a library) that
# launchd keeps running, so the history is recorded whether or not the app is open. Both share Sources/Core.
swiftc Sources/{Core,App}/*.swift -o $built/Contents/MacOS/Macintake -module-name Macintake \
  $flags -swift-version 6 -target $target
swiftc Sources/{Core,Recorder}/*.swift -o $built/Contents/MacOS/MacintakeRecorder -module-name MacintakeRecorder \
  $flags -swift-version 6 -target $target
if [[ ${DEBUG-} != 1 ]]; then
  strip -x $built/Contents/MacOS/{Macintake,MacintakeRecorder}    # local symbols aren't needed at run time
fi
rm -rf $built/Contents/MacOS/*.dSYM(N)

cp Support/Info.plist $plist
plutil -replace CFBundleVersion -string "$version" $plist
plutil -replace LSMinimumSystemVersion -string "$minimum" $plist
plutil -insert MacintakeCommit -string "$commit" $plist
# The kind of install (InstallChannel): a release, or a build from source, which every update of it keeps.
if [[ ${RELEASE-} == 1 ]]; then plutil -insert MacintakeChannel -string release $plist
else plutil -insert MacintakeChannel -string source $plist; fi
[[ -n $origin ]] && plutil -insert MacintakeSource -string "$origin" $plist
iconset=$(mktemp -d)/AppIcon.iconset
$built/Contents/MacOS/Macintake --icon $iconset
iconutil -c icns $iconset -o $built/Contents/Resources/AppIcon.icns
rm -rf $iconset:h

# What a copy installed from a disk image updates with, from inside its bundle (update.sh): the update scripts and
# the publisher's signing key; and uninstall.sh, which removes it.
mkdir -p $built/Contents/Resources/{scripts,Support}
cp scripts/{lib,update,uninstall}.sh $built/Contents/Resources/scripts/
cp Support/allowed_signers $built/Contents/Resources/Support/

# The nested recorder first, then the bundle around it (no --deep), both with the hardened runtime.
sign() { codesign --force --sign "$sign_id" $sign_args --options runtime --timestamp=none "$@" 2>/dev/null }
{ sign --identifier $recorder $built/Contents/MacOS/MacintakeRecorder && sign $built } \
  || { print -u2 "  signing with \"$sign_id\" failed: \`make identity\` recreates Macintake's identity"; exit 1 }
