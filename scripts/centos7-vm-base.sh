#!/bin/bash
# Runs as root inside a stock CentOS 7 cloud image VM (scripts/centos-vm.sh base) and turns it
# into the base image: working yum repos (the stock ones use the dead mirrorlist.centos.org) and
# SELinux off. The base image cache key includes this file's hash, so any edit makes a new image.
#
# Repos: archive.kernel.org, then mirror.nsc.liu.se, then vault.centos.org last (it rate
# limits); EPEL 7 from its archive.
set -euo pipefail

# repo <id> <path under 7.9.2009> <gpg key file>
repo() {
  printf '%s\n' "[$1]" "name=CentOS 7.9.2009 $1" "failovermethod=priority" \
    "baseurl=https://archive.kernel.org/centos-vault/7.9.2009/$2/" \
    "        https://mirror.nsc.liu.se/centos-store/7.9.2009/$2/" \
    "        https://vault.centos.org/7.9.2009/$2/" \
    "gpgcheck=1" "gpgkey=file:///etc/pki/rpm-gpg/$3" ""
}
# the fastestmirror plugin reorders each baseurl list, ignoring failovermethod=priority
sed -i 's/^enabled *= *1/enabled=0/' /etc/yum/pluginconf.d/fastestmirror.conf 2> /dev/null || true
rm -f /etc/yum.repos.d/*.repo
{
  repo base os/x86_64 RPM-GPG-KEY-CentOS-7
  repo updates updates/x86_64 RPM-GPG-KEY-CentOS-7
  repo extras extras/x86_64 RPM-GPG-KEY-CentOS-7
} > /etc/yum.repos.d/CentOS-Base.repo
yum -y -q install centos-release-scl epel-release
# their repo files use mirrorlist.centos.org and the EPEL metalink: replace them
rm -f /etc/yum.repos.d/CentOS-SCLo-*.repo /etc/yum.repos.d/epel*.repo
repo centos-sclo-rh sclo/x86_64/rh RPM-GPG-KEY-CentOS-SIG-SCLo > /etc/yum.repos.d/CentOS-SCLo-scl-rh.repo
repo centos-sclo-sclo sclo/x86_64/sclo RPM-GPG-KEY-CentOS-SIG-SCLo > /etc/yum.repos.d/CentOS-SCLo-scl.repo
printf '%s\n' '[epel]' 'name=EPEL 7 (archive)' 'failovermethod=priority' \
  'baseurl=https://archives.fedoraproject.org/pub/archive/epel/7/x86_64/' \
  '        https://dl.fedoraproject.org/pub/archive/epel/7/x86_64/' \
  'gpgcheck=1' 'gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-EPEL-7' > /etc/yum.repos.d/epel.repo
yum -q clean all
yum -q makecache
yum -q repolist

setenforce 0 || true
if [ -f /etc/selinux/config ]; then sed -i 's/^SELINUX=.*/SELINUX=disabled/' /etc/selinux/config; fi
yum -q clean all
echo "base setup done: $(cat /etc/redhat-release), kernel $(uname -r)"
