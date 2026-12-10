#!/bin/bash

set -euo pipefail

#readonly ORG='heineken-global'
#readonly SITE='hnk-asset-portal'
#readonly BRANCH='main'

readonly ORG='tuanphan08'
readonly SITE='my-sample-da'
readonly BRANCH='json2html'

readonly CONFIG_URL="https://admin.hlx.page/config/${ORG}/sites/${SITE}/content.json"
readonly OVERLAY_URL="https://json2html.adobeaem.workers.dev/${ORG}/${SITE}/${BRANCH}"
readonly JSON2HTML_CONFIG_URL="https://json2html.adobeaem.workers.dev/config/${ORG}/${SITE}/${BRANCH}"

usage() {
  cat <<'EOF'
Usage: config-site.sh --get|--add|--remove [ 'Bearer TOKEN' ]
       config-site.sh --preview|--publish|--unpreview|--unpublish [ 'Bearer TOKEN' ]
       config-site.sh --get-json2html-config [ 'Bearer TOKEN' ]
       config-site.sh --add-json2html-config <file> [ 'Bearer TOKEN' ]
       config-site.sh --remove-json2html-config <path> [ 'Bearer TOKEN' ]

  --get                         Print the current AEM content configuration.
  --add                         Preview and confirm adding the JSON2HTML overlay.
  --remove                      Preview and confirm removing the JSON2HTML overlay.
  --preview                     Derive collection pages and confirm AEM Preview.
  --publish                     Derive collection pages and confirm AEM Publish.
  --unpreview                   Derive collection pages and confirm deleting previews.
  --unpublish                   Derive collection pages and confirm deleting live content.
  --get-json2html-config         Print the saved JSON2HTML configuration array.
  --add-json2html-config FILE    Preview and confirm replacing that array from a file.
  --remove-json2html-config PATH Preview and confirm removing one exact path rule.
  --help                        Show this help.

Set AUTH_TOKEN to the complete 'Bearer TOKEN' value, or supply it as an
argument. It is sent unchanged in the Authorization header. Configuration changes
require config:read/write; preview requires preview:read/write; publishing
requires live:read/write.
Unpreview requires preview:read/delete; unpublish requires live:read/delete.
Deleting content whose source still exists may also require the corresponding
preview:delete-forced or live:delete-forced permission.
Requires curl and jq. Configuration JSON is written to stdout; status goes
to stderr. A different existing overlay is never overwritten or removed.
Changes require an interactive terminal. A dry-run diff (site changes/removal) or
payload (JSON2HTML uploads) is shown before confirmation. Only y or yes
applies changes; the default is no. Site changes and rule removal require diff.
Rule removal refuses duplicate path matches or removal of the last rule.
JSON2HTML reads on non-main branches may fall back to the main configuration.
All four page actions derive pages from static HTTPS collection endpoints with
arrayKey, pathKey, and path rules. Configured source headers are used, but
AUTH_TOKEN is never forwarded to the hosted JSON endpoint. Dynamic endpoints,
pathRegex rules, and forwardHeaders are not supported for page enumeration.
Publish does not automatically preview pages first. Successful page operations
are checked through AEM status and persisted Markdown. Batches are not atomic:
if one page fails, earlier page operations are not rolled back.
Unpreview removes only preview content; unpublish removes only published content.
Neither removes the hosted JSON, GitHub template, or JSON2HTML configuration.
EOF
}

fail() {
  printf 'Error: %s\n' "$1" >&2
  exit 1
}

action=''
config_file=''
rule_path=''
auth_token="${AUTH_TOKEN:-}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --get|--add|--remove|--get-json2html-config|--preview|--publish|--unpreview|--unpublish)
      [[ -z "$action" ]] || fail 'Choose exactly one action.'
      action="${1#--}"
      ;;
    --add-json2html-config)
      [[ -z "$action" ]] || fail 'Choose exactly one action.'
      [[ $# -ge 2 && "$2" != --* ]] || fail '--add-json2html-config requires a configuration file.'
      action='add-json2html-config'
      config_file="$2"
      shift
      ;;
    --remove-json2html-config)
      [[ -z "$action" ]] || fail 'Choose exactly one action.'
      [[ $# -ge 2 && "$2" == /* ]] || fail '--remove-json2html-config requires an exact configured path starting with /.'
      action='remove-json2html-config'
      rule_path="$2"
      shift
      ;;
    'Bearer '*)
      [[ -z "$auth_token" ]] || fail 'Supply AUTH_TOKEN or a Bearer token argument, not both.'
      auth_token="$1"
      ;;
    --help|-h)
      usage
      exit 0
      ;;
    *)
      fail "Unexpected argument. Use --help and quote the full 'Bearer TOKEN' value."
      ;;
  esac
  shift
done

[[ -n "$action" ]] || fail 'An action is required. Use --help for usage.'
[[ -n "$auth_token" ]] || fail "Set AUTH_TOKEN to 'Bearer TOKEN' or supply a quoted token argument."
[[ "$auth_token" == 'Bearer '* ]] || fail "AUTH_TOKEN must start with 'Bearer ' followed by a token."
token="${auth_token#Bearer }"
[[ -n "$token" && "$token" != *[[:space:]]* ]] \
  || fail 'The Bearer token must be nonempty and contain no whitespace.'

for dependency in curl jq; do
  command -v "$dependency" >/dev/null 2>&1 || fail "Missing dependency: $dependency."
done

request_url="$CONFIG_URL"
request_service='AEM'
if [[ "$action" == *-json2html-config || "$action" == 'preview' || "$action" == 'publish' ||
      "$action" == 'unpreview' || "$action" == 'unpublish' ]]; then
  request_url="$JSON2HTML_CONFIG_URL"
  request_service='JSON2HTML'
fi
if [[ "$action" == 'add-json2html-config' ]]; then
  [[ -f "$config_file" && -r "$config_file" ]] || fail 'The JSON2HTML configuration file must exist and be readable.'
fi

umask 077
work_dir="$(mktemp -d "${TMPDIR:-/tmp}/config-site.XXXXXX")"
current="$work_dir/current.json"
updated="$work_dir/updated.json"
response="$work_dir/response.json"
verified="$work_dir/verified.json"
before_preview="$work_dir/before-preview.json"
after_preview="$work_dir/after-preview.json"
rules_file="$work_dir/rules.jsonl"
rule_file="$work_dir/rule.json"
source_file="$work_dir/source.json"
source_headers="$work_dir/source-headers.txt"
page_items="$work_dir/page-items.jsonl"
pages_file="$work_dir/pages.json"
plan_file="$work_dir/plan.json"

cleanup() {
  rm -f "$current" "$updated" "$response" "$verified" "$before_preview" "$after_preview"
  rm -f "$rules_file" "$rule_file" "$source_file" "$source_headers" "$page_items" "$pages_file" "$plan_file"
  rmdir "$work_dir"
}

trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

request() {
  local method="$1"
  local output="$2"
  shift 2

  if ! curl --fail-with-body --silent --show-error \
    --request "$method" \
    --header "Authorization: $auth_token" \
    --header 'Accept: application/json' \
    --output "$output" \
    "$@" "$request_url"; then
    printf 'Error: %s %s request failed.\n' "$request_service" "$method" >&2
    if [[ -s "$output" ]]; then
      cat "$output" >&2
      printf '\n' >&2
    fi
    return 1
  fi
}

request_absent_content() {
  local status
  if ! status="$(curl --silent --show-error \
    --request GET \
    --header "Authorization: $auth_token" \
    --header 'Accept: text/markdown' \
    --output "$source_file" \
    --write-out '%{http_code}' "$request_url")"; then
    printf 'Error: AEM GET failed while checking deleted content.\n' >&2
    return 1
  fi
  if [[ "$status" != '404' ]]; then
    printf 'Error: expected HTTP 404 for deleted content, received HTTP %s.\n' "$status" >&2
    if [[ -s "$source_file" ]]; then
      cat "$source_file" >&2
      printf '\n' >&2
    fi
    return 1
  fi
}

confirm_change() {
  [[ -t 0 ]] || fail 'Interactive confirmation is required. No changes were sent.'
  printf '\nApply this change? Type y or yes to proceed [y/N]: ' >&2
  local confirmation=''
  if ! IFS= read -r confirmation; then
    fail 'No confirmation received. No changes were sent.'
  fi
  case "$confirmation" in
    [yY]|[yY][eE][sS])
      ;;
    *)
      printf 'Cancelled; no changes were sent.\n' >&2
      exit 1
      ;;
  esac
}

show_config_diff() {
  command -v diff >/dev/null 2>&1 || fail 'Missing dependency: diff.'
  jq -S . "$current" > "$before_preview"
  jq -S . "$updated" > "$after_preview"
  printf 'Dry run: --%s would POST this configuration change to %s\n' \
    "$action" "$request_url" >&2
  local diff_status=0
  diff -u "$before_preview" "$after_preview" >&2 || diff_status=$?
  [[ "$diff_status" -le 1 ]] || fail 'Could not display the dry-run diff. No changes were sent.'
}

validate_json2html_config() {
  jq -e -s 'length == 1 and (.[0] | type == "array" and all(.[]; type == "object"))' "$1" >/dev/null \
    || fail 'JSON2HTML did not return a configuration array of objects.'
}

validate_content() {
  jq -e 'type == "object" and (.source | type == "object")' "$1" >/dev/null \
    || fail 'AEM did not return a content configuration containing a source object.'
}

has_our_overlay() {
  jq -e --arg url "$OVERLAY_URL" \
    '.overlay.url == $url and .overlay.type == "markup"' "$1" >/dev/null
}

if [[ "$action" == 'preview' || "$action" == 'publish' ||
      "$action" == 'unpreview' || "$action" == 'unpublish' ]]; then
  request GET "$current"
  validate_json2html_config "$current"
  jq -e 'length > 0' "$current" >/dev/null || fail 'No JSON2HTML rules are configured.'
  jq -c '.[]' "$current" > "$rules_file"
  : > "$page_items"

  while IFS= read -r rule; do
    printf '%s\n' "$rule" > "$rule_file"
    jq -e '
      (.endpoint | type == "string" and startswith("https://") and (contains("{{") | not)) and
      (.arrayKey | type == "string" and length > 0) and
      (.pathKey | type == "string" and length > 0) and
      (.path | type == "string" and startswith("/")) and
      (.pathRegex == null) and
      ((.forwardHeaders // []) | type == "array" and length == 0) and
      ((.headers // {}) | type == "object" and
        all(to_entries[];
          (.key | test("^[A-Za-z0-9-]+$")) and
          (.value | type == "string" and (test("[\\r\\n]") | not))))
    ' "$rule_file" >/dev/null \
      || fail 'Page enumeration requires static HTTPS endpoints, arrayKey/pathKey, path rules, and valid source headers; pathRegex/forwardHeaders are unsupported.'

    endpoint="$(jq -r '.endpoint' "$rule_file")"
    jq -r '(.headers // {}) | to_entries[] | "\(.key): \(.value)"' "$rule_file" > "$source_headers"
    source_args=(--header 'Accept: application/json')
    while IFS= read -r header; do
      source_args+=(--header "$header")
    done < "$source_headers"
    : > "$source_file"
    if ! curl --fail-with-body --silent --show-error \
      "${source_args[@]}" --output "$source_file" "$endpoint"; then
      printf 'Error: hosted JSON GET failed.\n' >&2
      if [[ -s "$source_file" ]]; then
        cat "$source_file" >&2
        printf '\n' >&2
      fi
      fail 'Could not derive pages. No page operations were sent.'
    fi

    jq -e -s --slurpfile rule "$rule_file" '
      if length != 1 then error("Expected one hosted JSON document.")
      else
        .[0] | getpath($rule[0].arrayKey | split(".")) |
        if type != "array" then error("arrayKey did not resolve to an array.")
        else
          map(getpath($rule[0].pathKey | split("."))) |
          if all(.[]; type == "string" and
            test("^/[A-Za-z0-9/_.-]*$") and
            (contains("//") | not) and (endswith(".html") | not) and
            (split("/") | all(.[]; . != "." and . != "..")))
          then map(select(
            if $rule[0].exactMatch then . == $rule[0].path
            else startswith($rule[0].path) end))
          else error("pathKey must contain safe, root-relative EDS page paths without .html.")
          end
        end
      end
    ' "$source_file" > "$updated" \
      || fail 'Could not derive valid page paths from the hosted JSON. No page operations were sent.'
    jq -c '.[]' "$updated" >> "$page_items"
  done < "$rules_file"

  jq -s 'unique' "$page_items" > "$pages_file"
  jq -e 'length > 0' "$pages_file" >/dev/null || fail 'No hosted page paths match the configured rules.'
  partition='preview'
  origin_suffix='page'
  page_method='POST'
  expected_status=200
  if [[ "$action" == 'publish' || "$action" == 'unpublish' ]]; then
    partition='live'
    origin_suffix='live'
  fi
  if [[ "$action" == 'unpreview' || "$action" == 'unpublish' ]]; then
    page_method='DELETE'
    expected_status=404
  fi
  page_api="https://admin.hlx.page/${partition}/${ORG}/${SITE}/${BRANCH}"
  page_origin="https://${BRANCH}--${SITE}--${ORG}.aem.${origin_suffix}"
  jq -n --arg action "$action" --arg method "$page_method" --arg api "$page_api" --arg origin "$page_origin" \
    --slurpfile pages "$pages_file" \
    '{action: $action, pages: [$pages[0][] | {path: ., request: ($method + " " + $api + .), url: ($origin + .)}]}' > "$plan_file"
  printf 'Dry run: --%s would perform these AEM page operations:\n' "$action" >&2
  cat "$plan_file" >&2
  if [[ "$page_method" == 'DELETE' ]]; then
    printf 'This deletes %s content for every listed page; the other partition is unchanged.\n' "$partition" >&2
  fi
  confirm_change

  request GET "$verified"
  validate_json2html_config "$verified"
  jq -e --slurpfile original "$current" '. == $original[0]' "$verified" >/dev/null \
    || fail 'The JSON2HTML configuration changed while awaiting confirmation. No page operations were sent.'

  jq -r '.[]' "$pages_file" > "$page_items"
  request_service='AEM'
  completed=0
  while IFS= read -r page; do
    request_url="${page_api}${page}"
    if ! request "$page_method" "$response" || ! request GET "$verified"; then
      fail "--${action} failed for ${page} after ${completed} verified pages. Earlier operations are not rolled back."
    fi
    jq -e --arg page "$page" --arg partition "$partition" --argjson status "$expected_status" '
      .webPath == $page and .[$partition].status == $status and
      (.resourcePath | type == "string" and startswith("/") and endswith(".md"))
    ' "$verified" >/dev/null \
      || fail "AEM did not confirm expected ${partition} status ${expected_status} for ${page}; ${completed} pages verified so far."
    resource_path="$(jq -r '.resourcePath' "$verified")"
    request_url="${page_api}${resource_path}"
    if [[ "$page_method" == 'DELETE' ]]; then
      if ! request_absent_content; then
        fail "Could not verify deleted content for ${page}; ${completed} pages verified so far."
      fi
    else
      if ! request GET "$source_file"; then
        fail "Could not read persisted content for ${page}; ${completed} pages verified so far."
      fi
      [[ -s "$source_file" ]] || fail "Persisted content is empty for ${page}; ${completed} pages verified so far."
    fi
    completed=$((completed + 1))
    printf '%s verified: %s\n' "$action" "${page_origin}${page}" >&2
  done < "$page_items"
  printf 'Completed --%s for %s pages; persisted content verified.\n' "$action" "$completed" >&2
  cat "$plan_file"
  exit 0
fi

if [[ "$action" == 'add-json2html-config' ]]; then
  jq -e -s '
    if length == 1 and (.[0] |
      type == "array" and length > 0 and
      all(.[]; type == "object" and
        ((.path | type == "string" and startswith("/") and length > 0) or
          (.pathRegex | type == "string" and length > 0)) and
        (.endpoint | type == "string" and length > 0)))
    then .[0]
    else error("Expected one nonempty array of configuration objects with path or pathRegex, and endpoint strings.")
    end
  ' "$config_file" > "$updated" \
    || fail 'Invalid JSON2HTML configuration. No changes were sent.'

  printf 'Dry run: --add-json2html-config would POST application/json to %s\nPayload:\n' \
    "$request_url" >&2
  cat "$updated" >&2
  confirm_change
  request POST "$response" \
    --header 'Content-Type: application/json' \
    --data-binary "@$updated"
  printf 'JSON2HTML configuration POST succeeded.\n' >&2
  cat "$response"
  exit 0
fi

if [[ "$action" == 'get-json2html-config' || "$action" == 'remove-json2html-config' ]]; then
  request GET "$current"
  validate_json2html_config "$current"

  if [[ "$action" == 'get-json2html-config' ]]; then
    jq . "$current"
    exit 0
  fi

  match_count="$(jq --arg path "$rule_path" '[.[] | select(.path == $path)] | length' "$current")"
  [[ "$match_count" -gt 0 ]] || fail 'No rule has that exact path. Inspect the saved array with --get-json2html-config.'
  [[ "$match_count" -eq 1 ]] || fail 'Multiple rules have that path; refusing an ambiguous removal.'
  jq -e 'length > 1' "$current" >/dev/null \
    || fail 'Cannot remove the last rule: JSON2HTML rejects an empty configuration array.'
  jq --arg path "$rule_path" 'map(select(.path != $path))' "$current" > "$updated"

  show_config_diff
  confirm_change

  request GET "$verified"
  validate_json2html_config "$verified"
  jq -e --slurpfile original "$current" '. == $original[0]' "$verified" >/dev/null \
    || fail 'The JSON2HTML configuration changed while awaiting confirmation. No changes were sent; run the action again.'

  request POST "$response" \
    --header 'Content-Type: application/json' \
    --data-binary "@$updated"
  request GET "$verified"
  validate_json2html_config "$verified"
  jq -e --slurpfile expected "$updated" '. == $expected[0]' "$verified" >/dev/null \
    || fail 'Removal was sent, but read-back verification did not match. Inspect with --get-json2html-config.'

  printf 'JSON2HTML rule removal completed and verified.\n' >&2
  jq . "$verified"
  exit 0
fi

request GET "$current"
validate_content "$current"

case "$action" in
  get)
    jq . "$current"
    exit 0
    ;;
  add)
    if jq -e '.overlay != null' "$current" >/dev/null; then
      if has_our_overlay "$current"; then
        printf 'The JSON2HTML overlay is already configured.\n' >&2
        jq . "$current"
        exit 0
      fi
      fail 'A different overlay is configured. Review it with --get before making changes.'
    fi
    jq --arg url "$OVERLAY_URL" \
      '.overlay = {url: $url, type: "markup"}' "$current" > "$updated"
    ;;
  remove)
    if ! jq -e '.overlay != null' "$current" >/dev/null; then
      printf 'No overlay is configured.\n' >&2
      jq . "$current"
      exit 0
    fi
    has_our_overlay "$current" \
      || fail 'A different overlay is configured; refusing to remove it.'
    jq 'del(.overlay)' "$current" > "$updated"
    ;;
esac

show_config_diff
confirm_change

request GET "$verified"
validate_content "$verified"
jq -e --slurpfile original "$current" '. == $original[0]' "$verified" >/dev/null \
  || fail 'The configuration changed while awaiting confirmation. No changes were sent; run the action again.'

request POST "$response" \
  --header 'Content-Type: application/json' \
  --data-binary "@$updated"
request GET "$verified"
validate_content "$verified"

jq -e --slurpfile expected "$updated" '. == $expected[0]' "$verified" >/dev/null \
  || fail 'The update was sent, but read-back verification did not match. Inspect with --get.'

printf 'Overlay action --%s completed and verified.\n' "$action" >&2
jq . "$verified"
