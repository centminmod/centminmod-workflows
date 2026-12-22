#!/bin/bash
# Runs as root inside a CentOS 6 or 7 VM with Centmin Mod installed, for
# .github/workflows/centos67-php-vm.yml.
#
#   centos-vm-php-test.sh installed        after the reboot: services are running, and the
#                                          install applied its EOL PHP patches
#   centos-vm-php-test.sh build <ver>...   build each PHP version in the order given, with
#                                          centmin-cli.sh phpupgrade (the centmin.sh menu 5
#                                          code), and stop at the first one that fails
#
# A PHP build passes when centmin-cli.sh exits 0, php reports that version, the build wrote a
# new patch_php_*.log that passes check_patches, and the services run. A hunk rejected only in
# PHP's NEWS file is benign: the code hunks of that patch applied.
# Lines from build logs are printed with a "| " prefix, so none can start a workflow command.
set -u
export LC_ALL=C
logs=/root/centminlogs
php=/usr/local/bin/php
# PHP branches older than this have EOL patch lists in inc/php_patch.inc, so a build that
# applies nothing is a failure. Raise it to 8.3 when the 8.2 list gets its first entries.
eol_below=802

err() { echo "::error::CentOS $el: $*"; }
el=$(sed -n 's/.* release \([0-9]*\).*/\1/p' /etc/redhat-release)

# check_patches <php version> <patch log>
check_patches() {
  local v=$1 log=$2 applied news failed rejects rc=0 id
  if [ ! -f "$log" ]; then
    err "PHP $v wrote no new patch_php_*.log"
    return 1
  fi
  applied=$(grep -c '^Patch applied successfully' "$log")
  news=$(grep -c '^NEWS-only reject' "$log")
  failed=$(grep -c '^Patching failed' "$log")
  rejects=$(grep 'saving rejects to file' "$log" | grep -vc 'to file NEWS\.rej')
  echo "PHP $v patches: applied=$applied news_only=$news failed=$failed code_rejects=$rejects (${log##*/})"
  if [ "$failed" -ne 0 ] || [ "$rejects" -ne 0 ]; then
    err "PHP $v: $failed patches failed, $rejects code files with rejected hunks"
    grep -E '^Patching failed|^Patch file not found|saving rejects|can.t find file' "$log" | grep -v 'NEWS\.rej' | tail -n 60 | sed 's/^/| /'
    rc=1
  fi
  id=$(( $(cut -d. -f1 <<< "$v") * 100 + $(cut -d. -f2 <<< "$v") ))
  if [ "$id" -lt "$eol_below" ] && [ $((applied + news)) -eq 0 ]; then
    err "PHP $v applied no EOL security patches"
    rc=1
  fi
  return "$rc"
}

latest_patch_log() { find "$logs" -name 'patch_php_*.log' -printf '%T@ %p\n' | sort -n | tail -n 1 | cut -d' ' -f2; }

# every service gets up to 60 s, since SSH can answer before the boot has finished
check_services() {
  local when=$1 rc=0 name pattern _ services='nginx ^nginx: master
php-fpm ^php-fpm: master
MariaDB (^|/)(mysqld|mariadbd)( |$)'
  # only the CentOS 6 install starts memcached from chkconfig; CentOS 7 gets no memcached unit
  [ "$el" != 6 ] || services+=$'\nmemcached (^|/)memcached( |$)'
  while read -r name pattern; do
    for _ in $(seq 1 12); do
      pgrep -f "$pattern" > /dev/null && break
      sleep 5
    done
    if pgrep -f "$pattern" > /dev/null; then
      echo "$name is running $when"
    else
      err "$name is not running $when"
      rc=1
    fi
  done <<< "$services"
  return "$rc"
}

installed() {
  local rc=0 v
  check_services "after the reboot" || rc=1
  # the install mounts /tmp from a loop file; CentOS 6 keeps that in /etc/fstab
  if [ "$el" = 6 ] && ! grep -qE '^[^ ]+ /tmp ' /proc/mounts; then
    err "/tmp is not mounted after the reboot"
    rc=1
  fi
  v=$("$php" -r 'echo PHP_VERSION;')
  echo "installed PHP: ${v:-none}"
  if [ -z "$v" ]; then
    err "php does not run after the reboot"
    return 1
  fi
  check_patches "$v" "$(latest_patch_log)" || rc=1
  return "$rc"
}

build() {
  local v rc before after got start log
  for v in "$@"; do
    echo "::group::PHP $v menu 5 build"
    before=$(latest_patch_log)
    start=$(date +%s)
    log=$logs/ci-menu5-php-$v.log
    (cd /usr/local/src/centminmod && ./centmin-cli.sh phpupgrade "$v") < /dev/null > "$log" 2>&1
    rc=$?
    echo "centmin-cli.sh phpupgrade $v exited $rc after $(( $(date +%s) - start )) s"
    if [ "$rc" -ne 0 ]; then
      err "PHP $v: centmin-cli.sh phpupgrade exited $rc"
      tail -n 80 "$log" | sed 's/\x1b\[[0-9;]*m//g; s/^/| /'
    fi
    got=$("$php" -r 'echo PHP_VERSION;' 2> /dev/null)
    echo "php reports ${got:-nothing}"
    [ "$got" = "$v" ] || { err "PHP $v: php reports ${got:-nothing} after the build"; rc=1; }
    after=$(latest_patch_log)
    [ "$after" != "$before" ] || after=
    check_patches "$v" "$after" || rc=1
    check_services "after the PHP $v build" || rc=1
    "$php" -m 2>&1 | grep -i 'warning' | sed "s/^/| /"
    echo "modules: $("$php" -m 2> /dev/null | grep -v '^\[' | xargs)"
    echo "::endgroup::"
    if [ "$rc" -ne 0 ]; then
      echo "PHP $v: FAILED"
      return 1
    fi
    echo "PHP $v: passed"
  done
}

cmd=${1:?usage: centos-vm-php-test.sh installed | build <ver>...}
shift
case $cmd in
  installed) installed ;;
  build) build "$@" ;;
  *) echo "usage: centos-vm-php-test.sh installed | build <ver>..." >&2; exit 2 ;;
esac
