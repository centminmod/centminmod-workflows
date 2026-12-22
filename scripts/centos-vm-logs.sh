#!/bin/bash
# Keeps the logins that a Centmin Mod install generates (MySQL root, OPcache page, memcached
# admin page, phpinfo page) out of public logs and artifacts. Runs on the GitHub runner for
# .github/workflows/centos67-php-vm.yml.
#
#   <command> | centos-vm-logs.sh filter   mask logins in a stream, line by line
#   centos-vm-logs.sh collect <dir>        copy /root/centminlogs from the VM into
#                                          <dir>/centminlogs, unpack its .gz files, mask logins
#                                          in every file under <dir>, then read the real logins
#                                          from the VM and delete any file that still holds one
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)

# "MySQL root password: x" and the like, "htpasswd.sh create <file> <user> <password>", and
# htpasswd file lines
# shellcheck disable=SC2016  # perl variables
mask='s/((?:username|password): +)[^\s\x1b]+/$1***/gi;
  s/(htpasswd\.sh create \S+) \S+ [^\s\x1b]+/$1 *** ***/g;
  s/[^\s:\x1b]+:\$apr1\$[^\s\x1b]+/***:***/g'

case ${1:-} in
  filter)
    exec perl -pe 'BEGIN { $| = 1 } '"$mask"
    ;;
  collect)
    dir=${2:?dir}
    mkdir -p "$dir/centminlogs"
    vm() { bash "$here/centos-vm.sh" ssh "$@"; }
    # leave out sed -i temp files; files keep their VM modes, so make them readable
    vm "tar -C /root/centminlogs --exclude='./sed??????' -cf - ." < /dev/null | tar -C "$dir/centminlogs" -xf - ||
      echo "::warning::could not copy all of /root/centminlogs from the VM"
    chmod -R u+rwX "$dir"
    find "$dir" -name '*.gz' -exec gunzip -f {} + || true
    # what is still compressed can't be masked or checked
    find "$dir" -type f \( -name '*.gz' -o -name '*.zst' -o -name '*.xz' -o -name '*.bz2' \) -print -delete | sed 's/^/left out (compressed): /'
    find "$dir" -type f -exec perl -i -pe "$mask" {} +

    logins=$(mktemp "${TMPDIR:-/tmp}/logins.XXXXXX")
    trap 'rm -f "$logins"' EXIT
    vm bash -s <<'GUEST' | tr -d "\r\"'" | awk 'length >= 8' | sort -u > "$logins" || true
sed -n 's/^password *= *//p' /root/.my.cnf
tr ':' '\n' < /usr/local/nginx/conf/htpasswd_opcache
sed -n "s/^define('ADMIN_\(USERNAME\|PASSWORD\)','\([^']*\)'.*/\2/p" /usr/local/nginx/html/memcache_*.php /usr/local/nginx/html/*_phpi.php
sed 's/\x1b\[[0-9;]*m//g; s/\x1b(B//g' /root/centminlogs/zendopcache_passfile.txt | awk '/^(Username|Password): / {print $2}'
GUEST
    if [ ! -s "$logins" ]; then
      echo "::warning::could not read the generated logins from the VM, so the masked logs were not double-checked"
      exit 0
    fi
    echo "checking the masked logs for $(wc -l < "$logins") generated logins"
    grep -rlF -f "$logins" "$dir" | while IFS= read -r f; do
      rm -f "$f"
      echo "::warning::left ${f#"$dir"/} out of the artifact: it still held a generated login after masking"
    done || true
    ;;
  *)
    echo "usage: centos-vm-logs.sh filter | collect <dir>" >&2
    exit 2
    ;;
esac
