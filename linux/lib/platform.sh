# shellcheck shell=bash
# opskit — deteksi Platform Family dan adapter perintah per distro.
# Platform Family: rhel | debian | suse  (lihat GLOSSARY.md)

OS_ID=""; OS_VERSION_ID=""; OS_PRETTY=""; OS_ID_LIKE=""; OS_FAMILY="unknown"

platform__osrel() {
  local key=$1
  sed -n "s/^${key}=//p" /etc/os-release 2>/dev/null | head -n1 | tr -d '"'
}

platform_detect() {
  OS_ID=$(platform__osrel ID)
  OS_VERSION_ID=$(platform__osrel VERSION_ID)
  OS_PRETTY=$(platform__osrel PRETTY_NAME)
  OS_ID_LIKE=$(platform__osrel ID_LIKE)
  case " $OS_ID $OS_ID_LIKE " in
    *" rhel "*|*" centos "*|*" fedora "*|*" rocky "*|*" almalinux "*|*" ol "*|*" amzn "*) OS_FAMILY=rhel ;;
    *" debian "*|*" ubuntu "*) OS_FAMILY=debian ;;
    *" suse "*|*" sles "*|*" opensuse "*|*" opensuse-leap "*) OS_FAMILY=suse ;;
    *) OS_FAMILY=unknown ;;
  esac
}

pkg_installed() {
  case $OS_FAMILY in
    rhel|suse) rpm -q "$1" >/dev/null 2>&1 ;;
    debian) dpkg-query -W -f='${Status}' "$1" 2>/dev/null | grep -q 'install ok installed' ;;
    *) return 1 ;;
  esac
}

pkg_install() {
  case $OS_FAMILY in
    rhel)
      if have dnf; then dnf -y -q install "$@"; else yum -y -q install "$@"; fi ;;
    debian)
      DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a apt-get update -qq &&
        DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a apt-get install -y -qq "$@" ;;
    suse) zypper -n -q install "$@" ;;
    *) echo "Platform Family tidak dikenal: $OS_FAMILY" >&2; return 1 ;;
  esac
}

svc_exists() { systemctl list-unit-files "$1.service" 2>/dev/null | grep -q "^$1\.service"; }

# Backend firewall yang aktif: firewalld | ufw | nftables | iptables | none
fw_backend() {
  if systemctl is-active --quiet firewalld 2>/dev/null; then echo firewalld; return; fi
  if have ufw && ufw status 2>/dev/null | grep -q '^Status: active'; then echo ufw; return; fi
  if have nft && nft list ruleset 2>/dev/null | grep -q 'chain '; then echo nftables; return; fi
  if have iptables && iptables -S 2>/dev/null | grep -q '^-A'; then echo iptables; return; fi
  echo none
}
