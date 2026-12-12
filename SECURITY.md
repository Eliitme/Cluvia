# Security Policy

Cluvia handles cluster credentials (client certificates, tokens, credential plugins) and edits kubeconfig files,
so security reports are taken seriously.

## Supported versions

Security fixes go into the next release; older releases receive no backports. Installed apps offer the update
through **Cluvia › Check for Updates…**, and Homebrew users get it with `brew upgrade --cask cluvia`.

| Version | Supported |
|---|---|
| Latest release ([releases](https://github.com/Eliitme/Cluvia/releases/latest)) | Yes |
| Older releases | No |

Please update to the latest release before reporting.

## Reporting a vulnerability

Please **do not open a public issue**. Instead, use
[GitHub private vulnerability reporting](https://github.com/Eliitme/Cluvia/security/advisories/new),
or email **levanlong220700@gmail.com** with:

- what you found and its impact,
- steps to reproduce (a minimal kubeconfig with secrets removed, if relevant),
- the Cluvia and macOS versions.

You will get an acknowledgement within a few days. Once a fix is released, the advisory is published with credit
to you unless you prefer otherwise.

Never include real tokens, keys, certificates or cluster addresses in a report, an issue, a test fixture or a
screenshot. Fixtures in this repository use `example` hosts, placeholder tokens and addresses from a local kind
cluster.

## How Cluvia handles credentials

This section describes the current behavior so that reports can be checked against it.

**Kubeconfig files.** Cluvia reads the files `kubectl` reads (`~/.kube/config` or the `KUBECONFIG` list). It writes
only when you add, edit, import or delete a context or set the current context. A write takes `<file>.lock` like
`kubectl`, refuses a file that changed on disk since it was read, replaces the file atomically through a temporary
file created with the target's permissions, and keeps the file's mode. Before each write a backup
(`<file>.cluvia-backup-<timestamp>`) is saved with mode `0600`; the oldest backup and the four newest are kept.

**Tokens.** Tokens from the kubeconfig, token files and credential plugins are held in memory and sent only in the
`Authorization` header of requests to the context's API server. They are not written to disk, logged or shown in
the UI; the kubeconfig editor uses a secure text field. URLSession drops the header when the server redirects to
another origin.

**Client certificates.** The private key never touches disk or the login keychain: it is passed to `/usr/bin/openssl`
over stdin to build a PKCS#12 bundle, which is imported in memory on macOS 15 and later. On macOS 14 the import needs
a keychain, so Cluvia creates a throwaway keychain in a `0700` temporary directory and deletes it when the identity
is no longer used. The certificate (public data) passes through a temporary file that is removed right away.

**Credential plugins.** Plugins (`exec` in the kubeconfig) run with your login shell's environment and `PATH`, are told
the session is non-interactive, and their output is cached until it expires. A failed run is not repeated on every
retry, so interactive plugins do not keep opening browser windows. Legacy `auth-provider` entries and
username/password users are rejected with an error; they are never sent as anonymous requests.

**TLS.** The server certificate is checked against the kubeconfig's certificate authority (or the system trust
store when none is set). `insecure-skip-tls-verify: true` in a kubeconfig is honored, as in `kubectl`.

**Secrets in the UI.** Secret values are masked until revealed. Copied values are marked concealed and transient,
so clipboard history tools skip them, and are cleared from the clipboard after 60 seconds.

**Local data.** `~/Library/Application Support/Cluvia/settings.json` stores favorites, selected namespaces,
Prometheus endpoints and auto-connect contexts; it holds no credentials. Cluvia writes no log files and has no
telemetry. Network traffic goes to your clusters' API servers (Prometheus is reached through the API server's
service proxy) and, unless turned off, to GitHub once a day to check for updates. Updates are installed only after
their EdDSA signature is verified.

**Permissions in the cluster.** Cluvia acts with your own credentials and never asks for more. Browsing needs
`get`, `list` and `watch`; each action needs its own verb (`pods/log`, `pods/exec`, `pods/portforward`, `patch`,
`delete`, evictions for drain). A forbidden request shows the server's error. **Node Shell** creates a privileged
pod in `kube-system` on the node and deletes it when the shell closes or fails to start.

## Known risks

- `insecure-skip-tls-verify` in a kubeconfig turns off server verification for that cluster.
- Kubeconfig backups contain the same credentials as the kubeconfig. They are owner-only, and they stay on disk
  until you delete them.
- Error messages from a credential plugin are shown as the plugin wrote them on stderr.
- Cluvia is not sandboxed: it reads kubeconfig files from any path in `KUBECONFIG` and runs credential plugins as
  your user, as `kubectl` does.
- Exported logs are plain text files saved where you choose.
- If Cluvia quits while a node shell is open, the privileged helper pod is not deleted; it stops after at most
  four hours (`activeDeadlineSeconds`) and stays in `kube-system` until removed.

## Regression tests

`Packages/KubeKit/Tests/KubeKitTests/CredentialExposureTests.swift` checks that credential plugin errors do not echo
tokens and that kubeconfig backups are owner-only. Related coverage: `KubeConfigSetEditingTests` (locking, change
detection, file mode), `KubeTransportTests` (unsupported auth is refused), `ClientIdentityFactoryTests`,
`BrowserLogicTests` (secret masking) and the opt-in `CredentialRotationIntegrationTests` and
`rotatedSecretKeepsNoCopyOfTheOldValue` integration test.
