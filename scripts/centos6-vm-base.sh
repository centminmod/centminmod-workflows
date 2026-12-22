#!/bin/bash
# Runs as root inside a stock CentOS 6.10 cloud image VM (scripts/centos-vm.sh base) and turns
# it into the base image: working yum repos, root partition grow tools, SELinux off. The base
# image cache key includes this file's hash, so any edit makes a new image.
#
# Repos: archive.kernel.org, then mirror.nsc.liu.se, then vault.centos.org last (it rate
# limits). Over http, because CentOS 6's TLS is too old for some mirrors; yum still checks each
# package's GPG signature. The EPEL 6 archive redirects to https, which CentOS 6 can reach.
set -euo pipefail

# repo <id> <path under 6.10> <gpg key file>
repo() {
  printf '%s\n' "[$1]" "name=CentOS 6.10 $1" "failovermethod=priority" \
    "baseurl=http://archive.kernel.org/centos-vault/6.10/$2/" \
    "        http://mirror.nsc.liu.se/centos-store/6.10/$2/" \
    "        http://vault.centos.org/6.10/$2/" \
    "gpgcheck=1" "gpgkey=file:///etc/pki/rpm-gpg/$3" ""
}
# the fastestmirror plugin reorders each baseurl list, ignoring failovermethod=priority
sed -i 's/^enabled *= *1/enabled=0/' /etc/yum/pluginconf.d/fastestmirror.conf 2> /dev/null || true
rm -f /etc/yum.repos.d/*.repo
{
  repo base os/x86_64 RPM-GPG-KEY-CentOS-6
  repo updates updates/x86_64 RPM-GPG-KEY-CentOS-6
  repo extras extras/x86_64 RPM-GPG-KEY-CentOS-6
} > /etc/yum.repos.d/CentOS-Base.repo
yum -y -q install centos-release-scl epel-release
# their repo files use mirrorlist.centos.org and the EPEL mirrorlist: replace them
rm -f /etc/yum.repos.d/CentOS-SCLo-*.repo /etc/yum.repos.d/epel*.repo
repo centos-sclo-rh sclo/x86_64/rh RPM-GPG-KEY-CentOS-SIG-SCLo > /etc/yum.repos.d/CentOS-SCLo-scl-rh.repo
repo centos-sclo-sclo sclo/x86_64/sclo RPM-GPG-KEY-CentOS-SIG-SCLo > /etc/yum.repos.d/CentOS-SCLo-scl.repo
printf '%s\n' '[epel]' 'name=EPEL 6 (archive)' 'failovermethod=priority' \
  'baseurl=https://archives.fedoraproject.org/pub/archive/epel/6/x86_64/' \
  '        https://mirrors.kernel.org/fedora-buffet/archive/fedora/linux/epel/6/x86_64/' \
  'gpgcheck=1' 'gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-EPEL-6' > /etc/yum.repos.d/epel.repo
yum -q clean all
yum -q makecache
yum -q repolist

# The image's 8 GB root partition does not follow the 60 GB disk: CentOS 6's cloud-init has no
# growpart and kernel 2.6.32 can't resize a mounted partition. dracut-modules-growroot grows it
# from the initramfs at the next boot; centos-vm.sh then runs resize2fs.
yum -y -q install cloud-utils-growpart dracut-modules-growroot
dracut -f "/boot/initramfs-$(uname -r).img" "$(uname -r)"

setenforce 0 || true
if [ -f /etc/selinux/config ]; then sed -i 's/^SELINUX=.*/SELINUX=disabled/' /etc/selinux/config; fi
yum -q clean all
echo "base setup done: $(cat /etc/redhat-release), kernel $(uname -r)"
