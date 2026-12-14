# Wiggle Room 1.5 for Mac

Wiggle Room shows free space in your menu bar. Click the wavy W to see how much space you could free. **Ready to clear** shows the categories. Uncheck any you want to keep. **Free up** permanently removes selected cache files. Finish installs and builds first. Some downloads may need an internet connection to replace.

If you used an earlier preview under a different name, quit it before opening Wiggle Room. This version has its own settings, storage history and optional Codex login. It leaves the earlier app and its data in place.

## Try it for free

This source preview is for people comfortable reading code and using Terminal. It requires Xcode 26 or newer with the macOS SDK. The app targets macOS 15. Xcode 26.0 itself requires macOS 15.6 or newer. Check [Apple’s Xcode requirements](https://developer.apple.com/xcode/system-requirements/) for your build machine. The local build targets the architecture of the Mac that builds it. It has been tried on Apple silicon.

1. Get the ZIP from someone you trust. Run `shasum -a 256` followed by a space and drag the ZIP into Terminal. Compare the result with what the sender gives you over a separate trusted channel. A matching hash checks the copy. It does not certify the code.
2. Unzip it and review the Swift files, both entitlement lists and the scripts. A build script runs with your normal Terminal permissions. If you're unsure, wait for a signed and notarized release. Keep Gatekeeper on.
3. In Terminal type `cd `, drag in the extracted folder and press Return. With Xcode installed and selected, run the following lines one at a time. Stop on any error. The build stops if `Wiggle Room.app` already exists at the destination.

```sh
/bin/zsh test.sh
/bin/zsh build.sh "$HOME/Applications"
/bin/zsh verify.sh
open "$HOME/Applications/Wiggle Room.app"
```

The tests use disposable files. The build uses Apple frameworks with no third-party package downloads. It signs two executables locally. The verifier compares the signed permissions with the included lists. Local signatures do not establish a publisher identity. Never turn off Mac security features or grant Full Disk Access for Wiggle Room.

## What happens when you click

The menu bar checks disk space every 30 seconds. Wiggle Room scans at launch and when the panel opens with a scan over two minutes old. The circular arrow rescans. An outdated estimate requires a new click. Weekly moves to Trash are off until you enable them separately.

- **Ready to clear** covers specific package downloads, selected app web caches, Spotify streaming cache and Xcode modules. See [the full list](Resources/WiggleRoom.entitlements). Clearing caches may slow your next launch, build or install. Wiggle Room skips projects and general temporary folders.
- **In use** shows caches set aside for running apps. Finish your work, quit those apps yourself, then rescan. Running-app checks and advisory locks cannot detect every process or write.
- **Find more space** offers separate reviews for Downloads, iCloud Drive and Developer Tools. Pick a location, then use the Mac file picker to grant access. Choose Downloads for top-level DMGs and PKGs over 14 days old, or identical ZIP files over a day old. ZIPs are compared by size and SHA-256. Developer tool review is limited to a separately selected npx, Playwright or iOS DeviceSupport folder. These items require selection and confirmation before moving to Trash. Check the contents of folders yourself before approving a move. Trash still takes space until you empty it.
- **Check iCloud Drive** considers downloaded files that macOS reports as uploaded, current and conflict-free. For a selected folder Wiggle Room only checks top-level files of at least 10 MB unused and unchanged for 14 days. After confirmation Wiggle Room asks macOS to [remove the local download](https://developer.apple.com/documentation/foundation/filemanager/evictubiquitousitem%28at%3A%29). It skips uncertain sync states. You need internet to download the files again.
- **Settings → Last cleanup** shows the measured gain in free space first when it increases after a cache cleanup. Cache bytes are listed separately. Shared disk blocks and other programs can change the result. Preferences and the latest totals stay in the app container.

The question mark in **Find more space** explains access, Trash and iCloud. **Stop checking** ends the current folder review. Switching locations clears your selection. With Reduce Motion on, navigation uses a short fade and the artwork stays still. Reduce Transparency uses an opaque panel.

## Forecast and goal

Open the graph under the free space number. The app keeps one local point per day for up to 120 days. The graph shows observations while the app was running. Hover to inspect a point. The forecast needs five days with readings in the last two weeks. It uses the median daily change between observations. A stable or rising free space trend has no projected full date.

**What changed** lists the net change in free space and changes in monitored cache sizes between complete scans. A project, a download or a system update can change free space without appearing in this list. **System storage** shows capacity and swap when available. It links to macOS Storage settings for more detail.

**Goals and alerts** starts with a 50 GB goal. The suggested plan uses only enabled, idle cache categories. It looks for the smallest total that meets the shortfall. If the goal is out of reach, the plan shows what would remain. Checkboxes in the plan apply to that cleanup only. The main **Free up** button still clears the full enabled selection. The app never sends a copied summary for you. The summary contains approximate size bands and broad category labels. Copying it puts that information on your system clipboard.

**Warn me about low space** and **Weekly storage review** are optional local notifications. They require your permission and run while the app is open. The weekly review checks for at least 1 GB of eligible caches. It does not change files. Pause alerts for a day in Goals and alerts. Turning history off clears disk trends and saved folder comparisons. The latest cleanup receipt is separate.

## Review more files

- **Explore a folder** measures metadata under a local subfolder you select. Open the largest subfolders or reveal a file in Finder. A scan has a 15-second and 150,000-entry limit and displays the largest 100 entries per level. Choose **Save sizes** to keep one comparison point for up to 512 directories. Only salted identities and totals are saved. The picker grants end when you leave this review. A new measurement needs access again.
- **Older files** reviews one specific folder at a time for Xcode intermediates, Gradle downloads, logs, crash reports, or cached VS Code or Cursor installers. You set the age and select individual files. It lists up to 500 matches. A confirmed move uses Trash. Undo is available during the review when macOS allows the app to verify the moved files. Otherwise check Finder’s Trash for Put Back.

## Optional weekly moves

**Settings → Weekly maintenance** is off by default. It is separate from the weekly reminder. Check the categories, choose 30, 60 or 90 days, inspect the estimate and confirm to allow future moves without a new prompt. Only compiled Xcode cache modules and matching Homebrew bottle downloads qualify. The first run is due seven days later. The menu app must be running on AC power with the panel closed on its home page. It checks at most once per week. It moves up to 100 files to Trash and records a summary in Settings. It never empties Trash. Space is still used until you empty it.

Older files, Downloads, iCloud, selected folders and projects are excluded from scheduled moves. Tracking cannot detect every terminal build or script. Keep maintenance off if you rely on offline packages or run unattended builds. Disabling maintenance stops future runs. A move already in progress may finish.

## Read-only command line

After a local build in your personal Applications folder, you or your coding agent can inspect the app’s summary in Terminal.

```sh
tool="$HOME/Applications/Wiggle Room.app/Contents/MacOS/WiggleRoom"
"$tool" status
"$tool" changes --days 14
"$tool" system
"$tool" cleanup
"$tool" plan
"$tool" capabilities
```

All commands return JSON. **scan** and **cleanup** both check the supported cache folders. **plan** includes the selected groups for the goal. The command line never removes or moves anything. Its responses contain aggregate sizes and cache labels, which can reveal which apps you use. Only share the output you intend to share. An external agent can still have permissions of its own.

## Optional automatic planning

Cleanup works offline with no account. To let Codex sort selected categories, install the ChatGPT Mac app in Applications, then open **Settings → Plan with Codex → Connect my account**. Use your own eligible account. This preview recognizes the OpenAI-signed Codex CLI at one specific location in ChatGPT. An update could move it. Claude has no built-in sign-in. You may share an anonymous summary or use the read-only CLI with an agent of your choice.

The planner uses its own [ChatGPT device login](https://developers.openai.com/codex/auth/). Device login must be available on your account. Enter only the one-time code you requested in Wiggle Room, only at `auth.openai.com`. Never send a code to the person who shared Wiggle Room. Local cleanup works if you leave this off.

When enabled, **Free up** sends broad cache groups, anonymous IDs and size ranges to OpenAI using your account. Normal service metadata and usage limits apply. Wiggle Room has no API key or billing account. If Codex fails or times out, the same selection is cleaned locally. The report says which planner was used.

Turning planning off leaves the dedicated session available. **Sign out of Wiggle Room’s Codex connection** asks the CLI to sign out of that profile. Sign out before uninstalling. Turn off **Open at login**, quit Wiggle Room in Settings and move Wiggle Room.app to Trash. macOS can retain application containers after the app is removed.

Read [Security.md](Security.md) for what each process can do and the remaining risks.
