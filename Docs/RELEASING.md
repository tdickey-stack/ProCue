# Publishing a ProCue update

Source and releases: https://github.com/tdickey-stack/ProCue

The app reads `https://github.com/tdickey-stack/ProCue/releases/latest/download/appcast.xml`. Every published release must include the signed feed and its referenced update archive. The release must be a regular latest release (not a GitHub prerelease) for this stable URL to work. The title and notes identify these 0.x versions as test builds.

## One-time setup on a release Mac

- Install the Swift toolchain / Apple Command Line Tools, Python 3, and GitHub CLI. Authenticate `gh` to an account with access to this repository.
- Sparkle 2.10.1 is vendored; no runtime downloads or package resolution are needed to build the app. The first DMG build installs the three pinned packaging dependencies into `.build/dmg-tools`.
- The DMG wrapper keeps compatibility with Apple's Python 3.9 and applies dmgbuild 1.6.7's Finder background fix by removing the redundant `pBBk` record. Preview the finished installer on macOS when changing its layout.
- The private Ed25519 update key lives in the login Keychain under account **tv.crosspointe.ProCue**, created with `Vendor/Sparkle/bin/generate_keys --account tv.crosspointe.ProCue`. The public key is in `Resources/Info.plist`.
- **Keep a secure backup of that Keychain/signing key.** Never commit or upload the private key. On another release Mac, securely transfer/import it using Sparkle's documented `generate_keys -x` / `-f` options. Do not create a replacement key for existing users: without Developer ID signing, losing this key requires a new manual installation.
- No Apple Developer ID certificate is configured yet. The current build uses ad-hoc app signing, preserves Sparkle's vendor-signed helpers, and signs update archives/feeds with Ed25519. Before broad distribution, add Developer ID signing and notarization; a DMG alone does not satisfy Gatekeeper.

## Release sequence

1. Increase both `CFBundleShortVersionString` and numeric `CFBundleVersion` in `Resources/Info.plist`. Sparkle compares the build number; it must strictly increase.
2. Add `Docs/Releases/<version>.md`. Update operator documentation as needed.
3. Run `Scripts/test.sh` and verify the native UI. For an updater change, also exercise a lower-build test copy through download, verification, installation, and relaunch.
4. Run `Scripts/prepare-release.sh`. This builds both architectures, verifies code signatures, produces the DMG and app-only ZIP, signs the update feed/archive using the Keychain, and writes checksums into `build/releases/<version>/`.
5. Inspect the DMG's Applications shortcut, release notes, signed feed URL, minimum OS, and versions. Commit and push the exact source revision to `main`.
6. Run `Scripts/publish-release.sh`. It uploads all assets to a draft, then publishes it as the latest release. Do not modify a signed feed after generation or replace a released binary in place; fix issues in a new version.
7. Verify the public download links and check for updates from the installed app. Preserve the prior release as a manual fallback.

The update URL is HTTPS. `SUVerifyUpdateBeforeExtraction` and `SURequireSignedFeed` enforce signatures before extraction and before displaying feed information. ProCue schedules information-only checks with Sparkle’s `checkForUpdateInformation()` at launch and every six hours while idle. Keep Sparkle’s separate automatic prompts, automatic downloads, system profiling and signed-feed failure fallback disabled. Only operator-initiated updates lock the transport, save recovery and present install/relaunch controls.

## Source licensing

The source is public for inspection and collaboration. ProCue-specific code has not yet been assigned an open-source license. Third-party libraries retain their own licenses and notices in `Docs/THIRD_PARTY_NOTICES.md` and the app bundle. Do not remove the LGPL libltc source archive or license notices when distributing builds.
