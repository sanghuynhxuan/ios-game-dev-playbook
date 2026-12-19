# 07. App Store Connect, store art, featuring

## 7.1 Order matters: do it all BEFORE creating the review submission

Once a version is in "ready for review", App Store Connect locks (HTTP 409) IAP localizations and per-language screenshot sets. So finish in this order, then submit:

1. App record and bundle id. **Primary category Games plus the right subcategory, chosen the moment you create the record.** IAP (price, review screenshot, all localizations). Game Center (leaderboards and achievements with the exact IDs used in code, localizations, capability on and ticked on the version page).
2. Listing in every language, checked by script for length (name 30, subtitle 30, keywords 100) and no price words ("free", "sale") in subtitle or keywords.
3. Privacy (declare user id and gameplay content if online, no tracking), age rating, territories, release type "after approval".
4. Store screenshots and banner.
5. Review notes: how to reach every feature; offline play; for web-view shells, list the native features.
6. A valid build attached to the version. Only then create the review submission with the version and IAPs.

Everything above can be scripted against the API: [samples/asc/asc_client.py](../samples/asc/asc_client.py) mints the signed token with only the `openssl` command and calls any endpoint. Keys come from environment variables. Never commit a `.p8` file.

Archive and export manually with the API key if your wrapper script fails:

```bash
xcodebuild archive ...
xcodebuild -exportArchive -allowProvisioningUpdates \
  -authenticationKeyPath "$KEY" -authenticationKeyID "$KEY_ID" -authenticationKeyIssuerID "$ISSUER" ...
```

Common failure: "no identity found" when an archive is signed with a development cert but a script forces a distribution keychain. Archive with `-allowProvisioningUpdates`. For new games, create provisioning profiles via the API first, or you get `NO_PROFILE`.

## 7.2 Store screenshots: the process

![Store slide](../assets/img/store-slide-1.jpg)

1. **Capture real gameplay** at native resolution with your debug hooks: 8 to 10 best moments (fight, boss, win, collection, map), clean HUD, no purchase screen, no debug screen.
2. **Paint three panorama backgrounds** in one image (three stacked strips, each in the aspect ratio of six store images side by side, about 2.8:1 for portrait games). Painting all three together gives them one hand and avoids one overlong image. Each strip: same world, very different time, light and composition; room for the device frame and for text; no text itself. Cut each into six tiles, and ask the image model to **only sharpen** each tile to Apple's size ("only sharpen, keep layout, colors and detail"). Saying "redraw" makes it change things. Cut exact, do not overlap-blend (a few pixels of drift were fine).
3. **Frame the real screenshot in a real device bezel.** Use Apple's official bezel resources, never a bezel painted by AI. Place it as-is in the design tool, with the instruction "use the attached framed device PNGs as-is, never redraw or restyle the device".
4. **Ask a design tool for three very different campaigns**, each using one of the backgrounds, a full set of six. View big, pick the best, write why.
5. **Export** and render on your machine at the exact size from Apple's current spec page (read it, do not trust memory). A script prints OK or SIZE MISMATCH per image. PNG or JPG without alpha.

Rules:

- The real screenshot is the subject of every tile (guideline 2.3.3). Painted art is background, edge and characters spilling outside the frame. Never invent scenes, characters or features the game lacks.
- Text: short action phrases, 2 to 5 words, 2 lines at most, in the game's title font, readable at 400 px wide. Six images tell: what you play, how fights go, what you collect, who/how you compete, what keeps you playing.
- **No price words anywhere** (free, sale, trial, lifetime, currency symbols). OCR every image and fail on any hit. No icon cell, no logo, no "best" or "#1", no fake numbers, no purchase screen.
- Self-check before upload: put your first three images next to the first three of the top 5 competitors for your keyword. Yours should stand out and be understood fastest. Shrink to 400 px wide, look for 3 seconds, say what the game is. Everything shown must exist in the game.

Landscape games: the first image must stand alone because search results show one landscape image only.

![Header banner](../assets/img/banner-header.jpg)

## 7.3 Header banner

3840 x 1646 (21:9), no alpha. Painted after the screenshot campaign so colors match the icon and slide one. Content: a wide world scene plus one main character at least 30 percent of the width. **No text, game name, icon, logo, price, device frame or UI screenshot** (the icon and screenshots sit directly beneath). Keep the top 15 percent and sides 10 percent empty of anything important. A preview script should stack banner, icon-plus-name row, and the first three screenshots at 402 px width in page order to check harmony.

Upload order: add the version to the review submission first, then submit the banner. The other way gives 409.

## 7.4 App preview video

15 to 30 seconds, and it must be real in-app gameplay (Apple requires it). Do not use generated cinematic video.

## 7.5 Featuring nomination

Separate from review. Submit as early as a public beta can be played end to end, at least 3 weeks before release (Apple suggests up to 3 months). Write a `FEATURING.md` in English: why the game is worth playing (not a feature list), against Apple's eight game criteria (gameplay, art and animation, controls, story and characters, replayability, sound and music, performance, value). Include accessibility that really exists, Apple technologies used, a public TestFlight link with images or video, and an in-app event if you have one. Never invent features or numbers. Repeat for every major update (App Enhancements or New Content type).

## 7.6 If review rejects you

Read the guideline, fix, reply as Apple's reviewer notes ask, then update your own rules. For 4.2 (minimum functionality), revisit your technology choice. The same defect fixed three times and still failing means change the approach, and write the reason in the handoff.

Back: [06. iOS shell](06-ios-shell-and-fps.md). Next: [08. Website](08-website.md)
