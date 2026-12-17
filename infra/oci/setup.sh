#!/usr/bin/env bash
# =============================================================================
# Prohospital: create the OCI environment that runs the online store.
#
#   compartment → VCN → internet gateway → route table → security list → NSG
#   → public subnet → Object Storage buckets → VM (Ampere A1, cloud-init)
#   → data block volume + backup policy → reserved public IP → IAM (instance
#   principal) → Bastion → Container Registry → alarms → budget
#
# Safe to run again: every step looks for the resource by name first and only
# creates what is missing (NSG and route/security rules are re-applied).
#
# Usage:  cp config.env.example config.env  # edit it
#         ./setup.sh
# =============================================================================
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

require_tools
load_config

NAME_VCN="${PREFIX}-vcn"
NAME_IGW="${PREFIX}-igw"
NAME_RT="${PREFIX}-rt-public"
NAME_SL="${PREFIX}-sl-public"
NAME_NSG="${PREFIX}-nsg-web"
NAME_SUBNET="${PREFIX}-subnet-public"
NAME_VM="${PREFIX}-vm"
NAME_VOL="${PREFIX}-data"
NAME_IP="${PREFIX}-ip"
NAME_DG="${PREFIX}-vm"
NAME_POLICY="${PREFIX}-vm-policy"
NAME_BASTION="${PREFIX}bastion"
NAME_TOPIC="${PREFIX}-alerts"
NAME_BUDGET="${PREFIX}-budget"
MEDIA_BUCKET="${PREFIX}-media"
BACKUP_BUCKET="${PREFIX}-backups"

# -------------------------------------------------------------- 0. checks ---
step "Checking OCI CLI access"
REGIONS_JSON="$(ocic iam region-subscription list --tenancy-id "$TENANCY_OCID")" \
  || die "The OCI CLI could not authenticate. Run 'oci setup config' and check profile $OCI_PROFILE."
HOME_REGION="$(jq -r '.data[] | select(."is-home-region") | ."region-name"' <<<"$REGIONS_JSON")"
jq -e --arg r "$REGION" '.data[] | select(."region-name" == $r)' <<<"$REGIONS_JSON" >/dev/null \
  || die "Your tenancy is not subscribed to $REGION."
ok "Authenticated (home region: $HOME_REGION, target: $REGION)"
if [[ "$SHAPE" == *A1* && "$REGION" != "$HOME_REGION" ]]; then
  warn "Always Free Ampere A1 capacity is only free in the home region ($HOME_REGION). In $REGION it is billed."
fi
[[ -f "$SSH_PUBLIC_KEY_FILE" ]] || die "SSH public key not found: $SSH_PUBLIC_KEY_FILE"
[[ -n "${DOMAIN:-}" && -n "${ACME_EMAIL:-}" ]] || die "DOMAIN and ACME_EMAIL are required."

# --------------------------------------------------------- 1. compartment ---
step "Compartment"
if [[ -z "${COMPARTMENT_OCID:-}" ]]; then
  COMPARTMENT_OCID="$(state_get COMPARTMENT_OCID)"
  if [[ -z "$COMPARTMENT_OCID" ]]; then
    COMPARTMENT_OCID="$(ocic iam compartment list --compartment-id "$TENANCY_OCID" --all | first_id "$PREFIX" name)"
  fi
  if [[ -z "$COMPARTMENT_OCID" ]]; then
    COMPARTMENT_OCID="$(ocic iam compartment create --compartment-id "$TENANCY_OCID" --name "$PREFIX" \
      --description "Prohospital online store" --wait-for-state ACTIVE | jq -r '.data.id')"
    ok "Created compartment $PREFIX"
    info "Waiting 30 s for the new compartment to propagate..."
    sleep 30
  else
    ok "Using compartment $PREFIX"
  fi
fi
state_set COMPARTMENT_OCID "$COMPARTMENT_OCID"
C="$COMPARTMENT_OCID"

# ----------------------------------------------------------------- 2. VCN ---
step "Virtual Cloud Network ($VCN_CIDR)"
VCN_ID="$(ocic network vcn list --compartment-id "$C" --all | first_id "$NAME_VCN")"
if [[ -z "$VCN_ID" ]]; then
  VCN_ID="$(ocic network vcn create --compartment-id "$C" --display-name "$NAME_VCN" \
    --cidr-blocks "[\"$VCN_CIDR\"]" --dns-label "$(dns_label "$PREFIX")" \
    --wait-for-state AVAILABLE | jq -r '.data.id')"
  ok "Created $NAME_VCN"
else
  ok "$NAME_VCN exists"
fi
state_set VCN_ID "$VCN_ID"

# ---------------------------------------------------- 3. internet gateway ---
step "Internet gateway"
IGW_ID="$(ocic network internet-gateway list --compartment-id "$C" --vcn-id "$VCN_ID" --all | first_id "$NAME_IGW")"
if [[ -z "$IGW_ID" ]]; then
  IGW_ID="$(ocic network internet-gateway create --compartment-id "$C" --vcn-id "$VCN_ID" \
    --display-name "$NAME_IGW" --is-enabled true --wait-for-state AVAILABLE | jq -r '.data.id')"
  ok "Created $NAME_IGW"
else
  ok "$NAME_IGW exists"
fi
state_set IGW_ID "$IGW_ID"

# ---------------------------------------------------------- 4. route table ---
step "Route table (0.0.0.0/0 → internet gateway)"
ROUTES="[{\"destination\":\"0.0.0.0/0\",\"destinationType\":\"CIDR_BLOCK\",\"networkEntityId\":\"$IGW_ID\",\"description\":\"Internet\"}]"
RT_ID="$(ocic network route-table list --compartment-id "$C" --vcn-id "$VCN_ID" --all | first_id "$NAME_RT")"
if [[ -z "$RT_ID" ]]; then
  RT_ID="$(ocic network route-table create --compartment-id "$C" --vcn-id "$VCN_ID" --display-name "$NAME_RT" \
    --route-rules "$ROUTES" --wait-for-state AVAILABLE | jq -r '.data.id')"
  ok "Created $NAME_RT"
else
  ocic network route-table update --rt-id "$RT_ID" --route-rules "$ROUTES" --force --wait-for-state AVAILABLE >/dev/null
  ok "$NAME_RT exists (rules re-applied)"
fi
state_set RT_ID "$RT_ID"

# -------------------------------------------------------- 5. security list ---
# Replaces the VCN's default list (which opens SSH to the world). Only ICMP for
# path-MTU discovery here; web and SSH access are controlled by the NSG.
step "Security list (no open ports; access is controlled by the NSG)"
SL_EGRESS='[{"destination":"0.0.0.0/0","destinationType":"CIDR_BLOCK","protocol":"all","isStateless":false,"description":"All outbound"}]'
SL_INGRESS="[{\"source\":\"0.0.0.0/0\",\"sourceType\":\"CIDR_BLOCK\",\"protocol\":\"1\",\"isStateless\":false,\"icmpOptions\":{\"type\":3,\"code\":4},\"description\":\"Path MTU discovery\"},
             {\"source\":\"$VCN_CIDR\",\"sourceType\":\"CIDR_BLOCK\",\"protocol\":\"1\",\"isStateless\":false,\"icmpOptions\":{\"type\":3},\"description\":\"ICMP unreachable inside the VCN\"}]"
SL_ID="$(ocic network security-list list --compartment-id "$C" --vcn-id "$VCN_ID" --all | first_id "$NAME_SL")"
if [[ -z "$SL_ID" ]]; then
  SL_ID="$(ocic network security-list create --compartment-id "$C" --vcn-id "$VCN_ID" --display-name "$NAME_SL" \
    --egress-security-rules "$SL_EGRESS" --ingress-security-rules "$SL_INGRESS" --wait-for-state AVAILABLE | jq -r '.data.id')"
  ok "Created $NAME_SL"
else
  ocic network security-list update --security-list-id "$SL_ID" --egress-security-rules "$SL_EGRESS" \
    --ingress-security-rules "$SL_INGRESS" --force --wait-for-state AVAILABLE >/dev/null
  ok "$NAME_SL exists (rules re-applied)"
fi
state_set SL_ID "$SL_ID"

# ------------------------------------------------- 6. network security group --
step "Network security group (HTTP/HTTPS${ADMIN_CIDR:+, SSH from $ADMIN_CIDR})"
NSG_ID="$(ocic network nsg list --compartment-id "$C" --vcn-id "$VCN_ID" --all | first_id "$NAME_NSG")"
if [[ -z "$NSG_ID" ]]; then
  NSG_ID="$(ocic network nsg create --compartment-id "$C" --vcn-id "$VCN_ID" --display-name "$NAME_NSG" \
    --wait-for-state AVAILABLE | jq -r '.data.id')"
  ok "Created $NAME_NSG"
fi
state_set NSG_ID "$NSG_ID"

if [[ "${CLOUDFLARE_ONLY:-false}" == "true" ]]; then
  WEB_SOURCES="$(curl -fsSL https://www.cloudflare.com/ips-v4)" || die "Could not download Cloudflare's IP ranges."
  info "Web traffic limited to $(wc -l <<<"$WEB_SOURCES" | tr -d ' ') Cloudflare ranges"
else
  WEB_SOURCES="0.0.0.0/0"
fi
RULES='[]'
add_rule() { # add_rule <protocol 6|17> <source cidr> <port> <description>
  RULES="$(jq -c --arg p "$1" --arg s "$2" --argjson port "$3" --arg d "$4" '
    . + [ {direction:"INGRESS", protocol:$p, source:$s, sourceType:"CIDR_BLOCK", isStateless:false, description:$d}
          + (if $p == "6" then {tcpOptions:{destinationPortRange:{min:$port,max:$port}}}
             else {udpOptions:{destinationPortRange:{min:$port,max:$port}}} end) ]' <<<"$RULES")"
}
while read -r src; do
  [[ -z "$src" ]] && continue
  add_rule 6 "$src" 443 "HTTPS"
  add_rule 17 "$src" 443 "HTTP/3"
  add_rule 6 "$src" 80 "HTTP (redirect + Let's Encrypt)"
done <<<"$WEB_SOURCES"
[[ -n "${ADMIN_CIDR:-}" ]] && add_rule 6 "$ADMIN_CIDR" 22 "SSH from admin"
[[ "${CREATE_BASTION:-false}" == "true" ]] && add_rule 6 "$SUBNET_CIDR" 22 "SSH from OCI Bastion"
RULES="$(jq -c '. + [{direction:"EGRESS", protocol:"all", destination:"0.0.0.0/0", destinationType:"CIDR_BLOCK", isStateless:false, description:"All outbound"}]' <<<"$RULES")"

OLD_RULE_IDS="$(ocic network nsg rules list --nsg-id "$NSG_ID" --all | jq -c '[(.data // [])[].id]')"
if [[ "$OLD_RULE_IDS" != "[]" && -n "$OLD_RULE_IDS" ]]; then
  ocic network nsg rules remove --nsg-id "$NSG_ID" --security-rule-ids "$OLD_RULE_IDS" >/dev/null
fi
# The API accepts at most 25 rules per call.
for ((i = 0; i < $(jq length <<<"$RULES"); i += 25)); do
  ocic network nsg rules add --nsg-id "$NSG_ID" --security-rules "$(jq -c ".[$i:$((i + 25))]" <<<"$RULES")" >/dev/null
done
ok "$(jq length <<<"$RULES") NSG rules applied"

# --------------------------------------------------------------- 7. subnet ---
step "Public subnet ($SUBNET_CIDR)"
SUBNET_ID="$(ocic network subnet list --compartment-id "$C" --vcn-id "$VCN_ID" --all | first_id "$NAME_SUBNET")"
if [[ -z "$SUBNET_ID" ]]; then
  SUBNET_ID="$(ocic network subnet create --compartment-id "$C" --vcn-id "$VCN_ID" --display-name "$NAME_SUBNET" \
    --cidr-block "$SUBNET_CIDR" --dns-label web --route-table-id "$RT_ID" --security-list-ids "[\"$SL_ID\"]" \
    --prohibit-public-ip-on-vnic false --wait-for-state AVAILABLE | jq -r '.data.id')"
  ok "Created $NAME_SUBNET"
else
  ok "$NAME_SUBNET exists"
fi
state_set SUBNET_ID "$SUBNET_ID"

# ------------------------------------------------------ 8. object storage ---
step "Object Storage"
OS_NAMESPACE="$(ocic os ns get | jq -r '.data')"
state_set OS_NAMESPACE "$OS_NAMESPACE"
if [[ "${CREATE_BUCKETS:-true}" == "true" ]]; then
  ensure_bucket() { # ensure_bucket <name> <public-access-type> <versioning>
    if ocic os bucket get --namespace "$OS_NAMESPACE" --bucket-name "$1" >/dev/null 2>&1; then
      ok "Bucket $1 exists"
    else
      ocic os bucket create --namespace "$OS_NAMESPACE" --compartment-id "$C" --name "$1" \
        --public-access-type "$2" --storage-tier Standard --versioning "$3" >/dev/null
      ok "Created bucket $1 ($2)"
    fi
  }
  # Images are public (read by object name, no listing) and served through the CDN.
  ensure_bucket "$MEDIA_BUCKET" ObjectReadWithoutList Enabled
  ensure_bucket "$BACKUP_BUCKET" NoPublicAccess Disabled
  state_set MEDIA_BUCKET "$MEDIA_BUCKET"; state_set BACKUP_BUCKET "$BACKUP_BUCKET"
else
  info "Skipped (CREATE_BUCKETS=false)"
fi

OCIR_HOST="$(ocir_host)"
REGISTRY="$OCIR_HOST/$OS_NAMESPACE/$PREFIX"
state_set REGISTRY "$REGISTRY"

# ------------------------------------------------- 9. cloud-init user data ---
step "Preparing the VM's first-boot configuration (cloud-init)"
USER_DATA="$(mktemp)"; INFRA_ENV="$(mktemp)"
trap 'rm -f "$USER_DATA" "$INFRA_ENV"' EXIT
cat >"$INFRA_ENV" <<EOF
# Written by infra/oci/setup.sh. Read by bootstrap.sh, backup.sh and deploy.sh.
PREFIX=$PREFIX
REGION=$REGION
DOMAIN=$DOMAIN
REDIRECT_DOMAIN=${REDIRECT_DOMAIN:-}
ACME_EMAIL=$ACME_EMAIL
REGISTRY=$REGISTRY
OS_NAMESPACE=$OS_NAMESPACE
MEDIA_BUCKET=$MEDIA_BUCKET
BACKUP_BUCKET=$BACKUP_BUCKET
DATA_VOLUME_GB=$DATA_VOLUME_GB
EOF
render_user_data() {
  local files=(
    "$INFRA_ENV|/opt/prohospital/infra.env|0644"
    "$SCRIPT_DIR/cloud-init/bootstrap.sh|/opt/prohospital/bootstrap.sh|0755"
    "$SCRIPT_DIR/server/docker-compose.prod.yml|/opt/prohospital/docker-compose.prod.yml|0644"
    "$SCRIPT_DIR/server/Caddyfile|/opt/prohospital/Caddyfile|0644"
    "$SCRIPT_DIR/server/env.template|/opt/prohospital/env.template|0600"
    "$SCRIPT_DIR/server/maintenance/index.html|/opt/prohospital/maintenance/index.html|0644"
    "$SCRIPT_DIR/server/backup.sh|/opt/prohospital/bin/backup.sh|0755"
    "$SCRIPT_DIR/server/deploy.sh|/opt/prohospital/bin/deploy.sh|0755"
    "$SCRIPT_DIR/server/prohospital-backup.service|/etc/systemd/system/prohospital-backup.service|0644"
    "$SCRIPT_DIR/server/prohospital-backup.timer|/etc/systemd/system/prohospital-backup.timer|0644"
  )
  {
    echo "#cloud-config"
    echo "write_files:"
    local f src dest perm
    for f in "${files[@]}"; do
      IFS='|' read -r src dest perm <<<"$f"
      [[ -f "$src" ]] || die "Missing file: $src"
      echo "  - path: $dest"
      echo "    permissions: '$perm'"
      echo "    encoding: gz+b64"
      echo "    content: $(gzip -9c "$src" | base64 | tr -d '\n')"
    done
    echo "runcmd:"
    echo "  - [bash, /opt/prohospital/bootstrap.sh]"
  } >"$USER_DATA"
}
render_user_data
UD_SIZE="$(wc -c <"$USER_DATA" | tr -d ' ')"
((UD_SIZE < 30000)) || die "cloud-init user data is $UD_SIZE bytes; OCI allows about 32 KB."
ok "User data ready ($UD_SIZE bytes)"

# ------------------------------------------------------------ 10. instance ---
step "Compute instance ($SHAPE, $OCPUS OCPU, $MEMORY_GB GB)"
INSTANCE_ID="$(ocic compute instance list --compartment-id "$C" --all | first_id "$NAME_VM")"
if [[ -n "$INSTANCE_ID" ]]; then
  ok "$NAME_VM exists (cloud-init only runs on first boot; changes to server files need deploy.sh or a rebuild)"
else
  mapfile -t ADS < <(ocic iam availability-domain list --compartment-id "$TENANCY_OCID" | jq -r '.data[].name')
  ((${#ADS[@]} > 0)) || die "No availability domains found in $REGION."
  try_launch() { # try_launch <shape> <ocpus> <memory> → sets INSTANCE_ID on success
    local shape="$1" ocpus="$2" mem="$3" image ad out
    image="$(ocic compute image list --compartment-id "$C" --operating-system "Canonical Ubuntu" \
      --operating-system-version "24.04" --shape "$shape" --sort-by TIMECREATED --sort-order DESC --all \
      | jq -r '[.data[] | select(."display-name" | test("Minimal") | not)][0].id // empty')"
    [[ -n "$image" ]] || { warn "No Ubuntu 24.04 image for $shape"; return 1; }
    for ad in "${ADS[@]}"; do
      info "Launching $shape in $ad..."
      if out="$(ocic compute instance launch --compartment-id "$C" --availability-domain "$ad" \
          --display-name "$NAME_VM" --hostname-label "$(dns_label "${PREFIX}vm")" \
          --shape "$shape" --shape-config "{\"ocpus\":$ocpus,\"memoryInGBs\":$mem}" \
          --image-id "$image" --boot-volume-size-in-gbs "$BOOT_VOLUME_GB" \
          --subnet-id "$SUBNET_ID" --assign-public-ip false --nsg-ids "[\"$NSG_ID\"]" \
          --ssh-authorized-keys-file "$SSH_PUBLIC_KEY_FILE" --user-data-file "$USER_DATA" \
          --wait-for-state RUNNING --max-wait-seconds 900 2>&1)"; then
        INSTANCE_ID="$(sed -n '/^{/,$p' <<<"$out" | jq -r '.data.id')"
        state_set SHAPE_USED "$shape"
        return 0
      fi
      if grep -qiE "out of (host )?capacity|OutOfCapacity" <<<"$out"; then
        warn "$shape is out of capacity in $ad"
      else
        printf '%s\n' "$out" >&2
        die "Instance launch failed (see the error above)."
      fi
    done
    return 1
  }
  if ! try_launch "$SHAPE" "$OCPUS" "$MEMORY_GB"; then
    [[ -n "${FALLBACK_SHAPE:-}" ]] || die "No capacity for $SHAPE and no FALLBACK_SHAPE set. Try again later."
    warn "Falling back to $FALLBACK_SHAPE ($FALLBACK_OCPUS OCPU, $FALLBACK_MEMORY_GB GB). This shape is billed."
    try_launch "$FALLBACK_SHAPE" "$FALLBACK_OCPUS" "$FALLBACK_MEMORY_GB" || die "No capacity for $FALLBACK_SHAPE either. Try again later."
  fi
  ok "Launched $NAME_VM ($(state_get SHAPE_USED))"
fi
state_set INSTANCE_ID "$INSTANCE_ID"
INSTANCE_AD="$(ocic compute instance get --instance-id "$INSTANCE_ID" | jq -r '.data."availability-domain"')"

# --------------------------------------------------------- 11. data volume ---
step "Data volume ($DATA_VOLUME_GB GB, $DATA_VOLUME_VPUS_PER_GB VPUs/GB)"
VOL_ID="$(ocic bv volume list --compartment-id "$C" --availability-domain "$INSTANCE_AD" --all | first_id "$NAME_VOL")"
if [[ -z "$VOL_ID" ]]; then
  VOL_ID="$(ocic bv volume create --compartment-id "$C" --availability-domain "$INSTANCE_AD" --display-name "$NAME_VOL" \
    --size-in-gbs "$DATA_VOLUME_GB" --vpus-per-gb "$DATA_VOLUME_VPUS_PER_GB" --wait-for-state AVAILABLE | jq -r '.data.id')"
  ok "Created $NAME_VOL"
else
  ok "$NAME_VOL exists"
fi
state_set VOL_ID "$VOL_ID"
ATTACHED="$(ocic compute volume-attachment list --compartment-id "$C" --instance-id "$INSTANCE_ID" --volume-id "$VOL_ID" --all \
  | jq -r '[(.data // [])[] | select(."lifecycle-state" == "ATTACHED" or ."lifecycle-state" == "ATTACHING")] | length')"
if [[ "$ATTACHED" == "0" ]]; then
  ocic compute volume-attachment attach-paravirtualized-volume --instance-id "$INSTANCE_ID" --volume-id "$VOL_ID" \
    --display-name "${NAME_VOL}-attachment" --wait-for-state ATTACHED >/dev/null
  ok "Attached to $NAME_VM (bootstrap formats it on first use and mounts it at /srv/data)"
else
  ok "Already attached"
fi
if ! ocic bv volume-backup-policy-assignment get-volume-backup-policy-asset-assignment --asset-id "$VOL_ID" \
    | jq -e '(.data // []) | length > 0' >/dev/null; then
  POLICY_ID="$(ocic bv volume-backup-policy list --all | jq -r '.data[] | select(."display-name" == "silver") | .id' | head -n1)"
  if [[ -n "$POLICY_ID" ]]; then
    ocic bv volume-backup-policy-assignment create --asset-id "$VOL_ID" --policy-id "$POLICY_ID" >/dev/null
    ok "Oracle 'silver' backup policy assigned (weekly incremental backups)"
  else
    warn "Oracle 'silver' backup policy not found; assign a backup policy in the console."
  fi
else
  ok "Backup policy already assigned"
fi

# ---------------------------------------------------- 12. reserved public IP ---
step "Reserved public IP"
VNIC_ID="$(ocic compute instance list-vnics --compartment-id "$C" --instance-id "$INSTANCE_ID" | jq -r '.data[0].id')"
PRIVATE_IP_JSON="$(ocic network private-ip list --vnic-id "$VNIC_ID" | jq -c '[.data[] | select(."is-primary")][0]')"
PRIVATE_IP_ID="$(jq -r '.id' <<<"$PRIVATE_IP_JSON")"
state_set PRIVATE_IP "$(jq -r '."ip-address" // empty' <<<"$PRIVATE_IP_JSON")"
PUBLIC_IP_JSON="$(ocic network public-ip list --compartment-id "$C" --scope REGION --lifetime RESERVED --all \
  | jq -c --arg n "$NAME_IP" '[(.data // [])[] | select(."display-name" == $n and ."lifecycle-state" != "TERMINATED")][0] // empty')"
if [[ -z "$PUBLIC_IP_JSON" ]]; then
  PUBLIC_IP_JSON="$(ocic network public-ip create --compartment-id "$C" --lifetime RESERVED --display-name "$NAME_IP" \
    --private-ip-id "$PRIVATE_IP_ID" --wait-for-state ASSIGNED | jq -c '.data')"
  ok "Created and assigned $NAME_IP"
elif [[ "$(jq -r '."private-ip-id" // empty' <<<"$PUBLIC_IP_JSON")" != "$PRIVATE_IP_ID" ]]; then
  PUBLIC_IP_JSON="$(ocic network public-ip update --public-ip-id "$(jq -r '.id' <<<"$PUBLIC_IP_JSON")" \
    --private-ip-id "$PRIVATE_IP_ID" --wait-for-state ASSIGNED | jq -c '.data')"
  ok "Assigned existing $NAME_IP to $NAME_VM"
else
  ok "$NAME_IP already assigned"
fi
PUBLIC_IP="$(jq -r '."ip-address"' <<<"$PUBLIC_IP_JSON")"
state_set PUBLIC_IP_ID "$(jq -r '.id' <<<"$PUBLIC_IP_JSON")"
state_set PUBLIC_IP "$PUBLIC_IP"

# ----------------------------------------------------------------- 13. IAM ---
step "IAM: let the VM write backups and images without keys (instance principal)"
if [[ "${CREATE_IAM:-true}" == "true" ]]; then
  RULE="ALL {instance.id = '$INSTANCE_ID'}"
  DG_ID="$(ocic iam dynamic-group list --compartment-id "$TENANCY_OCID" --all | first_id "$NAME_DG" name)"
  if [[ -z "$DG_ID" ]]; then
    if DG_ID="$(ocic iam dynamic-group create --compartment-id "$TENANCY_OCID" --name "$NAME_DG" \
        --description "Prohospital VM ($PREFIX)" --matching-rule "$RULE" 2>/dev/null | jq -r '.data.id')"; then
      ok "Created dynamic group $NAME_DG"
    else
      DG_ID=""
      warn "Could not create the dynamic group (needs tenancy admin rights, or your tenancy uses a non-default identity domain)."
      warn "Create it in the console: Identity → Domains → Default → Dynamic groups, rule: $RULE"
    fi
  else
    ocic iam dynamic-group update --dynamic-group-id "$DG_ID" --matching-rule "$RULE" --force >/dev/null
    ok "Dynamic group $NAME_DG exists (rule updated to this instance)"
  fi
  [[ -n "$DG_ID" ]] && state_set DG_ID "$DG_ID"
  STATEMENTS="$(jq -nc --arg dg "$NAME_DG" --arg c "$C" --arg r "$REGION" --arg mb "$MEDIA_BUCKET" --arg bb "$BACKUP_BUCKET" '[
    "Allow dynamic-group \($dg) to read buckets in compartment id \($c)",
    "Allow dynamic-group \($dg) to manage objects in compartment id \($c) where any {target.bucket.name = \u0027\($mb)\u0027, target.bucket.name = \u0027\($bb)\u0027}",
    "Allow dynamic-group \($dg) to read repos in compartment id \($c)",
    "Allow service objectstorage-\($r) to manage object-family in compartment id \($c)"
  ]')"
  POL_ID="$(ocic iam policy list --compartment-id "$TENANCY_OCID" --all | first_id "$NAME_POLICY" name)"
  if [[ -z "$POL_ID" ]]; then
    if POL_ID="$(ocic iam policy create --compartment-id "$TENANCY_OCID" --name "$NAME_POLICY" \
        --description "Prohospital VM access to Object Storage and OCIR" --statements "$STATEMENTS" 2>/dev/null | jq -r '.data.id')"; then
      ok "Created policy $NAME_POLICY"
    else
      POL_ID=""
      warn "Could not create policy $NAME_POLICY. Statements to add manually:"
      jq -r '.[]' <<<"$STATEMENTS" | sed 's/^/      /' >&2
    fi
  else
    ocic iam policy update --policy-id "$POL_ID" --statements "$STATEMENTS" --force >/dev/null
    ok "Policy $NAME_POLICY exists (statements re-applied)"
  fi
  [[ -n "$POL_ID" ]] && state_set POLICY_ID "$POL_ID"

  if [[ "${CREATE_BUCKETS:-true}" == "true" ]]; then
    LIFECYCLE='[{"name":"expire-daily-backups","action":"DELETE","timeAmount":35,"timeUnit":"DAYS","isEnabled":true,"objectNameFilter":{"inclusionPrefixes":["daily/"]}},
                {"name":"expire-weekly-backups","action":"DELETE","timeAmount":120,"timeUnit":"DAYS","isEnabled":true,"objectNameFilter":{"inclusionPrefixes":["weekly/"]}}]'
    info "Applying backup retention (daily 35 days, weekly 120 days); IAM changes can take a minute to apply..."
    if retry 6 20 ocic os object-lifecycle-policy put --namespace "$OS_NAMESPACE" --bucket-name "$BACKUP_BUCKET" \
        --items "$LIFECYCLE" --force >/dev/null 2>&1; then
      ok "Backup retention rules set on $BACKUP_BUCKET"
    else
      warn "Could not set lifecycle rules on $BACKUP_BUCKET (the service policy may not be active yet). Run ./setup.sh again later."
    fi
  fi
else
  info "Skipped (CREATE_IAM=false). Backups will stay on the VM until you configure upload credentials."
fi

# ------------------------------------------------------------- 14. bastion ---
step "OCI Bastion"
if [[ "${CREATE_BASTION:-false}" == "true" ]]; then
  BASTION_ID="$(ocic bastion bastion list --compartment-id "$C" --all | jq -r --arg n "$NAME_BASTION" \
    '[(.data // [])[] | select(.name == $n and ."lifecycle-state" != "DELETED" and ."lifecycle-state" != "DELETING")][0].id // empty')"
  if [[ -z "$BASTION_ID" ]]; then
    MY_IP="${ADMIN_CIDR:-0.0.0.0/0}"
    [[ -z "${ADMIN_CIDR:-}" ]] && warn "ADMIN_CIDR is empty: the bastion accepts session requests from any IP (sessions still need OCI login and your SSH key)."
    BASTION_ID="$(ocic bastion bastion create --compartment-id "$C" --bastion-type STANDARD --name "$NAME_BASTION" \
      --target-subnet-id "$SUBNET_ID" --client-cidr-list "[\"$MY_IP\"]" --wait-for-state SUCCEEDED \
      | jq -r '.data.resources[0].identifier // .data.id // empty')"
    [[ -n "$BASTION_ID" ]] || BASTION_ID="$(ocic bastion bastion list --compartment-id "$C" --all | jq -r --arg n "$NAME_BASTION" '[(.data // [])[] | select(.name == $n)][0].id // empty')"
    ok "Created bastion $NAME_BASTION (clients allowed from $MY_IP)"
  else
    ok "Bastion $NAME_BASTION exists"
  fi
  state_set BASTION_ID "$BASTION_ID"
else
  info "Skipped (CREATE_BASTION=false)"
fi

# ------------------------------------------------- 15. container registry ---
step "Container Registry ($REGISTRY)"
if [[ "${CREATE_REGISTRY:-true}" == "true" ]]; then
  for repo in web api; do
    name="$PREFIX/$repo"
    # This list returns {"data": {"items": [...]}} instead of {"data": [...]}.
    if [[ -z "$(ocic artifacts container repository list --compartment-id "$C" --display-name "$name" --all \
        | jq -c '{data: (.data.items // [])}' | first_id "$name")" ]]; then
      ocic artifacts container repository create --compartment-id "$C" --display-name "$name" --is-public false >/dev/null
      ok "Created private repository $name"
    else
      ok "Repository $name exists"
    fi
  done
else
  info "Skipped (CREATE_REGISTRY=false)"
fi

# -------------------------------------------------------------- 16. alarms ---
step "Alarms"
if [[ -n "${ALERT_EMAIL:-}" ]]; then
  TOPIC_ID="$(ocic ons topic list --compartment-id "$C" --name "$NAME_TOPIC" --all | jq -r '[(.data // [])[] | select(.name == "'"$NAME_TOPIC"'")][0]."topic-id" // empty')"
  if [[ -z "$TOPIC_ID" ]]; then
    TOPIC_ID="$(ocic ons topic create --compartment-id "$C" --name "$NAME_TOPIC" --description "Prohospital alerts" | jq -r '.data."topic-id"')"
    ocic ons subscription create --compartment-id "$C" --topic-id "$TOPIC_ID" --protocol EMAIL --subscription-endpoint "$ALERT_EMAIL" >/dev/null
    ok "Created topic $NAME_TOPIC; confirm the subscription e-mail sent to $ALERT_EMAIL"
  else
    ok "Topic $NAME_TOPIC exists"
  fi
  state_set TOPIC_ID "$TOPIC_ID"
  ensure_alarm() { # ensure_alarm <name> <query> <body>
    if [[ -z "$(ocic monitoring alarm list --compartment-id "$C" --display-name "$1" --all | first_id "$1")" ]]; then
      ocic monitoring alarm create --compartment-id "$C" --metric-compartment-id "$C" --display-name "$1" \
        --namespace oci_computeagent --query-text "$2" --severity WARNING --destinations "[\"$TOPIC_ID\"]" \
        --is-enabled true --pending-duration PT10M --body "$3" >/dev/null
      ok "Created alarm $1"
    else
      ok "Alarm $1 exists"
    fi
  }
  ensure_alarm "${PREFIX}-cpu-high" "CpuUtilization[5m]{resourceId = \"$INSTANCE_ID\"}.mean() > 80" \
    "CPU above 80% for 10 minutes on $NAME_VM."
  ensure_alarm "${PREFIX}-memory-high" "MemoryUtilization[5m]{resourceId = \"$INSTANCE_ID\"}.mean() > 85" \
    "Memory above 85% for 10 minutes on $NAME_VM."
else
  info "Skipped (ALERT_EMAIL empty)"
fi

# -------------------------------------------------------------- 17. budget ---
step "Budget"
if [[ -n "${BUDGET_AMOUNT:-}" && -n "${ALERT_EMAIL:-}" ]]; then
  BUDGET_ID="$(ocic budgets budget budget list --compartment-id "$TENANCY_OCID" --target-type COMPARTMENT --all 2>/dev/null | first_id "$NAME_BUDGET")"
  if [[ -z "$BUDGET_ID" ]]; then
    if BUDGET_ID="$(ocic budgets budget budget create --compartment-id "$TENANCY_OCID" --display-name "$NAME_BUDGET" \
        --amount "$BUDGET_AMOUNT" --reset-period MONTHLY --target-type COMPARTMENT --targets "[\"$C\"]" 2>/dev/null | jq -r '.data.id')"; then
      ocic budgets budget alert-rule create --budget-id "$BUDGET_ID" --type ACTUAL --threshold 80 --threshold-type PERCENTAGE \
        --recipients "$ALERT_EMAIL" --display-name "${PREFIX}-80pct" --message "Prohospital: 80% of the monthly OCI budget used." >/dev/null
      ok "Created budget of $BUDGET_AMOUNT/month with an 80% alert to $ALERT_EMAIL"
    else
      BUDGET_ID=""
      warn "Could not create the budget (needs rights on the tenancy root). Create it in Billing → Budgets."
    fi
  else
    ok "Budget $NAME_BUDGET exists"
  fi
  [[ -n "$BUDGET_ID" ]] && state_set BUDGET_ID "$BUDGET_ID"
else
  info "Skipped (needs BUDGET_AMOUNT and ALERT_EMAIL)"
fi

# ------------------------------------------------------------- summary ---
step "Done"
cat <<EOF

  Public IP ........ $PUBLIC_IP
  Instance ......... $NAME_VM ($(state_get SHAPE_USED || true)) in $INSTANCE_AD
  Registry ......... $REGISTRY/{web,api}
  Buckets .......... $MEDIA_BUCKET (public read), $BACKUP_BUCKET (private)
  State file ....... $STATE_FILE

  Next steps
  1. DNS: create an A record  $DOMAIN → $PUBLIC_IP${REDIRECT_DOMAIN:+  (and $REDIRECT_DOMAIN → $PUBLIC_IP)}
     (Cloudflare: start with "DNS only"; switch to "Proxied" + SSL "Full (strict)" after the certificate is issued.)
  2. Wait ~5 minutes for the first boot, then open https://$DOMAIN : you should see the maintenance page.
     Boot log:  ssh ubuntu@$PUBLIC_IP 'sudo tail -n 50 /var/log/prohospital-bootstrap.log'
EOF
if [[ -z "${ADMIN_CIDR:-}" && "${CREATE_BASTION:-false}" == "true" ]]; then
  cat <<EOF
     (SSH is closed to the internet. Open a tunnel through the Bastion first, see README "SSH access".)
EOF
fi
cat <<EOF
  3. Log the VM in to the registry once (auth token from your OCI user → Auth tokens):
     ssh deploy@$PUBLIC_IP 'docker login $OCIR_HOST -u "$OS_NAMESPACE/<your-oci-username>"'
  4. Push the app images and deploy:  ssh deploy@$PUBLIC_IP /opt/prohospital/bin/deploy.sh <tag>

EOF
