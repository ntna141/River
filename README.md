# River

Screenshot and webclip organizer running embeddings-gemma-2 fully on Apple Neural Engine for indexing and semantics search. Sync via iCloud between iOS and Mac apps.

[abstractions.sh/river](https://abstractions.sh/river)

## Build

You need Xcode 27, [XcodeGen](https://github.com/yonaskolb/XcodeGen) and Node.

```bash
cp Local.example.xcconfig Local.xcconfig
```

Set `DEVELOPMENT_TEAM` in `Local.xcconfig` to your Apple team. To sign under your own team, also set `RIVER_BUNDLE_PREFIX` there to a prefix you own.

```bash
./script/build_and_run.sh
```

The embedding models come from [Gemmbeddings](https://github.com/ntna141/Gemmbeddings). A checkout of it next to this folder is used when present; otherwise Swift Package Manager fetches it.

## Test

```bash
cd RiverKit && swift test
```

Suites that replay captured web pages are skipped unless `RiverKit/Tests/RiverMacKitTests/Fixtures` holds them. Suites that need the real model are skipped unless `RIVER_MODEL_DIR` is set.

## Release

```bash
./script/release.sh --upload
```

Archives the Mac app, signs it with Developer ID, has Apple notarize it, builds `River-<version>.dmg` and uploads it to the R2 bucket named in `RIVER_BUCKET`. It uses the Apple account signed in to Xcode and the Cloudflare account wrangler is logged in to; set `CLOUDFLARE_ACCOUNT_ID` to pick the account. If notarization takes longer than the script waits, run it again with `--resume`.

The build ships without iCloud sync unless `RIVER_CLOUD_ENVIRONMENT=Production` is set, which needs the CloudKit schema deployed to Production first.
