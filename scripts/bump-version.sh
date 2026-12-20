#!/usr/bin/env bash
#
# bump-version.sh - Bump semantic version, update plugin files, and generate changelog
#
set -euo pipefail

# Trap cleanup for temp files
TEMP_FILES=()
cleanup() {
    if [[ ${#TEMP_FILES[@]} -gt 0 ]]; then
        # No test before rm: a false one as the last command would make a good run exit 1
        rm -f "${TEMP_FILES[@]}"
    fi
}
trap cleanup EXIT

# Resolve plugin root directory
PLUGIN_ROOT="$(cd "$(dirname "$0")/.." && pwd)"

# Default variables
BUMP_TYPE="patch"
COMMIT_CHANGES=false
DRY_RUN=false

# Print usage information
print_usage() {
    cat <<EOF
Usage: $(basename "$0") [OPTIONS]

Bump semantic version, update plugin files, and generate changelog entries.

OPTIONS:
    --major         Bump major version (X+1.0.0)
    --minor         Bump minor version (X.Y+1.0)
    --patch         Bump patch version (X.Y.Z+1) [DEFAULT]
    --commit        Git commit and tag after bumping
    --dry-run       Show what would happen without modifying files
    -h, --help      Show this help message

EXAMPLES:
    $(basename "$0") --patch                 # Bump patch version (1.0.0 -> 1.0.1)
    $(basename "$0") --minor --commit        # Bump minor and commit (1.0.0 -> 1.1.0)
    $(basename "$0") --major --dry-run       # Preview major bump (1.0.0 -> 2.0.0)

FILES UPDATED:
    - .claude-plugin/plugin.json             # "version" field
    - .claude-plugin/marketplace.json        # agent-flow entry "version"
    - docs/index.md                          # **Version** line
    - docs/slides/agent-flow-introduction.html  # footer wordmark
    - CHANGELOG.md                           # New version section

CHANGELOG GENERATION:
    - Lists commits since the commit that set the current version, without merges
    - Categorizes by conventional commit type (feat, fix, other)
    - Generates dated changelog section with grouped changes
EOF
}

# Parse arguments
while [[ $# -gt 0 ]]; do
    case "$1" in
        --major)
            BUMP_TYPE="major"
            shift
            ;;
        --minor)
            BUMP_TYPE="minor"
            shift
            ;;
        --patch)
            BUMP_TYPE="patch"
            shift
            ;;
        --commit)
            COMMIT_CHANGES=true
            shift
            ;;
        --dry-run)
            DRY_RUN=true
            shift
            ;;
        -h|--help)
            print_usage
            exit 0
            ;;
        *)
            echo "Error: Unknown option: $1" >&2
            print_usage
            exit 1
            ;;
    esac
done

# Dependency checks
if ! command -v jq &>/dev/null; then
    echo "Error: jq is required but not installed" >&2
    echo "Install with: brew install jq" >&2
    exit 1
fi

if ! command -v git &>/dev/null; then
    echo "Error: git is required but not installed" >&2
    exit 1
fi

# Read current version from plugin.json
PLUGIN_JSON="$PLUGIN_ROOT/.claude-plugin/plugin.json"
if [[ ! -f "$PLUGIN_JSON" ]]; then
    echo "Error: plugin.json not found at $PLUGIN_JSON" >&2
    exit 1
fi

CURRENT_VERSION=$(jq -r '.version' "$PLUGIN_JSON")
if [[ -z "$CURRENT_VERSION" || "$CURRENT_VERSION" == "null" ]]; then
    echo "Error: Could not read version from plugin.json" >&2
    exit 1
fi

# Validate version format (X.Y.Z)
if ! [[ "$CURRENT_VERSION" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)$ ]]; then
    echo "Error: Invalid version format: $CURRENT_VERSION (expected X.Y.Z)" >&2
    exit 1
fi

# Split version components
MAJOR="${BASH_REMATCH[1]}"
MINOR="${BASH_REMATCH[2]}"
PATCH="${BASH_REMATCH[3]}"

# Compute new version based on bump type
case "$BUMP_TYPE" in
    major)
        NEW_VERSION="$((MAJOR + 1)).0.0"
        ;;
    minor)
        NEW_VERSION="$MAJOR.$((MINOR + 1)).0"
        ;;
    patch)
        NEW_VERSION="$MAJOR.$MINOR.$((PATCH + 1))"
        ;;
esac

echo "Version bump: $CURRENT_VERSION -> $NEW_VERSION ($BUMP_TYPE)"

# Changelog range, worked out before any file changes so that a failure leaves nothing half-bumped.
# Start at the commit that released the version in HEAD, not at the last tag: some
# releases were never tagged, and their entries would be listed a second time.
# HEAD's version, because plugin.json on disk may hold an uncommitted bump.
MANIFEST=".claude-plugin/plugin.json"
RELEASED_VERSION=$(git -C "$PLUGIN_ROOT" show "HEAD:$MANIFEST" | jq -r '.version')
RELEASE_COMMIT=$(git -C "$PLUGIN_ROOT" log -1 --format=%H -S"\"version\": \"$RELEASED_VERSION\"" -- "$MANIFEST")
if [[ -z "$RELEASE_COMMIT" ]]; then
    echo "Error: cannot find the commit that set version $RELEASED_VERSION in $MANIFEST" >&2
    exit 1
fi
COMMITS=$(git -C "$PLUGIN_ROOT" log --no-merges --format="%s" "$RELEASE_COMMIT..HEAD")

# Dry-run gate
if [[ "$DRY_RUN" == true ]]; then
    echo ""
    echo "DRY RUN - No files will be modified"
    echo ""
    echo "Would update:"
    echo "  - $PLUGIN_JSON"
    echo "  - $PLUGIN_ROOT/.claude-plugin/marketplace.json"
    echo "  - $PLUGIN_ROOT/docs/index.md"
    echo "  - $PLUGIN_ROOT/docs/slides/agent-flow-introduction.html"
    echo "  - $PLUGIN_ROOT/CHANGELOG.md"
    echo ""
    echo "Commits for the changelog (since $RELEASED_VERSION, ${RELEASE_COMMIT:0:7}):"
    [[ -z "$COMMITS" ]] || sed 's/^/  - /' <<< "$COMMITS"
    if [[ "$COMMIT_CHANGES" == true ]]; then
        echo ""
        echo "Would create git commit and tag: v$NEW_VERSION"
    fi
    exit 0
fi

# Update plugin.json using jq + temp file (atomic write)
echo "Updating $PLUGIN_JSON..."
TEMP_PLUGIN_JSON=$(mktemp)
TEMP_FILES+=("$TEMP_PLUGIN_JSON")
jq --arg version "$NEW_VERSION" '.version = $version' "$PLUGIN_JSON" > "$TEMP_PLUGIN_JSON"
mv "$TEMP_PLUGIN_JSON" "$PLUGIN_JSON"

# Keep marketplace.json's agent-flow entry in lockstep (it drifted to 1.6.2
# while plugin.json reached 1.9.0 because only plugin.json was bumped).
MARKETPLACE_JSON="$PLUGIN_ROOT/.claude-plugin/marketplace.json"
if [[ -f "$MARKETPLACE_JSON" ]]; then
    echo "Updating $MARKETPLACE_JSON..."
    TEMP_MARKETPLACE_JSON=$(mktemp)
    TEMP_FILES+=("$TEMP_MARKETPLACE_JSON")
    jq --arg version "$NEW_VERSION" \
        '(.plugins[] | select(.name == "agent-flow") | .version) = $version' \
        "$MARKETPLACE_JSON" > "$TEMP_MARKETPLACE_JSON"
    mv "$TEMP_MARKETPLACE_JSON" "$MARKETPLACE_JSON"
fi

# Update docs/index.md using temp file approach
INDEX_MD="$PLUGIN_ROOT/docs/index.md"
if [[ -f "$INDEX_MD" ]]; then
    echo "Updating $INDEX_MD..."
    TEMP_INDEX_MD=$(mktemp)
    TEMP_FILES+=("$TEMP_INDEX_MD")
    sed "s/^\*\*Version\*\*: .*/\*\*Version\*\*: $NEW_VERSION/" "$INDEX_MD" > "$TEMP_INDEX_MD"
    mv "$TEMP_INDEX_MD" "$INDEX_MD"
else
    echo "Warning: docs/index.md not found, skipping" >&2
fi

# The slide deck's footer wordmark carries the version too (it drifted to v1.0
# when only the files above were bumped).
SLIDES_HTML="$PLUGIN_ROOT/docs/slides/agent-flow-introduction.html"
if [[ -f "$SLIDES_HTML" ]]; then
    echo "Updating $SLIDES_HTML..."
    TEMP_SLIDES=$(mktemp)
    TEMP_FILES+=("$TEMP_SLIDES")
    sed "s/Agent-Flow · v[0-9][0-9.]*</Agent-Flow · v$NEW_VERSION</" "$SLIDES_HTML" > "$TEMP_SLIDES"
    mv "$TEMP_SLIDES" "$SLIDES_HTML"
fi

# Generate changelog entry from git log
echo "Generating changelog entry..."

# Categorize commits
ADDED_ITEMS=()
FIXED_ITEMS=()
CHANGED_ITEMS=()

while IFS= read -r commit_msg; do
    [[ -z "$commit_msg" ]] && continue

    # Check for conventional commit prefixes
    if [[ "$commit_msg" =~ ^feat:\ (.+)$ ]] || [[ "$commit_msg" =~ ^feat\(.+\):\ (.+)$ ]]; then
        ADDED_ITEMS+=("${BASH_REMATCH[1]}")
    elif [[ "$commit_msg" =~ ^fix:\ (.+)$ ]] || [[ "$commit_msg" =~ ^fix\(.+\):\ (.+)$ ]]; then
        FIXED_ITEMS+=("${BASH_REMATCH[1]}")
    else
        # Strip any conventional commit prefix for "Changed" category
        if [[ "$commit_msg" =~ ^[a-z]+(\(.+\))?:\ (.+)$ ]]; then
            CHANGED_ITEMS+=("${BASH_REMATCH[2]}")
        else
            CHANGED_ITEMS+=("$commit_msg")
        fi
    fi
done <<< "$COMMITS"

# Build changelog section
CHANGELOG_DATE=$(date +%Y-%m-%d)
CHANGELOG_SECTION="## [$NEW_VERSION] - $CHANGELOG_DATE"

# Add categorized items
if [[ ${#ADDED_ITEMS[@]} -gt 0 ]]; then
    CHANGELOG_SECTION+="\n\n### Added\n"
    for item in "${ADDED_ITEMS[@]}"; do
        CHANGELOG_SECTION+="\n- $item"
    done
fi

if [[ ${#FIXED_ITEMS[@]} -gt 0 ]]; then
    CHANGELOG_SECTION+="\n\n### Fixed\n"
    for item in "${FIXED_ITEMS[@]}"; do
        CHANGELOG_SECTION+="\n- $item"
    done
fi

if [[ ${#CHANGED_ITEMS[@]} -gt 0 ]]; then
    CHANGELOG_SECTION+="\n\n### Changed\n"
    for item in "${CHANGED_ITEMS[@]}"; do
        CHANGELOG_SECTION+="\n- $item"
    done
fi

# Handle CHANGELOG.md creation or update
CHANGELOG_MD="$PLUGIN_ROOT/CHANGELOG.md"

if [[ ! -f "$CHANGELOG_MD" ]]; then
    # Create new CHANGELOG.md with standard header
    echo "Creating $CHANGELOG_MD..."
    cat > "$CHANGELOG_MD" <<'CHANGELOG_HEADER'
# Changelog

All notable changes to the Agent Flow plugin will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

CHANGELOG_HEADER
    echo -e "\n$CHANGELOG_SECTION" >> "$CHANGELOG_MD"
else
    # Prepend new section after the header (after line 6)
    echo "Updating $CHANGELOG_MD..."
    TEMP_CHANGELOG=$(mktemp)
    TEMP_FILES+=("$TEMP_CHANGELOG")

    # Read first 6 lines (header), insert new section, then append rest
    head -n 6 "$CHANGELOG_MD" > "$TEMP_CHANGELOG"
    echo "" >> "$TEMP_CHANGELOG"
    echo -e "$CHANGELOG_SECTION" >> "$TEMP_CHANGELOG"
    echo "" >> "$TEMP_CHANGELOG"
    tail -n +7 "$CHANGELOG_MD" >> "$TEMP_CHANGELOG"

    mv "$TEMP_CHANGELOG" "$CHANGELOG_MD"
fi

# Optional commit + tag
if [[ "$COMMIT_CHANGES" == true ]]; then
    echo "Creating git commit and tag..."

    FILES_TO_ADD=("$PLUGIN_JSON" "$CHANGELOG_MD")
    COMMIT_DETAILS="- Update plugin.json version\n- Generate changelog entry"
    if [[ -f "$INDEX_MD" ]]; then
        FILES_TO_ADD+=("$INDEX_MD")
        COMMIT_DETAILS="- Update plugin.json version\n- Update docs/index.md version\n- Generate changelog entry"
    fi
    [[ -f "$MARKETPLACE_JSON" ]] && FILES_TO_ADD+=("$MARKETPLACE_JSON")
    [[ -f "$SLIDES_HTML" ]] && FILES_TO_ADD+=("$SLIDES_HTML")
    git -C "$PLUGIN_ROOT" add "${FILES_TO_ADD[@]}"

    git -C "$PLUGIN_ROOT" commit -m "$(cat <<EOF
chore: bump version to $NEW_VERSION

$(echo -e "$COMMIT_DETAILS")
EOF
)"

    git -C "$PLUGIN_ROOT" tag "v$NEW_VERSION"

    echo "Created commit and tag: v$NEW_VERSION"
fi

# Print summary
echo ""
echo "Summary:"
echo "  Version: $CURRENT_VERSION -> $NEW_VERSION"
echo "  Files updated:"
echo "    - .claude-plugin/plugin.json"
[[ -f "$INDEX_MD" ]] && echo "    - docs/index.md"
[[ -f "${MARKETPLACE_JSON:-}" ]] && echo "    - .claude-plugin/marketplace.json"
[[ -f "${SLIDES_HTML:-}" ]] && echo "    - docs/slides/agent-flow-introduction.html"
echo "    - CHANGELOG.md"
if [[ "$COMMIT_CHANGES" == true ]]; then
    echo "  Git: Committed and tagged as v$NEW_VERSION"
fi
echo ""
echo "Version bump complete!"
