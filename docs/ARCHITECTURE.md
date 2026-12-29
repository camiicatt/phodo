# phodo: how it all works

> one pic a day. just for your people.

This is the map of the app: what each piece does, how a post moves from your camera roll to your friends' feeds, and what's built versus planned. The graphs are [Mermaid](https://mermaid.js.org) diagrams. They render on GitHub and in Xcode-adjacent editors like VS Code (with the Mermaid preview extension).

---

## 1. Status at a glance

| Area | Status |
|---|---|
| Xcode project (XcodeGen), iOS 17+, SwiftUI | ✅ builds |
| Design system: color presets, brightness ramp, dark mode, components | ✅ |
| Intro (what phodo is, 4 cards) → sign in → you → your color → make it yours → daily nudge | ✅ |
| Today: pick or take a photo, edit, caption, tags, friends/just me, one post a day | ✅ (backend is in-memory) |
| Photo pipeline: downsample, strip GPS, full + thumb JPEGs, average color | ✅ unit-tested |
| Feed tab: opens on friends (masonry, "that's everyone"), swipe sideways for everyone; opens on everyone if you have no friends yet | ✅ sample data |
| Profile: pics / journal calendar, edit profile, settings | ✅ |
| Boards | ✅ in memory |
| Daily reminder (local notification) | ✅ |
| Accounts: email code sign-in, claim @username, 13+ gate, sign out, delete account | ✅ (demo mode until keys are added) |
| `SupabaseAccountService` + `SupabasePostService` (real upload, feed, signed links) | ✅ written, needs your project keys to run |
| Supabase schema + privacy rules (`0001`, `0002`) | 📝 written, not applied yet |
| Sign in with Apple (plus revoking it on account delete, `apple-revoke` function) | ✅ needs the Apple provider on in Supabase and the `APPLE_SIGNIN_*` secrets |
| Boards in Supabase (create, rename, delete, save/unsave) | ✅ |
| Multiple posts a day + filling in missed days (no future) | ✅ migration `0003` |
| Friends: "N friends" on your profile opens your friends (`FriendsSheet`); adding is separate (`FriendFinder`: search, requests, suggestions, invite) | ✅ |
| Everyone page of the feed tab: posts shared with "everyone" | ✅ |
| Themed scroll bar at the screen edge (`inkScrollBar()`, iOS 18+; hidden on iOS 17) | ✅ |
| Long-press any post: save to board · add friend · report · block · delete | ✅ |
| Profile pictures (square, 512px, private `avatars` bucket) | ✅ |
| Light *and* dark color presets (phodo ignores the phone's dark mode) | ✅ see `docs/images/theme-gallery.png` |
| Friend requests UI, reactions, comments, report/block UI | ⏳ |
| Bundled fonts (Bricolage Grotesque, DM Mono) | ⏳ falls back to system fonts |
| Admin dashboard (signups, moderation queue, hide/delete posts) at phodo.app/admin | ✅ migration `0012` + `admin` edge function, see [ADMIN.md](ADMIN.md) |

---

## 2. Project layout

```
phodo/
├── project.yml                  ← Xcode project definition (run `xcodegen generate`)
├── phodo/
│   ├── App/
│   │   ├── PhodoApp.swift       ← entry point, theme injection, tab bar
│   │   └── AppStore.swift       ← app-wide state + actions
│   ├── Design/
│   │   ├── Theme.swift          ← color presets, brightness ramp, fonts, metrics
│   │   └── Components.swift     ← header, chips, pill toggle, photo tile, masonry
│   ├── Models/
│   │   ├── Models.swift         ← LocalDay, Person, Post, Board, PostDraft
│   │   └── SampleData.swift     ← fake friends/posts until the backend exists
│   ├── Services/
│   │   ├── PostService.swift    ← backend protocol + in-memory mock
│   │   ├── PhotoProcessor.swift ← shrink, strip metadata, JPEG, average color
│   │   └── PhotoEditor.swift    ← crop / rotate / bright / contrast / warm / moods
│   └── Features/
│       ├── Onboarding/          ← 3-step setup, color picker, reminder picker
│       ├── Today/               ← composer, camera, photo editor
│       ├── Friends/             ← feed, post card, save-to-board sheet
│       ├── Profile/             ← profile, journal calendar, edit, settings
│       └── Boards/              ← saved collections
├── phodoTests/                  ← unit tests (photo pipeline, theme, one-a-day)
├── supabase/migrations/         ← database schema + privacy rules
└── docs/ARCHITECTURE.md         ← you are here
```

---

## 3. App architecture

Screens never talk to the backend directly. They read state from `AppStore` and call its methods. `AppStore` talks to a `PostService`. Today that service is `MockPostService`, which keeps everything in memory. Later, `SupabasePostService` swaps in without changing any screen.

```mermaid
flowchart TB
    subgraph UI["SwiftUI screens"]
        OB[OnboardingView]
        T[TodayView]
        F[FriendsFeedView]
        P[ProfileView]
        B[BoardsView]
        E[PhotoEditView]
    end

    subgraph Core
        S[(AppStore<br/>@Observable)]
        TH[Theme<br/>from color preset + light/dark]
    end

    subgraph Services
        PS{{PostService protocol}}
        M[MockPostService<br/>in memory, today]
        SB[SupabasePostService<br/>next]
        PP[PhotoProcessor]
        PE[PhotoEditor]
        UN[UNUserNotificationCenter<br/>daily nudge]
    end

    UI -- reads state / calls actions --> S
    TH -. environment .-> UI
    S --> PS
    PS --> M
    PS -.-> SB
    T --> PE --> PP
    E --> PE
    S --> UN
```

---

## 4. App launch and navigation

```mermaid
flowchart LR
    Launch([app opens]) --> Load[AppStore.load<br/>my posts + today's feed]
    Load --> Q{onboarded?}
    Q -- no --> O1[1 · you<br/>username + name] --> O2[2 · your color<br/>live preview] --> O3[3 · daily nudge<br/>asks for notification permission here] --> Tabs
    Q -- yes --> Tabs

    subgraph Tabs[text-only tab bar]
        direction LR
        tf[friends] --- tt[today] --- tp[profile] --- tb[boards]
    end
```

The intro (`WelcomeView`) shows until someone taps "get started"; after that, signing out goes straight to sign-in. Setup asks for a username, name and birthday, then a color, then a pic, trim and face, then an optional reminder. The line above the button says what's still missing. The app asks for notification permission at the very end.

---

## 4b. Accounts

```mermaid
stateDiagram-v2
    [*] --> loading: app opens
    loading --> signedOut: no saved session
    loading --> needsProfile: session, no profile row
    loading --> ready: session + profile

    signedOut --> needsProfile: email → 6-digit code → verified (new person)
    signedOut --> ready: verified (has a profile)

    needsProfile --> ready: claim @username + 13+ → color → nudge
    ready --> signedOut: sign out
    ready --> signedOut: delete account
```

| Piece | How |
|---|---|
| Sign in | `signInWithOTP(email)` emails a code; `verifyOTP` turns it into a session, saved in the Keychain. The same screen handles sign-up and sign-in. |
| @username | Lowercase letters, numbers, `_` and `.`, 2–24 characters. Checked live as you type; the database's `UNIQUE` rule decides if two people race for the same name. |
| 13+ | A birthday picker on the phone. Only `is_13_plus = true` is stored, and the database refuses a profile without it. |
| Delete account | The app removes your photos from storage, then calls `delete_my_account()`, which deletes your login. Profile, posts, friends and boards are deleted along with it. |
| Demo mode | With no keys in `Config/Secrets.xcconfig`, `MockAccountService` takes over: any code works, and `maya`/`leo`/… count as taken. |

## 5. Posting: the full flow

```mermaid
sequenceDiagram
    actor You
    participant Today as TodayView
    participant Proc as PhotoProcessor
    participant Edit as PhotoEditor
    participant Store as AppStore
    participant Svc as PostService
    participant DB as Supabase (later)

    You->>Today: take one / pick one
    Today->>Proc: downsample(data, 2048px)<br/>applies rotation, cheap on memory
    Proc-->>Today: base CGImage
    opt edit
        You->>Edit: crop · rotate · bright · contrast · warm · mood
        Note over Edit: preview renders a 1080px copy<br/>so the sliders stay smooth
        Edit-->>Today: EditSettings (just numbers)
    end
    You->>Today: caption, #tags, friends / just me, "post it"
    Today->>Edit: render(base, settings), applied once
    Today->>Proc: process → full.jpg + thumb.jpg<br/>NO metadata (GPS gone) + avg color
    Today->>Store: publish(draft)
    Store->>Svc: createPost(draft, me, today)
    Svc->>DB: 1. upload thumb + full to posts/{uid}/{post_id}/
    Svc->>DB: 2. insert posts row
    alt already posted today
        DB-->>Svc: UNIQUE(user_id, local_date) violation
        Svc->>DB: delete the 2 uploaded files
        Svc-->>Today: "you already posted today — see you tomorrow ☾"
    else ok
        DB-->>Svc: row
        Svc-->>Store: Post
        Store-->>Today: shows "that's today, done ✓"
    end
```

### Why each step exists

| Step | Why |
|---|---|
| Downsample on load | iPhone photos are 12–48 MP. Decoding them at full size wastes 50–200 MB of memory. |
| Edits saved as settings | Sliders stay fast, "reset" is free, and the photo is processed only once. |
| Re-encode a fresh JPEG | Drops **all EXIF, including GPS**, so a post never leaks where you live. |
| full (2048) + thumb (600) | The feed loads small thumbs. The full image loads only when someone opens a post. |
| Width, height, average color | The masonry grid can lay out and tint placeholders *before* images arrive. |
| Post ID made on the phone | Upload paths are known before the database row exists. |
| `local_date` | "Today" means *your* today. 11pm in Texas still counts. |

---

## 6. Photo pipeline (sizes)

```mermaid
flowchart LR
    A[original<br/>HEIC/JPEG<br/>3–12 MB + GPS] -->|downsample 2048| B[base CGImage]
    B -->|PhotoEditor.render| C[edited CGImage]
    C -->|encode q0.80| D[full.jpg<br/>~300–600 KB<br/>no metadata]
    C -->|resize 600, q0.75| E[thumb.jpg<br/>~40–80 KB]
    C -->|CIAreaAverage| F[tint color]
    D & E --> S[(Storage bucket 'posts'<br/>private)]
    F --> R[(posts row)]
```

---

## 7. Viewing photos: privacy

The `posts` bucket is **private**. Nobody gets a permanent link. The app asks for **signed URLs** (temporary links that expire after about an hour), and Supabase only grants one if the database says you're allowed to see that post.

```mermaid
flowchart TB
    V[viewer opens friends tab] --> Q[select today's posts]
    Q --> RLS{posts policy}
    RLS -->|my own post| OK[row returned]
    RLS -->|friends post AND we're friends AND no block| OK
    RLS -->|private post / not friends / blocked| NO[row invisible]
    OK --> SU[createSignedURLs for thumb_paths]
    SU --> SRLS{storage policy:<br/>does a post I can see<br/>point at this file?}
    SRLS -->|yes| IMG[temporary link → image]
    SRLS -->|no| DENY[denied]
```

The trick: the storage rule checks the `posts` table, and that check runs under the `posts` table's own privacy rules. **If you can see the post, you can see its photo, and otherwise you can't.** The privacy logic is written once, in `supabase/migrations/0001_init.sql`.

Cache images by **storage path**, not URL, because signed URLs change every time you request them.

---

## 8. Data model

```mermaid
erDiagram
    PROFILES ||--o{ POSTS : writes
    PROFILES ||--o{ FRIENDSHIPS : "requests / accepts"
    PROFILES ||--o{ BOARDS : owns
    POSTS ||--o{ REACTIONS : gets
    POSTS ||--o{ COMMENTS : gets
    POSTS ||--o{ BOARD_ITEMS : "saved in"
    BOARDS ||--o{ BOARD_ITEMS : contains
    PROFILES ||--o{ BLOCKS : blocks
    PROFILES ||--o{ REPORTS : files

    PROFILES {
        uuid id PK
        text username UK
        text display_name
        text bio
        text theme "lavender, sage, ..."
        bool is_private
    }
    POSTS {
        uuid id PK "made on phone"
        uuid user_id FK
        date local_date "UNIQUE with user_id"
        text caption
        text_array tags
        text image_path
        text thumb_path
        int width
        int height
        text tint
        text visibility "friends or private"
    }
    FRIENDSHIPS {
        uuid requester PK
        uuid addressee PK
        text status "pending or accepted"
    }
    REACTIONS {
        uuid post_id PK
        uuid user_id PK
        text emoji "only poster sees"
    }
    COMMENTS {
        uuid id PK
        uuid post_id FK
        text body
    }
    BOARDS {
        uuid id PK
        uuid user_id FK
        text name
    }
    BOARD_ITEMS {
        uuid board_id PK
        uuid post_id PK
    }
    BLOCKS {
        uuid blocker PK
        uuid blocked PK
    }
    REPORTS {
        uuid id PK
        uuid post_id
        text reason
    }
```

### Who can see what

| Thing | You | Friends | Everyone else |
|---|---|---|---|
| Your "friends" post + photo | ✅ | ✅ (unless blocked) | ❌ |
| Your "just me" post + photo (kept only on your phone, see below) | ✅ | ❌ | ❌ |
| Reactions on your post | ✅ | only their own | ❌ |
| Comments on your post | ✅ | ✅ | ❌ |
| Your boards | ✅ | ❌ | ❌ |
| Your username / name / bio | ✅ | ✅ | ✅ (so friends can find you) |
| A post the admin hid (`hidden_by_admin`) | ✅ | ❌ | ❌ |

**"just me" posts never leave the phone.** They're saved by `LocalJournal` (Application Support, one folder per account) instead of Supabase, so the admin dashboard and the database never see them. Changing one to friends / everyone uploads it then, keeping the same post id, and deletes the phone copy. They're included in iCloud/computer backups but are lost if the app is deleted. They can't go in a scrapbook until shared, since scrapbooks live in the database. Turning an uploaded post to "just me" moves it onto the phone and deletes it from Supabase (its comments, likes and scrapbook saves go with it). "just me" posts uploaded before this are moved the same way on the next refresh: downloaded and saved first, deleted from Supabase only after that worked.

**Your posts at launch.** `SavedPosts` keeps your own post list on the phone, so today and profile show your pics right away (photos come from `ImageCache`) while the refresh runs. Cleared on sign-out.

**Weekly recap.** On the first open of a new week, `WeekRecap` flips through last week's photos. `RecentPhotos` keeps your last 7 days of photos (one per day) in Application Support so it opens instantly. Launch with `-showRecap` to see it anytime.

The admin dashboard reads through the `admin` edge function with the service key. It never shows "just me" posts unless they were reported. See [ADMIN.md](ADMIN.md).

---

## 9. Design system

One hue per theme, with fixed brightness steps. This is Samuel's feedback: keep the single-color look, but use different brightness levels so elements stay distinct.

```mermaid
flowchart LR
    H([user's color preset<br/>= one hue]) --> R{light or dark?}
    R --> card & chip & bg & sunken & photoTint & accent & softInk & ink
```

| Token | Light (s, b) | Lavender hex | Used for |
|---|---|---|---|
| `card` | 0.05, 0.99 | ≈ `#F3F0FD` | sheets, preview cards |
| `chip` | 0.09, 0.98 | ≈ `#E8E3FA` | unselected chips, toggle track |
| `bg` | 0.13, 0.96 | `#DCD5F5` | page background |
| `sunken` | 0.175, 0.94 | ≈ `#CFC6F0` | photo drop zone, empty calendar days |
| `photoTint` | 0.21, 0.92 | `#C4BAEA` | photo placeholders |
| `accent` | 0.35, 0.77 | ≈ `#8C80C4` | today ring on the calendar |
| `softInk` | 0.28, 0.38 | `#4A4560` | secondary text |
| `ink` | 0.33, 0.15 | `#1C1A27` | text, 1px lines, primary buttons |

Presets: **lavender** (default), sage, peach, sky, butter, rose. Adding one is a single line in `ThemePreset.all`.

Rules from "the vibe": 1px ink lines · 18–22px corners · 22px margins · lowercase everything · no likes, no follower counts.

### Fonts
The code uses Bricolage Grotesque and DM Mono when they're bundled, and system fonts otherwise. To bundle them:
1. Download both from Google Fonts (both are under the OFL license, free to ship in an app).
2. Put `BricolageGrotesque.ttf` and `DMMono-Regular.ttf` in `phodo/Resources/Fonts/`.
3. Run `xcodegen generate`. They're already listed under `UIAppFonts` in `project.yml`.
4. Check the PostScript names match the ones in `Theme.swift` (`PhFont`).

---

## 10. Running it

```bash
brew install xcodegen      # once
xcodegen generate          # after adding/removing files or editing project.yml
open phodo.xcodeproj       # ⌘R to run, ⌘U to test
```

The `.xcodeproj` is generated, so it's git-ignored. **Edit `project.yml`, not the project.**

Tests (`phodoTests/`):
- the photo pipeline shrinks to 2048/600 and **strips GPS**
- the editor crops to square and rotates
- the lavender theme matches the mockup's `#DCD5F5`
- one post per day; empty posts are rejected

---

## 11. Next steps (roadmap)

```mermaid
flowchart LR
    subgraph v01[v0.1 · TestFlight with friends]
        a1[Supabase project<br/>dev + prod] --> a2[Sign in with Apple + email]
        a2 --> a3[SupabasePostService<br/>upload + feed]
        a3 --> a4[friend requests + invite link]
        a4 --> a5[bundle fonts, app icon]
    end
    subgraph v02[v0.2]
        b1[reactions + comments]
        b2[hashtag pages]
        b3[edit today's caption]
    end
    subgraph v10[v1.0 · App Store]
        c1[report + block UI]
        c2[in-app account deletion]
        c3[push notifications]
        c4[privacy policy + support page]
    end
    subgraph later[later]
        d1[custom phodo camera]
        d2[on this day widget]
        d3[your color tints your cards for friends]
        d4[phodo+ / yearly photobook]
    end
    v01 --> v02 --> v10 --> later
```

### Hooking up Supabase
The code is done. These steps connect it to your project:

1. **Keys:** copy `Config/Secrets.example.xcconfig` to `Config/Secrets.xcconfig` and fill in the host (no `https://`) and the publishable/anon key. The file is git-ignored. Then run `xcodegen generate`.
2. **Database:** run the migrations with the CLI (installed in the project through npm):
   ```bash
   npx supabase login
   npx supabase link --project-ref <your-project-ref>   # asks for your database password
   npx supabase db push
   ```
   Or paste `0001_init.sql`, then `0002_accounts.sql`, into Supabase → SQL Editor → Run.
3. **Email codes:** Supabase → Authentication → Emails → Templates. In **both** "Confirm signup" and "Magic Link", add `{{ .Token }}` so the email shows the code, for example `<p>your phodo code: <b>{{ .Token }}</b></p>`.
4. **Before real users:** set up custom SMTP (Resend or Postmark). Supabase's built-in email only sends a few per hour.
5. Later, make a second project, `phodo-prod`, and keep `phodo-dev` for testing.

### Before the App Store
- Report post, block user, and a filter for objectionable content (guideline 1.2), plus published contact info.
- In-app account deletion (5.1.1(v)).
- Privacy policy URL, privacy labels, privacy manifest.
- 13+ age gate at sign-up.
- Join the App Store Small Business Program (15% fee instead of 30%).

### Getting it on phones
- **Bundle ID:** `app.phodo` (phodo.app reversed). It's permanent after the first upload.
- **Signing:** automatic. Put your 10-character Team ID in `DEVELOPMENT_TEAM` in `project.yml`, then run `xcodegen generate`.
- **Icon:** `phodo/Assets.xcassets/AppIcon.appiconset/icon-1024.png` (the curled-up cat). phodo's cats are original drawings made by `tools/art/cats/make.py`, which writes the app icon, `site/icon.png` and the in-app line art (`CatLines` launch and no scrapbooks, `CatLoaf` quiet feed).
- `ITSAppUsesNonExemptEncryption = false` skips the export-compliance question on every upload, because phodo only uses standard HTTPS.

**Your phone:** sign in to Xcode → Settings → Accounts, turn on Developer Mode on the phone, plug it in, pick it in Xcode, and press ⌘R.

**Friends (TestFlight):**
1. App Store Connect → My Apps → + New App (name `phodo`, bundle `app.phodo`, SKU `phodo`).
2. Xcode → Product → Archive → Distribute App → App Store Connect → Upload. Bump `CURRENT_PROJECT_VERSION` for every upload.
3. TestFlight → External Testing → new group → add the build → feedback email `hi@phodo.app`, privacy URL `https://phodo.app/privacy`.
4. Beta review takes about a day the first time. Then turn on the public link and share it.

### Website (`site/`)
`index.html` (landing + beta signup by email), `privacy.html`, `style.css`, `icon.png`. Static files, so host them free on **Cloudflare Pages**: Workers & Pages → Create → Pages → Upload assets → pick the `site` folder → then Custom domains → `phodo.app`.
