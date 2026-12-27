#!/usr/bin/env bash
set -Eeuo pipefail
umask 027

APP_USER=rutahoy
APP_ROOT=/srv/rutahoy
RUBY_VERSION=$(cat "$(dirname "$0")/../.ruby-version")
RUBY_SHA256=6474dff9c02ea685fc44877a4807a27366bf109b176dad182108bb8c96d09589
APP_DOMAIN=app.rutahoy.com
[[ $RUBY_VERSION == 3.4.13 ]] || { echo 'Actualizá el SHA256 de Ruby en este script antes de instalar otra versión' >&2; exit 1; }
[[ $EUID -eq 0 ]] || { echo 'Ejecutá con sudo' >&2; exit 1; }
[[ -r /etc/os-release ]] || { echo 'No se identificó Ubuntu' >&2; exit 1; }
source /etc/os-release
[[ $ID == ubuntu ]] || { echo 'Este instalador requiere Ubuntu Server LTS' >&2; exit 1; }
case $VERSION_ID in
  24.04) postgres_version=16; vips_package=libvips ;;
  26.04) postgres_version=18; vips_package=libvips42t64 ;;
  *) echo 'Este instalador admite Ubuntu 24.04 y 26.04 LTS' >&2; exit 1 ;;
esac
[[ $(uname -m) == x86_64 ]] || { echo 'Se espera VPS x86_64 de Hetzner' >&2; exit 1; }
(( $(df -Pk / | awk 'NR==2 {print $4}') >= 6 * 1024 * 1024 )) || { echo 'Se necesitan al menos 6 GB libres para swap, Ruby y dependencias' >&2; exit 1; }

# Crear swap antes de APT y de la compilación: el CPX02 sólo tiene 1 GB de RAM.
if [[ ${SETUP_SWAP:-true} == true && ! -e /swapfile ]]; then
  fallocate -l 2G /swapfile
  chmod 600 /swapfile
  mkswap /swapfile >/dev/null
  swapon /swapfile
  grep -q '^/swapfile ' /etc/fstab || echo '/swapfile none swap sw 0 0' >>/etc/fstab
fi
if [[ -e /swapfile ]] && ! swapon --show=NAME | grep -qx /swapfile; then swapon /swapfile; fi
printf 'vm.swappiness=10\n' >/etc/sysctl.d/90-rutahoy-swap.conf
sysctl --system >/dev/null

apt-get update -qq
for package in caddy "postgresql-$postgres_version" "postgresql-client-$postgres_version" "$vips_package"; do
  apt-cache show "$package" >/dev/null 2>&1 || { echo "Falta $package en los repositorios de Ubuntu; revisá las fuentes APT" >&2; exit 1; }
done
DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
  build-essential ca-certificates curl git openssh-client \
  libssl-dev libreadline-dev zlib1g-dev libyaml-dev libffi-dev libgdbm-dev libpq-dev \
  "$vips_package" "postgresql-$postgres_version" "postgresql-client-$postgres_version" caddy rclone ufw unattended-upgrades
printf 'APT::Periodic::Update-Package-Lists "1";\nAPT::Periodic::Unattended-Upgrade "1";\n' >/etc/apt/apt.conf.d/20auto-upgrades

if ! id "$APP_USER" >/dev/null 2>&1; then
  useradd --system --create-home --home-dir "$APP_ROOT" --shell /bin/bash "$APP_USER"
fi
install -d -o "$APP_USER" -g "$APP_USER" -m 0750 "$APP_ROOT" "$APP_ROOT/releases" "$APP_ROOT/shared"
install -d -o "$APP_USER" -g "$APP_USER" -m 0700 "$APP_ROOT/shared/backups" "$APP_ROOT/shared/tmp" "$APP_ROOT/shared/storage" "$APP_ROOT/.ssh"
if [[ ! -e $APP_ROOT/.ssh/id_ed25519 ]]; then
  runuser -u "$APP_USER" -- ssh-keygen -q -t ed25519 -N '' -f "$APP_ROOT/.ssh/id_ed25519"
fi

if [[ ! -f /opt/rutahoy/ruby-$RUBY_VERSION/.installed ]]; then
  build_dir=$(mktemp -d /var/tmp/rutahoy-ruby.XXXXXX)
  curl --fail --silent --show-error --location \
    "https://cache.ruby-lang.org/pub/ruby/3.4/ruby-$RUBY_VERSION.tar.xz" -o "$build_dir/ruby.tar.xz"
  echo "$RUBY_SHA256  $build_dir/ruby.tar.xz" | sha256sum -c - >/dev/null
  tar -xf "$build_dir/ruby.tar.xz" -C "$build_dir"
  ( cd "$build_dir/ruby-$RUBY_VERSION"
    ./configure --prefix="/opt/rutahoy/ruby-$RUBY_VERSION" --disable-install-doc >/dev/null
    make -j1 >/dev/null
    make install >/dev/null )
  touch "/opt/rutahoy/ruby-$RUBY_VERSION/.installed"
  rm -rf -- "$build_dir"
fi
ln -sfn "/opt/rutahoy/ruby-$RUBY_VERSION" /opt/rutahoy/ruby
echo "$RUBY_VERSION" >/opt/rutahoy/ruby-$RUBY_VERSION/VERSION
chmod 0644 /opt/rutahoy/ruby-$RUBY_VERSION/VERSION
/opt/rutahoy/ruby/bin/gem install bundler -v 2.6.2 --no-document >/dev/null
chmod -R a+rX "/opt/rutahoy/ruby-$RUBY_VERSION"

systemctl enable --now postgresql >/dev/null
if ! runuser -u postgres -- psql -X -qAt -d postgres -c "SELECT 1 FROM pg_roles WHERE rolname='rutahoy'" | grep -qx 1; then
  runuser -u postgres -- psql -X -q -d postgres -c 'CREATE ROLE rutahoy LOGIN'
fi
if ! runuser -u postgres -- psql -X -qAt -d postgres -c "SELECT 1 FROM pg_database WHERE datname='rutahoy_production'" | grep -qx 1; then
  runuser -u postgres -- createdb -O rutahoy rutahoy_production
fi
pg_conf=$(find /etc/postgresql -maxdepth 2 -type d -name main | sort -V | tail -1)
[[ -n $pg_conf ]] || { echo 'No se halló configuración PostgreSQL' >&2; exit 1; }
install -d -m 0755 "$pg_conf/conf.d"
pg_tuning=$(mktemp)
cat >"$pg_tuning" <<'CONF'
listen_addresses = 'localhost'
shared_buffers = 64MB
work_mem = 2MB
maintenance_work_mem = 32MB
effective_cache_size = 256MB
max_connections = 30
max_parallel_workers_per_gather = 0
CONF
if ! cmp -s "$pg_tuning" "$pg_conf/conf.d/90-rutahoy-low-memory.conf"; then
  install -m 0644 "$pg_tuning" "$pg_conf/conf.d/90-rutahoy-low-memory.conf"
  systemctl restart postgresql
fi
rm -f -- "$pg_tuning"

install -d -o root -g "$APP_USER" -m 0750 /etc/rutahoy
if [[ ! -e /etc/rutahoy/rutahoy.env ]]; then
  install -o root -g "$APP_USER" -m 0640 "$(dirname "$0")/../ops/production.env.example" /etc/rutahoy/rutahoy.env
  echo 'Completá /etc/rutahoy/rutahoy.env antes del primer deploy.'
fi
install -d -m 0755 /etc/caddy/conf.d
if [[ ! -e /etc/caddy/conf.d/rutahoy.caddy ]]; then
  cat >/etc/caddy/conf.d/rutahoy.caddy <<CONF
$APP_DOMAIN {
    encode zstd gzip
    reverse_proxy 127.0.0.1:3000
}
CONF
fi
grep -qF "$APP_DOMAIN {" /etc/caddy/conf.d/rutahoy.caddy || { echo 'El sitio Caddy existente no usa app.rutahoy.com' >&2; exit 1; }
chown root:caddy /etc/caddy/conf.d/rutahoy.caddy
chmod 0640 /etc/caddy/conf.d/rutahoy.caddy
if [[ ! -e /etc/caddy/Caddyfile ]]; then
  printf 'import /etc/caddy/conf.d/*.caddy\n' >/etc/caddy/Caddyfile
elif ! grep -qF 'import /etc/caddy/conf.d/*.caddy' /etc/caddy/Caddyfile; then
  if grep -qF '/usr/share/caddy' /etc/caddy/Caddyfile && grep -qF ':80' /etc/caddy/Caddyfile; then
    cp /etc/caddy/Caddyfile /etc/caddy/Caddyfile.before-rutahoy
    printf 'import /etc/caddy/conf.d/*.caddy\n' >/etc/caddy/Caddyfile
  else
    echo 'Caddyfile personalizado: agregá el import de RutaHoy manualmente antes de repetir setup' >&2
    exit 1
  fi
fi
chown root:caddy /etc/caddy/Caddyfile
chmod 0640 /etc/caddy/Caddyfile
caddy validate --config /etc/caddy/Caddyfile >/dev/null
systemctl enable --now caddy >/dev/null
systemctl reload caddy

install -m 0644 "$(dirname "$0")/../ops/systemd/rutahoy-web.service" /etc/systemd/system/
install -m 0644 "$(dirname "$0")/../ops/systemd/rutahoy-jobs.service" /etc/systemd/system/
install -m 0644 "$(dirname "$0")/../ops/systemd/rutahoy-backup.service" /etc/systemd/system/
install -m 0644 "$(dirname "$0")/../ops/systemd/rutahoy-backup.timer" /etc/systemd/system/
install -d -m 0755 /etc/systemd/journald.conf.d
printf '[Journal]\nSystemMaxUse=200M\nMaxRetentionSec=14day\n' >/etc/systemd/journald.conf.d/90-rutahoy.conf
systemctl restart systemd-journald
systemctl daemon-reload
systemctl enable rutahoy-web.service rutahoy-jobs.service >/dev/null
cat >/etc/sudoers.d/rutahoy-deploy <<'SUDOERS'
rutahoy ALL=(root) NOPASSWD: /usr/bin/systemctl start rutahoy-web.service, /usr/bin/systemctl stop rutahoy-web.service, /usr/bin/systemctl start rutahoy-jobs.service, /usr/bin/systemctl stop rutahoy-jobs.service, /usr/bin/systemctl enable --now rutahoy-backup.timer
SUDOERS
chmod 0440 /etc/sudoers.d/rutahoy-deploy
visudo -cf /etc/sudoers.d/rutahoy-deploy >/dev/null

ssh_port=${SSH_PORT:-}
if [[ -z $ssh_port && -n ${SSH_CONNECTION:-} ]]; then ssh_port=${SSH_CONNECTION##* }; fi
if [[ $ssh_port =~ ^[0-9]+$ ]] && (( ssh_port >= 1 && ssh_port <= 65535 )); then
  ufw allow "$ssh_port/tcp" >/dev/null
  ufw allow 80/tcp >/dev/null
  ufw allow 443/tcp >/dev/null
  ufw --force enable >/dev/null
else
  echo 'Firewall sin activar: indicá SSH_PORT para no bloquear tu acceso SSH.' >&2
fi
echo 'Instalación lista. Deploy key pública (agregala en GitHub como sólo lectura):'
cat "$APP_ROOT/.ssh/id_ed25519.pub"
