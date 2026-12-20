#!/bin/bash
set -euo pipefail

# PreToolUse guard for Write|Edit|NotebookEdit.
# Denies path traversal, sensitive files, and system paths using the
# PreToolUse permissionDecision contract ("deny" rejects only this tool call).
# Silent on success so normal writes add no transcript noise.
#
# Both the path as given and the path after following symlinks are checked:
# the first alone misses a link into /etc, the second alone misses a sensitive
# name that links somewhere harmless. Blocking rules ignore case, because
# macOS filesystems usually do; exemptions match case exactly.

# Fail open without jq: never break sessions over a missing dependency.
command -v jq &>/dev/null || exit 0

input=$(cat)
# Write and Edit send file_path, NotebookEdit sends notebook_path.
file_path=$(jq -r '.tool_input | .file_path // .notebook_path // ""' <<<"$input" 2>/dev/null || echo "")
[[ -z "$file_path" ]] && exit 0

deny() {
  jq -cn --arg reason "$1" \
    '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: $reason}}'
  exit 0
}

lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }

# Print the absolute path with every symlink followed. Works on files and
# directories that do not exist yet, which BSD realpath does not.
# Returns 1 on a symlink loop.
resolve() {
  local rest="$1" out="" part target links=0
  while [[ -n "$rest" ]]; do
    part="${rest%%/*}"
    if [[ "$rest" == */* ]]; then rest="${rest#*/}"; else rest=""; fi
    case "$part" in
      ''|.) continue ;;
      ..) out="${out%/*}"; continue ;;
    esac
    if [[ -L "$out/$part" ]]; then
      links=$((links + 1))
      [[ "$links" -gt 40 ]] && return 1
      target=$(readlink "$out/$part") || return 1
      [[ "$target" == /* ]] && out=""
      rest="$target/$rest"
    else
      out="$out/$part"
    fi
  done
  printf '%s' "${out:-/}"
}

# One spelling for paths macOS exposes twice: the data volume mounted at
# /System/Volumes/Data holds /Users, /home, /private and more, and /private
# holds /etc, /var and /tmp. The result is checked again, so the second
# spelling of /etc is still denied.
canonical() {
  local path="$1"
  case "$path" in /System/Volumes/Data/*) path="${path#/System/Volumes/Data}" ;; esac
  case "$(lower "$path")" in
    /private/etc|/private/etc/*|/private/var|/private/var/*|/private/tmp|/private/tmp/*)
      path="${path:8}" ;;
  esac
  printf '%s' "$path"
}

is_sensitive() {
  local base path
  path=$(lower "$1")
  base=$(basename -- "$path")
  # Git runs commands from both, including those of submodules and worktrees.
  case "$path" in
    */.git/config|*/.git/*/config|*/.git/config.worktree|*/.git/*/config.worktree|*/.git/hooks/*|*/.git/*/hooks/*)
      return 0 ;;
  esac
  # Templates and source modules hold no secrets. Keep both lists short and
  # tied to these names: `.env.local`, `credentials.json` and `secrets.sh` do.
  case "$base" in
    .env.example|.env.sample|.env.template|.env.dist|\
    .env.*.example|.env.*.sample|.env.*.template|.env.*.dist|\
    credentials.*.example|credentials.*.sample|credentials.*.template|credentials.*.dist|\
    secrets.*.example|secrets.*.sample|secrets.*.template|secrets.*.dist)
      return 1 ;;
    credentials.*|secrets.*)
      case "${base##*.}" in
        py|pyi|js|jsx|mjs|cjs|ts|tsx|go|rs|java|kt|rb|php|cs|c|h|cc|cpp|hpp|swift|scala) return 1 ;;
      esac ;;
  esac
  case "$base" in
    .env|.env.*|*.env|*.pem|*.key|id_rsa*|id_ed25519*|credentials|credentials.*|*.credentials|secrets.*|*.secret|*.secrets|\
    .envrc|*.p12|*.pfx|.netrc|authorized_keys|service-account.json|service_account.json)
      return 0 ;;
  esac
  return 1
}

# Some projects really live under a system prefix (containers, web roots).
# Only the open project's own tree is exempt, and only in these locations.
in_system_project() {
  local root
  for root in "$project_raw" "$project_real"; do
    case "$root/" in
      /usr/src/*|/usr/local/src/*|/var/www/*)
        [[ "$1/" == "$root"/* ]] && return 0 ;;
    esac
  done
  return 1
}

is_system() {
  local path
  path=$(canonical "$1")
  # macOS $TMPDIR lives under /var/folders; temp files are not system writes.
  case "$path" in /var/folders/*|/var/tmp/*) return 1 ;; esac
  # Where /home, /srv, /mnt and /opt really are on Fedora Atomic, and /home on
  # FreeBSD. Every write in a project there resolves to one of these.
  case "$path" in /var/home/*|/var/srv/*|/var/mnt/*|/var/opt/*|/usr/home/*) return 1 ;; esac
  in_system_project "$path" && return 1
  case "$(lower "$path")/" in
    /etc/*|/usr/*|/bin/*|/sbin/*|/var/*|/root/*|/system/*|/library/*) return 0 ;;
  esac
  return 1
}

# Path traversal: a ".." path segment, not any filename containing "..".
if [[ "/$file_path/" == *"/../"* ]]; then
  deny "Path traversal detected in $file_path — use a normalized path"
fi

if [[ "$file_path" != /* ]]; then
  cwd=$(jq -r '.cwd // ""' <<<"$input" 2>/dev/null || echo "")
  file_path="${cwd:-$PWD}/$file_path"
fi
real_path=$(resolve "$file_path") || deny "Refusing to write through a symlink loop: $file_path"

project_raw="${CLAUDE_PROJECT_DIR:-}"
project_raw="${project_raw%/}"
project_real=""
if [[ -n "$project_raw" ]]; then
  project_real=$(canonical "$(resolve "$project_raw" || true)")
fi

via=""
[[ "$real_path" != "$file_path" ]] && via=" (resolves to $real_path)"

if is_sensitive "$file_path" || is_sensitive "$real_path"; then
  deny "Refusing to write sensitive file: $file_path$via"
fi
if is_system "$file_path" || is_system "$real_path"; then
  deny "Refusing to write system path: $file_path$via"
fi

exit 0
