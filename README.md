# Golf score tracker

A phone-friendly website for logging golf rounds and tracking your handicap index.

- Pick a course from a searchable list and choose your tees
- Opens on a welcome screen with your rounds played, average score, handicap and last three scores
- Search for a course, then set up the round: tees, 18 holes or just the front or back 9, and up to three other players (names are optional)
- Type total scores on the scorecard
- Or score hole by hole, one hole per screen: score, a round drive pad (long, short, left, right, or hit in the middle), putts, and icons for penalties, bunker shots, drops and out of bounds (tap to add one, press and hold to clear)
- Adjusted gross score (net double bogey), score differentials and a World Handicap System index, with a trend chart
- Per-round stats (putts, fairways, greens in regulation, scrambling) and averages over your last 5 rounds
- Other players get a score per hole, or a total. Putts, drives, penalties, stats and the handicap are yours only
- Installs to the iPhone or Android Home Screen and keeps working with a weak signal on the course

It is a plain static site: no build step, no server, no accounts.

## Files

| File | What it is |
|---|---|
| `index.html` | The whole app: HTML, CSS and JavaScript |
| `courses.json` | The course list: par, stroke index, tees, rating and slope |
| `manifest.webmanifest`, `icon-*.png`, `apple-touch-icon.png` | Home Screen name and icon |
| `sw.js` | Service worker that keeps the app usable offline |

## Where rounds are stored

Each person's rounds are saved in **their own browser** (`localStorage`), on that device only. Nobody else can see them, and nothing is sent to a server.

That means:

- Rounds don't sync between devices.
- Clearing the browser's website data deletes them. Safari may also clear data for a site that hasn't been opened for a few weeks; adding the app to the Home Screen and opening it regularly makes that much less likely.
- Use **Backup → Download backup** (or **Copy backup**) now and then, and **Restore** to move rounds to a new phone or browser. Restoring adds rounds and skips any already there.

A round in progress is also kept in the browser until you save it.

### Saved round format

A saved round has `holes`, `pars` and `stats` with 18 entries each, or none of them when only a total was typed. Two fields are optional:

- `nine`: `"front"` or `"back"`. The arrays then have 9 entries, and `rating` and `slope` are left out because the course ratings are for 18 holes.
- `players`: other players, each with `name`, `score` (a total, or `null`) and, if scored hole by hole, `holes` (`null` for a hole with no score).

## Adding or fixing a course

Edit `courses.json`. Each course looks like this:

```json
{
  "id": "watters-creek-traditions",
  "name": "Watters Creek – Traditions",
  "location": "Plano, TX · public",
  "source": "Where the numbers came from",
  "par": [4, 4, 3, 5, 4, 4, 5, 4, 3, 4, 3, 4, 4, 5, 4, 3, 4, 5],
  "si":  [4, 18, 16, 12, 8, 2, 10, 6, 14, 15, 13, 17, 5, 7, 11, 9, 1, 3],
  "tees": [
    { "name": "Black", "rating": 74.4, "slope": 136,
      "yards": [444, 351, 153, 516, 432, 406, 512, 426, 205, 380, 163, 376, 427, 549, 398, 215, 477, 585] },
    { "name": "Blue", "rating": 72.4, "slope": 131 }
  ]
}
```

- `id` must be unique and should never change once people have played the course.
- `par` and `si` (stroke index) are 18 numbers each. Leave them out and the course is "total score only".
- A tee can override `par` or `si` with its own 18 numbers, for example women's tees with a different stroke index.
- `yards` is optional per tee.

**Check rating and slope against the printed scorecard.** The courses here were gathered from third-party websites that often disagree; each course's `source` says where its numbers came from.

## Hosting

Any static host works. Point it at the repository root, with **no build command**.

### Netlify (free, works with a private repository)

1. Sign in at netlify.com with GitHub.
2. **Add new site → Import an existing project → GitHub**, and pick this repository.
3. Leave the build command empty and set the publish directory to `/` (the root).
4. Deploy. Every push to the chosen branch redeploys automatically.

### Cloudflare Pages (free, works with a private repository)

1. In the Cloudflare dashboard, go to **Workers & Pages → Create → Pages → Connect to Git**, and pick this repository.
2. Framework preset: **None**. Build command: empty. Build output directory: `/`.

### GitHub Pages

Works on a public repository, or on a private one with a paid GitHub plan. The site itself is public either way.

1. **Settings → Pages → Build and deployment → Deploy from a branch**.
2. Choose the branch and `/ (root)`, then save.

The site must be served over HTTPS for offline support and Home Screen install to work fully. All three hosts do this by default.

## Add to the Home Screen

- **iPhone:** open the site in Safari, tap **Share → Add to Home Screen**.
- **Android:** open it in Chrome, tap **⋮ → Add to Home screen** (or **Install app**).

## iPhone app (Capacitor)

The same app, wrapped as a native iPhone app with [Capacitor](https://capacitorjs.com). The website stays at the repository root for GitHub Pages; `npm run build` copies it into `www/`, which Capacitor bundles into the app. The Xcode project is in `ios/`.

What changes in the app:

- The course list is fetched from the live website, so pushing a new `courses.json` updates the app too. With no signal it uses the copy bundled at build time.
- **Download backup** opens the iPhone share sheet (save to Files, Notes, AirDrop, and so on).
- Rounds are stored in the app's own storage, separate from Safari and from the Home Screen web app. Restore a backup inside the app to bring rounds over.

### Apple Watch app

`ios/App/GolfWatch` is a native SwiftUI watch app (watchOS 10 or later), embedded in the iPhone app. It scores a round hole by hole, with or without the iPhone nearby, and keeps it on the watch until the iPhone confirms it has it. The iPhone app then works out the adjusted score and adds the round to the list.

- A round in progress is shared live, both ways. Each score and stat carries the time it was last changed, and the newest change to each one wins, so both devices can score while out of reach and catch up later. The rules are in `GolfWatch/LiveSync.swift` and in the "live round" part of `index.html`. Change both together.
- Live updates need both apps open. Otherwise a device catches up when its app is next opened. A round can be finished on either device and is saved once.
- Nine-hole rounds and other players are set up on the iPhone. The watch follows the front or back 9, and the other players' scores stay on the iPhone. If some are missing when the watch finishes, the iPhone asks for them before saving.
- The scoring rules are in `GolfWatch/Models.swift` and in `index.html`. Change both together.
- Watch to iPhone delivery doesn't work in the simulators, so test it on a real watch and iPhone.
- If you change the bundle identifier, change it for the **GolfWatch** target too (`<your id>.watchkitapp`), along with its companion app identifier.

### What you need

- A Mac with Xcode (from the Mac App Store)
- Node.js 24 or newer (Capacitor 9 requires it): https://nodejs.org
- For your own iPhone only: a free Apple ID. For TestFlight or the App Store: the Apple Developer Program ($99/year)

### Build and run

```sh
git clone https://github.com/cryptococktail/golf-score-tracker
cd golf-score-tracker
npm install          # required: the Xcode project links to packages in node_modules
npm run ios          # copies the web files, syncs them into ios/, opens Xcode
```

In Xcode:

1. Select the **App** target → **Signing & Capabilities** → choose your **Team** (your Apple ID).
2. If Xcode says the bundle identifier is taken, change `io.github.cryptococktail.golf` to something unique, in Xcode and in `capacitor.config.json`.
3. Plug in your iPhone (or pick a simulator) and press **Run**.

With a free Apple ID, the app on your phone stops opening after 7 days; run it from Xcode again to reinstall.

After changing `index.html` or `courses.json`, run `npm run sync` before building again.

### TestFlight

With the Apple Developer Program: in App Store Connect, create an app with the same bundle identifier. In Xcode, choose **Any iOS Device**, then **Product → Archive → Distribute App → App Store Connect**. The build appears in TestFlight after processing.

## Testing locally

Opening `index.html` straight from disk won't load `courses.json` (browsers block that). Serve the folder instead:

```sh
python3 -m http.server 8000
```

Then open http://localhost:8000.

## Handicap calculation

- Score differential = (113 ÷ slope) × (adjusted gross score − course rating), rounded to one decimal.
- Index = average of the lowest differentials among the most recent 20, per the WHS table (lowest 1 of 3 with −2.0, … lowest 8 of 20), capped at 54.0.
- Adjusted gross score caps each hole at net double bogey (par + 2 + strokes received, from the current index and the hole's stroke index); with no index yet, par + 5.
- 18-hole rounds only. 9-hole rounds are saved and listed, but left out of the handicap, average, best score and stats: `courses.json` has no 9-hole ratings, and the World Handicap System needs them, plus an expected score for the other nine. The playing-conditions calculation (PCC) is not applied.

## Possible next step

Accounts and syncing across devices (for example with Supabase): rounds would move from the browser to each person's account. The app keeps all storage in a few functions (`loadLocal`, `saveLocal`, `addRound`, `delRound`) to make that change contained.
