<p align="center">
  <img src="Brand/cluvia-logo.svg#gh-light-mode-only" alt="Cluvia" width="420">
  <img src="Brand/cluvia-logo-dark.svg#gh-dark-mode-only" alt="Cluvia" width="420">
</p>

<p align="center"><strong>A clear view of your Kubernetes world.</strong><br>
A fast, native <strong>Kubernetes GUI for macOS</strong> to explore, understand and manage your clusters:
browse resources and CRDs, stream pod logs, open shells, port-forward, edit YAML and kubeconfig, and manage Helm
releases.</p>

<p align="center">
  <a href="https://github.com/Eliitme/Cluvia/releases/latest"><img src="https://img.shields.io/badge/Download-macOS%20DMG-2563EB?style=for-the-badge&logo=apple&logoColor=white" alt="Download Cluvia for macOS"></a>
</p>

<p align="center">
  <a href="https://github.com/Eliitme/Cluvia/actions/workflows/ci.yml"><img src="https://github.com/Eliitme/Cluvia/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <a href="https://github.com/Eliitme/Cluvia/releases"><img src="https://img.shields.io/github/v/release/Eliitme/Cluvia?include_prereleases&label=release" alt="Release"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-0F172A?logo=apple" alt="macOS 14+">
  <img src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white" alt="Swift 6">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0-2563EB" alt="License: GPL-3.0"></a>
  <a href="https://scorecard.dev/viewer/?uri=github.com/Eliitme/Cluvia"><img src="https://api.scorecard.dev/projects/github.com/Eliitme/Cluvia/badge" alt="OpenSSF Scorecard"></a>
  <a href="https://github.com/sponsors/Eliitme"><img src="https://img.shields.io/github/sponsors/Eliitme?label=sponsors&color=14B8A6" alt="Sponsors"></a>
</p>

<p align="center">
  <img src=".github/assets/screenshot-browser.png" alt="Cluvia showing deployments with the detail panel" width="900">
</p>

## Why Cluvia

Day-to-day cluster work from a terminal means switching contexts, repeating `get`, `describe` and `logs`, and keeping
shells and port-forwards alive in separate windows. Cluvia keeps every context from your kubeconfig in one window,
keeps resource lists current through watches, and puts logs, shells, port-forwards and YAML edits next to the object
they belong to. It runs on your Mac, talks to the Kubernetes API directly, and has no account, telemetry or cloud
service.

## Features

- **Native and light.** SwiftUI and AppKit, no Electron. Watches thousands of objects with a small memory footprint.
- **All your clusters in one sidebar.** Every context from your kubeconfig, grouped by file, with favorites,
  connection state and per-cluster color badges. Keep several clusters connected and switch instantly.
- **Live resource browser.** Every built-in kind and your CRDs, kept up to date with watches, with filters
  (`name`, `label=value`, `status:running`), namespace selection and CPU/memory columns from metrics-server.
- **Detail panel.** Status at a glance, conditions, containers, usage charts (from Prometheus), YAML and events.
- **Actions.** Logs (one pod or a whole workload), shell, port-forward, edit YAML with diff and dry run
  (server-side apply), scale, restart, cordon, drain, node shell and delete, each with a keyboard shortcut.
- **Built-in terminal and logs.** Shells and port-forwards run inside the app over the Kubernetes API:
  no `kubectl` required. Logs highlight errors and warnings.
- **Kubeconfig editing.** Add contexts by form, from a file or by pasting YAML; edit, rename, delete and set the
  current context. Edits go to the file that defines each entry, keep fields Cluvia does not know about, and save a
  backup first.
- **Helm.** Browse releases, values, manifests and history; upgrade, roll back and uninstall (needs the `helm` CLI).
- **Command palette** (⌘K) to jump to any kind, namespace, object or cluster.

<p align="center">
  <img src=".github/assets/screenshot-logs.png" alt="Cluvia streaming pod logs in the bottom panel" width="900">
</p>

Screenshots show a local [kind](https://kind.sigs.k8s.io) cluster running demo workloads; they contain no real
cluster names, addresses or credentials.

### Feature status

Every feature below ships in the [latest release](https://github.com/Eliitme/Cluvia/releases/latest). The last column
names the test suites that cover it. Integration tests run against a real kind cluster (see
[CONTRIBUTING.md](CONTRIBUTING.md#tests)); unit tests run in CI on every pull request.

| Feature | Requires | Covered by |
|---|---|---|
| Contexts from one or more kubeconfig files | kubeconfig | `KubeConfigMergerTests` |
| Add, edit, rename, delete contexts with backup | kubeconfig write access | `KubeConfigSetEditingTests` |
| Client certificate, token and credential plugin auth | plugin installed for plugin auth | `ClientIdentityFactoryTests`, `ExecCredentialDecodingTests`, `CredentialRotationIntegrationTests` |
| Live lists of built-in kinds and CRDs | `list`/`watch` RBAC | `WatchCacheIntegrationTests`, `WatchLifecycleIntegrationTests`, `ReflectorRelistTests` |
| 5,000-pod namespace under 60 MB of store memory | | `WatchCacheScaleIntegrationTests` (opt-in) |
| Filters (`name`, `label=value`, `status:running`) | | `RowFilterTests` |
| Pod and workload logs | `pods/log` RBAC | `LogsAndApplyIntegrationTests`, `LogFilterAndFormatTests` |
| Shell and port-forward without `kubectl` | `pods/exec`, `pods/portforward` RBAC | `ExecAndPortForwardIntegrationTests` |
| Edit YAML with dry run and server-side apply; API server warnings (Pod Security, deprecations) shown | `patch` RBAC | `LogsAndApplyIntegrationTests`, `APIWarningAndUserAgentTests` |
| Scale and restart | `patch` RBAC | manual |
| Rollout history, rollback, pause and resume; trigger a CronJob | `patch` RBAC; `create` on Jobs to trigger | `RolloutIntegrationTests`, `RolloutAndCronJobTests` |
| Delete and force delete | `delete` RBAC; `patch` to remove finalizers | `ForceDeleteIntegrationTests`, `DeleteOptionsTests` |
| Cordon, drain, node shell | node and eviction RBAC; node shell creates a privileged pod in `kube-system` | `NodeOpsIntegrationTests` (drain opt-in), `NodeDrainerTests` |
| Protected contexts: Confirm (type the context name) and Read-only levels, 15-minute temporary unlock, authentication before showing Secret and Helm values. Guards against mistakes in Cluvia; access stays with RBAC | Touch ID or the login password to unlock or reveal | `ContextProtectionTests`, `ContextProtectionIntegrationTests`, `RequestPolicyTests`, `RequestPolicyIntegrationTests` |
| Permission-aware actions: an action the API server's access review refuses is shown disabled with the missing permission (`Missing create pods/exec in payments.`). Only a denied review disables an action, so clusters whose authorizer cannot list rules lose nothing | Checked when an object's actions appear; access reviews are asked again after 5 minutes, and Refresh or a reconnect clears every answer | `PermissionModelTests`, `PermissionModelIntegrationTests`, `AccessReviewDecodingTests`, `AccessReviewIntegrationTests` |
| CPU/memory columns | metrics-server | `QuantityTests` |
| Usage charts | Prometheus in the cluster; `get` on `services/proxy` | `PrometheusTests` |
| Helm releases: values, manifests, history, upgrade, roll back, uninstall | `helm` CLI | `HelmDecodingTests`, `HelmLocatorTests`, `HelmLifecycleIntegrationTests` |
| Command palette (⌘K) | | manual |
| In-app updates | release build | manual |

## Works with

**macOS:** 14 Sonoma or later. Release builds are universal (Apple silicon and Intel).

**Kubernetes:** any conformant cluster your kubeconfig can reach. Cluvia uses only the standard Kubernetes API, and
authentication with client certificates, tokens and credential plugins (`aws`, `gke-gcloud-auth-plugin`,
`kubelogin`, OIDC helpers) follows the kubeconfig rules `kubectl` uses. Automated tests run against kind only; managed
services such as EKS, GKE and AKS, and distributions such as k3s, minikube and OpenShift, are not part of automated
testing. Reports from these environments are welcome in
[Discussions](https://github.com/Eliitme/Cluvia/discussions).

## Install

With [Homebrew](https://brew.sh):

```sh
brew install --cask eliitme/tap/cluvia
```

Or download the latest DMG from [Releases](https://github.com/Eliitme/Cluvia/releases) and drag Cluvia to
Applications. Requires macOS 14 or later. Releases are signed with a Developer ID and notarized by Apple.

Cluvia updates itself: it checks for new versions daily (you can turn this off) and under
**Cluvia › Check for Updates…**. Updates are verified with an EdDSA signature before they are installed.

- Cluvia reads your kubeconfig (`~/.kube/config` or the `KUBECONFIG` list, as `kubectl` does).
- Credential plugins (cloud CLIs, OIDC helpers) run from your login shell's `PATH`.
- `helm` is optional; without it the Helm section shows an install hint.
- CPU/memory columns need metrics-server; usage charts use an in-cluster Prometheus (detected, or set per cluster).

## Quickstart with a test cluster

A throwaway [kind](https://kind.sigs.k8s.io) cluster is enough to try every feature. It needs Docker (or another
container runtime kind supports).

```sh
brew install kind
kind create cluster --name cluvia-demo          # adds the context kind-cluvia-demo to ~/.kube/config
kubectl create deployment web --image=nginx --replicas=2   # optional, needs kubectl: something to look at
```

1. Open Cluvia. The sidebar lists every context from your kubeconfig, including `kind-cluvia-demo`.
2. Double-click the context (or select it and press Return) to connect. The status bar shows the context name and
   Kubernetes version.
3. Open **Workloads › Pods**, select a pod and use the toolbar or the detail panel for logs, shell and port-forward.
4. Press ⌘K to jump to any kind, namespace or object.

Remove the cluster afterwards with `kind delete cluster --name cluvia-demo`. kind also removes the context from the
kubeconfig; the sidebar drops it the next time the list reloads (the refresh button at the bottom of the sidebar).

## Limitations

- macOS only. There is no Windows or Linux build.
- Helm features call the `helm` CLI and are unavailable without it.
- Writing the kubeconfig drops YAML comments in that file (a backup is kept first).
- Legacy `auth-provider` entries and username/password users are rejected with an error; exec credential plugins
  replace both.
- CPU/memory columns and usage charts are empty without metrics-server and Prometheus.
- What you can see and change is limited by your RBAC permissions; forbidden lists show an error in place of rows.
- Automated testing covers kind only (see [Works with](#works-with)).
- The app is not sandboxed: it reads kubeconfig files from any path in `KUBECONFIG` and runs credential plugins from
  your login shell's `PATH`.

### About kubeconfig changes

Cluvia only writes to your kubeconfig when you add, edit, import or delete a context, or set the current context.
Before each write it takes the same lock as `kubectl`, refuses to overwrite a file that changed on disk, and keeps a
timestamped backup next to the file (`config.cluvia-backup-…`). Comments in the file are not preserved.

## FAQ

**Does Cluvia need kubectl?**
No. Cluvia talks to the Kubernetes API directly, including logs, shells (exec) and port-forwarding. Credential
plugins referenced by your kubeconfig still need to be installed.

**Is Cluvia free?**
Yes. Cluvia is free and open source under the [GNU General Public License v3.0](LICENSE), for personal and
commercial use alike.

**Does Cluvia send my data anywhere?**
No. It connects to your clusters (and to Prometheus inside them, through the API server, for usage charts) and,
if you allow automatic update checks, to GitHub once a day. There is no account, telemetry or cloud service.
[SECURITY.md](SECURITY.md#how-cluvia-handles-credentials) describes how credentials are handled.

**Which macOS versions are supported?**
macOS 14 Sonoma and later, on Apple silicon and Intel.

**macOS says the app cannot be opened.**
Builds that are not yet notarized need a one-time approval: open **System Settings › Privacy & Security** and click
**Open Anyway** next to the Cluvia message.

## Build from source

```sh
brew install xcodegen
xcodebuild -downloadComponent MetalToolchain
xcodegen generate
open Cluvia.xcodeproj
```

See [CONTRIBUTING.md](CONTRIBUTING.md) for tests, project layout and release packaging.

## Contributing

Issues, ideas and pull requests are welcome. The [roadmap](ROADMAP.md) shows what is planned next. Please read the [contributing guide](CONTRIBUTING.md) and the
[code of conduct](CODE_OF_CONDUCT.md). Report security issues privately as described in [SECURITY.md](SECURITY.md).

Thanks to everyone who has contributed:

<a href="https://github.com/Eliitme/Cluvia/graphs/contributors">
  <img src="https://contrib.rocks/image?repo=Eliitme/Cluvia" alt="Contributors">
</a>

## Support the project

Cluvia is built in spare time. If it saves you time, consider supporting its development:

- [GitHub Sponsors](https://github.com/sponsors/Eliitme)
- [Ko-fi](https://ko-fi.com/EliitmeVN)

## License

Copyright © 2026 Lê Văn Long. Cluvia is free software under the [GNU General Public License v3.0](LICENSE)
(GPL-3.0-only): you may use it for any purpose, study and change it, and share it, including your changes. A
distributed copy or modified version must be released under the same license with its source code. For terms
other than the GPL, please [get in touch](mailto:levanlong220700@gmail.com).

Brand assets (logo, icon) in `Brand/` identify the official project; please do not use them for forks or other
products. The wordmark is set in [Outfit](https://github.com/Outfitio/Outfit-Fonts) (SIL Open Font License 1.1).
