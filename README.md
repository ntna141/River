# River

[abstractions.sh](https://abstractions.sh) · [River for Mac and iPhone](https://abstractions.sh/river)

Screenshot, note, and webclip organizer with on-device semantic search powered by [Gemmbeddings](https://github.com/ntna141/Gemmbeddings) (EmbeddingGemma 2 on the Apple Neural Engine). Syncs via iCloud between macOS and iOS.

## iOS

Use the `River` scheme on an iPhone with iOS 18 or later. Sign in to iCloud on the phone. Set `DEVELOPMENT_TEAM` in `Local.xcconfig` to the team that owns `app.syncedvector.river`. Run `xcodegen generate` after changes to `project.yml`.

Enable the App Group `group.app.syncedvector.river` for both `app.syncedvector.river` and `app.syncedvector.river.share`. Include it in their development and distribution profiles. On first launch, River moves the existing library into the group container. The model stays in the app container.

Open River once after installation or an update to prepare the library. Choose River in the iOS share sheet, enter optional notes, and tap **Save**. The sheet closes when River queues the link. Safari shares the open page through the same extractor as the Chrome extension. Other apps can share a URL or text that contains a URL.

You can also share up to 100 images at a time. River keeps a local copy of each new image until import succeeds or you cancel the job. Notes apply to each new image. River skips files that are already in the library or queue. It uses the same compression and text recognition as **Settings → Import**. iOS decides when to run background imports. Opening River resumes unfinished imports. In **Settings**, you can retry a failed image import or cancel it.

Downloads stay on the device until River saves the captured page in **Links**. Some pages need River to be active to finish rendering. In **Settings**, you can cancel a download or retry a failed download with its notes. Open a saved link to edit its title and notes or select **Captured text** to read the page. Only saved captures sync.

River tries to upload completed downloads to iCloud in the background. If the share extension saves a page itself, it requests a background refresh. iOS decides when River can run. If the upload does not finish, the next sync includes the saved page and its notes.

GitHub Actions tests pull requests. The Release workflow runs the same tests on `main`, on tags and for manual releases, and releases only if they pass. It then checks the files in each commit on `main`. Changes to iOS or RiverWeb go to TestFlight. Changes to macOS, RiverMacCapture, RiverHelperLink, or RiverCLI publish the Mac download and Sparkle update. Changes to shared sources, bundled editor files, or shared build settings release both apps. The workflow checks file paths, so platform-specific code inside a shared file still releases both apps. Changes to tests or documentation alone skip both releases.

For a push with several commits, each platform builds its commits in order. A merge counts as one commit. If GitHub has no previous commit to compare, or the push replaces the branch history, the workflow releases both apps at the new branch tip.

Branch releases use the version in `project.yml`. A tag such as `v0.1.9` releases both apps with the version from the tag. GitHub Actions uses the release run number as the build number and adds a suffix for each additional commit in a push. Each branch build has a separate Mac disk image. The latest download stays at `River.dmg`.

For a manual release, select `mac`, `ios`, or `both`. Select `ios-check` on `main` to sign and verify the iOS app without uploading it. Local runs use the version and build number in `project.yml`.

The iOS job uses the repository secret `APPLE_TEAM_ID`. Allow the `testflight` GitHub environment to deploy from `main` and `v*` tags. Store the following secrets in that environment.

- For upload, set `ASC_KEY_ID`, `ASC_ISSUER_ID`, and `ASC_PRIVATE_KEY_BASE64` (base64 of the App Store Connect team key).
- For signing, set `IOS_DISTRIBUTION_P12` (base64 of the Apple Distribution certificate and private key), `IOS_DISTRIBUTION_P12_PASSWORD`, `IOS_APP_STORE_PROFILE` and `IOS_SHARE_STORE_PROFILE` (base64 of the matching App Store profiles for the app and extension). Renew the certificate and profiles before they expire. Run `ios-check` after each change.

The local CloudKit schema is in [iOS/River.ckdb](iOS/River.ckdb). River uses the private database in `iCloud.app.syncedvector.river`. Compare the schema with the live development schema and [Records.swift](RiverKit/Sources/RiverLibrary/Sync/Records.swift) before deployment. Check `File.crop` for image crops and `Item.file` for documents larger than 500,000 bytes.

For TestFlight, the app needs an App Store Connect record and the production CloudKit schema. Sign in to Xcode with the same team. Run `./script/testflight.sh --upload` to archive, sign, and upload the current checkout. Xcode manages the build number. To distribute the build to external testers, add it to the external group in App Store Connect and submit it for TestFlight review if required.

## Export

**Settings → Export Library** saves everything outside Recently Deleted as a zip. Each item is a Markdown file with its dates, tags and source at the top. Items with pictures or files get a folder that holds them. Pages saved from links include the text River captured. If iCloud has not finished bringing a file to the device, the zip lists it in `Not on this device.txt`.

## Command line

On the Mac, turn on **Settings → Command Line** to let AI agents search, read, edit and add to your library. River adds a `river` command to `~/.local/bin`, which must be on your `PATH`, and an [agent skill](https://agentskills.io) to `~/.agents/skills`, the folder that Codex, Gemini CLI, Cursor and other agents share. Claude Code only reads `~/.claude/skills`, so River links the skill there if you use it.

```sh
river search leek soup --tag food
river search --exact "190 ms" --since 2026-12
river list --kind note --on yesterday
river list --source x.com --untagged
river show 1f0c2b7e
river find 1f0c2b7e "cache rate"
river picture 1f0c2b7e
river file 1f0c2b7e
river tags
river new "Buy leeks" --tag food
river add ~/Downloads/recipes.pdf --tag food
river edit 1f0c2b7e --old "two leeks" --new "three leeks"
river append 1f0c2b7e "Add cream at the end"
river append 1f0c2b7e '![](~/Desktop/soup.jpg)'
river undo 1f0c2b7e
river tag 1f0c2b7e dinner
river untag 1f0c2b7e dinner
river trash 1f0c2b7e
river restore 1f0c2b7e
```

The command asks the running app, and opens River in the background if needed. Edits appear at once in open notes and sync as usual. `river undo` reverses the last edit made with the command and keeps what you changed since. Trashed items stay in Recently Deleted for 30 days. Run `river help` for every option. Turning the setting off removes the command and the skill.

## Engines

`RiverEditor` (the note editor), `RiverGrid` (the library grid, one for the Mac and one for iOS), `RiverPanes` (side-by-side panes and swiping between pages on the Mac) and `RiverImages` (the image cache) are tuned for speed. They do not know about notes, storage or sync. Run `python3 script/check_engine.py` with `editor`, `grid`, `ios-grid`, `panes` or `images` after changing one. It runs the engine's tests, then compares its speed with the last commit on the same Mac. Use `--base` to compare with another commit.

It stops if the tests or benchmarks have changed, so a change cannot pass by weakening its own checks. Pass `--allow-changed-checks` when you mean to change them. For the grids and panes it also draws a set of pages before and after, and stops if they look different. Pass `--allow-changed-looks` when you mean to change how it looks. `ios-grid` runs in an iPhone simulator: the one that is open, or the one named by `SIMULATOR_UDID`. No engine check runs the iOS keyboard tests. Run `script/fuzz_ios_editor.sh` for those.

## Keybinds

### Global (customizable in Settings)

| Shortcut | Action |
|---|---|
| `⌃⌘` | Capture current window |
| `⌘⌃⌃` | Capture a region (hold `⌘`, tap `⌃` twice) |
| `⌥F` | Search |
| `⌥N` | New note |
| `⌥⌘` | Open notch / continue where you left off |

### In-App

| Shortcut | Action |
|---|---|
| `⌘F` | Focus search |
| `⌘N` | New note (in notch) |
| `⌘[` / `⌘]` | Back / forward |
| `⌘\` | Move the note to the side |
| `⌘A` | Select all |
| `T` | Tag selected |
| `⌫` / `⌘⌫` | Delete selected |
| `⌘Z` | Undo delete or auto-tag |
| `⌘,` | Settings |
| `Esc` | Clear selection / close |

## License

River is available under the [MIT license](LICENSE). Gemmbeddings has its own [Apache 2.0 license](https://github.com/ntna141/Gemmbeddings/blob/main/LICENSE).
