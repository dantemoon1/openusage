# This fork

A personal fork of [OpenUsage](https://github.com/robinebers/openusage) that keeps Antigravity usage
tracking, read through Google's official Antigravity CLI. Upstream removed its Antigravity provider in
[#1751](https://github.com/robinebers/openusage/pull/1751) because it read Google's internal quota
endpoint with the user's OAuth token. This fork does not restore that: it runs the CLI's own read-only
`agy usage --json` subcommand instead.

- Fork: `https://github.com/dantemoon1/openusage`
- Branch: `antigravity-cli` (branched from upstream `main`)
- Remotes: `origin` = the fork, `upstream` = `https://github.com/robinebers/openusage.git`

## What the Antigravity change does and does not do

| It does | It never does |
||---|
| Run `agy usage --json` (Antigravity CLI 1.5.22 or newer) | Call a Google quota endpoint |
| Map the four quota windows it prints | Handle, refresh, store or log an Antigravity token |
| Store a marker, not a secret, for the account | Spoof an Antigravity client or user agent |
| Bound every read by time, output size and cancellation | Start a model or spend quota to read usage |
| Look for `agy` where macOS installs it | Read the CLI's files, Keychain items or databases |

Google's [terms](https://antigravity.google/terms) allow running the unmodified Antigravity harness
through its supported interfaces, including the CLI in headless mode, and forbid using Antigravity
entitlements or credentials (such as OAuth tokens) directly in third-party software. This fork stays on
the allowed side of that line.

## Data this fork keeps

The fork keeps the real bundle identifier `com.robinebers.openusage` and the same storage namespaces, so
a build installed over the existing app keeps:

- every account, its name, its id and its place in the order;
- every stored sign-in in the Keychain service `com.robinebers.openusage.accounts`;
- the dashboard layout, hidden metrics, pins and metric order (`openusage.layout.v2`);
- every setting in `com.robinebers.openusage.plist` and the Application Support folders.

### The signing caveat, and what it means for the Keychain

The installed app is signed by `Developer ID Application: SUNSTORY LLC (QC3D3H67V9)`. Its Keychain items
carry an access list that trusts `/Applications/OpenUsage.app` **and** a partition entry pinned to that
team id. A build signed by anyone else is not on that list, so macOS asks once per item:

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
- `rollback.sh` restores the app and the saved preferences, and leaves Keychain items alone.

## Taking upstream changes

```sh
script/fork/update_from_upstream.sh
```

It fetches `upstream`, lists what is new and which files both sides touched, merges `upstream/main` into
the branch, stops on conflicts, then runs `swift build`, `script/test_quiet.sh` and
`script/fork/build_release.sh`. **It never installs.** Review the build, then install it by hand.

When a merge conflicts, the files this fork owns are:

- `Sources/OpenUsage/Models/Account.swift` (`ProviderKind.antigravity`, `ProviderAuthMethod.cli`,
  `AccountCredential.cli`)
- `Sources/OpenUsage/Providers/Antigravity/` and `Resources/ProviderIcons/antigravity.svg`
- `Sources/OpenUsage/Providers/AccountProviderRuntime*.swift`
- `Sources/OpenUsage/Services/DeviceProviderLogins.swift`, `Sources/OpenUsage/Views/AddAccountSheet.swift`,
  `Sources/OpenUsage/Views/AccountDetailView.swift`, `Sources/OpenUsage/Stores/LayoutV1Keys.swift`
- `Sources/OpenUsage/Development/DemoFactory.swift`
- `Tests/OpenUsageTests/Antigravity*.swift`, `AccountStoreTests`, `LimitsEnvelopeTests`,
  `ResetClaimServiceTests`, `CLIProxyHubTests`
- `script/fork/` and this page

## Known limits

- `agy` must already be installed and signed in. OpenUsage cannot sign in to Antigravity, so a new account
  needs the CLI's own sign-in first.
- One Mac has one `agy` sign-in, so only one Antigravity account can be connected.
- The account name comes from the account row, not from the CLI: `agy usage` does not report which
  Google account it read. Rename the account if you want a different label.
- Each read starts the CLI, which is why automatic reads are never faster than the app's 5-minute
  interval and only one read runs at a time.
- A CLIProxyAPI hub cannot mirror an Antigravity login: the read happens on this Mac, not through the hub.
- The build is signed but not notarized. Installed locally it launches normally; a copy that arrives by
  download or AirDrop will need a right-click **Open** the first time.
