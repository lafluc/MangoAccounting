# Building and distributing MangoAccounting

The app is a macOS `.app` handed directly to users, who replace their copy in
place. Their data survives because it lives in the sandbox container keyed by the
bundle identifier — so **never change `PRODUCT_BUNDLE_IDENTIFIER`**
(`bingbangbongVibeCoding.MangoAccounting`). Changing it would orphan every user's
ledger.

## Build

```
./distribution/build-release.sh [auto|developer-id|development]
```

With no argument the script picks `developer-id` if `security find-identity -v
-p codesigning` lists a "Developer ID Application" identity, otherwise
`development` if it lists an "Apple Development" identity, and stops if it finds
neither. It then:

1. deletes the previous archive, export and `build/source-commit`, and notes
   the current commit and whether the working tree is clean;
2. archives the Release configuration as a universal x86_64 + arm64 binary
   (`xcodebuild archive`, team `LUR83WQX7W`, `-allowProvisioningUpdates`) into
   `build/MangoAccounting.xcarchive`;
3. exports the archive with `distribution/ExportOptions-DeveloperID.plist` or
   `distribution/ExportOptions-Development.plist` to
   `build/export/MangoAccounting.app`;
4. prints the signature, the version and build number, and the architectures;
5. zips the app with `ditto` as `build/MangoAccounting-<version>.zip`. `ditto`
   keeps the extended attributes that the code signature depends on; the Finder
   and `zip` do not;
6. writes the commit and the state of the working tree from step 1 to
   `build/source-commit`, which `publish-release.sh` reads. The script writes
   this file last, so a build that fails on the way leaves no record, and
   `publish-release.sh` then refuses to publish.

## Signing: the two options

| | Developer ID + notarised | Apple Development |
|---|---|---|
| Needs | paid Apple Developer Program | free Apple ID |
| First launch | opens on a double click | Gatekeeper blocks it; user allows it once under System Settings → Privacy & Security → Open Anyway (right-click → Open no longer bypasses it on macOS 15+) |
| What has shipped so far | — | this one |

If `security find-identity -v -p codesigning` lists nothing, open
**Xcode → Settings → Accounts**, add your Apple ID, and let Xcode create a
certificate.

## Notarising (Developer ID only)

Store the credential once, so no secret ever appears on a command line:

```
xcrun notarytool store-credentials MangoNotary --apple-id <your-apple-id> --team-id LUR83WQX7W
```

That prompts for an app-specific password, created at appleid.apple.com. Then per
release:

```
ditto -c -k --keepParent build/export/MangoAccounting.app build/MangoAccounting.zip
xcrun notarytool submit build/MangoAccounting.zip --keychain-profile MangoNotary --wait
xcrun stapler staple build/export/MangoAccounting.app
spctl -a -vvv --type execute build/export/MangoAccounting.app
```

The last command should report `accepted`. Send the zip, not the raw `.app`, so
the signature survives the transfer.

## Version numbers

Bump `MARKETING_VERSION` (for example `2.0`) and `CURRENT_PROJECT_VERSION` (an
integer that grows with every build) in `MangoAccounting.xcodeproj/project.pbxproj`.
Set the same value in every target and configuration; the app shows them in
Settings and the scripts read them from the built app. Version 2.0 is build 4.
They sat at `1.0` / `1` across the first builds, which made a new build
indistinguishable from the old one.

Add a section `## [<version>] - <date>` to the top of [CHANGELOG.md](../CHANGELOG.md)
in the same commit. `publish-release.sh` uses that section as the release notes.

## Before shipping an update

```
xcodebuild test -project MangoAccounting.xcodeproj -scheme MangoAccounting -destination 'platform=macOS,arch=arm64'
```

This command runs the unit tests and the UI tests (`MangoAccountingUITests`).
The UI tests launch the app, move the mouse and type, so leave the Mac unlocked
and don't touch it until they finish. They run against a fresh, throwaway store,
never against the data of the installed app. To run only the unit tests, add
`-only-testing:MangoAccountingTests`:

```
xcodebuild test -project MangoAccounting.xcodeproj -scheme MangoAccounting -destination 'platform=macOS,arch=arm64' -only-testing:MangoAccountingTests
```

Run the full suite, UI tests included, before a release. It includes a test that
writes a database with the *shipped* data model and reopens it with the current
one, which is the guarantee that an update does not cost anyone their records.
Take that failing as a blocker.

## Publishing a release

Users download from the link in the top-level [README](../README.md#download-and-install),
which always points at the newest GitHub release. For each new version:

1. Bump the version numbers and write the changelog section (above), and run
   the tests.
2. Commit and push to `main`.
3. Make sure the active GitHub account is the owner of the repository
   (`gh api user --jq .login` prints it; if it prints another account, run
   `gh auth switch --user lafluc`, and switch back after publishing).
4. Build the app:

```
./distribution/build-release.sh
```

5. For a Developer ID build, notarise and staple the app now (see
   [Notarising](#notarising-developer-id-only)). The publish script checks the
   ticket with `xcrun stapler validate` and refuses without it.
6. Check, then publish:

```
./distribution/publish-release.sh --dry-run
./distribution/publish-release.sh
```

`publish-release.sh` reads the version from the built app and makes the tag
`v<version>`. It refuses to publish when there is no finished build, when the
build was made with uncommitted changes, when the build is not from the current
tip of `origin/main`, when the active GitHub account is not the owner of the
repository (the message names the account and the `gh auth switch` command),
when `codesign --verify --deep --strict` fails on the app, when the app is signed
with Developer ID but `xcrun stapler validate` fails, or when a release with that
tag already exists. It zips
the app again with `ditto` and uploads it as `MangoAccounting.zip` every time.
Keep that name, because the README's download link depends on it.

The release notes are the body of the `## [<version>]` section in
`CHANGELOG.md`, followed by one line that links to the install instructions. If
the changelog has no section for the version, the script warns and uses only
that line.

`--dry-run` runs the same checks, but reports a failed check as "would refuse"
instead of stopping, and then prints the notes and the `ditto` and
`gh release create` commands it would run. It creates and uploads nothing. If no
build exists yet, it reads the version from the project instead.
