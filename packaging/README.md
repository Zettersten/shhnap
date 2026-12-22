# Distribution runbook

Shnapp is a free Windows 11 app. Stable tags use the form **vX.Y.Z**. The tag supplies the portable and Velopack app version **X.Y.Z** and the Store package version **X.Y.Z.0**. A tag stages a draft GitHub Release; publication is a separate, reviewed action.

## Homebrew (macOS)

The macOS app is distributed as a Homebrew cask, rendered from `packaging/homebrew/shnapp.rb.in` for each `macos-vX.Y.Z` release. `packaging/homebrew/render-cask.sh` fills in the version and the DMG's SHA-256.

Users install from a tap, which is a separate repository named `Zettersten/homebrew-shnapp`:

```sh
brew install --cask zettersten/shnapp/shnapp
```

The macOS workflow (`.github/workflows/macos.yml`) renders the cask and pushes it to `Casks/shnapp.rb` in that repository after a release is published. The step is skipped until the `HOMEBREW_TAP_TOKEN` secret is set. The secret needs contents write access to `Zettersten/homebrew-shnapp`.

One-time setup:

1. Create the public repository `Zettersten/homebrew-shnapp` with a `Casks/` directory and a README.
2. Create a fine-grained token with contents write access to that repository, and store it as the `HOMEBREW_TAP_TOKEN` secret on this repository.
3. Publish a macOS release. The first run pushes `Casks/shnapp.rb`.

Official `homebrew-cask` adoption is blocked until the app is Developer ID signed and notarized. Homebrew ends support for casks that fail Gatekeeper checks, and the unsigned cask carries a caveat that asks users to clear the quarantine flag. Remove that caveat from `packaging/homebrew/shnapp.rb.in` when signing lands.

## Channel status

Use the [download page](https://shhnap.com/download/), [GitHub releases](https://github.com/Zettersten/shhnap/releases), [Scoop bucket](https://github.com/Zettersten/scoop-bucket), [Chocolatey package page](https://community.chocolatey.org/packages/shnapp), and [Microsoft Store listing](https://apps.microsoft.com/detail/9P7LX12F1V5L) for available downloads. On November 6, 2026, the [v3.0.1 release](https://github.com/Zettersten/shhnap/releases/tag/v3.0.1) and website downloads were public, and Scoop listed v3.0.1. Chocolatey v3.0.1 had been submitted for moderation; v2.1.0 remained its latest approved version. The [WinGet first-listing PR](https://github.com/microsoft/winget-pkgs/pull/445332) targeted v3.0.1 and was under Microsoft validation and review. Microsoft Store submission 2, with v3.0.1.0 x64 and ARM64 packages and refreshed screenshots, was in certification; the public Store listing still served v2.1.0.0 until approval. A catalog submission becomes available only after that catalog accepts it.

The website recommends the x64 or ARM64 Velopack installer when the release metadata includes verified installers. It keeps the portable ZIP available beside each installer. Published v1 metadata and an unavailable feed leave the current ZIP links and extraction instructions in place. Scoop and Chocolatey consume the ZIP assets; WinGet package candidates also target the ZIP assets rather than the Velopack installer.

## Direct installer and portable build

For each architecture, the release workflow publishes two separate distributions:

| Distribution | Release assets and use |
| --- | --- |
| Velopack direct install | `Shnapp-v{version}-{arch}.exe` and its `.sha256` file are the website's preferred downloads when present. The same release also carries `ErikZettersten.Shnapp.{arch}-{version}-win-{arch}-full.nupkg`, `releases.win-{arch}.json`, `assets.win-{arch}.json`, and `RELEASES-win-{arch}` for Velopack's update and deployment protocol. The release build currently publishes full packages, without delta packages. |
| Portable ZIP | `Shnapp-win-{arch}.zip` and its `.sha256` file remain available for direct ZIP users and the Scoop and Chocolatey channels, and as inputs to pending WinGet packages. |

`{arch}` is `x64` or `arm64`. The [Velopack Windows installer](https://docs.velopack.io/packaging/operating-systems/windows) is per-user and installs under `%LOCALAPPDATA%\ErikZettersten.Shnapp.{arch}` by default. The app keeps its library and preferences separately under `%LOCALAPPDATA%\Shnapp`. The installer launches Shnapp after setup; it does not convert or remove an existing portable ZIP copy.

### Portable ZIP layout

The v2 ZIP contains a self-contained **app** and its WinUI libraries for x64 or ARM64 in a versioned folder:

| ZIP location | Purpose |
| --- | --- |
| Root Shnapp.exe | Stable launcher used by existing v1.0.5 installs and the restart updater. |
| Root current-version.txt | Selects the active version. |
| Root LICENSE and THIRD_PARTY_NOTICES.txt | Required distribution notices. |
| versions/vX.Y.Z/Shnapp.exe and DLLs | App and native WinUI components. Registration-free WinRT activation requires the DLLs beside the executable. |
| versions/vX.Y.Z/Shnapp.pri | App resources. |
| versions/vX.Y.Z/LICENSE and THIRD_PARTY_NOTICES files | Notices for the exact bundled dependencies. |

Keep the ZIP layout intact. The launcher and version pointer maintain the v1.0.5 updater protocol; replacing them with one bare EXE would break in-place updates. v1 ZIPs used a single-file payload; v2 uses a multi-file payload because WinUI activation needs its native DLLs beside the app executable.

### Signing and verification

CI tests and builds x64 on pull requests and main without signing access. A stable tag uses the **release-signing** Actions environment, restricted to `v*` tags and requiring review by Zettersten (self review is allowed). Signed releases use the Azure Artifact Signing Public Trust profile `shnapp-public-trust` in account `nenvy-sa` (East US). The validated publisher is Nenvy LLC. Artifact Signing keeps the private key in Azure; it does not issue a PFX.

The package job signs in to Azure with GitHub OIDC. The Microsoft Entra application must have a federated credential with issuer `https://token.actions.githubusercontent.com`, audience `api://AzureADTokenExchange`, and the repository's immutable environment subject `repo:Zettersten@183147/shhnap@1398115744:environment:release-signing`. Assign that application's service principal **Artifact Signing Certificate Profile Signer** on this certificate profile. Scope the role to the profile rather than the subscription. A repo or environment rename requires checking the GitHub OIDC subject again.

Set `AZURE_CLIENT_ID`, `AZURE_TENANT_ID`, and `AZURE_SUBSCRIPTION_ID` as **environment secrets** in `release-signing`, as recommended by `azure/login`. Set the remaining names as **environment variables**. These IDs are not passwords, and no signing key is stored in GitHub:

| Name | Value |
| --- | --- |
| `AZURE_CLIENT_ID` | Application (client) ID of the federated Microsoft Entra app. |
| `AZURE_TENANT_ID` | Nenvy tenant ID. |
| `AZURE_SUBSCRIPTION_ID` | Subscription containing the Artifact Signing account. |
| `ARTIFACT_SIGNING_ENDPOINT` | `https://eus.codesigning.azure.net/` |
| `ARTIFACT_SIGNING_ACCOUNT_NAME` | `nenvy-sa` |
| `ARTIFACT_SIGNING_CERTIFICATE_PROFILE_NAME` | `shnapp-public-trust` |
| `ARTIFACT_SIGNING_EXPECTED_PUBLISHER` | `Nenvy LLC` |
| `ARTIFACT_SIGNING_PROFILE_EKU` | Profile-specific EKU OID shown by the active certificate in Azure. This stays with the profile when its short-lived leaf certificate rotates. |

The tag job uses Microsoft's Artifact Signing SignTool client to sign and RFC 3161 time-stamp the portable launcher, app executable, Shnapp DLLs, and bundled Velopack DLL before archiving them. Velopack signs the packaged Shnapp app and Setup EXE with `--azureTrustedSignFile`. The job then verifies Authenticode trust and a timestamp on **every** EXE and DLL in the emitted ZIP and full Velopack package. Shnapp-owned binaries and the Setup EXE must also match the validated publisher and profile-specific EKU; vendor binaries must carry a trusted, time-stamped signature. An unavailable Azure identity, missing role, invalid signature, missing timestamp, or unexpected Shnapp signer stops packaging before any draft release is staged. The current Velopack build emits a Setup EXE and full package; it does not emit an MSI. Certificate thumbprints rotate and must not be pinned as the long-term release identity.

**v1.0.12 and v1.0.13 are explicit unsigned exceptions.** Their tag builds skip the certificate requirement, signature steps, and signature checks, while retaining ZIP layout, Velopack feed, checksum, exact asset, and publication checks. Their portable executables, installers, and packaged apps are unsigned; Windows may show an Unknown publisher or SmartScreen warning. The release notes and download page disclose this. Signing remains required for later tags.

A stable tag builds both architectures, verifies the ZIP layouts, Velopack packages and feeds, and SHA-256 sidecars, uploads 16 release assets, re-downloads them, checks their bytes, and creates catalog candidates. The x64 package job starts the versioned ZIP app with an isolated data root and requires its launcher health signal before archiving it. The successful tag run also records its exact commit and asset hashes as a separate Actions artifact. Smoke-test the x64 installer, its launch, update through Settings, and uninstall on Windows 11. Also test x64 ZIP capture, annotation, save, share, startup, and direct update. ARM64 is built and checked structurally in CI; record the lack of a device test until one is available. Review license notices and SmartScreen behavior for the exact build.

## Cut and publish a release

1. Merge the reviewed change to main through a pull request. The `main` ruleset requires the x64 build/test, release-script tests, and strict website build checks. Release notes are generated from merged pull requests; the tag run requires at least one change.
2. Confirm [GitHub release immutability](https://docs.github.com/en/code-security/how-tos/secure-your-supply-chain/establish-provenance-and-integrity/prevent-release-changes) is enabled. For signed releases, confirm the signing environment secrets and variables, federated credential, and profile-scoped signer role above are ready; v1.0.12 and v1.0.13 use reviewed unsigned exceptions. Create and push a stable vX.Y.Z tag on a commit reachable from main. The `v*` ruleset blocks tag updates and deletions. **Windows build and release** runs tests, packages both ZIPs and both Velopack installers and update feeds, generates version-specific notes, and stages a **draft** GitHub Release. A retry uploads only missing assets whose existing draft siblings match the current build; changed draft assets stop the job for review.
3. Inspect the successful Actions run, the draft's **New in vX.Y.Z** notes, all 16 assets (eight per architecture), the **Release-evidence-vX.Y.Z** artifact, and the **Catalog-candidates-vX.Y.Z** artifact. Check the installer and ZIP checksum sidecars and confirm each `releases.win-{arch}.json` points to its matching full `.nupkg`. Download and smoke-test the x64 installer and ZIP. Edit the draft notes if needed before publication.
4. The **release-publication** Actions environment is restricted to `main` and requires review by Zettersten; self review is currently allowed. Add its environment secret `RELEASE_SETTINGS_TOKEN`: a fine-grained GitHub PAT scoped to this repository with **Administration: read**. The manual publisher uses it only to read the [immutable-releases setting](https://docs.github.com/en/rest/repos/repos#get-the-immutable-releases-setting-for-a-repository); the normal `GITHUB_TOKEN` cannot request that permission. Run **Actions → Windows build and release → Run workflow → publish-github-release** on main with the exact tag. The job requires immutability enabled, verifies that the tag still points to the successful staged build commit, compares every draft asset with that build's recorded SHA-256, validates the feed inputs, and then makes the release public. A missing secret or failed provenance check stops publication; do not replace draft bytes to bypass it.
5. The same operation writes schema-version 2 **latest.json** to the separate [**release-metadata** branch](https://github.com/Zettersten/shhnap/tree/release-metadata) and reports whether the public release and feed match. Its `installers` entries carry the Setup URLs and hashes; `downloads` retains the ZIP URLs and hashes. The [download page](https://shhnap.com/download/) fetches the version, release notes, and verified URLs at runtime from [the raw feed](https://raw.githubusercontent.com/Zettersten/shhnap/release-metadata/latest.json). It prefers installers for a valid v2 feed and retains ZIP links for v1 or unavailable metadata. This branch lets a release update the website without rebuilding it. Its ruleset blocks force pushes and deletions. A normal PR merge does not change the feed. The publisher verifies public stable release assets and refuses to roll the feed back to an older version.
6. Verify the feed and website show the new version, that both Setup downloads and their checksums resolve, and that both portable ZIP links and checksums still resolve. Inspect the downstream Scoop, WinGet, and Chocolatey job summaries and verify each public catalog separately. The site can display the GitHub downloads immediately; show a package-manager version as available only after its catalog accepts it.

If a release became public but feed publication failed, the workflow summary marks the partial state. Run **refresh-release-metadata** with that public tag. It verifies the release again and republishes latest.json without creating a release or rerunning catalog submissions. Fix the cause if it fails. Never replace public asset bytes at an existing tag: release immutability, the portable catalogs, and Velopack feeds pin them.

## Channel jobs and credentials

| Channel | Workflow and operator action |
| --- | --- |
| Scoop | As of November 6, 2026, the [owner bucket](https://github.com/Zettersten/scoop-bucket/blob/main/bucket/shnapp.json) lists v3.0.1 with release URLs and SHA-256 hashes. **Scoop catalog** checks the exact public version. On release publication it can dispatch the bucket's Excavator if the optional Actions secret **SCOOP_BUCKET_TOKEN** has Actions write access to Zettersten/scoop-bucket. Without it, the scheduled Excavator checks every four hours. A pending summary means verify or rerun the job after the bucket commits the update. |
| WinGet | As of November 6, 2026, the [first-listing PR](https://github.com/microsoft/winget-pkgs/pull/445332) targets v3.0.1 and is under Microsoft validation and review. **WinGet catalog** verifies the public x64 and ARM64 assets and submits an update PR after release publication when the package is listed and no Shnapp PR is open. While the first listing is pending, the workflow saves a verified candidate but cannot publish it; update the open first-listing PR to the latest single version or submit a new first-listing PR after closing it. **WINGET_CREATE_GITHUB_TOKEN** is an Actions secret containing a classic GitHub PAT with `public_repo` scope; GitHub's built-in token cannot open a PR against microsoft/winget-pkgs. Microsoft validation and review remain the publication gate. |
| Chocolatey | As of November 6, 2026, v3.0.1 had been [submitted](https://github.com/Zettersten/shhnap/actions/runs/42250917522) and awaited moderation; [v2.1.0](https://community.chocolatey.org/packages/shnapp/2.1.0) remained the latest approved package. **Chocolatey catalog** runs once after a public GitHub release and remains available manually for reruns or `verify_only` checks. Each new version becomes available to users only after Chocolatey approves it, so the catalog may lag GitHub releases. Never place the key in source, logs, issues, or chat. |
| Microsoft Store | As of November 6, 2026, submission 2 with v3.0.1.0 x64 and ARM64 upload packages and refreshed screenshots was in certification. The [first listing](https://apps.microsoft.com/detail/9P7LX12F1V5L) remains public. **Microsoft Store package candidates** is a manual build and validation workflow for a public tag. It uses repository variables **STORE_IDENTITY_NAME**, **STORE_IDENTITY_PUBLISHER**, and **STORE_PUBLISHER_DISPLAY_NAME** and produces unsigned x64 and ARM64 MSIX/MSIXUPLOAD candidates; Partner Center submission is separate. The ARM64 package has not been run on ARM64 hardware. Device testing remains necessary before enabling automated Store submissions with Partner Center credentials. |

WinGet and Chocolatey run once when a release is published. They regenerate candidates from the release tag's reviewed templates on rerun, so a later main branch change cannot silently change an older version's install script. If moderation requires a catalog-only correction, first merge and review that correction, then rerun the channel workflow with its exact `catalog_source_sha` commit input. For Chocolatey, use `verify_only` with that SHA to test the corrected package before submission. To replace an existing version still under moderation, rerun **Chocolatey catalog** with the same SHA and `resubmit_under_moderation=true`; the workflow checks that the version is unpublished before testing and again before pushing. Do not use this path for an approved version. The channel workflows do not poll catalogs. If an external review gate blocks submission, run that channel's workflow manually with the public release tag after the gate clears. If Chocolatey already has a page for a rejected version, resolve that version's moderation with Chocolatey before retrying.

The Store identity is **24664Nenvy.Shnapp**, Publisher **CN=B431E658-A1AD-472F-8DC9-270D1AFEB32C**, display name **Nenvy**, Store ID **9P7LX12F1V5L**. See the [Store listing record](store/LISTING-DRAFT.md) and [public listing](https://apps.microsoft.com/detail/9P7LX12F1V5L). The Store edition receives updates through Microsoft Store.

## How users receive updates

Velopack-installed copies use the architecture-specific GitHub release feed through `GithubSource`. Shnapp checks for an update, downloads the matching Velopack package, and shows when a restart is needed. **Settings → About & Updates** can save work and restart through Velopack; a prepared update can also apply on a later launch through Velopack's startup behavior. The release must retain each `releases.win-{arch}.json` file and its matching full `.nupkg` for this path to work. An existing ZIP installation does not migrate to Velopack automatically; install the Setup EXE to switch channels and retire the old ZIP copy separately.

Direct ZIP installs check stable GitHub releases, verify the matching architecture and SHA-256 digest, stage a new version, and switch the launcher to it on the next restart. The app leaves the running version intact and retains a previous version for fallback. The v1.0.5 launcher remains in place; a launcher security fix or incompatible protocol needs a fresh ZIP replacement. Older installs without the launcher need one manual replacement.

Scoop and Chocolatey installs use their package managers' upgrade commands after the new manifest or package is accepted. WinGet installs will use WinGet after its first listing is accepted. Shnapp offers an in-app update action that saves work, closes, and invokes the relevant manager; a GitHub release by itself does not update those catalogs or installed copies. Store installs use StoreContext and receive Store-certified packages through Microsoft Store. Store and package-manager policies, elevation, and user settings may require a prompt or explicit upgrade.
