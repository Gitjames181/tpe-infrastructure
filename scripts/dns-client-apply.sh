#!/bin/bash
# =============================================================================
# dns-client-apply.sh — apply the dns_client configuration WITHOUT Ansible.
#
# Run ON a node, as root:
#   scp -i ~/.ssh/id_ed25519_tpe \
#       ansible/roles/dns_client/files/tpe-dns-{probe,detect,watchdog} \
#       root@<public-ip>:/usr/local/sbin/
#   scp -i ~/.ssh/id_ed25519_tpe scripts/dns-client-apply.sh root@<public-ip>:/root/
#   ssh -i ~/.ssh/id_ed25519_tpe root@<public-ip> 'bash /root/dns-client-apply.sh'
#
# ansible/roles/dns_client IS THE SOURCE OF TRUTH. This script reproduces it
# byte-for-byte so that a subsequent `make deploy` reports ok, not changed. If you
# change the role's resolv.conf.j2 or dns-client.conf.j2 templates, change the
# render functions here to match.
#
# Why it exists: the failure this whole subsystem guards against is a node that
# cannot resolve anything, which is also a node you can only reach over its public
# IP. In that state you want to fix DNS from inside the box in one command, not
# install an Ansible control environment first. It is also how a host gets the
# watchdog before its first full playbook run.
#
# Safe by construction: every resolver is proven with a live UDP/53 query before
# being written, /etc/resolv.conf is backed up, the write is atomic, and if
# nothing validates the script aborts and changes nothing.
# =============================================================================

set -uo pipefail

INTERNAL_DNS=${INTERNAL_DNS:-100.64.0.1}
CONTROL_HOST=${CONTROL_HOST:-tpe-px1}
ZONE=${ZONE:-tpe}
CONTROL_NAME=${CONTROL_NAME:-headscale.thrillingpursuit.org}
HEALTHCHECK_NAME=${HEALTHCHECK_NAME:-komodo.tpe}
MAX_FALLBACKS=${MAX_FALLBACKS:-2}
WATCHDOG_MINUTES=${WATCHDOG_MINUTES:-10}

PROBE=/usr/local/sbin/tpe-dns-probe
DETECT=/usr/local/sbin/tpe-dns-detect
WATCHDOG=/usr/local/sbin/tpe-dns-watchdog

echo "########## $(hostname) ##########"

for helper in "$PROBE" "$DETECT" "$WATCHDOG"; do
    if [ ! -f "$helper" ]; then
        echo "FATAL: $helper is missing — copy ansible/roles/dns_client/files/* to /usr/local/sbin first"
        exit 1
    fi
done

install -d -m 0755 /etc/tpe /var/lib/tpe
chmod 0755 "$PROBE" "$DETECT" "$WATCHDOG"

# --- 1. Stop tailscaled from owning resolv.conf -------------------------------
# With CorpDNS on, tailscaled rewrites resolv.conf to MagicDNS (100.100.100.100)
# on every restart. That both breaks .tpe and strips every VPN-independent
# resolver, which is a latent lockout.
if command -v tailscale >/dev/null 2>&1; then
    if tailscale debug prefs 2>/dev/null | grep -q '"CorpDNS": true'; then
        echo "CorpDNS was true -> disabling MagicDNS takeover"
        tailscale set --accept-dns=false || echo "WARNING: tailscale set failed"
        sleep 2
    else
        echo "CorpDNS already false"
    fi
fi

# --- 2. Detect ----------------------------------------------------------------
mapfile -t TRUSTED < <("$DETECT" --no-last-resort \
    --exclude-source resolvectl-global --exclude-source resolved-resolv.conf)
mapfile -t CANDIDATES < <("$DETECT")
echo "candidates: ${CANDIDATES[*]:-none}"
echo "trusted:    ${TRUSTED[*]:-none}"

# --- 3. Validate — never write a resolver that has not answered ---------------
VALIDATED=()
for ip in ${CANDIDATES[@]+"${CANDIDATES[@]}"}; do
    if "$PROBE" -q "$ip" "$CONTROL_NAME" --require-answer --timeout 3; then
        VALIDATED+=("$ip"); echo "  PASS $ip"
    else
        echo "  FAIL $ip"
    fi
done

if [ ${#VALIDATED[@]} -eq 0 ]; then
    echo
    echo "FATAL: no candidate resolver answered $CONTROL_NAME over UDP/53."
    echo "/etc/resolv.conf left untouched. Your provider may block UDP/53 to third"
    echo "parties (netcup does). Find one it permits, then re-run with:"
    echo "  /usr/local/sbin/tpe-dns-detect --verbose"
    echo "  /usr/local/sbin/tpe-dns-probe <ip> $CONTROL_NAME"
    echo "Then set dns_fallback_resolvers for this host in host_vars and use Ansible."
    exit 1
fi

CHOSEN=("${VALIDATED[@]:0:$MAX_FALLBACKS}")
echo "chosen fallbacks: ${CHOSEN[*]}"

# --- 4. Snapshot what this box was born with (first run wins) -----------------
if [ ! -e /etc/tpe/provider-resolvers ]; then
    {
        echo "# Resolvers this host's provider supplied, detected and proven to answer"
        echo "# UDP/53 on $(date +%F)."
        echo "# Written once by the dns_client Ansible role and never updated, so it"
        echo "# cannot be contaminated by our own resolv.conf on later runs."
        echo "# Delete this file to force re-detection from scratch."
        for ip in "${VALIDATED[@]}"; do
            for t in ${TRUSTED[@]+"${TRUSTED[@]}"}; do
                [ "$ip" = "$t" ] && echo "$ip" && break
            done
        done
    } >/etc/tpe/provider-resolvers
    chmod 0644 /etc/tpe/provider-resolvers
    echo "wrote /etc/tpe/provider-resolvers"
else
    echo "/etc/tpe/provider-resolvers exists (first run wins) — left alone"
fi

# --- 5. Write resolv.conf -----------------------------------------------------
# Must stay byte-identical to roles/dns_client/templates/resolv.conf.j2.
render_resolv_conf() {
cat <<EOF
# =============================================================================
# Managed by Ansible — roles/dns_client. Local edits will be reverted.
#
# nameserver 1 is the internal Technitium server on ${CONTROL_HOST}. It serves
# the .${ZONE} zone and is reachable ONLY over the VPN.
#
# The remaining nameservers are this host's own provider resolvers. They were
# auto-detected and each one was PROVEN to answer ${CONTROL_NAME} over
# UDP/53 before being written here. They must keep working while the VPN is DOWN:
# if they do not, tailscaled cannot resolve the headscale control server and the
# VPN can never re-establish itself — the node locks itself out. That is exactly
# what happened to tpe-px1-rmt1 on 2026-09-09.
#
# Do not add a resolver here by hand without proving it first:
#   /usr/local/sbin/tpe-dns-probe <ip> ${CONTROL_NAME}
# glibc reads at most 3 nameservers (MAXNS); any beyond the third are ignored.
# =============================================================================
nameserver ${INTERNAL_DNS}
EOF
for ip in "${CHOSEN[@]}"; do printf 'nameserver %s\n' "$ip"; done
cat <<EOF
search ${ZONE}
options timeout:2 attempts:1
EOF
}

cp -a /etc/resolv.conf "/root/resolv.conf.bak.$(date +%s)" 2>/dev/null \
    && echo "backed up existing resolv.conf to /root/"

render_resolv_conf >/etc/tpe/resolv.conf.known-good
chmod 0644 /etc/tpe/resolv.conf.known-good

tmp=$(mktemp /etc/resolv.conf.apply.XXXXXX) || exit 1
render_resolv_conf >"$tmp"
chmod 0644 "$tmp"
mv -f "$tmp" /etc/resolv.conf
echo "wrote /etc/resolv.conf and /etc/tpe/resolv.conf.known-good"

# --- 6. Watchdog config + schedule -------------------------------------------
# Must stay byte-identical to roles/dns_client/templates/dns-client.conf.j2.
cat >/etc/tpe/dns-client.conf <<EOF
# =============================================================================
# Managed by Ansible — roles/dns_client. Read by /usr/local/sbin/tpe-dns-watchdog.
#
# Every value is an IP literal or a name the watchdog resolves explicitly, so the
# watchdog works with DNS completely broken. That is the whole point of it.
# =============================================================================

# Internal Technitium resolver — VPN-only, serves the .${ZONE} zone.
INTERNAL_DNS=${INTERNAL_DNS}

# Provider resolvers, proven to answer over UDP/53. Must work with the VPN down.
PROVIDER_RESOLVERS="${CHOSEN[*]}"

# Internal name used to test that .${ZONE} resolution works.
HEALTHCHECK_NAME=${HEALTHCHECK_NAME}

# Headscale control server. If this stops resolving, the VPN cannot come back.
CONTROL_NAME=${CONTROL_NAME}
EOF
chmod 0644 /etc/tpe/dns-client.conf

if crontab -l 2>/dev/null | grep -q tpe-dns-watchdog; then
    echo "watchdog cron already present"
else
    { crontab -l 2>/dev/null
      echo "#Ansible: TPE DNS watchdog"
      echo "*/${WATCHDOG_MINUTES} * * * * ${WATCHDOG} >/dev/null 2>&1"
    } | crontab -
    echo "installed watchdog cron (every ${WATCHDOG_MINUTES} min)"
fi

# --- 7. Verify ----------------------------------------------------------------
echo "--- verification ---"
grep -E '^(nameserver|search|options)' /etc/resolv.conf | sed 's/^/  /'
for ip in "${CHOSEN[@]}"; do
    if "$PROBE" -q "$ip" "$CONTROL_NAME" --require-answer --timeout 3; then
        echo "  fallback $ip: OK — resolves $CONTROL_NAME with the VPN down"
    else
        echo "  fallback $ip: BROKEN"
    fi
done
getent hosts "$HEALTHCHECK_NAME" >/dev/null 2>&1 \
    && echo "  $HEALTHCHECK_NAME: resolves" || echo "  $HEALTHCHECK_NAME: FAILS (check VPN/Technitium)"
getent hosts "$CONTROL_NAME" >/dev/null 2>&1 \
    && echo "  $CONTROL_NAME: resolves" || echo "  $CONTROL_NAME: FAILS"
command -v tailscale >/dev/null 2>&1 && \
    tailscale debug prefs 2>/dev/null | grep -i corpdns | tr -d '\t' | sed 's/^/  /'
echo "  watchdog run:"
"$WATCHDOG"; echo "  watchdog rc=$?"
