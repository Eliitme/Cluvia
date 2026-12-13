#!/usr/bin/env bash
# Prints a dated Markdown snapshot of Cluvia's public adoption metrics, each with its source, for ADOPTION.md.
#
#   scripts/collect-adoption-metrics.sh [owner/repo]
#
# Needs the GitHub CLI (`gh`, signed in), `curl` and `jq`. Traffic numbers need push access to the repository and are
# reported as unknown without it. Nothing is written or posted; the output goes to stdout.
set -euo pipefail

REPO=${1:-Eliitme/Cluvia}
OWNER=${REPO%%/*}
NOW=$(date -u +%Y-%m-%dT%H:%MZ)

for tool in gh curl jq; do
  command -v "$tool" >/dev/null || { echo "missing $tool" >&2; exit 1; }
done

repo_json=$(gh api "repos/$REPO")
# Drafts are visible to maintainers only and are not published releases.
releases_json=$(gh api --paginate "repos/$REPO/releases?per_page=100" | jq -s 'add | map(select(.draft | not))')
pulls_json=$(gh api --paginate "repos/$REPO/pulls?state=closed&per_page=100" | jq -s 'add')
issues_json=$(gh api --paginate "repos/$REPO/issues?state=all&per_page=100" | jq -s 'add')

field() { jq -r "$1" <<<"$repo_json"; }
# Sum of download counts of release assets whose name matches a regex.
downloads() { jq --arg re "$1" '[.[].assets[] | select(.name | test($re)) | .download_count] | add // 0' <<<"$releases_json"; }
# Authors other than the owner and bots, one per line.
outside_authors() { jq -r --arg owner "$OWNER" "$1"' | select(.user.login != $owner and .user.type != "Bot") | .user.login' | sort -u; }

merged_external=$(outside_authors '.[] | select(.merged_at != null)' <<<"$pulls_json")
issue_external=$(outside_authors '.[] | select(.pull_request == null)' <<<"$issues_json")
count_lines() { if [[ -z "$1" ]]; then echo 0; else wc -l <<<"$1" | tr -d ' '; fi; }

# Without push access gh prints the error body on stdout and fails; report unknown in that case.
traffic() {
  local body
  if body=$(gh api "repos/$REPO/traffic/$1" 2>/dev/null); then
    jq -r '"\(.count) (\(.uniques) unique)"' <<<"$body"
  else
    echo "unknown"
  fi
}

scorecard=$(curl -fsS "https://api.scorecard.dev/projects/github.com/$REPO" 2>/dev/null |
  jq -r '"\(.score) (scored \(.date[0:10]))"' || echo "unknown")

cat <<EOF
### Snapshot $NOW

| Metric | Value | Source |
|---|---|---|
| Stars | $(field .stargazers_count) | [GitHub API: repository](https://api.github.com/repos/$REPO) |
| Forks | $(field .forks_count) | same |
| Watchers | $(field .subscribers_count) | same |
| Releases | $(jq length <<<"$releases_json") | [GitHub API: releases](https://api.github.com/repos/$REPO/releases) |
| DMG downloads, all releases | $(downloads '[.]dmg$') | same, assets ending in \`.dmg\` |
| Update checks (\`appcast.xml\` downloads), all releases | $(downloads '^appcast[.]xml$') | same |
| Checksum file downloads | $(downloads '[.]sha256$') | same |
| People other than the owner with a merged pull request | $(count_lines "$merged_external") | [GitHub API: pulls](https://api.github.com/repos/$REPO/pulls?state=closed) |
| Issue authors other than the owner | $(count_lines "$issue_external") | [GitHub API: issues](https://api.github.com/repos/$REPO/issues?state=all) |
| Repository views, last 14 days | $(traffic views) | GitHub API: traffic (needs push access) |
| Repository clones, last 14 days | $(traffic clones) | same |
| OpenSSF Scorecard | $scorecard | [api.scorecard.dev](https://api.scorecard.dev/projects/github.com/$REPO) |
| OpenSSF criticality score | unknown | not computed for this repository |
| Homebrew installs | unknown | third-party taps have no install analytics |
| Active users | unknown | Cluvia has no telemetry |
EOF
