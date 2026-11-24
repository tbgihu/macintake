#!/bin/zsh
# Installs build/Macintake.app as /Applications/Macintake.app (~/Applications/Macintake.app where this account can't
# write to /Applications, `say_fallback`), quitting the running one first, and opens it.
# A copy already there, built from source or from the disk image, is replaced in place: same path and bundle
# identifier, so its settings carry over. The recorder runs from a fixed place outside the app, in
# ~/Library/Application Support/Macintake/Recorder: `restart_recorder` puts this build's recorder there and loads it
# again, unless the one there was installed by a newer Macintake.
# Any other installed copy, one left in ~/Applications by an earlier install say, stops its recorder and goes to the
# Trash (`retire_others`), and this one's recorder takes over. The recorded history, settings and the pinned signing
# key are shared by every copy, and stay. A newer copy, of either kind, is never replaced by an older build unless
# DOWNGRADE=1 (`check_others`).
# One kind is installed at a time: a release (the disk image) is replaced only with SWITCH=1 (`check_switch`), which
# `install.sh --check` checks alone, before anything is built; the switch puts this build's recorder in place, whatever
# the release's version. The kind installed is recorded (`record_channel`).
# Pins the publisher's signing key first (`pin_signers`), which updates are checked against.
set -euo pipefail
cd "${0:A:h}/.."
source scripts/lib.sh

check_switch
[[ ${1-} == --check ]] && exit 0
lock
check_switch
check_others build/Macintake.app
pin_signers
stop_app
replacing=$(installed_releases | head -n 1)                       # SWITCH=1: the release this build replaces
switching=${replacing:+1}
[[ -n $replacing ]] && replacing="$(describe $replacing) at $replacing"
place build/Macintake.app
login=$(retire_others)
[[ -n $replacing ]] && print "  switched  from $replacing: this build updates from this clone from now on"
rm -rf $stage/Macintake.app $stage/commit                         # a prepared update this build supersedes
[[ -n $replacing ]] && rm -rf $caches/update-release              # and one the release prepared
restart_recorder
if [[ $login == on ]]; then
  $app/Contents/MacOS/Macintake --adopt || print -u2 "  note      Macintake couldn't add itself to your login items"
fi
say_fallback
open $app
