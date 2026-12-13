# River

Screenshot, note, and webclip organizer with on-device semantic search powered by [Gemmbeddings](https://github.com/ntna141/Gemmbeddings) (EmbeddingGemma 2 on the Apple Neural Engine). Syncs via iCloud between macOS and iOS.

[abstractions.sh/river](https://abstractions.sh/river)

## iOS

Use the `River` scheme on an iPhone with iOS 18 or later. Sign in to iCloud on the phone. Set `DEVELOPMENT_TEAM` in `Local.xcconfig` to the team that owns `app.syncedvector.river`. Run `xcodegen generate` after changes to `project.yml`.

GitHub Actions checks the unsigned iOS app on pull requests and pushes to `main`. To release both apps, push a tag such as `v0.1.8`. The Release workflow uses `0.1.8` for both apps and the Mac download filename. It uses the workflow run number for the archive build number. No version edit or project regeneration is needed before tagging.

The Release workflow publishes the Mac download and uploads iOS to TestFlight in separate jobs. For a manual release, select `mac`, `ios`, or `both`. Local runs and manual releases from a branch use the version and build number in `project.yml`.

The iOS job uses the repository secret `APPLE_TEAM_ID`. Store `ASC_KEY_ID`, `ASC_ISSUER_ID`, and `ASC_PRIVATE_KEY_BASE64` in the `testflight` GitHub environment. Allow deployments from `main` and `v*` tags. The last secret contains the base64-encoded App Store Connect team key (`.p8`). The key needs permission to sign and upload River.

The local CloudKit schema is in [iOS/River.ckdb](iOS/River.ckdb). River uses the private database in `iCloud.app.syncedvector.river`. Compare the schema with the live development schema and [Records.swift](RiverKit/Sources/RiverKit/Sync/Records.swift) before deployment. Check `File.crop` for image crops and `Item.file` for documents larger than 500,000 bytes.

For TestFlight, the app needs an App Store Connect record and the production CloudKit schema. Sign in to Xcode with the same team. Run `./script/testflight.sh --upload` to archive, sign, and upload the current checkout. Xcode manages the build number. To distribute the build to external testers, add it to the external group in App Store Connect and submit it for TestFlight review if required.

## Keybinds

### Global (customizable in Settings)

| Shortcut | Action |
|---|---|
| `⌃⌘` | Capture current window |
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
| `⌘Z` | Undo auto-tag |
| `⌘,` | Settings |
| `Esc` | Clear selection / close |
