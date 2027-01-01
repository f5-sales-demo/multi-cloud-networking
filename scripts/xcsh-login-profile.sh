#!/usr/bin/env bash
# Resolve the selected F5 login profile without writing its credentials to disk.
resolve_xc_login_profile() {
  local selector=$1 profile
  API_URL=${XCSH_API_URL:-}
  API_TOKEN=${XCSH_API_TOKEN:-}
  if [ -n "$API_URL" ] && [ -n "$API_TOKEN" ]; then
    return 0
  fi
  # Resolve the endpoint and token as a pair, so credentials stay with their origin.
  [ -z "$API_URL" ] && [ -z "$API_TOKEN" ] || return 1
  case "$selector" in
  "" | -*) return 1 ;;
  esac
  command -v xcsh >/dev/null 2>&1 || return 1
  profile=$(xcsh login export "$selector" --include-token 2>/dev/null |
    jq -ec 'select(.tokensMasked == false) | .profiles | select(length == 1) | .[0]') || return 1
  API_URL=$(jq -er '.apiUrl | strings | select(length > 0 and (test("[\r\n]") | not))' <<<"$profile") || return 1
  API_TOKEN=$(jq -er '.apiToken | strings | select(length > 0 and (test("[\r\n]") | not))' <<<"$profile") || return 1
}
