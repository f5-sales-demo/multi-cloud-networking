#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT=$(cd "$(dirname "$0")/.." && pwd)
SCRIPT="${REPO_ROOT}/scripts/aws-smsv2-uat-preflight.sh"
TMP_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/mcn-preflight-test.XXXXXX")
INSIDE_EVIDENCE="${REPO_ROOT}/.preflight-evidence-test-$$"
trap 'rm -rf "$TMP_ROOT" "$INSIDE_EVIDENCE"' EXIT

BIN="${TMP_ROOT}/bin"
TF_DIR="${TMP_ROOT}/terraform"
PLAN_FILE="${TMP_ROOT}/deployment.tfplan"
TF_CALLS="${TMP_ROOT}/terraform-calls.log"
CANDIDATE_DIR="${TMP_ROOT}/candidate-provider"
CANDIDATE_BINARY="${CANDIDATE_DIR}/terraform-provider-xcsh"
mkdir -p "$BIN" "$TF_DIR" "$CANDIDATE_DIR"
: >"$PLAN_FILE"

cat >"$CANDIDATE_BINARY" <<'SH'
#!/usr/bin/env bash
exit 0
SH
chmod 755 "$CANDIDATE_BINARY"
CANDIDATE_SHA256="sha256:$(sha256sum "$CANDIDATE_BINARY" | awk '{print $1}')"

cat >"${BIN}/aws" <<'SH'
#!/usr/bin/env bash
case "$*" in
*"describe-vpcs"*) printf '{"Vpcs":[]}\n' ;;
*"describe-instances"*) printf '{"Reservations":[]}\n' ;;
*) printf '{"%s":"%s"}\n' 'Acc''ount' "${FAKE_AWS_ACCOUNT:-111122223333}" ;;
esac
SH

cat >"${BIN}/curl" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
output=""
url=""
while (($#)); do
  case "$1" in
  --output) output=$2; shift 2 ;;
  --write-out) shift 2 ;;
  -H | --header | --connect-timeout | --max-time | --config) shift 2 ;;
  --silent | --show-error | -fsS) shift ;;
  *) url=$1; shift ;;
  esac
done
if [ -n "$output" ]; then
  if [ "${FAKE_F5_COLLISION:-false}" = true ] && [[ $url == */securemesh_site_v2s/* ]]; then
    name=${url##*/}
    printf '{"metadata":{"name":"%s","namespace":"system","labels":{"mcn-deployment-generation":"gen-01"}},"system_metadata":{"creator_id":"tester@example.com","creation_timestamp":"2026-09-16T12:00:00Z","uid":"site-0123456789abcdef"}}\n' "$name" >"$output"
    printf 200
  else
    : >"$output"
    printf 404
  fi
  exit 0
fi
status=${FAKE_XC_PROTOCOL_STATUS:-Established}
printf '{"ver":{"peers":[{"protocol_status":"%s"},{"protocol_status":"%s"},{"protocol_status":"%s"},{"protocol_status":"%s"}]}}\n' \
  "$status" "$status" "$status" "$status"
SH

cat >"${BIN}/terraform" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
chdir=${1#-chdir=}
shift
token_state=unset
[ -n "${XCSH_API_TOKEN:-}" ] && token_state=present
api_url_state=unset
[ -n "${XCSH_API_URL:-}" ] && api_url_state=present
printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$1" "${TF_CLI_CONFIG_FILE:-unset}" "$token_state" "$api_url_state" "${TF_DATA_DIR:-unset}" "$chdir" >>"$FAKE_TF_CALLS"
case "$1" in
init)
  exit 0
  ;;
version)
  printf '{"provider_selections":{"registry.terraform.io/f5-sales-demo/xcsh":"15.0.3"}}\n'
  ;;
plan)
  : >"${chdir}/contract.tfplan"
  ;;
show)
  if [ "$chdir" != "$FAKE_TF_DIR" ] && [ "${FAKE_MUTATE_CANDIDATE_ON_SHOW:-false}" = true ]; then
    printf '# changed\n' >>"$FAKE_CANDIDATE_BINARY"
  fi
  if [ "$chdir" = "$FAKE_TF_DIR" ]; then
    printf() {
      command printf "$@" | jq --arg origin "${FAKE_PLAN_ORIGIN_DNS_NAME:-httpbin.org}" \
        --arg guard_environment "${FAKE_GUARD_ENVIRONMENT:-}" \
        '.variables.aws_origin_dns_name.value = $origin |
         .planned_values.outputs.aws_origin_dns_name.value = $origin |
         if $guard_environment == "" then . else
           .planned_values.outputs.deployment_provenance.value = {
             environment_key:$guard_environment,source_commit:"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
             owner_id:"showcase-team"
           } |
           .variables.source_commit_sha.value = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" |
           .variables.deployment_owner_id.value = "showcase-team"
         end'
    }
    plan_vip=${FAKE_PLAN_AWS_VIP_JSON:-'"10.151.1.10"'}
    plan_listeners=${FAKE_PLAN_SITE_LISTENERS_JSON:-'{"01":"10.150.11.10","02":"10.150.12.10","03":"10.150.13.10"}'}
    site_01_actions=${FAKE_SITE_01_ACTIONS:-${FAKE_SITE_ACTIONS:-'"create"'}}
    site_02_actions=${FAKE_SITE_02_ACTIONS:-${FAKE_SITE_ACTIONS:-'"create"'}}
    site_03_actions=${FAKE_SITE_03_ACTIONS:-${FAKE_SITE_ACTIONS:-'"create"'}}
    extra=${FAKE_EXTRA_CHANGE:-}
    if [ "${FAKE_BOOTSTRAP_CONTINUATION:-false}" = true ]; then
      printf '%s\n' '{"planned_values":{"outputs":{"aws_vip":{"value":"10.151.1.10"},"aws_smsv2_site_listener_ips":{"value":{"01":"10.150.11.10","02":"10.150.12.10","03":"10.150.13.10"}}}},"resource_changes":[{"address":"aws_instance.ce[0]","type":"aws_instance","name":"ce","index":0,"change":{"actions":["create"],"after":{"tags":{"ves-io-site-name":"mcn-ce-ha-aws-ap-northeast-1-01-bootstrap"}}}},{"address":"aws_instance.ce[1]","type":"aws_instance","name":"ce","index":1,"change":{"actions":["create"],"after":{"tags":{"ves-io-site-name":"mcn-ce-ha-aws-ap-northeast-1-02-bootstrap"}}}},{"address":"aws_instance.ce[2]","type":"aws_instance","name":"ce","index":2,"change":{"actions":["create"],"after":{"tags":{"ves-io-site-name":"mcn-ce-ha-aws-ap-northeast-1-03-bootstrap"}}}},{"address":"xcsh_securemesh_site_v2.aws[\"01\"]","type":"xcsh_securemesh_site_v2","name":"aws","index":"01","change":{"actions":["no-op"],"after":{"name":"mcn-ce-ha-aws-ap-northeast-1-01-bootstrap"}}},{"address":"xcsh_securemesh_site_v2.aws[\"02\"]","type":"xcsh_securemesh_site_v2","name":"aws","index":"02","change":{"actions":["no-op"],"after":{"name":"mcn-ce-ha-aws-ap-northeast-1-02-bootstrap"}}},{"address":"xcsh_securemesh_site_v2.aws[\"03\"]","type":"xcsh_securemesh_site_v2","name":"aws","index":"03","change":{"actions":["no-op"],"after":{"name":"mcn-ce-ha-aws-ap-northeast-1-03-bootstrap"}}},{"address":"xcsh_token.aws[\"01\"]","type":"xcsh_token","name":"aws","index":"01","change":{"actions":["create"],"after":{"name":"token-01","namespace":"system","site_name":"mcn-ce-ha-aws-ap-northeast-1-01-bootstrap","labels":{"mcn-deployment-generation":"gen-01"}}}},{"address":"xcsh_token.aws[\"02\"]","type":"xcsh_token","name":"aws","index":"02","change":{"actions":["create"],"after":{"name":"token-02","namespace":"system","site_name":"mcn-ce-ha-aws-ap-northeast-1-02-bootstrap","labels":{"mcn-deployment-generation":"gen-01"}}}},{"address":"xcsh_token.aws[\"03\"]","type":"xcsh_token","name":"aws","index":"03","change":{"actions":["create"],"after":{"name":"token-03","namespace":"system","site_name":"mcn-ce-ha-aws-ap-northeast-1-03-bootstrap","labels":{"mcn-deployment-generation":"gen-01"}}}}]}'
    elif [ "${FAKE_TARGETED_BOOTSTRAP:-false}" = true ]; then
      printf '{"complete":false,"planned_values":{"outputs":{}},"resource_changes":[{"address":"xcsh_securemesh_site_v2.aws_01","type":"xcsh_securemesh_site_v2","name":"aws","change":{"actions":["create"],"after":{"name":"mcn-ce-ha-aws-ap-northeast-1-01","namespace":"system","labels":{"mcn-deployment-generation":"gen-01"}}}},{"address":"xcsh_securemesh_site_v2.aws_02","type":"xcsh_securemesh_site_v2","name":"aws","change":{"actions":["create"],"after":{"name":"mcn-ce-ha-aws-ap-northeast-1-02","namespace":"system","labels":{"mcn-deployment-generation":"gen-01"}}}},{"address":"xcsh_securemesh_site_v2.aws_03","type":"xcsh_securemesh_site_v2","name":"aws","change":{"actions":["create"],"after":{"name":"mcn-ce-ha-aws-ap-northeast-1-03","namespace":"system","labels":{"mcn-deployment-generation":"gen-01"}}}}]}\n'
    elif [ "${FAKE_SHARED_TOPOLOGY_ONLY:-false}" = true ]; then
      printf '{"planned_values":{"outputs":{"aws_vip":{"value":%s},"aws_smsv2_site_listener_ips":{"value":%s},"aws_site_names":{"value":{"01":"mcn-ce-ha-aws-ap-northeast-1-01","02":"mcn-ce-ha-aws-ap-northeast-1-02","03":"mcn-ce-ha-aws-ap-northeast-1-03"}}}},"resource_changes":[{"address":"aws_vpc.workload[0]","type":"aws_vpc","name":"workload","index":0,"change":{"actions":["create"],"after":{"cidr_block":"10.151.0.0/16","tags":{"Name":"mcn-ce-ha-gen-01-workload","component":"mcn-ce-ha","deployment_generation":"gen-01","deployer":"tester","managed_by":"terraform"}}}}]}\n' "$plan_vip" "$plan_listeners"
    elif [ "${FAKE_TARGETED_APPROVAL_NO_OUTPUTS:-false}" = true ]; then
      printf '{"complete":false,"planned_values":{"outputs":{}},"prior_state":{"values":{"root_module":{"resources":[{"address":"xcsh_securemesh_site_v2.aws[\\"01\\"]","type":"xcsh_securemesh_site_v2","name":"aws","index":"01","values":{"name":"mcn-ce-ha-aws-ap-northeast-1-01","namespace":"system","labels":{"mcn-deployment-generation":"gen-01"}}}]}}},"resource_changes":[{"address":"xcsh_registration_approval.aws[\\"01\\"]","type":"xcsh_registration_approval","name":"aws","index":"01","change":{"actions":["create"],"after":{"name":"r-example","namespace":"system","state":"APPROVED"}}}]}\n'
    elif [ "${FAKE_APPROVAL_ONLY:-false}" = true ]; then
      printf '{"planned_values":{"outputs":{"aws_vip":{"value":%s},"aws_smsv2_site_listener_ips":{"value":%s},"aws_site_names":{"value":{"01":"mcn-ce-ha-aws-ap-northeast-1-01","02":"mcn-ce-ha-aws-ap-northeast-1-02","03":"mcn-ce-ha-aws-ap-northeast-1-03"}}}},"resource_changes":[{"address":"xcsh_registration_approval.aws[\\"01\\"]","type":"xcsh_registration_approval","name":"aws","index":"01","change":{"actions":["create"],"after":{"name":"r-example","namespace":"system","state":"APPROVED"}}}]}\n' "$plan_vip" "$plan_listeners"
    elif [ "${FAKE_ROUTE_GATE_ONLY:-false}" = true ]; then
      printf '{"planned_values":{"outputs":{"aws_vip":{"value":%s},"aws_smsv2_site_listener_ips":{"value":%s},"aws_site_names":{"value":{"01":"mcn-ce-ha-aws-ap-northeast-1-01","02":"mcn-ce-ha-aws-ap-northeast-1-02","03":"mcn-ce-ha-aws-ap-northeast-1-03"}}}},"resource_changes":[{"address":"aws_route_table_association.private[\\"01\\"]","type":"aws_route_table_association","name":"private","index":"01","change":{"actions":["create"],"after":{}}},{"address":"terraform_data.aws_tgw_site_route_gate[\\"01\\"]","type":"terraform_data","name":"aws_tgw_site_route_gate","index":"01","change":{"actions":["create"],"after":{"input":{"public_association_id":"rtbassoc-public","private_association_id":"rtbassoc-private"}}}}]}\n' "$plan_vip" "$plan_listeners"
    elif [ "${FAKE_TGW_BGP_ONLY:-false}" = true ]; then
      printf '{"planned_values":{"outputs":{"aws_vip":{"value":%s},"aws_smsv2_site_listener_ips":{"value":%s}}},"resource_changes":[{"address":"xcsh_bgp.aws_tgw_01","type":"xcsh_bgp","name":"aws_tgw","change":{"actions":["create"],"after":{"name":"mcn-ce-ha-gen-01-bgp-01","namespace":"system","labels":{"mcn-deployment-generation":"gen-01"},"where":{"site":{"ref":[{"name":"mcn-ce-ha-aws-ap-northeast-1-01","namespace":"system"}]}}}}},{"address":"xcsh_bgp.aws_tgw_02","type":"xcsh_bgp","name":"aws_tgw","change":{"actions":["create"],"after":{"name":"mcn-ce-ha-gen-01-bgp-02","namespace":"system","labels":{"mcn-deployment-generation":"gen-01"},"where":{"site":{"ref":[{"name":"mcn-ce-ha-aws-ap-northeast-1-02","namespace":"system"}]}}}}},{"address":"xcsh_bgp.aws_tgw_03","type":"xcsh_bgp","name":"aws_tgw","change":{"actions":["create"],"after":{"name":"mcn-ce-ha-gen-01-bgp-03","namespace":"system","labels":{"mcn-deployment-generation":"gen-01"},"where":{"site":{"ref":[{"name":"mcn-ce-ha-aws-ap-northeast-1-03","namespace":"system"}]}}}}}]}\n' "$plan_vip" "$plan_listeners"
    elif [ "${FAKE_TOKEN_ONLY:-false}" = true ]; then
      printf '{"planned_values":{"outputs":{"aws_vip":{"value":%s},"aws_smsv2_site_listener_ips":{"value":%s}}},"resource_changes":[{"address":"xcsh_token.aws_01","type":"xcsh_token","name":"aws","change":{"actions":[%s],"after":{"site_name":"mcn-ce-ha-aws-ap-northeast-1-01","name":"mcn-ce-ha-gen-01-token-01","namespace":"system","labels":{"mcn-deployment-generation":"gen-01"}}}}%s]}\n' "$plan_vip" "$plan_listeners" "$site_01_actions" "$extra"
    elif [ "${FAKE_INSTANCE_ONLY:-false}" = true ]; then
      printf '{"planned_values":{"outputs":{"aws_vip":{"value":%s},"aws_smsv2_site_listener_ips":{"value":%s}}},"resource_changes":[{"address":"aws_instance.ce_0","type":"aws_instance","name":"ce","change":{"actions":[%s],"after":{"tags":{"ves-io-site-name":"mcn-ce-ha-aws-ap-northeast-1-01"}}}}%s]}\n' "$plan_vip" "$plan_listeners" "$site_01_actions" "$extra"
    else
      site_suffix=${FAKE_SITE_SUFFIX:-}
      printf '{"planned_values":{"outputs":{"aws_vip":{"value":%s},"aws_smsv2_site_listener_ips":{"value":%s}}},"resource_changes":[{"address":"xcsh_securemesh_site_v2.aws_01","type":"xcsh_securemesh_site_v2","name":"aws","change":{"actions":[%s],"before":{"name":"mcn-ce-ha-aws-ap-northeast-1-01%s","namespace":"system"},"after":{"name":"mcn-ce-ha-aws-ap-northeast-1-01%s","namespace":"system","labels":{"mcn-deployment-generation":"gen-01"}}}},{"address":"xcsh_securemesh_site_v2.aws_02","type":"xcsh_securemesh_site_v2","name":"aws","change":{"actions":[%s],"before":{"name":"mcn-ce-ha-aws-ap-northeast-1-02%s","namespace":"system"},"after":{"name":"mcn-ce-ha-aws-ap-northeast-1-02%s","namespace":"system","labels":{"mcn-deployment-generation":"gen-01"}}}},{"address":"xcsh_securemesh_site_v2.aws_03","type":"xcsh_securemesh_site_v2","name":"aws","change":{"actions":[%s],"before":{"name":"mcn-ce-ha-aws-ap-northeast-1-03%s","namespace":"system"},"after":{"name":"mcn-ce-ha-aws-ap-northeast-1-03%s","namespace":"system","labels":{"mcn-deployment-generation":"gen-01"}}}}%s]}\n' "$plan_vip" "$plan_listeners" "$site_01_actions" "$site_suffix" "$site_suffix" "$site_02_actions" "$site_suffix" "$site_suffix" "$site_03_actions" "$site_suffix" "$site_suffix" "$extra"
    fi
  else
    capability=${FAKE_CAPABILITY_STATE:-available}
    api_release_tag=${FAKE_API_RELEASE_TAG:-v12.0.0}
    api_release_commit=${FAKE_API_RELEASE_COMMIT:-$(printf '%s%s' 'a9be0360815e3fd3fa08' 'ded845e03c0bd4afd6ec')}
    node_strategy=${FAKE_AWS_NODE_STRATEGY:-discovery_rebuild}
    printf '%s\n' "{\"planned_values\":{\"outputs\":{\"contract\":{\"value\":{\"contract_id\":\"f5xc-smsv2-api/v1\",\"contract_version\":\"7.0.0\",\"api_release_tag\":\"${api_release_tag}\",\"api_release_commit\":\"${api_release_commit}\",\"telemetry_schema_id\":\"f5xc-smsv2-aws-tgw-telemetry/v2\",\"capabilities\":{\"aws_ce_create\":\"${capability}\",\"aws_node_configuration\":\"${capability}\",\"runtime_status\":\"${capability}\",\"site_upgrade\":\"${capability}\",\"tgw_connect\":\"${capability}\"},\"aws_node_configuration\":\"{\\\"strategy\\\":\\\"${node_strategy}\\\",\\\"enforcement\\\":\\\"required\\\",\\\"invariants\\\":{\\\"device_source\\\":\\\"observed_registration_only\\\"},\\\"mapping\\\":{\\\"cardinality\\\":\\\"one_to_one\\\"}}\",\"f5xc_authorities\":[\"smsv2_configuration\",\"runtime_health\",\"bgp_peers\",\"bgp_routes\",\"simplified_routes\",\"site_upgrade_observation\"],\"aws_authorities\":[\"eni\",\"transit_gateway\",\"transit_gateway_connect\",\"gre_endpoints\",\"bgp_inside_cidrs\",\"autonomous_system_numbers\"]}}}}}"
  fi
  ;;
output)
  case "$*" in
  *'-raw aws_workload_instance_id'*) printf 'i-workload\n' ;;
  *'-raw aws_origin_dns_name'*) printf '%s\n' "${FAKE_LIVE_ORIGIN_DNS_NAME:-httpbin.org}" ;;
  *'-raw aws_vip'*) printf '%s\n' "${FAKE_LIVE_AWS_VIP:-10.151.1.10}" ;;
  *'-raw aws_lb_domain'*) printf 'aws.mcn-ce-ha.example.com\n' ;;
  *'-raw aws_smsv2_target_group_arn'*) printf 'arn:aws:elasticloadbalancing:ap-northeast-1:111122223333:targetgroup/test/0123456789abcdef\n' ;;
  *'-json aws_smsv2_site_listener_ips'*) printf '%s\n' "${FAKE_LIVE_SITE_LISTENERS_JSON:-{\"01\":\"10.150.11.10\",\"02\":\"10.150.12.10\",\"03\":\"10.150.13.10\"}}" ;;
  *'-json aws_tgw_connect_status'*)
    if [ "${FAKE_TOPOLOGY_CONVERGED:-false}" = true ]; then
      printf '{"runtime_healthy":true,"bgp_converged":true,"interface_count":6,"connect_peer_count":6,"bgp_session_count":12}\n'
    else
      printf '{"runtime_healthy":false,"bgp_converged":false,"interface_count":0,"connect_peer_count":0,"bgp_session_count":0}\n'
    fi
    ;;
  *'-json'*) printf '{"aws_tgw_route_table_id":{"value":null}}\n' ;;
  *) exit 2 ;;
  esac
  ;;
*) exit 2 ;;
esac
SH
chmod 755 "${BIN}/aws" "${BIN}/curl" "${BIN}/terraform"

export PATH="${BIN}:$PATH"
printf '[profile sso]\nregion = ap-northeast-1\n' >"${TMP_ROOT}/aws-config"
export AWS_CONFIG_FILE="${TMP_ROOT}/aws-config"
FAKE_TF_DIR="$(cd "$TF_DIR" && pwd)"
export FAKE_TF_DIR
export FAKE_TF_CALLS="$TF_CALLS"
export FAKE_CANDIDATE_BINARY="$CANDIDATE_BINARY"
export AWS_REGION="ap-northeast-1"
export XCSH_API_URL="https://f5-sales-demo.console.ves.volterra.io"
export XCSH_API_TOKEN="test-token-must-not-leak"

common=(
  --terraform-dir "$TF_DIR"
  --plan-file "$PLAN_FILE"
  --expected-aws-account 111122223333
  --expected-aws-region ap-northeast-1
  --expected-xc-tenant f5-sales-demo
  --creator-id tester@example.com
  --deployment-generation gen-01
  --source-repository f5-sales-demo/multi-cloud-networking
  --source-ref refs/heads/main
  --source-commit-sha aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
  --deployment-owner-id showcase-team
  --deployment-actor-id github-actions
  --lifecycle-phase configured
  --expected-site mcn-ce-ha-aws-ap-northeast-1-01
  --expected-site mcn-ce-ha-aws-ap-northeast-1-02
  --expected-site mcn-ce-ha-aws-ap-northeast-1-03
)
bootstrap_common=(
  --terraform-dir "$TF_DIR"
  --plan-file "$PLAN_FILE"
  --expected-aws-account 111122223333
  --expected-aws-region ap-northeast-1
  --expected-xc-tenant f5-sales-demo
  --creator-id tester@example.com
  --deployment-generation gen-01
  --source-repository f5-sales-demo/multi-cloud-networking
  --source-ref refs/heads/main
  --source-commit-sha aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
  --deployment-owner-id showcase-team
  --deployment-actor-id github-actions
  --lifecycle-phase bootstrap
  --expected-site mcn-ce-ha-aws-ap-northeast-1-01-bootstrap
  --expected-site mcn-ce-ha-aws-ap-northeast-1-02-bootstrap
  --expected-site mcn-ce-ha-aws-ap-northeast-1-03-bootstrap
)

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

continuity_only_output="${TMP_ROOT}/retired-continuity-only.out"
if "$SCRIPT" --continuity-only --evidence-dir "${TMP_ROOT}/continuity-only-without-uat" \
  "${common[@]}" >"$continuity_only_output" 2>&1; then
  fail "retired continuity-only mode must not be accepted"
fi
grep -Fq 'unknown argument' "$continuity_only_output" ||
  fail "retired continuity-only mode did not fail as an unknown argument"
echo "ok - retired continuity-only mode is rejected cleanly"

assert_sanitized() {
  local evidence=$1 output=$2
  [ "$(find "$evidence" -maxdepth 1 -type f -printf '%f\n')" = summary.json ] || fail "evidence contains unexpected files"
  [ "$(jq -r 'keys | sort | join(",")' "$evidence/summary.json")" = provider_mode,provider_sha256,reason,status,timestamp ] || fail "summary has unexpected keys"
  if grep -R -E '111122223333|mcn-ce-ha-aws-ap-northeast-1|test-token-must-not-leak|f5-sales-demo\.console\.ves\.volterra\.io' "$evidence" "$output"; then
    fail "identity or credential leaked into sanitized evidence"
  fi
}

overlong_site=$(printf 'a%.0s' {1..64})
evidence="${TMP_ROOT}/overlong-site"
mkdir "$evidence"
output="${TMP_ROOT}/overlong-site.out"
if "$SCRIPT" --evidence-dir "$evidence" "${bootstrap_common[@]:0:${#bootstrap_common[@]}-6}" \
  --expected-site "$overlong_site" \
  --expected-site mcn-ce-ha-aws-ap-northeast-1-02-bootstrap \
  --expected-site mcn-ce-ha-aws-ap-northeast-1-03-bootstrap >"$output" 2>&1; then
  fail "an overlong SecureMesh site name must fail before collision checks"
fi
[ "$(jq -r .reason "$evidence/summary.json")" = site_name_exceeds_dns1035_limit ] ||
  fail "overlong SecureMesh site name did not report the API limit"
assert_sanitized "$evidence" "$output"
echo "ok - 64-character SecureMesh site name is rejected before mutation"

evidence="${TMP_ROOT}/ready"
mkdir "$evidence"
output="${TMP_ROOT}/ready.out"
if ! "$SCRIPT" --evidence-dir "$evidence" "${common[@]}" >"$output" 2>&1; then
  cat "$output" >&2
  fail "available contract should pass"
fi
[ "$(jq -r .status "$evidence/summary.json")" = ready ] || fail "ready status not recorded"
[ "$(jq -r .reason "$evidence/summary.json")" = preflight_passed ] || fail "ready reason not recorded"
assert_sanitized "$evidence" "$output"
[ "$(jq -r .provider_mode "$evidence/summary.json")" = registry ] || fail "registry mode not recorded"
[ "$(jq -r .provider_sha256 "$evidence/summary.json")" = null ] || fail "registry digest must be null"
echo "ok - exact v15.0.3 available contract passes with sanitized evidence"

evidence="${TMP_ROOT}/no-explicit-region"
mkdir "$evidence"
output="${TMP_ROOT}/no-explicit-region.out"
if ! env -u AWS_REGION -u AWS_DEFAULT_REGION \
  "$SCRIPT" --evidence-dir "$evidence" "${common[@]}" >"$output" 2>&1; then
  cat "$output" >&2
  fail "an unrelated profile default must not override the reviewed expected region"
fi
[ "$(jq -r .status "$evidence/summary.json")" = ready ] || fail "no-explicit-region status not recorded"
assert_sanitized "$evidence" "$output"
echo "ok - reviewed region binds UAT when no explicit environment override is present"

evidence="${TMP_ROOT}/explicit-region-mismatch"
mkdir "$evidence"
output="${TMP_ROOT}/explicit-region-mismatch.out"
if AWS_REGION=us-east-1 "$SCRIPT" --evidence-dir "$evidence" "${common[@]}" >"$output" 2>&1; then
  fail "an explicit conflicting AWS region must fail closed"
fi
[ "$(jq -r .reason "$evidence/summary.json")" = aws_region_mismatch ] ||
  fail "explicit region mismatch reason not recorded"
assert_sanitized "$evidence" "$output"
echo "ok - explicit region mismatch is rejected before plan review"

evidence="${TMP_ROOT}/obsolete-contract"
mkdir "$evidence"
output="${TMP_ROOT}/obsolete-contract.out"
obsolete_api_commit="$(printf '%s%s' '76973b4ef84f73d41b648' 'a27f38c2735a8c255ef')"
if FAKE_API_RELEASE_TAG=v7.0.2 FAKE_API_RELEASE_COMMIT="$obsolete_api_commit" \
  "$SCRIPT" --evidence-dir "$evidence" "${common[@]}" >"$output" 2>&1; then
  fail "obsolete immutable contract binding must be rejected"
fi
[ "$(jq -r .status "$evidence/summary.json")" = blocked ] || fail "obsolete contract status not recorded"
[ "$(jq -r .reason "$evidence/summary.json")" = v11_contract_identity_mismatch ] || fail "obsolete contract reason not recorded"
assert_sanitized "$evidence" "$output"
echo "ok - obsolete immutable contract binding is rejected before plan review"

evidence="${TMP_ROOT}/no-change"
mkdir "$evidence"
output="${TMP_ROOT}/no-change.out"
if ! FAKE_SITE_ACTIONS='"no-op"' "$SCRIPT" --evidence-dir "$evidence" "${common[@]}" >"$output" 2>&1; then
  cat "$output" >&2
  fail "no-change plan should prove the exact configured site identities"
fi
[ "$(jq -r .status "$evidence/summary.json")" = ready ] || fail "no-change status not recorded"
assert_sanitized "$evidence" "$output"
echo "ok - no-change plan is accepted for the exact configured sites"

guard_change=',{"address":"terraform_data.deployment_identity_guard","type":"terraform_data","change":{"actions":["create"],"after":{"input":"preview-owned"}}}'
evidence="${TMP_ROOT}/owned-identity-guard"
mkdir "$evidence"
output="${TMP_ROOT}/owned-identity-guard.out"
if ! FAKE_GUARD_ENVIRONMENT=preview-owned FAKE_EXTRA_CHANGE="$guard_change" \
  "$SCRIPT" --evidence-dir "$evidence" "${common[@]}" >"$output" 2>&1; then
  cat "$output" >&2
  fail "the exact task-owned identity guard must pass preflight"
fi
assert_sanitized "$evidence" "$output"

evidence="${TMP_ROOT}/mismatched-identity-guard"
mkdir "$evidence"
output="${TMP_ROOT}/mismatched-identity-guard.out"
if FAKE_GUARD_ENVIRONMENT=wrong-preview FAKE_EXTRA_CHANGE="$guard_change" \
  "$SCRIPT" --evidence-dir "$evidence" "${common[@]}" >"$output" 2>&1; then
  fail "the identity guard must reject mismatched planned provenance"
fi
[ "$(jq -r .reason "$evidence/summary.json")" = collision_preflight_failed ] ||
  fail "mismatched identity guard reason not recorded"
assert_sanitized "$evidence" "$output"
echo "ok - the identity guard is allowed only with matching planned provenance"

evidence="${TMP_ROOT}/isolated-data-dir"
mkdir "$evidence"
output="${TMP_ROOT}/isolated-data-dir.out"
: >"$TF_CALLS"
if ! TF_DATA_DIR="${TMP_ROOT}/root-data" "$SCRIPT" --evidence-dir "$evidence" "${common[@]}" >"$output" 2>&1; then
  cat "$output" >&2
  fail "isolated root data directory must pass preflight"
fi
awk -F '\t' -v root="${TMP_ROOT}/root-data" -v terraform_dir="$TF_DIR" '
  $6 == terraform_dir && $1 == "show" { root_seen=1; if ($5 != root) bad=1 }
  $6 != terraform_dir && $1 ~ /^(init|version|plan|show)$/ {
    scratch_seen=1
    if ($5 == root || $5 !~ /mcn-smsv2-preflight\..*\/tfdata$/) bad=1
  }
  END { exit bad || !root_seen || !scratch_seen }
' "$TF_CALLS" || fail "contract probe reused the root Terraform data directory"
assert_sanitized "$evidence" "$output"
echo "ok - contract probe isolates Terraform data from the root saved plan"

evidence="${TMP_ROOT}/candidate-ready"
mkdir "$evidence"
output="${TMP_ROOT}/candidate-ready.out"
: >"$TF_CALLS"
if ! TF_CLI_CONFIG_FILE="${TMP_ROOT}/ambient-must-not-be-used.tfrc" "$SCRIPT" \
  --candidate-provider-binary "$CANDIDATE_BINARY" \
  --candidate-provider-sha256 "$CANDIDATE_SHA256" \
  --evidence-dir "$evidence" "${common[@]}" >"$output" 2>&1; then
  cat "$output" >&2
  fail "matching candidate artifact should pass"
fi
assert_sanitized "$evidence" "$output"
[ "$(jq -r .provider_mode "$evidence/summary.json")" = candidate ] || fail "candidate mode not recorded"
[ "$(jq -r .provider_sha256 "$evidence/summary.json")" = "$CANDIDATE_SHA256" ] || fail "candidate digest not recorded"
awk -F '\t' '
  $1 == "init" { init_found=1; if ($2 !~ /registry\.tfrc$/) bad=1; next }
  { operation_found=1; if ($2 !~ /candidate\.tfrc$/) bad=1 }
  END { exit bad || !init_found || !operation_found }
' "$TF_CALLS" || fail "candidate mode did not isolate registry init from candidate operations"
if grep -Fq 'ambient-must-not-be-used' "$TF_CALLS"; then
  fail "ambient Terraform CLI config leaked into candidate validation"
fi
echo "ok - matching candidate artifact is selected explicitly and bound to evidence"

cat >"$BIN/xcsh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
[ "$#" -eq 4 ] && [ "$1" = login ] && [ "$2" = export ] &&
  [ "$3" = context-test ] && [ "$4" = --include-token ]
printf '%s\n' '{"tokensMasked":false,"profiles":[{"apiUrl":"https://f5-sales-demo.console.ves.volterra.io","apiToken":"context-token-must-not-leak"}]}'
SH
chmod 755 "$BIN/xcsh"
evidence="${TMP_ROOT}/context-auth"
mkdir "$evidence"
output="${TMP_ROOT}/context-auth.out"
: >"$TF_CALLS"
if env -u XCSH_API_URL -u XCSH_API_TOKEN \
  "$SCRIPT" --execute-uat --login-profile context-test \
  --evidence-dir "$evidence" "${common[@]}" >"$output" 2>&1; then
  fail "non-converged fake topology must stop context-auth UAT"
fi
[ "$(jq -r .reason "$evidence/summary.json")" = topology_not_converged ] ||
  fail "context-auth UAT did not reach topology validation"
awk -F '\t' '$1 == "output" { found=1; if ($3 != "present") bad=1 } END { exit bad || !found }' "$TF_CALLS" ||
  fail "context-derived token did not reach live Terraform operations"
awk -F '\t' '$1 == "output" { found=1; if ($4 != "present") bad=1 } END { exit bad || !found }' "$TF_CALLS" ||
  fail "context-derived API URL did not reach live Terraform operations"
if grep -Fq 'context-token-must-not-leak' "$output" "$evidence/summary.json"; then
  fail "context-derived token leaked into sanitized output"
fi
echo "ok - context-derived authentication and API URL reach live Terraform operations"

candidate_failure() {
  local name=$1 reason=$2
  shift 2
  local evidence="${TMP_ROOT}/${name}" output="${TMP_ROOT}/${name}.out"
  mkdir "$evidence"
  if "$SCRIPT" --evidence-dir "$evidence" "${common[@]}" "$@" >"$output" 2>&1; then
    fail "${name} candidate validation must fail closed"
  fi
  [ "$(jq -r .reason "$evidence/summary.json")" = "$reason" ] || fail "${name} reason not recorded"
  assert_sanitized "$evidence" "$output"
}

candidate_failure candidate-missing-digest candidate_provider_arguments_incomplete \
  --candidate-provider-binary "$CANDIDATE_BINARY"
candidate_failure candidate-missing-binary candidate_provider_arguments_incomplete \
  --candidate-provider-sha256 "$CANDIDATE_SHA256"
candidate_failure candidate-malformed-digest candidate_provider_digest_invalid \
  --candidate-provider-binary "$CANDIDATE_BINARY" --candidate-provider-sha256 sha256:ABC
candidate_failure candidate-wrong-digest candidate_provider_digest_mismatch \
  --candidate-provider-binary "$CANDIDATE_BINARY" --candidate-provider-sha256 "sha256:$(printf '0%.0s' {1..64})"
candidate_failure candidate-unavailable candidate_provider_unavailable \
  --candidate-provider-binary "${TMP_ROOT}/missing/terraform-provider-xcsh" --candidate-provider-sha256 "$CANDIDATE_SHA256"

NONEXEC_BINARY="${TMP_ROOT}/nonexec/terraform-provider-xcsh"
mkdir -p "${NONEXEC_BINARY%/*}"
cp "$CANDIDATE_BINARY" "$NONEXEC_BINARY"
chmod 600 "$NONEXEC_BINARY"
NONEXEC_SHA256="sha256:$(sha256sum "$NONEXEC_BINARY" | awk '{print $1}')"
candidate_failure candidate-nonexecutable candidate_provider_unavailable \
  --candidate-provider-binary "$NONEXEC_BINARY" --candidate-provider-sha256 "$NONEXEC_SHA256"

WRONG_BINARY="${TMP_ROOT}/wrong-provider-name"
cp "$CANDIDATE_BINARY" "$WRONG_BINARY"
chmod 755 "$WRONG_BINARY"
WRONG_SHA256="sha256:$(sha256sum "$WRONG_BINARY" | awk '{print $1}')"
candidate_failure candidate-wrong-layout candidate_provider_layout_invalid \
  --candidate-provider-binary "$WRONG_BINARY" --candidate-provider-sha256 "$WRONG_SHA256"

AMBIGUOUS_DIR="${TMP_ROOT}/ambiguous"
mkdir "$AMBIGUOUS_DIR"
cp "$CANDIDATE_BINARY" "$AMBIGUOUS_DIR/terraform-provider-xcsh"
cp "$CANDIDATE_BINARY" "$AMBIGUOUS_DIR/terraform-provider-xcsh.backup"
chmod 755 "$AMBIGUOUS_DIR/terraform-provider-xcsh" "$AMBIGUOUS_DIR/terraform-provider-xcsh.backup"
AMBIGUOUS_SHA256="sha256:$(sha256sum "$AMBIGUOUS_DIR/terraform-provider-xcsh" | awk '{print $1}')"
candidate_failure candidate-ambiguous-layout candidate_provider_layout_invalid \
  --candidate-provider-binary "$AMBIGUOUS_DIR/terraform-provider-xcsh" --candidate-provider-sha256 "$AMBIGUOUS_SHA256"

MUTATING_BINARY="${TMP_ROOT}/mutating/terraform-provider-xcsh"
mkdir -p "${MUTATING_BINARY%/*}"
cp "$CANDIDATE_BINARY" "$MUTATING_BINARY"
chmod 755 "$MUTATING_BINARY"
MUTATING_SHA256="sha256:$(sha256sum "$MUTATING_BINARY" | awk '{print $1}')"
FAKE_CANDIDATE_BINARY="$MUTATING_BINARY" FAKE_MUTATE_CANDIDATE_ON_SHOW=true \
  candidate_failure candidate-mutated candidate_provider_changed \
  --candidate-provider-binary "$MUTATING_BINARY" --candidate-provider-sha256 "$MUTATING_SHA256"
echo "ok - incomplete, malformed, mismatched, invalid and changing candidates fail closed"

evidence="${TMP_ROOT}/replacement"
mkdir "$evidence"
output="${TMP_ROOT}/replacement.out"
if FAKE_SITE_ACTIONS='"delete","create"' "$SCRIPT" --evidence-dir "$evidence" "${common[@]}" >"$output" 2>&1; then
  fail "site replacement must be rejected before any Terraform, AWS, or F5 mutation"
fi
[ "$(jq -r .reason "$evidence/summary.json")" = collision_preflight_failed ] || fail "replacement rejection reason not recorded"
assert_sanitized "$evidence" "$output"
echo "ok - site replacement is rejected before mutation"

single_site=(
  --terraform-dir "$TF_DIR"
  --plan-file "$PLAN_FILE"
  --expected-aws-account 111122223333
  --expected-aws-region ap-northeast-1
  --expected-xc-tenant f5-sales-demo
  --creator-id tester@example.com
  --deployment-generation gen-01
  --source-repository f5-sales-demo/multi-cloud-networking
  --source-ref refs/heads/main
  --source-commit-sha aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
  --deployment-owner-id showcase-team
  --deployment-actor-id github-actions
  --lifecycle-phase configured
  --expected-site mcn-ce-ha-aws-ap-northeast-1-01
)
evidence="${TMP_ROOT}/single-site"
mkdir "$evidence"
output="${TMP_ROOT}/single-site.out"
if FAKE_SITE_01_ACTIONS='"delete","create"' FAKE_SITE_02_ACTIONS='"no-op"' FAKE_SITE_03_ACTIONS='"no-op"' \
  "$SCRIPT" --evidence-dir "$evidence" "${single_site[@]}" >"$output" 2>&1; then
  fail "one-site replacement must be rejected before any Terraform, AWS, or F5 mutation"
fi
[ "$(jq -r .reason "$evidence/summary.json")" = collision_preflight_failed ] || fail "one-site replacement rejection reason not recorded"
assert_sanitized "$evidence" "$output"
echo "ok - one-site replacement is rejected before mutation"

evidence="${TMP_ROOT}/single-site-no-change"
mkdir "$evidence"
output="${TMP_ROOT}/single-site-no-change.out"
if FAKE_SITE_ACTIONS='"no-op"' "$SCRIPT" --evidence-dir "$evidence" "${single_site[@]}" >"$output" 2>&1; then
  fail "one-site no-change plan must reject the three-site configured identity set"
fi
[ "$(jq -r .reason "$evidence/summary.json")" = task_site_identity_mismatch ] ||
  fail "single-site no-change mismatch reason not recorded"
assert_sanitized "$evidence" "$output"
echo "ok - no-change plan rejects a mismatched stage identity set"

evidence="${TMP_ROOT}/single-token"
mkdir "$evidence"
output="${TMP_ROOT}/single-token.out"
if ! FAKE_TOKEN_ONLY=true FAKE_SITE_01_ACTIONS='"create"' "$SCRIPT" --evidence-dir "$evidence" "${single_site[@]}" >"$output" 2>&1; then
  cat "$output" >&2
  fail "one-site JWT issuance must prove the site stage without forcing peer tokens"
fi
[ "$(jq -r .status "$evidence/summary.json")" = ready ] || fail "one-site JWT issuance status not recorded"
assert_sanitized "$evidence" "$output"
echo "ok - site-scoped JWT issuance is accepted before the remaining sites"

evidence="${TMP_ROOT}/single-route-gate"
mkdir "$evidence"
output="${TMP_ROOT}/single-route-gate.out"
if ! FAKE_ROUTE_GATE_ONLY=true "$SCRIPT" --evidence-dir "$evidence" "${single_site[@]}" >"$output" 2>&1; then
  cat "$output" >&2
  fail "one-site subnet-route repair must prove its site through the keyed route gate"
fi
[ "$(jq -r .status "$evidence/summary.json")" = ready ] || fail "one-site route-gate status not recorded"
assert_sanitized "$evidence" "$output"
echo "ok - keyed route gate binds a subnet-route repair to one exact site"

evidence="${TMP_ROOT}/single-approval"
mkdir "$evidence"
output="${TMP_ROOT}/single-approval.out"
if ! FAKE_APPROVAL_ONLY=true "$SCRIPT" --evidence-dir "$evidence" "${single_site[@]}" >"$output" 2>&1; then
  cat "$output" >&2
  fail "one-site registration approval must prove its site through the keyed approval resource"
fi
[ "$(jq -r .status "$evidence/summary.json")" = ready ] || fail "one-site approval status not recorded"
assert_sanitized "$evidence" "$output"
echo "ok - keyed registration approval binds an unpredictable registration to one exact site"

evidence="${TMP_ROOT}/single-targeted-approval"
mkdir "$evidence"
output="${TMP_ROOT}/single-targeted-approval.out"
if ! FAKE_TARGETED_APPROVAL_NO_OUTPUTS=true \
  "$SCRIPT" --evidence-dir "$evidence" "${single_site[@]}" >"$output" 2>&1; then
  cat "$output" >&2
  fail "targeted approval must resolve its keyed site from prior managed state"
fi
[ "$(jq -r .status "$evidence/summary.json")" = ready ] || fail "targeted approval ready status not recorded"
assert_sanitized "$evidence" "$output"
echo "ok - targeted approval resolves its site from prior managed state"

evidence="${TMP_ROOT}/single-instance"
mkdir "$evidence"
output="${TMP_ROOT}/single-instance.out"
if ! FAKE_INSTANCE_ONLY=true FAKE_SITE_01_ACTIONS='"delete","create"' \
  "$SCRIPT" --evidence-dir "$evidence" "${single_site[@]}" >"$output" 2>&1; then
  cat "$output" >&2
  fail "one-site CE instance replacement must use its exact site tag"
fi
[ "$(jq -r .status "$evidence/summary.json")" = ready ] || fail "one-site instance replacement status not recorded"
assert_sanitized "$evidence" "$output"
echo "ok - one-site CE instance replacement is accepted by exact site tag"

evidence="${TMP_ROOT}/tgw-bgp"
mkdir "$evidence"
output="${TMP_ROOT}/tgw-bgp.out"
if ! FAKE_TGW_BGP_ONLY=true "$SCRIPT" --evidence-dir "$evidence" "${common[@]}" >"$output" 2>&1; then
  cat "$output" >&2
  fail "TGW BGP-only stage must prove all three exact site bindings"
fi
[ "$(jq -r .status "$evidence/summary.json")" = ready ] || fail "TGW BGP stage status not recorded"
assert_sanitized "$evidence" "$output"
echo "ok - TGW BGP-only stage is accepted by exact site bindings"

evidence="${TMP_ROOT}/shared-topology"
mkdir "$evidence"
output="${TMP_ROOT}/shared-topology.out"
if ! FAKE_SHARED_TOPOLOGY_ONLY=true "$SCRIPT" --evidence-dir "$evidence" "${common[@]}" >"$output" 2>&1; then
  cat "$output" >&2
  fail "shared topology changes must bind to the exact plan-bound three-site set"
fi
[ "$(jq -r .status "$evidence/summary.json")" = ready ] || fail "shared topology status not recorded"
assert_sanitized "$evidence" "$output"
echo "ok - shared topology changes bind to the exact three-site plan output"

evidence="${TMP_ROOT}/single-shared-topology"
mkdir "$evidence"
output="${TMP_ROOT}/single-shared-topology.out"
if FAKE_SHARED_TOPOLOGY_ONLY=true "$SCRIPT" --evidence-dir "$evidence" "${single_site[@]}" >"$output" 2>&1; then
  fail "shared three-site topology must reject a one-site expected identity"
fi
[ "$(jq -r .reason "$evidence/summary.json")" = task_site_identity_mismatch ] ||
  fail "single-site shared topology mismatch reason not recorded"
assert_sanitized "$evidence" "$output"
echo "ok - shared topology rejects a mismatched one-site claim"

evidence="${TMP_ROOT}/targeted-bootstrap"
mkdir "$evidence"
output="${TMP_ROOT}/targeted-bootstrap.out"
if ! FAKE_TARGETED_BOOTSTRAP=true "$SCRIPT" --evidence-dir "$evidence" "${common[@]}" >"$output" 2>&1; then
  cat "$output" >&2
  fail "incomplete targeted bootstrap plan should not require omitted apply-only outputs"
fi
[ "$(jq -r .status "$evidence/summary.json")" = ready ] || fail "targeted bootstrap ready status not recorded"
assert_sanitized "$evidence" "$output"
echo "ok - targeted bootstrap accepts omitted apply-only plan outputs"

evidence="${TMP_ROOT}/bootstrap-continuation"
mkdir "$evidence"
output="${TMP_ROOT}/bootstrap-continuation.out"
if ! FAKE_BOOTSTRAP_CONTINUATION=true \
  "$SCRIPT" --evidence-dir "$evidence" "${bootstrap_common[@]}" >"$output" 2>&1; then
  cat "$output" >&2
  fail "bootstrap continuation must accept three existing exact sites plus three tokens and three CE instances"
fi
[ "$(jq -r .status "$evidence/summary.json")" = ready ] || fail "bootstrap continuation ready status not recorded"
assert_sanitized "$evidence" "$output"
echo "ok - bootstrap continuation binds existing sites, tokens, and CE instances"

evidence="${TMP_ROOT}/destroy"
mkdir "$evidence"
output="${TMP_ROOT}/destroy.out"
retirement_sites=(
  --terraform-dir "$TF_DIR" --plan-file "$PLAN_FILE"
  --expected-aws-account 111122223333 --expected-aws-region ap-northeast-1
  --expected-xc-tenant f5-sales-demo --creator-id tester@example.com
  --deployment-generation gen-01 --lifecycle-phase bootstrap_retirement
  --source-repository f5-sales-demo/multi-cloud-networking
  --source-ref refs/heads/main
  --source-commit-sha aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
  --deployment-owner-id showcase-team
  --deployment-actor-id github-actions
  --expected-site mcn-ce-ha-aws-ap-northeast-1-01-bootstrap
  --expected-site mcn-ce-ha-aws-ap-northeast-1-02-bootstrap
  --expected-site mcn-ce-ha-aws-ap-northeast-1-03-bootstrap
)
if ! FAKE_SITE_SUFFIX=-bootstrap FAKE_SITE_ACTIONS='"delete"' FAKE_PLAN_AWS_VIP_JSON=null FAKE_PLAN_SITE_LISTENERS_JSON='{}' \
  "$SCRIPT" --plan-mode destroy --evidence-dir "$evidence" "${retirement_sites[@]}" >"$output" 2>&1; then
  cat "$output" >&2
  fail "AWS-only delete plan should pass destroy mode"
fi
[ "$(jq -r .status "$evidence/summary.json")" = ready ] || fail "destroy ready status not recorded"
assert_sanitized "$evidence" "$output"
echo "ok - destroy mode accepts only the three expected site deletions without apply-only outputs"

evidence="${TMP_ROOT}/destroy-mixed"
mkdir "$evidence"
output="${TMP_ROOT}/destroy-mixed.out"
if FAKE_SITE_SUFFIX=-bootstrap FAKE_SITE_ACTIONS='"delete"' FAKE_EXTRA_CHANGE=',{"address":"aws_instance.unexpected","type":"aws_instance","name":"unexpected","change":{"actions":["create"],"after":{}}}' \
  "$SCRIPT" --plan-mode destroy --evidence-dir "$evidence" "${retirement_sites[@]}" >"$output" 2>&1; then
  fail "destroy mode must reject non-delete actions"
fi
[ "$(jq -r .reason "$evidence/summary.json")" = destroy_plan_contains_non_delete_actions ] || fail "mixed destroy blocker not recorded"
assert_sanitized "$evidence" "$output"
echo "ok - destroy mode rejects non-delete actions"

evidence="${TMP_ROOT}/unavailable"
mkdir "$evidence"
output="${TMP_ROOT}/unavailable.out"
if FAKE_CAPABILITY_STATE=unavailable "$SCRIPT" --evidence-dir "$evidence" "${common[@]}" >"$output" 2>&1; then
  fail "unavailable capabilities must block"
fi
[ "$(jq -r .reason "$evidence/summary.json")" = v11_capabilities_unavailable ] || fail "capability blocker not recorded"
assert_sanitized "$evidence" "$output"
echo "ok - unavailable capabilities fail closed"

evidence="${TMP_ROOT}/wrong-node-strategy"
mkdir "$evidence"
output="${TMP_ROOT}/wrong-node-strategy.out"
if FAKE_AWS_NODE_STRATEGY=same_site_replace "$SCRIPT" --evidence-dir "$evidence" "${common[@]}" >"$output" 2>&1; then
  fail "a direct same-site node strategy must block"
fi
[ "$(jq -r .reason "$evidence/summary.json")" = v11_aws_node_configuration_contract_mismatch ] || fail "node strategy blocker not recorded"
assert_sanitized "$evidence" "$output"
echo "ok - non-rebuild AWS node strategy fails closed"

evidence="${TMP_ROOT}/identity"
mkdir "$evidence"
output="${TMP_ROOT}/identity.out"
if FAKE_AWS_ACCOUNT=999900001111 "$SCRIPT" --evidence-dir "$evidence" "${common[@]}" >"$output" 2>&1; then
  fail "wrong AWS account must block"
fi
[ "$(jq -r .reason "$evidence/summary.json")" = aws_account_mismatch ] || fail "AWS blocker not recorded"
assert_sanitized "$evidence" "$output"
echo "ok - target identity mismatch fails closed"

evidence="${TMP_ROOT}/azure-change"
mkdir "$evidence"
output="${TMP_ROOT}/azure-change.out"
if FAKE_EXTRA_CHANGE=',{"address":"azurerm_virtual_network.hub","type":"azurerm_virtual_network","name":"hub","change":{"actions":["update"],"after":{}}}' \
  "$SCRIPT" --evidence-dir "$evidence" "${common[@]}" >"$output" 2>&1; then
  fail "any Azure action must block"
fi
[ "$(jq -r .reason "$evidence/summary.json")" = azure_changes_present ] || fail "Azure-change blocker not recorded"
assert_sanitized "$evidence" "$output"
echo "ok - an Azure change is rejected without Azure CLI access"

evidence="${TMP_ROOT}/kvm-registration-mapping-gate"
mkdir "$evidence"
output="${TMP_ROOT}/kvm-registration-mapping-gate.out"
if ! FAKE_EXTRA_CHANGE=',{"address":"module.kvm_registration_mapping.terraform_data.gate[0]","type":"terraform_data","name":"gate","index":0,"change":{"actions":["create"],"after":{}}}' \
  "$SCRIPT" --evidence-dir "$evidence" "${common[@]}" >"$output" 2>&1; then
  cat "$output" >&2
  fail "the owned KVM registration mapping gate must be accepted"
fi
[ "$(jq -r .status "$evidence/summary.json")" = ready ] || fail "KVM mapping gate ready status not recorded"
assert_sanitized "$evidence" "$output"
echo "ok - the exact KVM registration mapping gate is accepted"

evidence="${TMP_ROOT}/kvm-boot-receipt"
mkdir "$evidence"
output="${TMP_ROOT}/kvm-boot-receipt.out"
if ! FAKE_EXTRA_CHANGE=',{"address":"module.kvm_boot_image[0].terraform_data.receipt","type":"terraform_data","name":"receipt","index":0,"change":{"actions":["create"],"after":{}}}' \
  "$SCRIPT" --evidence-dir "$evidence" "${common[@]}" >"$output" 2>&1; then
  cat "$output" >&2
  fail "the owned KVM boot receipt must be accepted"
fi
[ "$(jq -r .status "$evidence/summary.json")" = ready ] || fail "KVM boot receipt ready status not recorded"
assert_sanitized "$evidence" "$output"
echo "ok - the exact KVM boot receipt is accepted"

evidence="${TMP_ROOT}/kvm-token"
mkdir "$evidence"
output="${TMP_ROOT}/kvm-token.out"
if ! FAKE_EXTRA_CHANGE=',{"address":"xcsh_token.kvm[0]","type":"xcsh_token","name":"kvm","index":0,"change":{"actions":["create"],"after":{"name":"mcn-ce-ha-gen-01-kvm-registration","namespace":"system","site_name":"mcn-ce-ha-gen-01-kvm","labels":{"mcn-deployment-generation":"gen-01"}}}}' \
  "$SCRIPT" --evidence-dir "$evidence" "${common[@]}" >"$output" 2>&1; then
  cat "$output" >&2
  fail "the owned KVM token must be accepted"
fi
[ "$(jq -r .status "$evidence/summary.json")" = ready ] || fail "KVM token ready status not recorded"
assert_sanitized "$evidence" "$output"
echo "ok - the exact KVM token is accepted"

evidence="${TMP_ROOT}/foreign-token"
mkdir "$evidence"
output="${TMP_ROOT}/foreign-token.out"
if FAKE_EXTRA_CHANGE=',{"address":"xcsh_token.foreign[0]","type":"xcsh_token","name":"foreign","index":0,"change":{"actions":["create"],"after":{}}}' \
  "$SCRIPT" --evidence-dir "$evidence" "${common[@]}" >"$output" 2>&1; then
  fail "a foreign token must remain outside the allowlist"
fi
[ "$(jq -r .reason "$evidence/summary.json")" = plan_resource_outside_showcase_allowlist ] || fail "foreign-token blocker not recorded"
assert_sanitized "$evidence" "$output"
echo "ok - foreign tokens remain outside the allowlist"

evidence="${TMP_ROOT}/extra-kvm-token"
mkdir "$evidence"
output="${TMP_ROOT}/extra-kvm-token.out"
if FAKE_EXTRA_CHANGE=',{"address":"xcsh_token.kvm[1]","type":"xcsh_token","name":"kvm","index":1,"change":{"actions":["create"],"after":{"name":"mcn-ce-ha-gen-01-kvm-registration-extra","namespace":"system","site_name":"mcn-ce-ha-gen-01-kvm","labels":{"mcn-deployment-generation":"gen-01"}}}}' \
  "$SCRIPT" --evidence-dir "$evidence" "${common[@]}" >"$output" 2>&1; then
  fail "an extra KVM token must remain outside the allowlist"
fi
[ "$(jq -r .reason "$evidence/summary.json")" = plan_resource_outside_showcase_allowlist ] || fail "extra KVM-token blocker not recorded"
assert_sanitized "$evidence" "$output"
echo "ok - extra KVM tokens remain outside the allowlist"

evidence="${TMP_ROOT}/outside-allowlist"
mkdir "$evidence"
output="${TMP_ROOT}/outside-allowlist.out"
if FAKE_EXTRA_CHANGE=',{"address":"random_id.unrelated","type":"random_id","name":"unrelated","change":{"actions":["create"],"after":{}}}' \
  "$SCRIPT" --evidence-dir "$evidence" "${common[@]}" >"$output" 2>&1; then
  fail "a change outside the unified showcase allowlist must block"
fi
[ "$(jq -r .reason "$evidence/summary.json")" = plan_resource_outside_showcase_allowlist ] || fail "allowlist blocker not recorded"
assert_sanitized "$evidence" "$output"
echo "ok - changes outside the unified showcase allowlist fail closed"

plan_vip_failure() {
  local name=$1 plan_vip=$2 reason=$3
  local evidence="${TMP_ROOT}/${name}" output="${TMP_ROOT}/${name}.out"
  mkdir "$evidence"
  if FAKE_PLAN_AWS_VIP_JSON="$plan_vip" "$SCRIPT" --evidence-dir "$evidence" "${common[@]}" >"$output" 2>&1; then
    fail "${name} plan VIP validation must fail closed"
  fi
  [ "$(jq -r .reason "$evidence/summary.json")" = "$reason" ] || fail "${name} reason not recorded"
  assert_sanitized "$evidence" "$output"
}

plan_vip_failure plan-vip-missing null plan_vip_identity_unavailable
plan_vip_failure plan-vip-malformed '"not-an-ip"' plan_vip_identity_invalid
echo "ok - missing and malformed plan-bound VIP identities fail closed"

plan_listener_failure() {
  local name=$1 listeners=$2
  local evidence="${TMP_ROOT}/${name}" output="${TMP_ROOT}/${name}.out"
  mkdir "$evidence"
  if FAKE_PLAN_SITE_LISTENERS_JSON="$listeners" "$SCRIPT" --evidence-dir "$evidence" "${common[@]}" >"$output" 2>&1; then
    fail "${name} plan listener validation must fail closed"
  fi
  [ "$(jq -r .reason "$evidence/summary.json")" = plan_site_listener_identities_invalid ] || fail "${name} reason not recorded"
  assert_sanitized "$evidence" "$output"
}

plan_listener_failure plan-listeners-missing null
plan_listener_failure plan-listeners-duplicate '{"01":"10.150.11.10","02":"10.150.11.10","03":"10.150.13.10"}'
plan_listener_failure plan-listeners-malformed '{"01":"10.150.11.10","02":"not-an-ip","03":"10.150.13.10"}'
echo "ok - plan-bound listener identities require three distinct site addresses"

evidence="${TMP_ROOT}/matching-origin-override"
mkdir "$evidence"
output="${TMP_ROOT}/matching-origin-override.out"
if FAKE_PLAN_ORIGIN_DNS_NAME=internal.f5-sales-demo.com FAKE_LIVE_ORIGIN_DNS_NAME=internal.f5-sales-demo.com \
  "$SCRIPT" --execute-uat --evidence-dir "$evidence" "${common[@]}" >"$output" 2>&1; then
  fail "non-converged fake topology must stop origin override UAT"
fi
[ "$(jq -r .reason "$evidence/summary.json")" = topology_not_converged ] ||
  fail "matching origin override did not reach topology validation"
assert_sanitized "$evidence" "$output"

evidence="${TMP_ROOT}/mismatched-origin-override"
mkdir "$evidence"
output="${TMP_ROOT}/mismatched-origin-override.out"
if FAKE_PLAN_ORIGIN_DNS_NAME=internal.f5-sales-demo.com FAKE_LIVE_ORIGIN_DNS_NAME=httpbin.org \
  "$SCRIPT" --execute-uat --evidence-dir "$evidence" "${common[@]}" >"$output" 2>&1; then
  fail "plan/live origin mismatch must stop live UAT"
fi
[ "$(jq -r .reason "$evidence/summary.json")" = origin_identity_mismatch ] ||
  fail "plan/live origin mismatch reason not recorded"
assert_sanitized "$evidence" "$output"
echo "ok - live UAT binds an authorized origin to the reviewed plan"

evidence="${TMP_ROOT}/matching-vip-override"
mkdir "$evidence"
output="${TMP_ROOT}/matching-vip-override.out"
if FAKE_PLAN_AWS_VIP_JSON='"203.0.113.10"' FAKE_LIVE_AWS_VIP=203.0.113.10 \
  "$SCRIPT" --execute-uat --evidence-dir "$evidence" "${common[@]}" >"$output" 2>&1; then
  fail "non-converged fake topology must stop live UAT"
fi
[ "$(jq -r .reason "$evidence/summary.json")" = topology_not_converged ] || fail "matching VIP override did not reach topology validation"
assert_sanitized "$evidence" "$output"

evidence="${TMP_ROOT}/mismatched-vip-override"
mkdir "$evidence"
output="${TMP_ROOT}/mismatched-vip-override.out"
if FAKE_PLAN_AWS_VIP_JSON='"203.0.113.10"' FAKE_LIVE_AWS_VIP=198.51.100.10 \
  "$SCRIPT" --execute-uat --evidence-dir "$evidence" "${common[@]}" >"$output" 2>&1; then
  fail "plan/live VIP mismatch must stop live UAT"
fi
[ "$(jq -r .reason "$evidence/summary.json")" = vip_identity_mismatch ] || fail "plan/live VIP mismatch reason not recorded"
assert_sanitized "$evidence" "$output"
echo "ok - live UAT binds an overridden VIP to the reviewed plan"

evidence="${TMP_ROOT}/mismatched-site-listeners"
mkdir "$evidence"
output="${TMP_ROOT}/mismatched-site-listeners.out"
if FAKE_LIVE_SITE_LISTENERS_JSON='{"01":"10.150.11.11","02":"10.150.12.10","03":"10.150.13.10"}' \
  "$SCRIPT" --execute-uat --evidence-dir "$evidence" "${common[@]}" >"$output" 2>&1; then
  fail "plan/live site-listener mismatch must stop live UAT"
fi
[ "$(jq -r .reason "$evidence/summary.json")" = site_listener_identity_mismatch ] || fail "plan/live site-listener mismatch reason not recorded"
assert_sanitized "$evidence" "$output"
echo "ok - live UAT binds all three listener identities to the reviewed plan"

evidence="${TMP_ROOT}/mixed-case-established"
mkdir "$evidence"
output="${TMP_ROOT}/mixed-case-established.out"
if FAKE_TOPOLOGY_CONVERGED=true FAKE_XC_PROTOCOL_STATUS=Established \
  "$SCRIPT" --execute-uat --evidence-dir "$evidence" "${common[@]}" >"$output" 2>&1; then
  fail "fake UAT without a TGW route table identity must stop"
fi
[ "$(jq -r .reason "$evidence/summary.json")" = tgw_route_table_identity_unavailable ] || fail "mixed-case established sessions did not pass peer validation"
assert_sanitized "$evidence" "$output"
echo "ok - XC mixed-case Established status counts toward twelve sessions"

# The live status refresh occurs before Azure creation while the private
# full-showcase tfvars already enable both regions. Execute the actual plan
# wrapper with a fake Terraform command and inspect its exact arguments.
scope_probe="${TMP_ROOT}/uat-scope-probe.sh"
scope_calls="${TMP_ROOT}/uat-scope-calls.txt"
scope_mapping="${TMP_ROOT}/uat-scope-mapping.json"
: >"$scope_mapping"
{
  printf '#!/usr/bin/env bash\nset -euo pipefail\n'
  sed -n '/^tf_plan() {/,/^}/p' "$SCRIPT"
  cat <<'SH'
tf() { printf '%s\n' "$@" >"$SCOPE_CALLS"; }
TFVARS=""
LIFECYCLE_PHASE=configured
MAPPING_FILE=$SCOPE_MAPPING
SOURCE_REPOSITORY=f5-sales-demo/multi-cloud-networking
SOURCE_REF=refs/heads/main
SOURCE_COMMIT_SHA=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
DEPLOYMENT_OWNER_ID=showcase-team
DEPLOYMENT_ACTOR_ID=terraform-cli
tf_plan -refresh-only -out="$SCOPE_PLAN"
SH
} >"$scope_probe"
SCOPE_CALLS="$scope_calls" SCOPE_MAPPING="$scope_mapping" SCOPE_PLAN="${TMP_ROOT}/status.tfplan" \
  bash "$scope_probe"
for region_flag in enable_azure enable_azure_ilb; do
  grep -Fxq -- "-var=${region_flag}=false" "$scope_calls" ||
    fail "AWS UAT refresh-only plan must disable ${region_flag} before Azure build"
done
grep -Fxq -- '-var=kvm_lan_configuration_phase=hardware' "$scope_calls" ||
  fail 'AWS UAT refresh-only plan must retain the KVM hardware stage before LAN configuration'
echo "ok - AWS UAT status refresh stays inside the AWS/KVM stage"

mkdir "$INSIDE_EVIDENCE"
if "$SCRIPT" --evidence-dir "$INSIDE_EVIDENCE" "${common[@]}" >/dev/null 2>&1; then
  fail "repository-local evidence directory must be rejected"
fi
echo "ok - repository-local evidence is rejected"

echo "PASS: AWS SMSv2 UAT preflight shell tests"
