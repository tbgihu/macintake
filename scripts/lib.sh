# Shared by the scripts (sourced).

readonly app=~/Applications/Macintake.app
readonly identifier=io.github.tbgihu.macintake
readonly recorder=io.github.tbgihu.macintake.recorder             # the recorder's launch agent, which the app installs
readonly support=~/Library/"Application Support"/Macintake        # the recorded history (Macintake.sqlite) and signing/
readonly signing=$support/signing
readonly keychain=$signing/macintake.keychain-db
readonly identity="Macintake Local Signing"
readonly stage=~/Library/Caches/Macintake/update
readonly lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

# One installer or updater at a time (shlock removes a lock whose process is gone).
lock() {
  mkdir -p $stage:h
  local tries=0
  until shlock -f $stage.lock -p $$; do
    (( ++tries > 1200 )) && { print -u2 "  another install or update is running"; exit 1 }
    sleep 0.1
  done
  trap 'rm -f $stage.lock' EXIT
}

# Waits up to 5 s for process <pid> to exit.
await_exit() {
  zmodload zsh/zselect                                            # a 50 ms wait without starting a process
  for _ in {1..100}; do kill -0 $1 2>/dev/null || break; zselect -t 5 || true; done
}

running() { pgrep -x -U $UID Macintake >/dev/null }

# Quits a running Macintake.
stop_app() {
  if pkill -TERM -x -U $UID Macintake 2>/dev/null; then
    for _ in {1..50}; do running || break; sleep 0.1; done
  fi
}

# Has the new build's recorder run in place of the old one: the app installs its launch agent, or restarts it.
restart_recorder() {
  $app/Contents/MacOS/Macintake --register \
    || print -u2 "  the recorder didn't start: open Macintake, or see Login Items in System Settings"
}

# The commit the installed Macintake was built from, without the "+" of local changes.
installed() {
  local commit
  commit=$(plutil -extract MacintakeCommit raw $app/Contents/Info.plist 2>/dev/null) || return 0
  print ${commit%+}
}

# Puts <Macintake.app> in place of the installed one with two renames, so a half-copied app cannot end up installed.
place() {
  [[ -x $1/Contents/MacOS/Macintake ]] || { print -u2 "  no complete Macintake.app at $1: nothing installed"; exit 1 }
  mkdir -p $app:h
  rm -rf $app.old
  [[ -d $app ]] && mv $app $app.old
  if ! mv $1 $app; then
    [[ -d $app.old ]] && mv $app.old $app                         # put the installed one back
    print -u2 "  could not move the new Macintake.app into place: kept the installed one"
    exit 1
  fi
  rm -rf $app.old
  $lsregister -f $app
  print "  installed Macintake $(plutil -extract CFBundleShortVersionString raw $app/Contents/Info.plist)"
}

# How this clone stands against its upstream, from the commits only it has (<ahead>) and only the upstream has
# (<behind>): current, ahead (a developer's own commits: nothing to update to), behind (a fast-forward updates it)
# or diverged (a rewritten history: only resetting the clone can update it, which is left to you).
relation() {
  if (( $2 == 0 )); then
    (( $1 == 0 )) && print current || print ahead
  elif (( $1 == 0 )); then
    print behind
  else
    print diverged
  fi
}

# Whether <dir> is a Macintake clone at its top: not a home folder, the root, a link or another project.
is_our_clone() {
  local dir=$1
  [[ -d $dir && ! -L $dir && $dir != $HOME && $dir != / ]] || return 1
  [[ $(git -C $dir rev-parse --show-toplevel 2>/dev/null) == $dir ]] || return 1
  [[ -f $dir/scripts/uninstall.sh
     && $(plutil -extract CFBundleIdentifier raw $dir/Support/Info.plist 2>/dev/null) == $identifier ]]
}

# Prints why removing clone <dir> would lose work of yours, one reason a line, and succeeds when there is any:
# changes not committed, commits not pushed, branches never pushed, stashes, or worktrees of its own.
clone_unsafe() {
  local dir=$1 reasons=() name upstream track
  [[ -n $(git -C $dir status --porcelain 2>/dev/null) ]] && reasons+=("    changes that aren't committed")
  git -C $dir for-each-ref --format='%(refname:short)|%(upstream)|%(upstream:track)' refs/heads |
    while IFS='|' read -r name upstream track; do
      if [[ -z $upstream ]]; then reasons+=("    branch $name, never pushed")
      elif [[ $track == *ahead* ]]; then reasons+=("    commits on $name that aren't pushed")
      fi
    done
  [[ -n $(git -C $dir stash list 2>/dev/null) ]] && reasons+=("    stashed changes")
  # Its own worktrees, other than the update's in the caches (removed before the clone).
  git -C $dir worktree list --porcelain 2>/dev/null | while read -r key path; do
    [[ $key == worktree && $path != $dir && $path != $stage:h/* && $path != $stage ]] && reasons+=("    a worktree at $path")
  done
  (( $#reasons )) || return 1
  print -l -- $reasons
}

# Moves <path> to the Trash, where it can still be recovered; deletes it where there is no Trash tool.
trash_or_rm() {
  [[ -x /usr/bin/trash ]] && /usr/bin/trash $1 2>/dev/null && return 0
  rm -rf $1
}
