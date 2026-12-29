#!/bin/bash
# The only command the deployment account may run as root. Installed by hand on the server as
# /usr/local/sbin/deploy-webmail: see docs/operations/deploy-least-privilege.md.
# frontend and backend read a tar archive on standard input, migrate reads a connection string.
set -euo pipefail

usage() { echo "usage: deploy-webmail prod|dev frontend|backend|migrate|restart" >&2; exit 2; }
[ $# -eq 2 ] || usage

case "$1" in
  prod) base=/var/www/admin/mail     service=scotty.microservice     account=scotty ;;
  dev)  base=/var/www/admin/mail-dev service=scotty.microservice-dev account=scotty-dev ;;
  *)    usage ;;
esac

# Whoever can write to one of these folders could swap what is installed here.
base=$(realpath -e -- "$base")
for ((dir=${#base}; dir > 0; dir=${#parent})); do
  parent=${base:0:dir}
  if [ -z "$(find "$parent" -maxdepth 0 -user root ! -perm /022)" ]; then
    echo "$parent must belong to root and be writable by root only" >&2; exit 1
  fi
  parent=${parent%/*}
done

# $1: folder to replace, $2: its group, $3: permissions. The previous version stays in $1.old.
install_archive() {
  local target="$base/$1"
  staging=$(mktemp -d "$base/.$1.XXXXXX")
  trap 'rm -rf -- "$staging"' EXIT
  tar -xf - -C "$staging" --no-same-owner --no-same-permissions
  if [ -n "$(find "$staging" ! -type d \( ! -type f -o -links +1 \) -print -quit)" ]; then
    echo "the archive may only hold plain files and folders" >&2; exit 1
  fi
  [ "$1" != scotty.microservice ] || chmod u+x -- "$staging/scotty.microservice"
  chown -R "root:$2" "$staging"
  chmod -R "$3" "$staging"
  rm -rf -- "$target.old"
  [ ! -e "$target" ] || mv -T -- "$target" "$target.old"
  mv -T -- "$staging" "$target"
}

case "$2" in
  frontend) install_archive account.frontend root u=rwX,go=rX ;;
  backend)  install_archive scotty.microservice "$account" u=rwX,g=rX,o= ;;
  migrate)  cd / && exec runuser -u "$account" -- "$base/scotty.microservice/scotty.microservice" migrate ;;
  restart)  exec systemctl restart "$service" ;;
  *)        usage ;;
esac
