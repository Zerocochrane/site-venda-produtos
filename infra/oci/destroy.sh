#!/usr/bin/env bash
# =============================================================================
# Prohospital: remove the OCI environment created by setup.sh.
#
# By default KEEPS the data that can't be recreated:
#   - the data block volume (database)      → remove with --delete-data
#   - the Object Storage buckets            → remove with --delete-buckets
#   - the Container Registry repositories   → remove with --delete-registry
# The compartment itself is never deleted (do it in the console if wanted).
#
# Usage: ./destroy.sh [--delete-data] [--delete-buckets] [--delete-registry] [--yes]
# =============================================================================
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

DELETE_DATA=false; DELETE_BUCKETS=false; DELETE_REGISTRY=false; ASSUME_YES=false
for arg in "$@"; do
  case "$arg" in
    --delete-data) DELETE_DATA=true ;;
    --delete-buckets) DELETE_BUCKETS=true ;;
    --delete-registry) DELETE_REGISTRY=true ;;
    --yes) ASSUME_YES=true ;;
    -h|--help) sed -n '2,13p' "$0"; exit 0 ;;
    *) die "Unknown option: $arg" ;;
  esac
done

require_tools
load_config
[[ -f "$STATE_FILE" ]] || die "No state file ($STATE_FILE): nothing to destroy, or setup.sh was run elsewhere."
C="$(state_get COMPARTMENT_OCID)"

echo "This will DELETE the Prohospital OCI environment ($PREFIX in $REGION):"
echo "  instance, reserved IP, network, bastion, alarms, budget, IAM policy and dynamic group"
$DELETE_DATA && echo "  + the DATA VOLUME with the database (cannot be undone)"
$DELETE_BUCKETS && echo "  + the buckets $(state_get MEDIA_BUCKET) and $(state_get BACKUP_BUCKET) and ALL their objects"
$DELETE_REGISTRY && echo "  + the container image repositories"
if ! $ASSUME_YES; then
  read -r -p "Type the prefix ($PREFIX) to confirm: " answer
  [[ "$answer" == "$PREFIX" ]] || die "Cancelled."
fi

try() { "$@" >/dev/null 2>&1 && return 0; warn "Failed (continuing): ${*:2:3}"; return 0; }
del() { # del <state key> <label> <command...>  (the id is appended)
  local key="$1" label="$2"; shift 2
  local id; id="$(state_get "$key")"
  [[ -n "$id" ]] || return 0
  if "$@" "$id" --force >/dev/null 2>&1; then ok "Deleted $label"; else warn "Could not delete $label ($id)"; fi
  state_del "$key"
}

step "Monitoring, budget, IAM"
for alarm in "${PREFIX}-cpu-high" "${PREFIX}-memory-high"; do
  id="$(ocic monitoring alarm list --compartment-id "$C" --display-name "$alarm" --all 2>/dev/null | first_id "$alarm")"
  [[ -n "$id" ]] && try ocic monitoring alarm delete --alarm-id "$id" --force && ok "Deleted alarm $alarm"
done
del TOPIC_ID "notification topic" ocic ons topic delete --topic-id
del BUDGET_ID "budget" ocic budgets budget budget delete --budget-id
del POLICY_ID "IAM policy" ocic iam policy delete --policy-id
del DG_ID "dynamic group" ocic iam dynamic-group delete --dynamic-group-id

step "Bastion"
BASTION_ID="$(state_get BASTION_ID)"
if [[ -n "$BASTION_ID" ]]; then
  try ocic bastion bastion delete --bastion-id "$BASTION_ID" --force --wait-for-state SUCCEEDED && ok "Deleted bastion"
  state_del BASTION_ID
fi

step "Instance and storage"
INSTANCE_ID="$(state_get INSTANCE_ID)"; VOL_ID="$(state_get VOL_ID)"
if [[ -n "$INSTANCE_ID" && -n "$VOL_ID" ]]; then
  ATT_ID="$(ocic compute volume-attachment list --compartment-id "$C" --instance-id "$INSTANCE_ID" --volume-id "$VOL_ID" --all 2>/dev/null \
    | jq -r '[(.data // [])[] | select(."lifecycle-state" == "ATTACHED")][0].id // empty')"
  [[ -n "$ATT_ID" ]] && try ocic compute volume-attachment detach --volume-attachment-id "$ATT_ID" --force --wait-for-state DETACHED && ok "Detached data volume"
fi
if [[ -n "$INSTANCE_ID" ]]; then
  info "Terminating the instance (can take a few minutes)..."
  try ocic compute instance terminate --instance-id "$INSTANCE_ID" --preserve-boot-volume false --force --wait-for-state TERMINATED \
    && ok "Terminated instance and its boot volume"
  state_del INSTANCE_ID
fi
del PUBLIC_IP_ID "reserved public IP" ocic network public-ip delete --public-ip-id
if $DELETE_DATA; then
  del VOL_ID "data volume" ocic bv volume delete --volume-id
else
  [[ -n "$VOL_ID" ]] && info "Kept data volume $VOL_ID (use --delete-data to remove it)"
fi

step "Network"
del SUBNET_ID "subnet" ocic network subnet delete --wait-for-state TERMINATED --subnet-id
del NSG_ID "network security group" ocic network nsg delete --wait-for-state TERMINATED --nsg-id
del RT_ID "route table" ocic network route-table delete --wait-for-state TERMINATED --rt-id
del SL_ID "security list" ocic network security-list delete --wait-for-state TERMINATED --security-list-id
del IGW_ID "internet gateway" ocic network internet-gateway delete --wait-for-state TERMINATED --ig-id
del VCN_ID "VCN" ocic network vcn delete --wait-for-state TERMINATED --vcn-id

if $DELETE_BUCKETS; then
  step "Object Storage"
  NS="$(state_get OS_NAMESPACE)"
  for b in "$(state_get MEDIA_BUCKET)" "$(state_get BACKUP_BUCKET)"; do
    [[ -n "$b" ]] || continue
    try ocic os bucket update --namespace "$NS" --bucket-name "$b" --versioning Suspended
    try ocic os object bulk-delete-versions --namespace "$NS" --bucket-name "$b" --force
    try ocic os object bulk-delete --namespace "$NS" --bucket-name "$b" --force
    if ocic os bucket delete --namespace "$NS" --bucket-name "$b" --force >/dev/null 2>&1; then ok "Deleted bucket $b"; else warn "Could not delete bucket $b"; fi
  done
  state_del MEDIA_BUCKET; state_del BACKUP_BUCKET
fi

if $DELETE_REGISTRY; then
  step "Container Registry"
  for repo in web api; do
    id="$(ocic artifacts container repository list --compartment-id "$C" --display-name "$PREFIX/$repo" --all 2>/dev/null \
      | jq -c '{data: (.data.items // [])}' | first_id "$PREFIX/$repo")"
    [[ -n "$id" ]] && try ocic artifacts container repository delete --repository-id "$id" --force && ok "Deleted repository $PREFIX/$repo"
  done
fi

step "Done"
info "Remaining state (kept resources) in $STATE_FILE:"
sed 's/^/      /' "$STATE_FILE"
