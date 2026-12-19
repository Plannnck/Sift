# Sift for Mac

Sift is a native macOS menu bar app for reviewing caches, old logs and large downloads. It also checks downloads for warning signs and shows live CPU, memory and disk usage. Scans run locally. You choose which items go to Trash.

<p align="center">
  <img src="Docs/dashboard.png" width="320" alt="Sift dashboard with available disk space and four tools">
  <img src="Docs/cleanup.png" width="320" alt="Cleanup review in dark mode with Firefox selected and Chrome locked while open">
</p>

## Build and launch

You need macOS 14 or later and Xcode with Swift 5.9 or later. Sift uses Apple frameworks and has no external Swift package dependencies.

```sh
git clone https://github.com/Plannnck/Sift.git
cd Sift
./build.sh
open Sift.app
```

The script builds and signs `Sift.app` locally for your Mac. Quit Sift before rebuilding. The generated app is signed ad hoc and has not been notarized for distribution.

Click the **sparkles** icon on the right side of the Mac menu bar. Closing the panel leaves Sift running. The power button quits it. To bring Sift back after a restart, open **Settings → Open at login**. If macOS asks for approval, use the Login Items button in Settings.

## Free up storage

1. Quit any browsers whose caches you want to clear. Choose **Scan for cleanup** for a combined review, or open an individual category.
2. Expand a group to check the paths and sizes. Check only what you want to remove. A lock means the app is running. Quit it and use the rescan arrow.
3. Choose **Review selection** and check the list before **Move to Trash**. Sift checks the items again and reports skipped files.
4. Check Trash in Finder. You can recover an item there if needed. Disk space is only reclaimed once the items are permanently removed. Emptying the entire Trash affects unrelated files too. [Apple’s guide to Trash](https://support.apple.com/guide/mac-help/delete-files-and-folders-on-mac-mchlp1093/mac) explains recovery and permanent deletion.

### What each check covers

| Check | Scope |
| --- | --- |
| Storage cleanup | Logs, crash reports, selected app HTTP responses, Homebrew downloads and cached Python wheels over 30 days old. Shows up to 100 old logs and 100 old cache files per scan, largest first. |
| Large downloads | In Storage cleanup, choose **Large downloads** to review local files of 100 MB or more directly inside Downloads. This is a separate selection. |
| Browser caches | Specific web or media cache folders for Safari, Chrome, Chromium, Brave, Edge and Firefox. Sift leaves profile databases, cookies, saved passwords, history, bookmarks and offline app storage alone. The browser can rebuild caches when you next visit sites. |
| Download safety | Checks direct children of Downloads. Shows known file matches separately from apps, installers, scripts and misleading filenames that may merit review. The folder button reveals an item in Finder without launching it. |
| Mac health | Live CPU activity, estimated RAM use, disk availability, thermal state and awake time since restart. Readings refresh while the panel is visible. Use Activity Monitor to investigate sustained high use or memory pressure. |

File sizes are estimates. Shared storage, compression and new cache files can affect the space recovered. macOS may ask for permission to inspect Downloads or other apps’ caches. You can decline. Check **Scan notes** for skipped locations. Sift does not require administrator access or a permanent background helper.

## Understand security results

**A match deserves investigation.** Do not open a suspicious download to check it. A review flag by itself is not a finding of malware. No matches means the available checks found no matching signatures among the files they covered.

- The built-in check compares files and direct binaries inside downloaded apps’ Contents/MacOS folders against 255 fixed SHA-256 fingerprints. It checks smaller files first, up to 128 MiB per file and 1 GiB in total. It does not unpack archives. Ordinary subfolders, incomplete downloads, placeholders and symbolic links are skipped. The app also checks downloaded app signatures.
- For additional checks, Sift recognizes a local [ClamAV scanner](https://docs.clamav.net/manual/Usage/Scanning.html) from the standard Homebrew or official macOS package locations. It requires [current official definitions](https://docs.clamav.net/manual/Usage/SignatureManagement.html) no older than seven days, allows up to 100 MiB per eligible file, and times out after three minutes. ClamAV and its updates are separate from Sift.
- Sift performs on-demand checks locally. It has no remote file or hash lookup. The built-in list is a snapshot and does not auto-update.
- Removing a downloaded file cannot undo actions already taken by an installer or a malicious process. Sift does not provide a full-system antivirus scan or clean an active infection. Keep macOS security updates enabled. [Apple explains how XProtect handles malware](https://support.apple.com/guide/security/protecting-against-malware-sec469d47bd8/web).

## Development

The menu bar interface lives in [Sources/Sift](Sources/Sift). The scanners, health readings and Trash operations live in [Sources/SiftCore](Sources/SiftCore).

Run `swift test` before submitting a change. The tests use temporary files and a mock Trash destination. To generate screenshots with sample data, run `swift run Sift --preview` and look in `.build/previews/`.

For changes to cleanup rules, include tests for files that should be kept as well as files that can be removed. Please use synthetic examples when reporting bugs and omit personal file paths, browsing data and live malware.

## Uninstall

Turn off **Open at login** if enabled, quit Sift and move `Sift.app` to Trash.

## License and data credits

Sift’s original source code and documentation are available under the [MIT License](LICENSE).

The [bundled fingerprint data](Sources/SiftCore/Indicators.swift) is separately licensed. [macOS Malware Families by stuartjash](https://github.com/stuartjash/macos-malware-kb), compiled from public threat intelligence, [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Sift uses the SHA-256 and family columns from the indicator index retrieved on December 19, 2026, filtered, sorted and deduplicated. The [dataset license](Resources/LICENSE-DATA.txt) is included in the app bundle.
