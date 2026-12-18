# This fork

A personal fork of [OpenUsage](https://github.com/robinebers/openusage). Upstream removed its
Antigravity provider in [#1751](https://github.com/robinebers/openusage/pull/1751) because it read
Google's internal quota endpoint with the user's OAuth token, then restored Antigravity in
[#1767](https://github.com/robinebers/openusage/pull/1767) (0.8.2 betas, December 2026) reading
Google's official `agy usage --json` instead. This fork sits on upstream and keeps one deliberate
difference from it, below.

- Fork: `https://github.com/dantemoon1/openusage`
- Branch: `antigravity-cli` (rebased onto upstream `main` on 2026-12-10; merged up to upstream `main`
  on 2026-12-18, including #1796 menu-bar crowding, #1805 mise, #1808 security, #1809 Antigravity
  automatic refresh, #1810 pause-account and #1806 `--refresh`)
- Remotes: `origin` = the fork, `upstream` = `https://github.com/robinebers/openusage.git`

## What this fork changes, and what it never does

| It does | It never does |
|---|---|
| Run `agy usage --json` (Antigravity CLI 1.5.22 or newer) | Call a Google quota endpoint |
| Map every quota window it prints, including Argon Weekly when reported | Handle, refresh, store or log an Antigravity token |
| Connect new accounts through the `agy` sign-in already on this Mac (a `.cli` marker) | Spoof an Antigravity client or user agent |
| Refresh Antigravity on the normal 5-minute schedule, like every other provider | Start a model or spend quota to read usage |
| Keep reading upstream-beta accounts saved with a private CLI profile | Read the CLI's files, Keychain items or databases |

Google's [terms](https://antigravity.google/terms) allow running the unmodified Antigravity harness
through its supported interfaces, including the CLI in headless mode, and forbid using Antigravity
entitlements or credentials (such as OAuth tokens) directly in third-party software. Both upstream and
this fork stay on the allowed side: the CLI owns authentication and the network request, and OpenUsage
only maps what it prints.

### The one difference from upstream: terminal sign-in

Upstream gives each Google account a private CLI profile and signs in through `agy acp --login` with a
pasted code. This fork instead runs one `agy usage --json` through the sign-in the person already holds
in Terminal — nothing to paste, no browser to drive, and no token file is read or copied. The account
stores a `.cli` marker (and the terminal profile sentinel in its metadata); one Mac has one terminal
sign-in, so only one such account can be added. Accounts saved by upstream betas with a private profile
keep working unchanged; signing one in again moves it to the terminal sign-in and deletes its profile
folder.

Earlier fork differences were dropped once upstream caught up: **automatic refresh** is upstream's
since #1809 (the fork's `refreshesAutomatically` override is gone), and the **menu-bar strip gate**
is replaced by upstream's #1796 fix for crowded bars.

Accounts saved by the pre-rebase fork (a `.cli` Keychain marker and no profile in metadata) are adopted
automatically at launch and keep reading. Accounts still holding a legacy Google OAuth sign-in from
before #1751 are refused and asked to sign in again; their old token is never used.

## Data this fork keeps

The fork keeps the real bundle identifier `com.robinebers.openusage` and the same storage namespaces, so
a build installed over the existing app keeps:

- every account, its name, its id and its place in the order;
- every stored sign-in in the Keychain service `com.robinebers.openusage.accounts`;
- the dashboard layout (now including the menu-bar picks from upstream #1775), hidden metrics, pins and
  metric order;
- every setting in `com.robinebers.openusage.plist` and the Application Support folders.

### The signing caveat, and what it means for the Keychain

The originally installed app was signed by `Developer ID Application: SUNSTORY LLC (QC3D3H67V9)`. Its
Keychain items carry an access list that trusts `/Applications/OpenUsage.app` **and** a partition entry
pinned to that team id. A build signed by anyone else is not on that list in the partition sense, so
macOS may ask once per item:

> OpenUsage wants to use your confidential information stored in "com.robinebers.openusage.accounts"

Choosing **Always Allow** lets the fork read that item from then on. Nothing about the Keychain is
changed by OpenUsage itself, and no item is exported, copied or weakened. If an item is refused, the
account says so on its page and offers **Sign In Again…**; it is never silently reset.

## Build, test, install, roll back

```sh
script/fork/build_release.sh          # stages and signs dist-fork/OpenUsage.app; installs nothing
script/fork/backup_existing.sh        # copies the installed app and non-secret settings; never the Keychain
script/fork/install.sh --yes          # replaces /Applications/OpenUsage.app, after a backup exists
script/fork/rollback.sh <backup dir> --yes
```

- `build_release.sh` signs with a **Developer ID** identity and the hardened runtime, ships **no Sparkle
  feed**, and carries no `get-task-allow`. Without a feed the updater never starts, so an upstream
  release cannot replace a patched build.
- `install.sh` refuses to run unless a backup exists and the installed app is not running.
- `rollback.sh` restores the app and the saved preferences, and leaves Keychain items alone. Rolling
  back past the rebase restores the pre-rebase app; its Antigravity account reads the same `.cli`
  marker, so rollback across the rebase is safe. Rolling back to a pre-fork upstream build still leaves
  that account needing a sign-in there.

## Taking upstream changes

```sh
script/fork/update_from_upstream.sh
```

It fetches `upstream`, lists what is new and which files both sides touched, merges `upstream/main` into
the branch, stops on conflicts, then runs `swift build`, `script/test_quiet.sh` and
`script/fork/build_release.sh`. **It never installs.** Review the build, then install it by hand.

The fork's delta from upstream is deliberately small. When a merge conflicts, the files this fork owns
are:

- `Sources/OpenUsage/Models/Account.swift` (the `.cli` credential and the terminal profile sentinel)
- `Sources/OpenUsage/Providers/Antigravity/AntigravityCLI.swift` (terminal mode, env scrub) and
  `AntigravityTerminalLogin.swift`
- `Sources/OpenUsage/Providers/AccountProviderRuntime.swift` (terminal usage, credential routing)
- `Sources/OpenUsage/Stores/AccountStore.swift` (terminal adoption and credential routing)
- `Sources/OpenUsage/App/AppContainer.swift`, `Services/DeviceProviderLogins.swift`
- `Sources/OpenUsage/Views/AddAccountSheet.swift`
- `AGENTS.md` fork exceptions, `docs/fork.md` and the fork wording in `docs/providers.md`,
  `docs/accounts.md`, `docs/architecture.md`
- `Tests/OpenUsageTests/AntigravityCLITests.swift`, `AntigravityIntegrationTests.swift`
- `script/fork/` and this page

## Known limits

- A new terminal account needs `agy` already installed and signed in in Terminal. OpenUsage cannot
  sign in to Antigravity for that mode, so sign in with the CLI itself first.
- One Mac has one terminal `agy` sign-in, so only one terminal Antigravity account can be connected.
  Multi-account use still works through private-profile accounts saved by upstream betas.
- The account name for a terminal account comes from the account row, not from the CLI: `agy usage`
  does not report which Google account it read. Rename the account if you want a different label.
- Each read starts the CLI, which is why automatic reads are never faster than the app's 5-minute
  interval and only one read runs at a time.
- A CLIProxyAPI hub cannot mirror an Antigravity login: the read happens on this Mac, not through the hub.
- A terminal read does not prune the CLI's logs: older `~/.gemini/antigravity-cli/log/cli-*.log` files
  stay. Upstream's #1809 cleanup runs only for its private-profile accounts.
- The build is signed but not notarized. Installed locally it launches normally; a copy that arrives by
  download or AirDrop will need a right-click **Open** the first time.