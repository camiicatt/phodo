# App Store privacy labels for phodo

What to click in **App Store Connect → phodo → App Privacy**. This matches
`phodo/PrivacyInfo.xcprivacy`, so if one changes, change the other.

## 1. Privacy policy URL

`https://phodo.app/privacy`

## 2. "Do you or your third-party partners collect data from this app?"

**Yes, we collect data from this app.**

(Supabase stores accounts, posts and comments on phodo's behalf. That counts as
collecting, even though nobody else gets the data.)

## 3. Data types to tick

Tick only these five:

| Section | Data type | What it is in phodo |
|---|---|---|
| Contact Info | **Email Address** | sign-in (email code, or Apple's private relay email) |
| Contact Info | **Name** | display name on your profile |
| Identifiers | **User ID** | your account id and @username |
| User Content | **Photos or Videos** | your daily pics |
| User Content | **Other User Content** | captions, comments, replies, bio, "where", scrapbooks, reports |

Leave everything else unticked. In particular:

- **Location:** not collected. GPS is stripped from every photo before upload, and
  "where" on a profile is text you type, which is already counted as user content.
- **Contacts, Health, Financial, Browsing/Search History, Sensitive Info:** none.
- **Device ID:** no. A push notification token isn't a device ID for these labels.
- **Usage Data / Diagnostics:** no. phodo has no analytics or crash SDKs. Crash
  reports that people choose to share with Apple are Apple's, not yours.
- **Birthday:** not collected. It's only checked for 13+ during sign-up and never saved.
- **"Just me" posts** stay on the phone and aren't collected, but you still collect
  photos from shared posts, so Photos stays ticked.

## 4. For each of the five types, answer the same way

1. **Purposes:** tick **App Functionality** only. (Not analytics, not product
   personalization, not advertising.)
2. **Is this data linked to the user's identity?** **Yes.**
3. **Is this data used for tracking?** **No.**

If phodo later gets an explore algorithm that ranks posts using your likes, add
**Product Personalization** as a purpose for Other User Content, and tick
**Product Interaction** under Usage Data, in both this page and the manifest.

## 5. Result

The App Store page should then show:

- **Data Used to Track You:** none
- **Data Linked to You:** Contact Info, Identifiers, User Content
- **Data Not Linked to You:** none

Click **Publish** at the top right of the App Privacy page. It goes live with
your next approved version.
