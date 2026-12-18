# phodo: the "real pics only" check

> Status: **launch = metadata only (built).** The phone reads each library pic's original file for "made with AI" labels and won't let a labeled one through (`phodo/Services/AIImageCheck.swift`, wired into `LibraryPicker`). There's no server check, detector, or database change yet. Everything below about the server, the paid detector, holding posts and appeals is the plan for **later**, if fakes show up.

### What the launch check does and doesn't catch

| Catches (blocked in the picker, free, ~ms) | Doesn't catch |
|---|---|
| Files saved straight from ChatGPT/OpenAI, Midjourney, Firefly, Google, Microsoft and other tools that write Content Credentials or the IPTC "AI-generated" label | Screenshots of AI images, and files whose metadata was stripped (some re-saves, downloads, messaging apps) |
| Stable Diffusion / ComfyUI PNGs (the prompt is saved in the file) | AI tools that write no label at all |
| Files whose Software / CreatorTool field names an AI tool (Image Playground, DALL·E, …) | Someone using a modified app or calling the API directly |

Allowed on purpose: AI touch-ups on a real photo (Clean Up, Magic Eraser, generative fill), which are labeled `compositeWithTrainedAlgorithmicMedia`. Photos taken with phodo's camera are never checked. The report button and the admin queue are the backstop for what slips through.

phodo is for real photos. This document plans a check at posting time that keeps AI-generated images (AI art and AI "photos") out of feeds, while posting still feels instant and stays cheap.

The short version:

1. **On the phone, free, in milliseconds:** read the original file's metadata *before* phodo strips it. If it says "made by AI" (Content Credentials, IPTC tags, generator software names), stop right there with a kind message. Photos taken with phodo's camera and camera-roll photos with real camera data count as low risk.
2. **Post right away.** The poster sees "that's today, done ✓" immediately. Friends see the post once the server check finishes, usually within 1–3 seconds.
3. **On the server, paid, only when unsure:** an edge function sends only the uncertain photos (screenshots, downloads, files with no camera data, plus a small random sample of the rest) to a detection API. About 30% of photos, not 100%.
4. **If it looks AI-made:** the post stays visible only to its author, with an "ask for a look" button. That appeal lands in the admin moderation queue, where one click releases it.

---

## 1. How posting works today

Today, the phone does all the photo work. Every bit of metadata is thrown away on the phone (on purpose, so GPS never leaks) before anything is uploaded. **That's the most important fact for this design: the server never sees EXIF or Content Credentials, so any metadata check has to run on the phone, before `PhotoProcessor.process`.**

```mermaid
flowchart TB
    subgraph phone[on the phone]
        A([open Today]) --> B{take one or pick one?}
        B -->|take one| C[CameraPicker<br/>system camera → UIImage<br/>EXIF already gone]
        C --> C2[PhotoSaver.save<br/>copy to Photos]
        C2 --> D[jpegData 0.95 → downsample 2048]
        B -->|pick one| E[LibraryPicker<br/>PHAsset grid]
        E --> F[fullData: original HEIC/JPEG bytes<br/>EXIF, XMP, C2PA all still here]
        F --> G[PhotoProcessor.downsample 2048]
        D & G --> H[base CGImage]
        H --> I[PhotoEditView<br/>edits saved as numbers]
        I --> J[caption · #tags · friends / everyone / just me]
        J --> K[post it]
        K --> L[PhotoEditor.render, then PhotoProcessor.process<br/>full.jpg 2048 + thumb.jpg 600 + tint<br/>NO metadata]
    end
    subgraph supa[Supabase]
        L --> M[upload thumb.jpg then full.jpg<br/>bucket 'posts' · private]
        M --> N[insert posts row]
        N -->|UNIQUE / RLS error| O[delete both files<br/>show error]
        N -->|ok| P[(posts row)]
    end
    P --> Q[app shows 'that's today, done ✓']
    P --> R[app calls notify edge function<br/>push to friends]
    P --> S{posts RLS: 'posts visible'}
    S -->|mine / friends / public, not hidden_by_admin, not blocked| T[friends feed · explore · #tags<br/>signed URLs, 1 h]
    S -->|otherwise| U[invisible, photo can't be signed]
```

Where the code lives:

| Step | File |
|---|---|
| Camera | `phodo/Features/Today/CameraPicker.swift`, `TodayView.swift` (the `showCamera` cover) |
| Library + original bytes | `phodo/Features/Today/LibraryPicker.swift` (`PhotoLibrary.fullData`) |
| Strip + resize | `phodo/Services/PhotoProcessor.swift` |
| Upload + insert | `phodo/Services/SupabasePostService.swift` (`createPost`) |
| Push to friends | `phodo/Services/SocialService.swift`, which calls `supabase/functions/notify` |
| Who sees what | `posts visible` policy, last changed in `supabase/migrations/0012_admin.sql` |
| Hide / moderation | `docs/ADMIN.md`, `admin_queue()` in `0012_admin.sql`, `supabase/functions/admin/` |

---

## 2. The options

### 2a. Cheap signals (on the phone, free)

| Signal | What it catches | How reliable | Notes |
|---|---|---|---|
| **C2PA / Content Credentials** with `digitalSourceType` = `trainedAlgorithmicMedia` or `compositeWithTrainedAlgorithmicMedia` | Images saved straight from ChatGPT/OpenAI, Adobe Firefly, Google's tools, Microsoft Designer, and others that sign their output | **Very high when present.** Nobody fakes an "I'm AI" label to get blocked. | Lost on screenshots and in many re-saves. A *missing* manifest proves nothing. |
| **IPTC / XMP `DigitalSourceType`** (same values) and generator tags | Same tools, plus Apple Image Playground, Midjourney downloads, Stable Diffusion's PNG `parameters` text | High when present | A plain string match on known names: Midjourney, DALL·E, Stable Diffusion, Firefly, Image Playground, Imagen, Gemini, Ideogram, Flux, and so on. Stored as a list we can update. |
| **Camera data**: Make, Model, LensModel, exposure, ISO, `DateTimeOriginal` | Tells us it *looks like* a real camera shot | Medium. Anyone can add fake EXIF with a free tool. | Good for **routing** (skip the paid check), not for proof. |
| **`PHAsset.mediaSubtypes` .photoScreenshot**, PNG files, no EXIF at all | Screenshots and web downloads, the main ways people get around metadata checks | Good as an "uncertain" flag | Screenshots aren't blocked, just sent to the detector. |
| **Taken with phodo's camera** | Real capture | High (except a photo of a screen) | Already the "take one" path. |
| **Apple Reference Image** (iPhone 18 Pro, iOS 27 APIs) | A cryptographically proven real iPhone shot | Very high | Only on the newest Pro phones, and the third-party API is still thin. Worth a "verified real" badge later, not needed now. |

**How to read C2PA without adding a big SDK:** the official `c2pa-swift` library (a wrapper around the Rust library) does full cryptographic verification, but it adds a multi-MB binary. For *blocking* we don't need cryptography, since an "AI-made" label is never forged. So phase 1 does a fast byte scan: look for the C2PA JUMBF box and the `trainedAlgorithmicMedia` strings in the original bytes, plus `CGImageSourceCopyPropertiesAtIndex` for EXIF/TIFF/IPTC/PNG text. All of this takes a few milliseconds and runs while the full-size image is already loading in the background (`LibraryPicker.choose` → `readying`), so it adds **zero** wait.

### 2b. A detection model or API (on the server)

Prices are from public pages and reviews as of December 2026. Several vendors only quote through sales, so treat these as estimates and confirm before signing up.

| Option | Accuracy | Cost per image | Speed | Privacy | Verdict |
|---|---|---|---|---|---|
| **Hive** AI-generated image detection | Generally rated among the most accurate commercial detectors, and covers new generators quickly | ~$0.006 (third-party figure; Hive may be sales-only now) | ~0.5–1.5 s | Image sent to Hive; ask for no-retention terms | **Best accuracy.** Upgrade path. |
| **Sightengine** `genai` model | Good, a little behind Hive in independent comparisons | Billed in "operations." Plans from $29/mo; one source says an AI check is about 5 operations. Roughly $0.002–0.015 per image. | ~0.5–1 s | EU company, image sent by URL | **Easiest start:** self-serve, free tier for testing, monthly plan. |
| **Google Cloud Verify AI API** (generally available Dec 10, 2026) | Combines C2PA, **SynthID watermarks** (which survive screenshots) and general detection | Not published yet | Unknown | Google Cloud terms | **Watch it.** SynthID catches Gemini/Imagen images even after a screenshot. Re-check pricing in Q1. |
| **AI or Not** API | Decent | Credit-based; $100/mo business tier | ~1 s | Image sent | Fine, but no clear edge. |
| **Self-hosted open-source detector** (Hugging Face model on a GPU or Replicate) | **Weak:** a Feb 2026 benchmark of 16 open detectors found the best averaged 75% on unseen generators, and rankings jumped around | GPU hosting $50+/mo, or about $0.001 on Replicate | 1–3 s cold starts | Stays with us | **No.** It wrongly flags too many real photos to block on. |
| **A general vision LLM** ("is this AI?") | Behind dedicated detectors in 2026 benchmarks | $0.002–0.01 | 2–5 s | Image sent | **No.** |
| **On-device CoreML detector** | Same accuracy problem as open-source, and it ages fast | Free | ~100 ms | Best | **No** for blocking. Maybe later as a pre-filter. |

No detector is perfect. It *will* sometimes flag a real photo (a heavily edited sunset, a very clean product shot) and sometimes miss a good fake. That's why a positive result **holds** a post for review instead of deleting it, and why there's an appeal.

### 2c. Where the check runs

| Where | Good | Bad |
|---|---|---|
| Phone only | Free, instant, sees the original metadata | A modified app or a direct API call skips it. Can't run a paid detector without exposing an API key. |
| Server only | Can't be skipped | Never sees metadata (it's stripped), so it would have to pay to check every photo, and the poster would wait for it. |
| **Both (recommended)** | Phone does the free checks and blocks the obvious cases. Server makes the final call and only pays when the phone's signals are weak. | A little more code. |

The phone's signals are **hints for routing, not trusted proof.** Someone who tampers with the app could claim "camera, clean" to skip the paid check. A **random 5% sample** of "low-risk" posts still goes to the detector, along with any post that gets reported. Repeat offenders show up in the admin queue. For a close-friends app, that's the right amount of paranoia.

### 2d. Keeping it instant

- The poster never waits for the server check. `createPost` returns as soon as the row is in, and "that's today, done ✓" plays as it does now.
- The new row starts as `ai_status = 'pending'`. The `posts visible` policy shows a pending post **only to its author**, so the storage policy also won't sign its photo for anyone else.
- A database trigger (`pg_net`) calls the new `ai-check` edge function on insert, so the check doesn't depend on the app remembering to call it. A `pg_cron` sweep every minute retries anything stuck in `pending` for more than 60 seconds.
- Friends get the push notification **when the post clears**, not when it's inserted. `notify` skips posts that aren't cleared, and `ai-check` sends the push when it clears one. A post that skips the paid check clears in well under a second, and a checked one in about 1–3 seconds, so friends won't notice.
- "Just me" posts skip the paid check, since nobody else sees them. If one is later switched to friends/everyone (`setVisibility`), the same trigger checks it then.
- Text-only posts skip everything.

### 2e. What happens on a positive result

| Case | What the poster sees | Where it goes |
|---|---|---|
| **Phone finds an AI label** (C2PA / IPTC / generator tag) | Blocked before upload, inside the picker: *"phodo is for real pics only ☾ this one says it was made with AI."* Buttons: **pick another** · **it's real, ask for a look** | "Ask for a look" posts it as `held`, so only they see it, and it goes straight into the admin queue as an appeal |
| **Detector score ≥ 0.85** | Post stays on their profile with a small note: *"only you can see this for now. our checker thinks it might be AI-made."* Button: **it's real, ask for a look** | `held`. Appears in the admin queue **only after they appeal**, so the queue stays short. |
| **Detector score 0.50–0.85** | Nothing. The post goes out normally. | `clear`, but listed in the admin queue as **"maybe AI"** so you can hide it if you agree |
| **Score < 0.50** | Nothing | `clear` |
| **Detector down / no key / 3 failed tries** | Nothing. After ~5 minutes the post goes out. | `unchecked`. Fails open and shows up in the admin queue as **"not checked."** (The other choice, failing closed, would hide everyone's posts during an outage.) |

The thresholds live in a small settings table, so you can tune them without shipping the app again.

**Admin queue** (`admin_queue()`, `site/admin/`) gets a new kind, `ai`, showing the thumbnail, score, provider, route (why it was checked) and whether the person appealed. Actions:

- **it's real**: sets `clear`, sends the friends push it missed, and records `dismissed` in `mod_reviews`
- **keep hidden**: leaves it `held` and records `hidden`
- **delete**: the existing `admin_delete_post`

Three upheld AI posts in 30 days add the person to "suspicious accounts."

**AI edits** like Apple's Clean Up or Magic Eraser: the recommendation is to **allow** them (it's still your real photo), so only `trainedAlgorithmicMedia` and `composite…` are blocked, not "edited with AI." Heavy edits may still trip the detector, and the appeal covers that.

---

## 3. Posting with the AI check

```mermaid
flowchart TB
    subgraph phone[on the phone · free · ~5 ms, overlaps the existing background load]
        A([open Today]) --> B{take one or pick one?}
        B -->|take one| C[CameraPicker]
        C --> CS[provenance: source = camera]
        B -->|pick one| E[LibraryPicker → original bytes]
        E --> SC[ProvenanceScanner<br/>C2PA bytes · IPTC/XMP DigitalSourceType<br/>generator names · EXIF camera data<br/>PHAsset screenshot / PNG]
        SC -->|AI label found| BLK[kind block in picker<br/>'real pics only ☾']
        BLK -->|pick another| E
        BLK -->|it's real, ask for a look| APL[post with appeal = true]
        SC -->|camera data, no AI tags| LOW[provenance: low risk]
        SC -->|screenshot / PNG / no camera data| UNS[provenance: uncertain]
        CS & LOW & UNS & APL --> EDIT[edit · caption · post it]
        EDIT --> PROC[PhotoProcessor.process<br/>strip metadata · full + thumb]
    end
    subgraph supa[Supabase]
        PROC --> UP[upload thumb + full]
        UP --> INS[insert posts row<br/>ai_status = 'pending'<br/>+ provenance hints]
        INS --> DONE[poster sees 'that's today, done ✓'<br/>post on their own profile right away]
        INS -->|pg_net trigger<br/>+ 1-min cron retry| FN[ai-check edge function]
        FN --> R{route}
        R -->|text only · just me| CLR
        R -->|appeal from phone| HELD
        R -->|camera or low risk<br/>and not in 5% sample| CLR
        R -->|uncertain · sampled · reported<br/>· switched from just me| DET[detection API<br/>signed URL to full.jpg, 5 min]
        DET -->|score < 0.50| CLR[ai_status = 'clear']
        DET -->|0.50 – 0.85| MAYBE[ai_status = 'clear'<br/>+ 'maybe AI' in admin queue]
        DET -->|≥ 0.85| HELD[ai_status = 'held'<br/>only the author sees it]
        DET -->|error ×3| UNC[ai_status = 'unchecked'<br/>+ 'not checked' in admin queue]
        CLR & MAYBE & UNC --> PUSH[notify: push to friends]
        PUSH --> FEED[friends feed · explore · #tags]
        HELD --> NOTE[author sees 'only you can see this for now'<br/>button: it's real, ask for a look]
        NOTE -->|appeal| Q[admin queue: kind 'ai']
    end
    Q -->|it's real| CLR
    Q -->|keep hidden| HELD
    Q -->|delete| DEL[admin_delete_post]
```

---

## 4. What gets built

**Database** (new migration, `0013_ai_check.sql`, applied to a local or branch database first, never straight to the live project):

- `posts.ai_status text not null default 'pending'` with check `('pending','clear','held','unchecked')`. Existing rows get set to `'clear'`.
- `posts.provenance jsonb` (the phone's hints: `source`, `risk`, `reasons[]`, `appeal`), small and with no personal data.
- `post_ai_checks` table (service role only): post id, route, provider, score, raw label, latency, error, checked_at. Used for tuning and the admin view.
- `ai_check_settings` single-row table: `hold_at 0.85`, `review_at 0.50`, `sample_rate 0.05`, `provider`.
- `posts visible` gets `and ai_status in ('clear','unchecked')` in the not-my-post branch. The `posts_keep_hidden` trigger is extended so the app can't set `ai_status` itself (it's always `'pending'` on insert and unchanged on update).
- A trigger on insert and on `visibility` change from private → calls `ai-check` through `pg_net`. A `pg_cron` job retries stuck rows.
- `admin_queue()` gets an `ai` section. New `admin_release_ai(pid, admin)`.

**Edge function** `supabase/functions/ai-check/`: routing, a provider adapter (`hive`, `sightengine`, `mock`), writing the result, then calling the notify logic. With no API key set it uses `mock`, so the whole flow works in tests with no paid service.

**App:**

- `Services/ProvenanceScanner.swift`: a pure function, original `Data` (+ optional `PHAsset`) → `Provenance`, unit-tested with fixture files (a real iPhone HEIC, a ChatGPT PNG with C2PA, an Image Playground image, a Midjourney download, a screenshot).
- `LibraryPicker`: scan during the existing background load, and show the kind block in the preview box.
- `CameraPicker` path: `source = camera`.
- `PostDraft` / `createPost`: send `provenance`, and stop calling `notify` for photo posts (the server does it now).
- Profile / post view: the "only you can see this for now" note + **ask for a look** button for `held` posts.
- Mock services act the same way so demo mode and previews still work.

**Admin:** the `ai` card in `site/admin/` and the release action in `supabase/functions/admin/`. These files aren't committed yet, so I'd add to them carefully, or wait until that work is committed.

**Testing:** unit tests for the scanner and routing; the edge function run locally (`supabase functions serve`) with the `mock` provider; the full flow in the simulator against a local Supabase (`supabase start`), using sample images dropped into the simulator's Photos. No changes to the live project and no paid keys until you say so.

---

## 5. Rough costs

Assumptions: about 0.6 photo posts per active user per day. About 25% of photos are "uncertain" (screenshots, downloads, no camera data), plus a 5% sample of the rest, so **about 29% of photos go to the detector.** "Just me" posts are skipped, which brings it down a little more.

| Scale | Photo posts / month | Detector calls / month | Hive (~$0.006) | Sightengine (~5 ops each) | Checking *every* photo with Hive |
|---|---|---|---|---|---|
| TestFlight, 50 people | ~900 | ~260 | ~$1.50 | free tier | ~$5 |
| Small, 500 people | ~9,000 | ~2,600 | **~$16** | ~$29 plan | ~$54 |
| Medium, 10,000 people | ~180,000 | ~52,000 | **~$310** | ~$500 (unconfirmed) | ~$1,080 |

Supabase edge function calls and `pg_net` are well inside the included limits at both scales. Phone checks cost nothing. At medium scale, routing cuts the detector bill by about 70%, and Hive's volume pricing (or Google's Verify AI API, once priced) would likely bring it lower.

If phodo adds paid extras, this cost grows with active posters, not with downloads, so free lurkers cost nothing.

---

## 6. Recommendation

**Build the hybrid: free on-device metadata checks plus a server check after posting. Post right away, keep the post from friends until it clears, and pay for a detector only on uncertain photos and a 5% sample.**

- **Provider:** start with **Sightengine** for TestFlight (self-serve, free tier, no sales call), behind the adapter. Before launch, run both Sightengine and Hive on a test set of about 100 of our own images (real phone photos, screenshots, and current-generator fakes) and keep whichever wrongly flags fewer real photos at the 0.85 line. Re-check Google's Verify AI API pricing in Q1, since SynthID catches Gemini images even after a screenshot.
- **On a hit:** a kind block on the phone for labeled AI files; otherwise hold the post so only the author sees it, with an appeal into the admin queue.
- **Failure mode:** fail open after about 5 minutes, flagged as "not checked" in the admin queue.
- **Allow AI touch-ups** (Clean Up / Magic Eraser); block generated and composite images.

### Decisions for you

1. **Approve the approach** above.
2. **AI touch-ups**: allow (recommended) or block?
3. **When the detector is down**: fail open (recommended) or hold everything?
4. **Provider for testing**: Sightengine first (recommended), or go straight to Hive? Either way I'll build with the `mock` provider and won't add a key until you give me one.

---

## Sources

- [Sightengine pricing](https://sightengine.com/pricing), [Sightengine AI image detection docs](https://sightengine.com/docs/ai-generated-image-detection)
- [Hive pricing](https://thehive.ai/pricing), [Hive AI image detection docs](https://docs.thehive.ai/docs/ai-image-and-video-detection), [Hive review 2026 (third-party price)](https://fast.io/resources/hive-moderation-ai-detector-review-2026/), [AI image detector price comparison](https://saascrmreview.com/?p=21756)
- [AI or Not pricing](https://aiornot.com/pricing)
- [Google adds C2PA checks to SynthID Detector, releases Verify AI API](https://letsdatascience.com/news/google-adds-c2pa-checks-to-synthid-detector-releases-verify-4a1a34b2), [New updates to SynthID Detector](https://blog.google/innovation-and-ai/technology/ai/new-updates-to-synthid-detector)
- [Open-source detector zero-shot benchmark (arXiv 2602.07814)](https://arxiv.org/abs/2602.07814), [VendorBench-100](https://www.alphaxiv.org/abs/2607.06254.md)
- [c2pa-swift](https://opensource.contentauthenticity.org/docs/c2pa-swift/)
- [Apple Reference Image support page](https://support.apple.com/128064), [InfoQ on Apple Reference Image](https://www.infoq.com/news/2026/09/apple-reference-image-provenance/), [iPhone 17 and C2PA](https://tech.yahoo.com/cameras/articles/iphone-17-cameras-googles-approach-124128004.html)
