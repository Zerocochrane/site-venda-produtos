#!/usr/bin/env bash
# Open an SSH tunnel to the VM through OCI Bastion (SSH is closed to the internet).
#
#   ./tunnel.sh            # session for 3 h, local port 2222
#   ssh -p 2222 ubuntu@localhost        (in another terminal; or deploy@localhost)
#
# Uses SSH_PUBLIC_KEY_FILE from config.env and its private key (same path
# without .pub). Requires: setup.sh run with CREATE_BASTION=true.
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
require_tools
load_config

LOCAL_PORT="${1:-2222}"
BASTION_ID="$(state_get BASTION_ID)"; PRIVATE_IP="$(state_get PRIVATE_IP)"
[[ -n "$BASTION_ID" && -n "$PRIVATE_IP" ]] || die "Bastion or VM private IP not found in $STATE_FILE. Run setup.sh with CREATE_BASTION=true."
PRIVATE_KEY="${SSH_PUBLIC_KEY_FILE%.pub}"
[[ -f "$PRIVATE_KEY" ]] || die "Private key not found: $PRIVATE_KEY"

step "Creating a Bastion port-forwarding session to $PRIVATE_IP:22 (valid 3 h)"
SESSION_ID="$(ocic bastion session create-port-forwarding --bastion-id "$BASTION_ID" \
  --display-name "${PREFIX}-ssh-$(date +%Y%m%d%H%M)" --ssh-public-key-file "$SSH_PUBLIC_KEY_FILE" \
  --target-private-ip "$PRIVATE_IP" --target-port 22 --session-ttl 10800 \
  --wait-for-state SUCCEEDED | jq -r '.data.resources[0].identifier')"
[[ -n "$SESSION_ID" && "$SESSION_ID" != "null" ]] || die "Could not create the bastion session."
CMD="$(ocic bastion session get --session-id "$SESSION_ID" | jq -r '.data."ssh-metadata".command')"
CMD="${CMD//<privateKey>/$PRIVATE_KEY}"
CMD="${CMD//<localPort>/$LOCAL_PORT}"
ok "Session ready. Keep this terminal open; in another one run:"
info "ssh -p $LOCAL_PORT -i $PRIVATE_KEY ubuntu@localhost"
step "Opening the tunnel (Ctrl+C to close)"
info "$CMD"
eval "$CMD"
