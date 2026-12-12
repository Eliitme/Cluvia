# Adoption and impact

This file records how widely Cluvia is used, with a date and a source for every number. It exists to measure
progress honestly, so it follows these rules:

- Numbers come only from public or repository-owner sources and are reproduced by
  [`scripts/collect-adoption-metrics.sh`](scripts/collect-adoption-metrics.sh).
- A metric that cannot be measured is recorded as **unknown**, never estimated.
- Only aggregate counts are published: no usernames, email addresses or other personal data.
- No paid, incentivized or synthetic stars, downloads, reviews or testimonials. Quotes from users appear only with
  their explicit permission and a link to where they said it.

## What the numbers mean

- **DMG downloads** count release downloads from GitHub. One person can download several times, and Homebrew installs
  download the same file. Downloads are not users.
- **Update checks** count downloads of `appcast.xml`. An installed copy with automatic checks enabled fetches it about
  once a day, and **Check for Updates…** fetches it again. The count reflects installed copies multiplied by days,
  not people, and it may include the maintainer's own installs.
- **Views and clones** are GitHub traffic for the last 14 days. Clones include CI checkouts and automated tools.
- **Outside contributors** are authors of merged pull requests other than the repository owner and bots.
- **Active users** are unknown: Cluvia has no telemetry, by design.

## Snapshots

Add a new snapshot on top by running `scripts/collect-adoption-metrics.sh` and pasting its output. Keep old snapshots
unchanged so that trends stay visible.

### Snapshot 2026-12-12T20:30Z

| Metric | Value | Source |
|---|---|---|
| Stars | 1 | [GitHub API: repository](https://api.github.com/repos/Eliitme/Cluvia) |
| Forks | 0 | same |
| Watchers | 0 | same |
| Releases | 4 | [GitHub API: releases](https://api.github.com/repos/Eliitme/Cluvia/releases) |
| DMG downloads, all releases | 14 | same, assets ending in `.dmg` |
| Update checks (`appcast.xml` downloads), all releases | 58 | same |
| Checksum file downloads | 4 | same |
| People other than the owner with a merged pull request | 0 | [GitHub API: pulls](https://api.github.com/repos/Eliitme/Cluvia/pulls?state=closed) |
| Issue authors other than the owner | 0 | [GitHub API: issues](https://api.github.com/repos/Eliitme/Cluvia/issues?state=all) |
| Repository views, last 14 days | 60 (7 unique) | GitHub API: traffic (needs push access) |
| Repository clones, last 14 days | 53 (34 unique) | same |
| OpenSSF Scorecard | 6.1 (scored 2026-12-08) | [api.scorecard.dev](https://api.scorecard.dev/projects/github.com/Eliitme/Cluvia) |
| OpenSSF criticality score | unknown | not computed for this repository |
| Homebrew installs | unknown | third-party taps have no install analytics |
| Active users | unknown | Cluvia has no telemetry |

## Use cases

Only use cases backed by evidence are listed here.

| Use case | Evidence |
|---|---|
| Browsing, logs, shells, port-forwards and edits on a local kind cluster | Integration test suite ([CONTRIBUTING.md](CONTRIBUTING.md#tests)) |

No user-reported use cases or feedback had been recorded as of 2026-12-13.

## Sharing feedback

If you use Cluvia, a short note in [Discussions](https://github.com/Eliitme/Cluvia/discussions) helps: which clusters
you connect to (for example EKS, k3s or kind), what you use most, and what is missing or broken. It is entirely
voluntary. Leave out cluster names, addresses and anything else you would not post publicly.
