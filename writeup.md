# UI Final Project Writeup

## 1. Name and team members

Created by Camille Rivera (solo project).

## 2. Application name and what it does

**Think BeReal meets Pinterest.** phodo is a one-pic-a-day photo journal for you and your close friends. Each day you post one photo (or just a few words) with a caption and tags, and choose who sees it: friends, everyone, or just you. Your friends' posts show up in a cozy feed, and over time your posts turn into a calendar journal of your life.

## 3. Video demonstration

[ADD LINK HERE, or: "uploaded to Canvas"]

## 4. Original idea and how it works

The original idea was a calmer alternative to Instagram: no endless scrolling, no follower counts, just one picture a day shared with the people you actually know. It started as a lavender, line-art "photo diary" and grew into a full social app. A big inspiration was Pinterest: the feeds use a Pinterest-style masonry grid where photos keep their own shapes, you save posts you love into scrapbooks (like Pinterest boards, public or private), and #tags work like Pinterest topics you can browse. The main parts:

- **Today.** Take or pick a photo, then edit it (filters, adjustments, crop) or just write. Add a caption and tags, pick who sees it, and post. You can post for a past day you missed. A "this week" strip shows which days you've posted.
- **Explore.** Switch between a **friends** feed (the last day of your friends' posts) and an **everyone** feed (posts shared publicly), shown in a two-column masonry layout. You can search for #tags or @people, and tapping a tag on any post shows every post with it.
- **Posts.**
  - Like, comment, and save to a scrapbook.
  - Comments are capped at 30 characters ("so cute", "awww"), and a kindness filter blocks cuss words and slurs, both in the app and on the server.
  - Hold a post to save, love, or open the poster's profile.
  - Tap a photo for a full-screen viewer with pinch-to-zoom and swipe-to-dismiss.
- **Profile.**
  - Your info sits above notebook-style tabs: **pics**, **journal** (a calendar of the days you posted), and **scrapbooks** (saved collections, which can be public or private).
  - You can personalize your profile with a cross-stitch "pixel trim" that also frames your photos, plus a kaomoji face next to your name.
- **Friends.** Send and accept friend requests, see "people you may know" (friends of friends), invite people by link, mute or unmute a friend's posts, and block or report.
- **Notifications.** Push notifications when a friend posts, when someone sends a request or accepts yours, and when someone comments.
- **Themes.** Choose from 12 color themes (6 light, 6 dark), and the whole app recolors live.

It's built in **SwiftUI** for iOS. The backend is **Supabase**: a Postgres database with row-level security, photo storage, and an edge function that sends push notifications through Apple's push service. The app is distributed to real testers through TestFlight.

## 5. Visual direction

The visual direction is **original: a hand-drawn scrapbook / notebook look**, inspired by Pinterest's layout and a physical scrapbook. From Pinterest it takes the masonry grid of photos and the idea of saving pins to boards (here, scrapbooks); the scrapbook look then gives that layout a handmade feel. The ideas behind it:

- **One hue, many shades.** Every theme is a single color, and the background, cards, chips, photo placeholders, accent, and text are all different brightness steps of that one hue. That keeps the app soft and cohesive while still having enough contrast to read (there's a test that checks every theme meets contrast requirements).
- **Thin ink lines and square-ish corners.** Elements are outlined with a 1pt "ink" line instead of shadows, with small crisp corners, so it feels like a sketchbook instead of a glossy app.
- **Paper and craft details.** Washi-tape strips, notebook divider tabs on the profile, cross-stitch pixel trims around photos and under your name, kaomoji faces, and a hand-drawn circle of cats as the pull-to-refresh animation.
- **Type.** Bricolage Grotesque for headings and body, and DM Mono (typewriter style) for small labels, dates, and tags. All text is lowercase to keep the tone casual.

This direction shaped the final look: instead of standard iOS controls, almost everything is a custom component (pill toggles, tag chips, the tab bar, sheets, the date picker, and text prompts), so the whole app matches the notebook feel.

## 6. How to change the styling

Styling is centralized. Almost everything comes from one file, **`phodo/Design/Theme.swift`**, and every screen reads the current theme from the SwiftUI environment instead of hard-coding colors.

**Colors.** Each theme is just a hue. Add or change one in `ThemePreset`:

```swift
static let light: [ThemePreset] = [
    .init(id: "lavender", hue: 252 / 360),   // the default
    .init(id: "sage",     hue: 110 / 360),
    ...
]
```

The full palette is generated from that hue with one table of saturation/brightness steps. Change a value here and every screen updates:

```swift
// (saturation, brightness) for each color token
return (card: (0.05, 0.99), chip: (0.09, 0.98), bg: (0.13, 0.96), sunken: (0.175, 0.94),
        photoTint: (0.21, 0.92), accent: (0.35, 0.77), softInk: (0.28, 0.38), ink: (0.33, 0.15))
```

Views use named tokens such as `theme.ink`, `theme.card`, and `theme.accent`:

```swift
@Environment(\.theme) private var theme
...
Text("hi").foregroundStyle(theme.ink)
```

**Shape and spacing.** These live in one `Metrics` enum (in the same file):

```swift
enum Metrics {
    static let margin: CGFloat = 22   // page side margins
    static let radius: CGFloat = 6    // cards and photos
    static let pill: CGFloat = 6      // buttons, chips, toggles
    static let line: CGFloat = 1      // outline thickness
}
```

Changing `radius` or `pill` changes the corner shape of every card, button, chip, and toggle in the app at once. All buttons use one shared `Pill` shape.

**Fonts.** All text goes through `PhFont` (`title`, `bold`, `body`, `mono`), so swapping a font name there changes it everywhere.

**Reusable components.** These are in `phodo/Design/Components.swift`, for example `ScreenHeader`, `PillToggle`, `TagChip`, `PrimaryButtonStyle`, `Masonry`, and `Avatar`. Changing one of these changes every place it's used.

**For users.** Settings has a theme picker that recolors the whole app live, and in edit profile you can pick your trim and face.

## 7. Permission to share

[yes / no]
