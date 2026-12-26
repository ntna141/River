# Chrome Web Store listing

Everything to paste into the developer dashboard. Build the package first:

```bash
script/package_extension.sh
```

It writes `build/river-chrome-<version>.zip`, without the development key and without `node_modules`.

## Store listing tab

**Name**

River

**Summary** (132 characters at most)

Gives River the page you capture: its text, images and a picture of the tab.

**Description**

River is a Mac app that keeps what you capture on your screen. This extension is its companion for Chrome.

When you choose Capture Window in River while a Chrome tab is in front, River asks this extension for the page. The extension reads the page's text and structure, pulls out the article as Markdown with its images, takes a picture of the visible tab, and hands all of it to River on the same Mac.

- Articles are saved in River as notes with their headings, links and images.
- PDFs open in the tab are saved as notes with their text and the original file.
- Other pages are saved as a picture with the text that was on screen.
- The extension has no button and no window of its own. It does nothing until River asks.
- The extension passes captured content only to the River app on your Mac. It fetches article images, or the PDF you are viewing, from their source URLs when you capture a page; it does not upload captured content.

The River app must be installed and running. Without it the extension stays idle.

**Category**

Productivity (Workflow & Planning or Tools, whichever the dashboard offers)

**Language**

English

**Screenshot**

`chrome/store/screenshot-1280x800.jpg` (an article captured through the extension, shown in River)

**Icon**

Already in the package (`icons/128.png`).

## Privacy practices tab

**Single purpose**

Hands the page in the active tab (its text, images and a picture of the tab) to the River app on the same Mac, when the user captures that page in River.

**Permission justifications**

- `nativeMessaging`: The extension's only job is to talk to the River app installed on the same computer. River asks for the page over this channel and the extension answers over it. There is no other way for the two to exchange the page.
- `scripting`: When River asks for the page, the extension runs its bundled page reader in the active tab to read the text and structure and to extract the article. It runs only in response to a request from River.
- `alarms`: Used to retry the connection to River every 30 seconds when River is not running, so the extension is ready once River starts. No other use.
- Host permission `<all_urls>`: The user can capture any page they are looking at, so the page reader must be able to run on any site. The capture is started from River's menu, outside Chrome, so there is no click on the extension that would grant `activeTab`. The same permission is needed to take the picture of the visible tab and to download the images that belong to the article, or the PDF file the tab is showing.

**Remote code**

No, I am not using remote code. All code is in the package. The page reader bundles the open-source Defuddle library (MIT) for article extraction.

**Data usage**

What the extension handles, only when the user captures a page:

- Website content: the text, images and a picture of the page being captured, and the PDF file when the tab is showing one.
- Web history, in the narrow sense that the address and title of the captured page are included.

Where it goes: only to the River app on the same Mac, through Chrome's native messaging. It is not sent to any server.

Certifications to tick: not sold to third parties; not used or transferred for purposes unrelated to the single purpose; not used for creditworthiness or lending.

**Privacy policy**

The text is in `chrome/store/privacy.md`. The dashboard wants a link, so it has to be published somewhere public first.

## Distribution tab

Visibility: Unlisted or Private while River itself is not publicly available.

## Test instructions for the reviewer

The extension needs the River Mac app to do anything. A reviewer who cannot install River will see an extension that does nothing. Give them a download link for River and these steps:

1. Install and open River. Opening it once registers its helper with Chrome.
2. Install the extension.
3. Open any article in Chrome.
4. Choose Capture Window from River's menu bar icon.
5. Open River's window: the article is there as a note with its images.

## After the first upload: keep one extension ID

The store gives the extension its own ID, and River only accepts the ID it knows.

1. Upload the zip and save it as a draft, without submitting.
2. In the dashboard open the Package tab, choose View public key, and copy the text between the BEGIN and END lines with the line breaks removed.
3. Put that text in `chrome/manifest.json` as `"key"`.
4. Put the item ID shown in the dashboard in `ChromeLink.extensionID` in `RiverKit/Sources/RiverMacCapture/ChromeLink.swift`.
5. Rebuild River and run it once, so the helper is registered for the new ID.

After that the folder loaded in developer mode and the store version have the same ID.

## Later releases: publish from the command line

Once the item exists in the store, updates do not need the dashboard. Raise `version` in `chrome/manifest.json`, then:

```bash
script/publish_extension.sh
```

It builds the package, uploads it, and submits it for review. Google publishes it when the review passes.

```bash
script/publish_extension.sh --status
```

shows the version in the store, any version waiting for review, and the version in `manifest.json`. It changes nothing, so it is the way to check that sign-in works.

```bash
script/publish_extension.sh --upload-only
```

uploads the package as a draft without submitting it.

The listing text, the screenshot and the privacy answers still have to be edited in the dashboard.

### One-time setup

1. In Google Cloud, create a project and enable the Chrome Web Store API.
2. Create a service account in that project. It needs no roles.
3. In the Web Store Developer Dashboard, open Account and add the service account's email. A publisher can have one.
4. Copy the publisher ID from the dashboard's account page.

### What the script reads

- `CHROME_PUBLISHER_ID`: the publisher ID. Always needed.

And one way to sign in:

- `CHROME_SERVICE_ACCOUNT`: the service account's email. The script asks `gcloud` for a token as that account, so your own Google account needs the Service Account Token Creator role on it. Nothing secret is stored. Best on your own Mac.
- `CHROME_SERVICE_ACCOUNT_KEY`: the contents of a JSON key for the service account. Best for CI, as a repository secret.
- `CHROME_CLIENT_ID`, `CHROME_CLIENT_SECRET` and `CHROME_REFRESH_TOKEN`: an OAuth client and a refresh token for your own Google account, if you would rather not use a service account.

The item ID comes from `ChromeLink.extensionID`.

## Automatic updates

Increase `version` in `chrome/manifest.json` above the published version. When the change reaches `main`, GitHub Actions packages the extension and submits it for review. Google publishes the update after approval.

The workflow uses a short-lived Google access token. The repository variables are `CHROME_IDENTITY_PROVIDER`, `CHROME_SERVICE_ACCOUNT`, and `CHROME_PUBLISHER_ID`. To check the store from a local shell, export the service account email and publisher ID, then run `script/publish_extension.sh --status`.
