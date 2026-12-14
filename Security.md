# Permissions and limits

Wiggle Room has two separately sandboxed executables. Both use the hardened runtime. See Apple’s [App Sandbox](https://developer.apple.com/documentation/security/app-sandbox) and [file access](https://developer.apple.com/documentation/security/accessing-files-from-the-macos-app-sandbox) documentation.

| Process | Access | Limits |
| --- | --- | --- |
| Wiggle Room | Its own container, 26 specific cache directories and files or folders approved in the macOS picker | No network client or server entitlement, administrator helper, Apple Events entitlement or access grant for your Codex login |
| WiggleRoomPlanner | Its own container, outbound network access and a read-only exception for the installed Wiggle Room.app to verify the caller | No cache folder exceptions, file picker grant, server entitlement or access grant for your usual Codex profile |

## What to check

Run `/bin/zsh verify.sh` after building. You can inspect each embedded signature with `codesign -d --entitlements -` followed by its app or XPC bundle path. A signature check is separate from checking the [Full Disk Access](https://support.apple.com/en-us/149699) list in System Settings → Privacy & Security. Wiggle Room does not request that permission, Accessibility, screen recording or administrator access. Decline unexpected requests.

The cache list uses Apple’s [temporary file exceptions](https://developer.apple.com/library/archive/documentation/Miscellaneous/Reference/EntitlementKeyReference/Chapters/AppSandboxTemporaryExceptionEntitlements.html). The operating system allows reads and writes across those named subtrees. The scanner further limits actions by location, owner, device, file type and filename. Cache contents can be private. A maliciously altered copy could misuse accessible folders. Do not install untrusted builds.

The picker gives read and write access to what you select, including descendants of a selected folder. Choose the narrowest location. No bookmarks are stored. Stop checking in Find more space, or quit Wiggle Room to end the session. For Downloads, hashing reads ZIP contents locally. The automatic cleaner never includes these review selections.

## Cleanup safeguards

The cache cleaner skips links, hard-linked files, other volumes, immutable files, cloud placeholders and unexpected names. It rechecks metadata and a nonblocking file lock before unlinking each candidate relative to an open directory. It does not recursively delete cache directories. These checks reduce risk. They cannot eliminate every race with another process. A program can ignore an advisory lock, and command-line tasks may be invisible to the running-app list. Never run cleanup during active installs, builds or tests.

The separate review path rechecks selected items. ZIP duplicates must still match a retained original. Approved tool folders move as whole directories, including their contents. An iCloud or Trash failure cannot fall back to permanent deletion. Only use offload with a verified remote copy and a current backup.

## Optional service

The private [XPC service](https://developer.apple.com/documentation/xpc/creating-xpc-services) uses the code hashes of the installed app and its embedded helper to authenticate the connection. The planner checks for the app at `~/Applications/Wiggle Room.app`. Moving it or changing its name prevents the connection. A local signature cannot protect against someone already able to replace both programs. This preview has no Developer ID signature, Apple notarization or independent security audit.

The helper verifies the OpenAI team and executable identifier. The CLI runs with a separate home and a fixed argument list. The service’s outbound network permission is not restricted by macOS to one domain. You are trusting the signed CLI and OpenAI when you connect. ChatGPT's existing Full Disk Access, if granted, is a separate setting. Wiggle Room neither needs nor changes it.

The signed CLI stores a separate file-based credential in the helper’s private Account directory. Treat that profile as sensitive. The menu app never gets the credential. There is no link to your existing Codex login. The CLI can keep its own diagnostics. Never include a container, profile or preferences in an archive. Share source only.

The service rebuilds the prompt from validated categories and bands. The only accepted reply is a complete permutation of existing A IDs and one optional B ID to review later. Missing, duplicated, unknown or added selections are rejected. The app never evaluates the reply as code. The optional CLI path and service limits can change. Local cleaning works independently.

## Storage history and scheduled moves

**Local data.** Daily records hold a date, free and total capacity and cache totals indexed by known category IDs. The optional folder comparison holds salted directory identity hashes, a date and sizes. These values are local to the app. A hash is not encryption. A user with access to the container may infer which tools you use. The CLI exposes named category totals to the user who runs it. The optional Codex planner receives only the narrower groups and bands.

**Read-only folder review.** The app uses metadata only in this view. The existing macOS picker entitlement is read/write and applies to the selected folder and its descendants. No folder bookmarks are saved. Hard links and verified APFS clones are counted once within the selected tree where possible. Diverged clones, unavailable clone metadata, purgeable bytes and snapshots can all affect the estimate.

**Trash and Undo.** A verified older-file batch can be restored only during its active review if the original directories and trashed files still match. Restore refuses to replace an existing file. Finder may be needed. The macOS Trash API takes a path, so a change between verification and the move cannot be ruled out. For scheduled moves, scope and age are rechecked. An identity mismatch pauses maintenance. No failed Trash operation falls back to permanent deletion.

**Scheduled moves.** Authorization is stored in the app’s persistent preferences after confirmation. The weekly rules only cover two built-in cache locations. They do not retain new directory grants. Homebrew’s installer or a CLI build may be invisible to the running-app check. A local attacker who can alter the app or its stored settings is outside this protection. Keeping scheduled moves disabled avoids unattended file changes.

## Verification scope

The included tests cover a disposable cache tree, changed files, links, locks, stale scans, selection boundaries, duplicate checking, plan validation and device-prompt parsing. They do not authenticate an account, charge a subscription, remove a real iCloud download or exercise a real move to Trash. These are regression tests. An independent review is still needed before broad distribution.

The tests also cover synthetic forecast data, goal selection, command validation, clone accounting where supported, optional folder history, changed files, simulated Trash and restoration, and weekly eligibility. They do not exercise live notification delivery, a real weekly run or a real system Trash operation.
