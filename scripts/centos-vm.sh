#!/bin/bash
# CentOS 6.10 / 7.9 VM helper for .github/workflows/centos67-php-vm.yml. CentOS 6 (SysV init)
# and CentOS 7 (systemd 219) can't boot in a container on the cgroup v2 GitHub runners, so
# they run as QEMU/KVM guests, with root SSH on 127.0.0.1:2222.
#
#   centos-vm.sh init                 install QEMU, open /dev/kvm, make this run's SSH key
#   centos-vm.sh base <out>           download the CentOS cloud image, run
#                                     centos<CENTOS>-vm-base.sh in it and write <out>
#   centos-vm.sh overlay <base> <new> make <new>, a qcow2 overlay backed by <base>
#   centos-vm.sh boot <disk>          boot <disk> and wait for root SSH
#   centos-vm.sh ssh <cmd>...         run a command as root in the VM (stdin passes through)
#   centos-vm.sh stop                 power the VM off and wait for QEMU to exit
#
# Needs CENTOS=6 or CENTOS=7. Files live in $VMDIR (default $RUNNER_TEMP/centos-vm).
# Every boot gets a new cloud-init instance-id, so cloud-init puts this run's SSH key back in
# root's authorized_keys; stop removes it, so a saved image holds none.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
d=${VMDIR:-${RUNNER_TEMP:?}/centos-vm}
port=2222
keytype=(-t ed25519)
sshopts=(-i "$d/key" -o IdentitiesOnly=yes -p "$port" -o BatchMode=yes -o StrictHostKeyChecking=no
  -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ServerAliveInterval=30 -o ConnectTimeout=10)
case ${CENTOS:-} in
  6)
    image_url=https://cloud.centos.org/centos/6/images/CentOS-6-x86_64-GenericCloud-1907.qcow2
    image_sha256=5350c20875a3fec28157abbc7db5dc635911212804f892b751f94fcf3f285aec
    # OpenSSH 5.3 has no ed25519 and offers only ssh-rsa host keys, which current clients refuse
    keytype=(-t rsa -b 4096)
    sshopts+=(-o HostKeyAlgorithms=+ssh-rsa -o PubkeyAcceptedAlgorithms=+ssh-rsa)
    ;;
  7)
    image_url=https://cloud.centos.org/centos/7/images/CentOS-7-x86_64-GenericCloud-2211.qcow2
    image_sha256=284aab2b23d91318f169ff464bce4d53404a15a0618ceb34562838c59af4adea
    ;;
  *) echo "::error::set CENTOS=6 or CENTOS=7"; exit 2 ;;
esac

# shellcheck disable=SC2029  # the command is meant to run in the VM as given
vmssh() { ssh "${sshopts[@]}" root@127.0.0.1 "$@"; }
running() { [ -f "$d/qemu.pid" ] && kill -0 "$(cat "$d/qemu.pid")" 2> /dev/null; }

boot() {
  local disk=$1 n mem
  running && { echo "::error::a VM is already running"; exit 1; }
  n=$(( $(cat "$d/boots" 2> /dev/null || echo 0) + 1 ))
  echo "$n" > "$d/boots"
  printf '%s\n' '#cloud-config' 'disable_root: false' 'ssh_pwauth: false' 'ssh_authorized_keys:' \
    "  - $(cat "$d/key.pub")" > "$d/user-data"
  printf '%s\n' "instance-id: cmm-${GITHUB_RUN_ID:-local}-$n" "local-hostname: centos$CENTOS" > "$d/meta-data"
  cloud-localds "$d/seed.iso" "$d/user-data" "$d/meta-data"
  mem=$(( $(free -m | awk '/^Mem:/ {print $2}') - 1536 ))
  echo "boot $n: CentOS $CENTOS, $(nproc) vCPU, $mem MB"
  qemu-system-x86_64 -enable-kvm -cpu host -m "$mem" -smp "$(nproc)" \
    -drive "file=$disk,if=virtio" -drive "file=$d/seed.iso,if=virtio,format=raw" \
    -netdev "user,id=n0,hostfwd=tcp:127.0.0.1:$port-:22" -device virtio-net-pci,netdev=n0 \
    -display none -serial "file:$d/console-$n.log" -daemonize -pidfile "$d/qemu.pid"
  for _ in $(seq 1 60); do
    vmssh true < /dev/null 2> /dev/null && break
    running || break
    sleep 5
  done
  if ! vmssh true < /dev/null; then
    tail -n 40 "$d/console-$n.log"
    echo "::error::no root SSH to the CentOS $CENTOS VM (boot $n)"
    exit 1
  fi
  vmssh 'cat /etc/redhat-release; uname -r; df -h /' < /dev/null
}

stop() {
  running || return 0
  vmssh 'rm -f /root/.ssh/authorized_keys; sync; poweroff' < /dev/null 2> /dev/null || true
  for _ in $(seq 1 60); do running || break; sleep 2; done
  if running; then
    echo "::warning::the CentOS $CENTOS VM did not power off in 120 s; killing QEMU"
    kill "$(cat "$d/qemu.pid")"
    sleep 2
  fi
  rm -f "$d/qemu.pid"
}

base() {
  local out=$1 img=$d/stock.qcow2
  curl -fsSL --retry 3 -o "$img" "$image_url"
  echo "$image_sha256  $img" | sha256sum -c -
  qemu-img resize -q "$img" 60G
  boot "$img"
  vmssh bash -s < "$here/centos$CENTOS-vm-base.sh"
  stop
  if [ "$CENTOS" = 6 ]; then
    # CentOS 7's cloud-init grows / by itself. On CentOS 6 the growroot initramfs module grows
    # the partition on this second boot, and the filesystem follows here.
    boot "$img"
    vmssh bash -s <<'GUEST'
set -e
resize2fs "$(df -P / | awk 'NR == 2 {print $1}')"
df -h /
[ "$(df -P -k / | awk 'NR == 2 {print $2}')" -gt 50000000 ] || { echo "::error::the CentOS 6 root filesystem did not grow to 50 GB+"; exit 1; }
GUEST
    stop
  fi
  qemu-img convert -O qcow2 -c -o compression_type=zstd "$img" "$out"
  rm -f "$img"
  echo "$(basename "$out"): $(du -h "$out" | cut -f1)"
}

cmd=${1:?usage: centos-vm.sh init|base|overlay|boot|ssh|stop}
shift
case $cmd in
  init)
    [ -e /dev/kvm ] || { echo "::error::this runner has no /dev/kvm"; exit 1; }
    mkdir -p "$d"
    # let the runner user open /dev/kvm
    echo 'KERNEL=="kvm", GROUP="kvm", MODE="0666", OPTIONS+="static_node=kvm"' | sudo tee /etc/udev/rules.d/99-kvm4all.rules > /dev/null
    sudo udevadm control --reload-rules
    sudo udevadm trigger --name-match=kvm
    sudo apt-get -qq update
    sudo apt-get -qq install -y --no-install-recommends qemu-system-x86 qemu-utils cloud-image-utils > /dev/null
    [ -f "$d/key" ] || ssh-keygen -q "${keytype[@]}" -N '' -f "$d/key"
    qemu-system-x86_64 --version | head -n 1
    ;;
  base) base "${1:?out}" ;;
  overlay) qemu-img create -q -f qcow2 -F qcow2 -b "$(realpath "${1:?base}")" "${2:?new}" ;;
  boot) boot "${1:?disk}" ;;
  ssh) vmssh "$@" ;;
  stop) stop ;;
  *) echo "usage: centos-vm.sh init|base|overlay|boot|ssh|stop" >&2; exit 2 ;;
esac
