# Roadmap

This roadmap covers December 2026 to May 2027. It groups the open issues into five tracks and links to each issue;
details, discussion and progress live in the issues. Dates are targets for planning and change when priorities
change. Implementation of a design item is scheduled once its design is reviewed.

To influence the roadmap, add a 👍 reaction or a use case to an issue, or propose something new in
[Discussions](https://github.com/Eliitme/Cluvia/discussions) or with a
[feature request](https://github.com/Eliitme/Cluvia/issues/new?template=feature_request.yml). Changes to this file go
through a pull request.

## Shipped

Everything listed under [Feature status](README.md#feature-status) in the README ships today; see the
[changelog](CHANGELOG.md) for each release. In short: a multi-cluster sidebar and kubeconfig editor, live resource
lists for built-in kinds and CRDs, a detail panel with YAML and events, logs, shells, port-forwards, YAML editing with
dry run, workload and node actions, Helm releases, usage charts, a command palette and in-app updates.

## Planned

Status values: **design** (specification or prototype review), **planned** (scheduled after design),
**in progress**, **done**. Each item links to its issue, which holds the full acceptance criteria.

### 1. Community and project maintenance (December 2026 to January 2027)

| Issue | Status | Measurable outcome | Depends on |
|---|---|---|---|
| [#37](https://github.com/Eliitme/Cluvia/issues/37) License decision | design | Recorded maintainer decision with the follow-up edits listed | |
| [#38](https://github.com/Eliitme/Cluvia/issues/38) README and onboarding | in progress | A new user installs and connects to a kind cluster with the documented steps | |
| [#39](https://github.com/Eliitme/Cluvia/issues/39) Contributor onboarding | in progress | An outside contributor builds, tests and opens a pull request from the guide; at least three `good first issue` items open | #37 for license wording |
| [#40](https://github.com/Eliitme/Cluvia/issues/40) Security policy and credential handling | in progress | Supported versions and credential handling documented; redaction and file-permission regression tests in CI | |
| [#41](https://github.com/Eliitme/Cluvia/issues/41) CI and release gates | in progress | CI green on a clean checkout; an unsigned release build reproducible in CI and locally | |
| [#42](https://github.com/Eliitme/Cluvia/issues/42) This roadmap | in progress | Every open issue appears in exactly one track | |
| [#43](https://github.com/Eliitme/Cluvia/issues/43) Adoption baseline | in progress | A dated, sourced metrics snapshot that a script reproduces | #41 for release assets |

### 2. Everyday UX (December 2026 to February 2027)

| Issue | Status | Measurable outcome | Depends on |
|---|---|---|---|
| [#24](https://github.com/Eliitme/Cluvia/issues/24) Legible cluster and namespace scope | design | At 1280×800 with the sidebar collapsed, a tester names the cluster and scope before Restart, without color cues | |
| [#25](https://github.com/Eliitme/Cluvia/issues/25) Discoverable filters, recoverable empty results | design | A tester tells "no matches" from an empty namespace and restores all rows without changing scope | |
| [#26](https://github.com/Eliitme/Cluvia/issues/26) Stale or unavailable namespaces | design | With a partial watch failure across two namespaces, a tester tells current, stale and unavailable rows apart without color | |
| [#27](https://github.com/Eliitme/Cluvia/issues/27) From an unhealthy pod to its logs | design | Restart reason and current or previous logs reachable from the inspector of a two-container pod, list context kept | |
| [#30](https://github.com/Eliitme/Cluvia/issues/30) Named views | planned | A saved view restores the exact scope after relaunch; a missing context prompts for a replacement | #25 |
| [#31](https://github.com/Eliitme/Cluvia/issues/31) Container choice across workload logs | planned | Choosing a sidecar streams only that container and reports pods without it | #27 |

### 3. Troubleshooting (January to April 2027)

| Issue | Status | Measurable outcome | Depends on |
|---|---|---|---|
| [#28](https://github.com/Eliitme/Cluvia/issues/28) CronJob runs on a timeline | design | With a failed scheduled run and a successful manual run, the differing image or arguments are found and the failed pod opened | |
| [#29](https://github.com/Eliitme/Cluvia/issues/29) Service to backend Pod path | design | Ready, zero-ready, selectorless and RBAC-denied cases shown; missing permission told apart from zero endpoints | |
| [#35](https://github.com/Eliitme/Cluvia/issues/35) Argo CD Application to failing Pod | design | The blocked resource found in a Synced but Degraded fixture; missing CRDs and restricted reads handled | |
| [#36](https://github.com/Eliitme/Cluvia/issues/36) Compare a workload across environments | design | A probe-only difference is visible; identical specs with different UIDs compare as equal; no writes | |

### 4. Performance (December 2026 to March 2027)

Benchmarks come before optimizations; budgets are set from the measured baseline.

| Issue | Status | Measurable outcome | Depends on |
|---|---|---|---|
| [#32](https://github.com/Eliitme/Cluvia/issues/32) Filtering during watch updates | design | Keystroke-to-render p50/p95 over five runs with 5,000 rows and watch churn; provisional p95 target 100 ms | |
| [#33](https://github.com/Eliitme/Cluvia/issues/33) Memory during multi-pod log bursts | design | Peak and recovery recorded over three burst cycles from ten sources; queue and latency budgets defined | |

### 5. Reliability (January to March 2027)

| Issue | Status | Measurable outcome | Depends on |
|---|---|---|---|
| [#34](https://github.com/Eliitme/Cluvia/issues/34) Port-forwards across a rollout | design | After a rolling update a new request to the same localhost URL succeeds without recreating the forward | |

## Not planned

Windows and Linux builds, a hosted or team service, and telemetry are outside this roadmap.
