# Dependency Policy

This document describes how `swift-rnp` and the RNP macOS app manage their dependencies, how they are pinned, and how security issues in dependencies are handled.

## Vendored Native Dependencies

The macOS app bundles a self-contained `RNPFramework.xcframework` built by [`scripts/build-rnp-framework.sh`](../scripts/build-rnp-framework.sh). The framework is assembled from the following pinned sources:

| Component | Version / Ref | SHA-256 (tarball) | License | Source |
|---|---|---|---|---|
| rnp | `v0.19.0-rc.1` | `93502c869c2517923c4c599e9c565c54415265cd53e84ec0e179147445b49446` | BSD-2-Clause | https://github.com/rnpgp/rnp |
| Botan | `3.10.0` | `28a98475e05dc2052654397207b4a78e36e6309b662f7f2888feb78cc948cea6` | BSD-2-Clause | https://github.com/randombit/botan |
| json-c | `json-c-0.18-20240915` | `3112c1f25d39eca661fe3fc663431e130cc6e2f900c081738317fba49d29e298` | MIT | https://github.com/json-c/json-c |
| sexpp | `c641a2f36520bab783657a58650d9fda548b9dec` | N/A (git submodule) | BSD-2-Clause | https://github.com/rnpgp/sexpp |

The pinned hashes are stored in:

- `scripts/rnp-v0.19.0-rc.1.sha256`
- `scripts/Botan-3.10.0.sha256`
- `scripts/json-c-0.18-20240915.sha256`

`build-rnp-framework.sh` verifies each tarball against its hash before extraction. If the upstream tarball is replaced, the build fails.

### Updating a vendored dependency

1. Update the version/ref in `scripts/build-rnp-framework.sh`.
2. Delete the old `scripts/<component>-<old-version>.sha256` file.
3. Run `scripts/build-rnp-framework.sh`. The script downloads the new tarball and records its SHA-256.
4. Review the diff to `Vendor/SOURCES.md` and the new hash file.
5. Run the full test matrix (`swift test`, `xcodebuild` for `MailPlugin` and `RNP`) before committing.

## Swift Package Manager Dependencies

The app (`MailApp/RnpMail.xcodeproj`) and the `rnp-cli` package consume
[`swift-librnp`](https://github.com/rnpgp/swift-librnp) as a remote Swift
package. `swift-librnp` in turn loads the prebuilt `RNPFramework.xcframework`
through a `binaryTarget` release asset, so the librnp version the app ships is
the one the `swift-librnp` release was built from:

| Consumer | Package reference | Resolved pin |
|---|---|---|
| `MailApp/RnpMail.xcodeproj` | `swift-librnp`, branch `main` | `Package.resolved` in `MailApp/RnpMail.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/` |
| `rnp-cli/Package.swift` | `swift-librnp`, branch `main` | `rnp-cli/Package.resolved` |

Both consumers also reference [Sparkle](https://github.com/sparkle-project/Sparkle)
(container app updates) and, in `rnp-cli`, [swift-argument-parser](https://github.com/apple/swift-argument-parser).

The `swift-librnp` branch reference (rather than a release tag) is deliberate:
the v0.4.0 tag predates the `binaryTarget` checksum update in the upstream
manifest, so tag-based resolution would fetch the v0.1.0 asset, which was built
from librnp 0.18.1. The manifest on `main` points the binary target at the
v0.4.0 release asset, built from librnp `v0.19.0-rc.1` (rnpgp/swift-librnp
commits 020451d..a76bf05). The exact resolved revision is pinned by the checked-in
`Package.resolved` files, so builds are reproducible. Return both consumers to a
`from:` version pin once a swift-librnp tag carries the 0.19.0 asset reference.

Any new SPM dependency must:

- Pin an exact version or commit using `.exact(...)` or `.revision(...)` in `Package.swift`.
- Be reviewed by a CODEOWNER of the target that consumes it.
- Have a recorded rationale in this file under "SPM dependency rationales".

## CVE Response Policy

1. **Monitor.** The maintainers monitor the following sources:
   - GitHub Security Advisories for `rnpgp/rnp`, `randombit/botan`, and `json-c/json-c`.
   - `security@rnpgp.com` and the private security advisory queue.
   - Apple security updates relevant to macOS sandbox and MailKit.

2. **Triage.** A reported CVE is triaged within **5 business days**. Critical issues affecting secret key confidentiality, signature forgery, or sandbox escape are treated as P0.

3. **Assess impact.** We determine whether the CVE affects code paths used by RNP. For example, a vulnerability in GnuPG keyring import may not affect RNP because only GPG-compatible keyrings produced by librnp are used.

4. **Update or mitigate.**
   - If an updated upstream release is available, bump the pinned version in `build-rnp-framework.sh`, regenerate `RNPFramework.xcframework`, and update the SHA-256 files.
   - If no update is available, document a mitigation (e.g., disable a feature, add an input filter) and link to the upstream issue.

5. **Release.** Security fixes are released as a new patch version with a note in the release notes and a cross-reference to the CVE.

6. **Disclose.** Coordinated disclosure follows the policy in [`docs/SECURITY.md`](SECURITY.md).

## CODEOWNERS and Review Rules

- Changes to `scripts/build-rnp-framework.sh`, `Vendor/SOURCES.md`, or any `*.sha256` file require review by a maintainer listed in `CODEOWNERS` (to be created if the project grows beyond the current maintainer team).
- `.github/dependabot.yml` is intentionally not enabled for SPM because there are no SPM dependencies and because dependency bumps for the native framework must be coordinated with `build-rnp-framework.sh` rather than a lockfile-only update.

## License Compliance

All vendored components are Open Source. License texts and source URLs are summarized in [`Vendor/SOURCES.md`](../Vendor/SOURCES.md) and rendered in-app via the **About → Licenses** view.

## Unsupported Configurations

- Using a system `librnp` older than `0.18.1` is unsupported and blocked by documentation. CI tests against `v0.19.0-rc.1` and the rnp `main` branch.
- Replacing `RNPFramework.xcframework` with a locally built framework without updating `Vendor/SOURCES.md` and the SHA-256 files is allowed for local development only; release builds must use the pinned sources.
