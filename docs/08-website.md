# 08. Website, privacy and support

## 8.1 Minimum before review

A short privacy page and a support page (App Store Connect requires links). Use one dedicated contact mailbox for support, privacy and review contact. Never a personal address.

## 8.2 The full website, after the build is submitted

Make it unlike every other game site, rooted in this game's world:

- **Style**: from the world, palette, fonts and UI of the game. No flat background, no system fonts, no stock photos, no template layout. No two of your game sites should look the same.
- **Pictures**: gameplay with HUD cropped out, store art, banner, short looping video. You may paint extra art for the site in the game's own look. A rotating 3D model viewer is optional.
- **Sound, music and motion are required**: the game's music (browsers block autoplay, so start on first tap and always offer a mute button), the game's UI hover and click sounds, and layered motion that echoes in-game effects (particles, light, transitions, parallax scrolling).
- **Complete content**, as detailed as you can: story, how to play, characters, enemies, bosses, levels or zones, items, skills, modes (a page for each thing the game has), with numbers copied from the engine's own data. Every page has something to look at, click or listen to, not just text plus a download button.
- **Build it from data.** One build script reads the game's JSON and generates every page (webp images, sitemap, JSON-LD for VideoGame and MobileApplication), one CSS file, one JS file. Change data, rebuild, never hand-edit pages.

![Garage UI, a screen that feeds the site](../assets/img/garage.jpg)

## 8.3 Hosting and policy traps

- A strict content security policy blocks inline styles and third-party font hosts. Put all CSS in one file, self-host `woff2` fonts, and give images width, height and alt text, lazy-loaded below the first screen.
- The download button is the official App Store badge linking to `apps.apple.com/app/id<ID>`.
- A 404 page is `noindex`. Follow an SEO checklist and add JSON-LD.
- QA: run an automated page check (all pages PASS), look at screenshots on desktop (1440 px) and mobile (412 px), console must show zero errors, then verify video, music, button sounds and effects on the **live** site under its real CSP. After deploy run an SEO audit script on the host.

Back: [07. App Store](07-asc-and-store-art.md). Next: [09. Balance and performance](09-balance-and-performance.md)
