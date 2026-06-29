#!/bin/sh
# =============================================================================
# scripts/netbird-bootstrap.sh
# Seeds the NetBird management store.db with an initial account and reusable
# setup key. Must run AFTER management has started and created its own schema
# (via GORM AutoMigrate), while the container is stopped.
#
# Sequence:
#   1. Start netbird-management (let it create store.db)
#   2. Wait for HTTP API to be healthy
#   3. docker stop netbird-management
#   4. sh netbird-bootstrap.sh       <- this script
#   5. docker start netbird-management
#
# Idempotent: if a tpe-bootstrap key already exists, echoes it and exits 0.
#
# Output: raw setup key UUID on stdout. Errors to stderr.
# =============================================================================

set -e

DB=/var/lib/docker/volumes/netbird_netbird_management/_data/store.db
KEY_FILE=/var/lib/docker/volumes/netbird_netbird_management/_data/.bootstrap_key

if [ ! -f "$DB" ]; then
    echo "store.db not found at $DB — management must start first to create the schema" >&2
    exit 1
fi

# ── Idempotency ───────────────────────────────────────────────────────────────
# Key file stores the original plain UUID (migration rewrites the DB key column)
if [ -f "$KEY_FILE" ]; then
    cat "$KEY_FILE"
    exit 0
fi
# Fallback: if row exists but key file missing, re-seed is needed (volume was partially wiped)
existing=$(sqlite3 "$DB" "SELECT COUNT(*) FROM setup_keys WHERE name='tpe-bootstrap' AND revoked=0;" 2>/dev/null || echo 0)
if [ "$existing" -gt 0 ]; then
    echo "tpe-bootstrap key exists in DB but key file missing — cannot recover plain key, please wipe the volume and re-run" >&2
    exit 1
fi

# ── Helpers ───────────────────────────────────────────────────────────────────
new_uuid() { cat /proc/sys/kernel/random/uuid; }
now_ts()   { date -u +"%Y-%m-%dT%H:%M:%SZ"; }
in30d()    { date -u -d "+30 days" +"%Y-%m-%dT%H:%M:%SZ"; }

ACCOUNT_ID=$(new_uuid)
GROUP_ID=$(new_uuid)
USER_ID=$(new_uuid)
KEY_ID=$(new_uuid)
SETUP_KEY=$(new_uuid | tr '[:lower:]' '[:upper:]')
TS=$(now_ts)
EXPIRES=$(in30d)
NET_ID=$(new_uuid)
POLICY_ID=$(new_uuid)
RULE_ID=$(new_uuid)
NS_GROUP_ID=$(new_uuid)

# ── Seed data (schema already created by management's AutoMigrate) ────────────
sqlite3 "$DB" <<SQL
PRAGMA foreign_keys = ON;

BEGIN;

INSERT INTO accounts (
    id, created_by, created_at,
    domain, domain_category, is_domain_primary_account,
    network_identifier, network_net, network_net_v6, network_dns, network_serial,
    dns_settings_disabled_management_groups,
    settings_peer_login_expiration_enabled, settings_peer_login_expiration,
    settings_peer_inactivity_expiration_enabled, settings_peer_inactivity_expiration,
    settings_regular_users_view_blocked, settings_groups_propagation_enabled,
    settings_jwt_groups_enabled, settings_jwt_groups_claim_name, settings_jwt_allow_groups,
    settings_routing_peer_dns_resolution_enabled,
    settings_dns_domain, settings_network_range, settings_network_range_v6,
    settings_peer_expose_enabled, settings_peer_expose_groups,
    settings_extra_peer_approval_enabled, settings_extra_user_approval_required,
    settings_extra_integrated_validator, settings_extra_integrated_validator_groups,
    settings_lazy_connection_enabled, settings_auto_update_version, settings_auto_update_always,
    settings_ipv6_enabled_groups, settings_local_mfa_enabled, reverse_proxy_free_domain_nonce
) VALUES (
    '$ACCOUNT_ID', 'netbird-bootstrap', '$TS',
    'netbird.tpe-px1.internal', 'private', 1,
    '$NET_ID', '{"IP":"100.64.0.0","Mask":"/8AAAA=="}', '', '', 0,
    '[]',
    0, 86400000000000,
    0, 259200000000000,
    0, 0, 1, 'groups', '[]', 0,
    'netbird.tpe-px1.internal', '', '',
    0, '[]', 0, 0, '', '[]',
    0, 'disabled', 0, '[]', 0, ''
);

INSERT INTO groups (id, account_id, name, issued, resources, integration_ref_id, integration_ref_integration_type)
VALUES ('$GROUP_ID', '$ACCOUNT_ID', 'All', 'api', '[]', 0, '');

INSERT INTO users (
    id, account_id, role, is_service_user, non_deletable, service_user_name,
    auto_groups, blocked, pending_approval, last_login, created_at,
    issued, integration_ref_id, integration_ref_integration_type, name, email
) VALUES (
    '$USER_ID', '$ACCOUNT_ID', 'owner', 1, 1, 'ansible-bootstrap',
    '[]', 0, 0, '$TS', '$TS',
    'api', 0, '', '', ''
);

INSERT INTO setup_keys (
    id, account_id, key, key_secret, name, type,
    created_at, expires_at, updated_at,
    revoked, used_times, last_used,
    auto_groups, usage_limit, ephemeral, allow_extra_dns_labels
) VALUES (
    '$KEY_ID', '$ACCOUNT_ID', '$SETUP_KEY', '', 'tpe-bootstrap', 'reusable',
    '$TS', '$EXPIRES', '$TS',
    0, 0, '$TS',
    '["$GROUP_ID"]', 0, 0, 0
);

INSERT INTO account_onboardings (account_id, onboarding_flow_pending, signup_form_pending, created_at, updated_at)
VALUES ('$ACCOUNT_ID', 0, 0, '$TS', '$TS');

-- Default allow-all policy so peers can communicate without manual dashboard setup
INSERT INTO policies (id, account_id, name, description, enabled, source_posture_checks)
VALUES ('$POLICY_ID', '$ACCOUNT_ID', 'Default', 'Allow all peers bidirectional', 1, '[]');

INSERT INTO policy_rules (id, policy_id, name, description, bidirectional, enabled, protocol, action, ports, port_ranges, sources, destinations)
VALUES ('$RULE_ID', '$POLICY_ID', 'Default', 'Allow all peers', 1, 1, 'all', 'accept', '[]', '[]', '["$GROUP_ID"]', '["$GROUP_ID"]');

-- Nameserver group: route .tpe queries to Technitium on tpe-px1 VPN IP
INSERT INTO name_server_groups (id, account_id, name, description, name_servers, groups, "primary", domains, enabled, search_domains_enabled)
VALUES ('$NS_GROUP_ID', '$ACCOUNT_ID', 'tpe-internal', 'Internal .tpe zone',
    '[{"IP":"100.99.176.239","NSType":"udp","Port":53}]',
    '["$GROUP_ID"]', 0, '["tpe"]', 1, 0);

COMMIT;
SQL

# Persist plain key before management starts and migration rewrites the DB key column
printf '%s' "$SETUP_KEY" > "$KEY_FILE"

echo "$SETUP_KEY"
