#!/bin/sh
set -eu

SETTINGS_DIR="${TLBX_SETTINGS_DIR:-/data/tlbx}"

# tlbx is fail-closed by design: it refuses to serve control access without a
# password. Refuse earlier and with a clearer message, because on Railway the
# alternative is a container that boots and then locks you out of your own box.
if [ -z "${TLBX_PASSWORD:-}" ]; then
    echo "FATAL: TLBX_PASSWORD is not set." >&2
    echo "  This service is a shell on a public URL. Set TLBX_PASSWORD before deploying." >&2
    exit 1
fi

# Upstream enforces 10-1024 characters. Check the minimum here so the failure is a clear
# log line at boot rather than a rejected --set-password mid-startup.
len=$(printf '%s' "${TLBX_PASSWORD}" | wc -c | tr -d ' ')
if [ "${len}" -lt 10 ]; then
    echo "FATAL: TLBX_PASSWORD is ${len} characters; tlbx requires at least 10." >&2
    exit 1
fi

# Railway mounts the volume root-owned with a lost+found directory, so everything
# lives in subdirectories rather than at the mount point.
mkdir -p "${SETTINGS_DIR}" "${HOME}" "${NPM_CONFIG_PREFIX:-/data/npm-global}" \
         "${MISE_DATA_DIR:-/data/mise}" "${MISE_CONFIG_DIR:-/data/mise/config}" \
         "${MISE_CACHE_DIR:-/data/mise/cache}"

# mise shims are already on PATH, which is enough for non-interactive use. Activation
# additionally applies per-directory .mise.toml environments in interactive shells.
# Seeded once, guarded by a marker, so an edited .bashrc is never clobbered.
if ! grep -q 'mise activate' "${HOME}/.bashrc" 2>/dev/null; then
    printf '\n# added by the Railway entrypoint\neval "$(mise activate bash)"\n' >> "${HOME}/.bashrc"
    echo "tlbx: seeded mise activation into ${HOME}/.bashrc"
fi

# tlbx encrypts the certificate's private key with /etc/machine-id, or with the hostname
# when that file is missing. This image has none and every Railway deployment gets a new
# hostname, so the key became unreadable on each redeploy. Keep one id on the volume.
MACHINE_ID_FILE="${SETTINGS_DIR}/machine-id"
if [ -s "${MACHINE_ID_FILE}" ] && cp "${MACHINE_ID_FILE}" /etc/machine-id \
    && tlbx-server --settings-dir "${SETTINGS_DIR}" --fingerprint >/dev/null 2>&1; then
    echo "tlbx: using the certificate on the volume"
else
    # A new volume, or one whose key an earlier version of this template already lost:
    # replace the certificate, then save the id that opens its key.
    echo "tlbx: generating a self-signed certificate"
    tr -d '-' < /proc/sys/kernel/random/uuid > /etc/machine-id
    tlbx-server --settings-dir "${SETTINGS_DIR}" --generate-cert --force
    cp /etc/machine-id "${MACHINE_ID_FILE}.new"
    mv "${MACHINE_ID_FILE}.new" "${MACHINE_ID_FILE}"
fi

# The Railway variable is the source of truth for the password: it is reapplied on
# every boot, so a password changed in the web UI is reset by the next redeploy.
# Change TLBX_PASSWORD in Railway, not in the UI.
printf '%s\n' "${TLBX_PASSWORD}" | tlbx-server --settings-dir "${SETTINGS_DIR}" --set-password >/dev/null
echo "tlbx: password applied from TLBX_PASSWORD"

echo "tlbx: certificate fingerprint $(tlbx-server --settings-dir "${SETTINGS_DIR}" --fingerprint 2>/dev/null | grep -E '^([0-9A-F]{2}:){31}[0-9A-F]{2}$' || echo unknown)"

# tlbx serves HTTPS only and generates its own certificate, so the gateway reaches
# it over HTTPS without verification. Nothing but the gateway can route to it.
exec tlbx-server \
    --settings-dir "${SETTINGS_DIR}" \
    --port "${PORT:-8080}" \
    --bind "${TLBX_BIND:-::}" \
    "$@"
