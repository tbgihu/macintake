#!/bin/zsh
# Installs build/Macintake.app as ~/Applications/Macintake.app, quitting the running one first, and opens it.
# The app is replaced in place (same path, bundle identifier and signing identity), so its settings carry over.
# The recorder's launch agent names the recorder by its path: it is installed if missing, else restarted, so the
# new build's recorder runs.
set -euo pipefail
cd "${0:A:h}/.."
source scripts/lib.sh

lock
stop_app
place build/Macintake.app
rm -rf $stage/Macintake.app $stage/commit                         # a prepared update this build supersedes
restart_recorder
open $app
