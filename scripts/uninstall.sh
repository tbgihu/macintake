#!/bin/zsh
# Removes Macintake from this Mac: the app and its recorder, and everything they stored (the recorded energy history
# in the database, settings, the signing identity, caches and logs), then this clone, to the Trash. Lists all of it
# and asks you to type `uninstall` first; --yes doesn't ask (for scripts). A clone that holds work that isn't on
# GitHub is kept, and says why. Each step reports `removed`, `kept` or `failed`; running it again once nothing is
# left does nothing.
set -euo pipefail
source "${0:A:h}/lib.sh"

yes=false remove_clone=
while (( $# )); do
  case $1 in
    --yes) yes=true ;;
    --remove-clone) remove_clone=${2-}; shift ;;                   # the last step, run from a copy (see below)
    *) print -u2 "usage: uninstall.sh [--yes]"; exit 64 ;;
  esac
  shift
done

say() { printf "  %-9s %s\n" $1 $2 }

# The last step: this runs from a copy outside the clone, so removing it can't pull the script from under itself.
if [[ -n $remove_clone ]]; then
  cd /
  if ! is_our_clone $remove_clone; then say failed "clone $remove_clone: not a Macintake clone, left as it is"; exit 1; fi
  if trash_or_rm $remove_clone; then
    say removed "this clone, $remove_clone (to the Trash)"
    print "\n  Macintake is removed. Your shell may still be in the removed folder: \`cd ~\`."
  else
    say failed "clone $remove_clone"; exit 1
  fi
  exit 0
fi

readonly clone=${0:A:h:h}
present() { [[ -e $1 ]] }
had_caches() { present $caches || present ~/Library/Caches/$identifier }

# What exists, and what this removes.
removes=()
present $app && removes+=("the app, $app, and its recorder in the background")
for other in ${(f)"$(others)"}; do removes+=("another copy, $other, with its recorder (to the Trash)"); done
present $support/Macintake.sqlite && removes+=("the recorded energy history, Macintake's database: it is deleted, and can't be recovered")
present $support && removes+=("everything else in $support")
present $signing && removes+=("the signing identity")
had_caches && removes+=("caches")
present ~/Library/Logs/Macintake && removes+=("logs")
removes+=("Macintake's settings")
removing_clone=false unsafe=
if is_our_clone $clone; then
  if unsafe=$(clone_unsafe $clone); then :; else removing_clone=true; removes+=("this clone, $clone (to the Trash)"); fi
fi

print "Macintake: uninstall"
for item in $removes; do say remove $item; done
if [[ -n $unsafe ]]; then
  say keep "this clone, $clone: it has work that isn't on GitHub"
  print -l -- ${(f)unsafe}
fi
print "  by hand   Macintake's entry in System Settings › General › Login Items, if it still shows there"

if ! $yes; then
  [[ -t 0 ]] || { print -u2 "  uninstall asks for confirmation: run it in a terminal, or pass --yes"; exit 1 }
  print -n "\nType uninstall to remove all of this: "
  read -r answer
  [[ $answer == uninstall ]] || { print "  Nothing was removed."; exit 1 }
fi
print

# Taking the lock creates the caches folder: whether there were caches is known before.
cached=false
had_caches && cached=true
lock
stop_app
# The app removes the recorder's launch agent and reports each step. Should it stop early, the recorder is booted
# out below and everything else is still done, and it says so rather than failing the run.
failed=false
if [[ -x $app/Contents/MacOS/Macintake ]]; then
  code=0
  $app/Contents/MacOS/Macintake --uninstall || code=$?
  if (( code == 1 )); then
    failed=true                                                   # a step it reported as failed, above
  elif (( code )); then
    say note "Macintake's own clean-up stopped early (exit $code): the rest is done here"
  fi
  launch_services -u $app
fi
# The recorder must stop before its database goes, or it would create a new, empty one.
if launchctl print gui/$UID/$recorder >/dev/null 2>&1; then
  launchctl bootout gui/$UID/$recorder 2>/dev/null && say removed "the recorder" || { say failed "the recorder"; failed=true }
fi
rm -f ~/Library/LaunchAgents/$recorder.plist
pkill -TERM -x -U $UID MacintakeRecorder 2>/dev/null || true
remove() {                                                        # <what> <path>…: only what exists, and says so
  local what=$1; shift
  local paths=(${^~@}(N))
  (( $#paths )) || return 0
  rm -rf $paths && say removed $what || { say failed $what; failed=true }
}
remove "the app" $app $app.old
for other in ${(f)"$(others)"}; do
  retire $other >/dev/null && say removed "another copy, $other (to the Trash)" || { say failed "another copy, $other"; failed=true }
done

if [[ -f $keychain ]]; then
  security delete-keychain $keychain 2>/dev/null && say removed "the signing keychain" || { say failed "the signing keychain"; failed=true }
fi
remove "the recorded energy history, settings and the signing identity" $support
defaults delete $identifier 2>/dev/null && say removed preferences || true
remove logs ~/Library/Logs/Macintake
if $cached; then
  remove caches $caches ~/Library/Caches/$identifier
else
  rm -rf $caches                                                  # only the lock
fi
remove "saved window state" ~/Library/"Saved Application State"/$identifier.savedState
git -C $clone worktree prune 2>/dev/null || true                  # the update's worktree lived in the caches

if $failed; then
  print -u2 "\n  Some steps failed (above); run it again once they are resolved."
  exit 1
fi
if $removing_clone; then
  # Last, from a copy outside the clone: the script and its library are in the clone being removed.
  copy=$(mktemp -d)
  cp ${0:A} ${0:A:h}/lib.sh $copy/
  cd /
  exec zsh $copy/uninstall.sh --remove-clone $clone
fi
print "\n  Macintake is removed.$([[ -n $unsafe ]] && print ' This clone is kept: push or remove its work, then delete it.')"
