# Kili

## Functional design and artwork reference

**Current product** — Kili is a native Swift app for iPhone. This document preserves the original board inventory and visual decisions. The implementation and its service status are recorded in README.md.

**Confirmed after the artwork review** — Email and password authenticate against Kili’s dedicated Supabase project. Sign-in offers registration for a new email and opens Discover after account creation. All user-facing errors open native alerts. Discovery, creation and playback operate on recorded short videos. The wallet presents seven owner-approved consumable coin packs in a single list.

**Product promise** — Find an idea worth trying, save it for later, and connect with the person who shared it. Someone might discover a video about arranging a small desk, save it, ask the creator about the lighting, and share their own setup the next day. The AI helper gives people a private place to explore everyday ideas.

**Reading this proposal** — The artwork index records what is visible. The workflows describe the approved direction and distinguish proposals where the artwork leaves a choice open. The current source and deployed configuration are documented in README.md.

## Navigation

| Destination | What a person comes here to do | Entry points |
| --- | --- | --- |
| **Discover** | Browse lifestyle videos and share an idea of their own. | Topic strip, video player, creator profiles, comments, sharing, search, and the proposed publish shortcut. |
| **AI Helper** | Get help with a mood, a sleep routine, a daily question, or a creative prompt. | Four topic cards, start or resume a conversation, remaining time, and in-chat plan selection. |
| **Messages** | Find a friend, catch up, or start a call. | Friends strip, full friend list, incoming requests, recent chats, and search. |
| **Profile** | Manage public posts, private saves, social connections, coins, and account settings. | Edit profile, followers, following, saved posts, my posts, wallet, and settings. |

The navigation board shows four icons in matching active and inactive sets. Discover, AI Helper, and Messages visibly activate the first, second, and third icons respectively. Use the fourth for Profile. Keep Publish as an action. The gradient paper plane at the top of Discover is the proposed entry because the art supplies a composer and places Messages in the tab bar. Give the button the accessible name **Create post**. Keep the original feed position when returning from a profile, a search result, or the composer.

## 1. Entry and identity

Show the colorful two-bubble mark on launch. The welcome screen pairs Kili branding and a portrait collage with **Welcome to Kili**. Welcome, sign-in, and registration share the original circular portraits on a continuous pastel background. Their primary buttons share a resting position above the account link area. Focusing an account field contracts the collage and brings the form above the keyboard; the form scrolls on shorter screens. When a saved session exists, the welcome screen offers **Continue** and **Switch account**. Continue resumes the saved account. Switch account removes its saved session from this iPhone and opens an empty sign-in form. Open Discover only after explicit continuation, successful sign-in, or registration. Account actions require an email and password. The sign-in form includes agreement consent and accessible links. The underlined **Sign up** link below **Sign in** opens the registration form. **Sign in** switches back. The email is retained and both password fields are cleared when switching modes. For an unregistered email, show the address and ask whether to register. **OK** opens two secure fields and a **Confirm** button. Prefill the editable first field with the sign-in password and leave the second empty. Matching passwords allow registration. **Cancel** from the offer, the password dialog, or a password validation alert returns to the editable sign-in email while preserving the form and consent. Open Discover and display **Registration successful** once the account session is ready. Store the authenticated session in the Keychain. Account recovery remains a separate product decision.

## 2. Discover, play, and save

- **Browse.** Use a single-column feed of large, rounded video cards. Dragging vertically moves the current card and its neighbor together. A short drag settles back. Swipe up for the next video or swipe down a shorter distance for the previous one. A long downward pull reloads the current channel from any video. A successful reload plays a different eligible video when available and prioritizes unseen videos for the rest of the round. A failed reload keeps the current video and order. The feed wraps at the ends and preserves the position when a drag is canceled. Keep the channel strip visible near the top. Use **For You**, **Lifestyle**, **Inspiration**, and **Wellness**, with the last name completed from the cropped label. Suggested material includes home organization, personal style, simple routines, rest, and small creative projects. For the first release, editorial topic assignments can populate the channels. The recommendation algorithm is open.
- **Play.** Show one active playback state, a mute control, elapsed and total time, a progress control, creator name, avatar, posting time, caption, and the people-who-liked summary. Pause when leaving the feed or opening another video. Keep playback controls reachable over light or dark footage. The pictured clip reads `00:14/06:14`. Set upload length and size limits separately.
- **Interact.** A heart toggles a like. Committed changes update the count once. The speech bubble opens Comments, the curved arrow opens the recipient sheet, and the information button opens actions for the post or creator. Tapping the creator opens their public profile.
- **Save.** Add **Save** and **Remove from Saved** to post actions to give the collection screen an entry path. Keep bookmarks private and independent of likes. Opening a saved card returns to the post player. A removed or unavailable post shows an unavailable state and can be removed from Saved.
- **Search.** The magnifier has artwork. The proposed results view searches post captions and creator names, groups the results under **Posts** and **People**, and supports empty, loading, and retry states. In Messages the same symbol searches friends and existing conversations.

## 3. Create, discuss, and share

| Flow | Recommended behavior |
| --- | --- |
| **Publish a video** | Open the composer, select one video, preview or replace it, enter a caption, choose the forwarding and download setting, then tap **Post**. The source labels the primary action *Release*. The same Yes/No control governs both permissions and is shown set to Yes in the artwork. Display the saved setting before submission. The native media picker should open only when someone chooses an upload. |
| **Complete or retry a post** | Keep the selected media and caption after an upload failure. Prevent repeat taps from publishing twice. Show processing or review status while applicable. Once available to others, the video appears on the author's profile and is eligible for its feed channel. |
| **Comment** | Open a sheet over the same video. Each row shows the author, time, text, and an information action. The feed's quick input and the sheet's **Send** action write to the same discussion. Preserve unsent text on failure and update the count on acceptance. Add a report action for someone else's comment and deletion for one's own. |
| **Forward** | Show the forwarding action for every video. For a restricted post, tapping it explains the creator’s setting. When forwarding is allowed, the share sheet lists individual recipients with an action on each row. Send a reference to the post into the selected friend's chat. Show success per recipient once the service accepts it. Opening the reference loads the current post and checks its availability. |
| **Download** | Keep **Download video** in the post menu. Mark it as restricted when the creator has disabled downloads and explain the setting on tap. An allowed download requires an authorized media file. Recheck the post's permission for each forward and download. With sharing disabled, viewing and private bookmarking can remain available. |

One AI consent overlay sits on a different composer titled *Share Your Emotions*. A photo tile, voice input, a 12-second recording with playback and delete controls, and **Share Post** are visible behind it. Treat photo-and-voice journaling as an optional product decision. The standalone composer and the main feed support a coherent video-first release on their own.

## 4. Profiles and relationships

**Public profile.** Show the cover, avatar, name, short bio, Followers and Following counts, follow state, action menu, and a two-column grid of published videos. A tap on a cover opens the player. The primary action is **+ Follow** before following, **Following** for a one-way follow, and **Message** when both people follow each other. **Message** opens their direct conversation. Mutual followers can use **Unfollow** in the profile menu. Place any proposed connection request in the profile menu. The public profile artwork has no dedicated call control.

**Own profile.** Place the Kili wordmark at the top left of the cover, below the status bar. Replacing or removing a saved portrait retires its private image after the new profile state is committed. Retry interrupted cleanup when the member returns. Provide **Saved**, **My Posts**, **Settings**, a wallet banner with the current balance, and a two-column grid of public posts. Display the complete *My Timeline*, *My Moments*, and *Settings* tiles and the small *Historical Posts* heading from the supplied artwork. *My Timeline* opens **Saved** and *My Moments* opens **My Posts**. Use **Edit profile** for nickname, bio, and avatar selection, removal, and saving. On both own and public profiles, extend the cover edge to edge behind the status bar and navigation controls, with a fade only along its lower edge. Show the saved profile cover from the first rendered frame. Use the bundled artwork for the original edition photo references, with a distinct portrait and scene. A separately saved cover takes precedence. For other members with only an avatar, use that photo for the cover. The circular profile photo and the avatars in Discover, Messages, and comments always use the avatar. Prepare the signed-in member’s cover when the main tabs open. A first visit with an uncached photo shows a loading indicator until the full cover is ready. A light circular avatar on the pastel background represents a profile without a photo.

**Ownership.** In Saved, the trash action removes only that account's reference. In My Posts, **Delete post** shows the selected caption and asks for irreversible deletion. For an untitled video, the grid and the confirmation show the same posting date, time, and short video identifier. After deletion, remove it from public grids and feeds and make forwarded references unavailable. The source uses the same trash graphic for these two actions and for unblocking. Give each a specific label.

| Relationship | Product rule |
| --- | --- |
| **Following / Followers** | Following lists the people I follow. Followers lists the people who follow me. The Followers row can offer **Follow back**. Display actual counts consistently on both profiles. |
| **Friends** | Friendship requires two active follows and no block. All accounts use the same follow, connection request, messaging, and calling rules. When both people follow each other, add them to Friends and enable direct messages and voice and video calls. On loss of either follow, keep prior history readable and disable new contact. Show the mutual-follow notice when someone attempts a restricted action. |
| **Requests** | The request screen is titled *Friend request* and shows an accept button labeled *Pass*. Propose **Request to connect** for someone I already follow and **Accept** for the recipient, with a clear explanation that acceptance follows back. Manual follow-back has the same result. **Dismiss** resolves the request only. Prevent duplicate requests and retire stale ones. |
| **Blocked** | Blocking from a post, comment, profile, or private conversation prevents new follows, requests, shares, messages, and calls between the two accounts. Hide their content from each other's feeds. The blocked list and profile menu ask for confirmation naming the selected member before removing a block. Unblocking leaves prior follows disconnected. |

## 5. Messages and calls

The **Friends** button in the inbox header opens the complete mutual-friends list, including when the inbox is empty or filtered. Each friend row opens the profile and has a separate **Chat** action. The inbox shows a **My friends** heading above a horizontal strip of friend avatars. Tapping an avatar opens that conversation. **Recent chats** appears below the strip. When the loaded inbox has neither friends nor visible conversations, show one **Welcome to Messages** card. Its **Discover people** button opens Discover, where members can find someone to follow. Keep search results and partial inboxes in their respective sections. Use the people icon for requests and the magnifier for search. Rows show the other person's avatar, name, message preview, time, and unread count. Tap the conversation card to open the chat. Tap its trailing arrow or swipe left to reveal **Pin** or **Unpin**, **Read** or **Unread**, and **Delete**. The three actions share equal widths and heights, with softly tinted translucent glass and single-line labels in the same type size and weight. Pinned conversations appear first, with the newest activity first in each group. A manual unread mark adds a dot and contributes to the Messages badge until the conversation is opened or marked read. Pinning, manual unread marks, and inbox deletion are saved for the signed-in account on this iPhone. Deleting a row hides it through the latest message. New activity brings it back and both people retain their chat history. The brush icons on two screens have ambiguous scope. If kept, give them an explicit action and confirmation, such as **Mark all as read** in the inbox. Show a green presence dot only while the service has recent presence information.

Open a friend's conversation from the friends list or a recent chat. Support text, received post cards, timestamps, unread updates, sending, failure, and retry. The top-right toolbar places the voice call, video call, and conversation menu controls in one evenly spaced row with 44-point center spacing. The menu offers reporting and blocking. Both call buttons display standalone violet handset and camera symbols in matching 20-point frames with 44-point touch targets. A sender sees a delivery acknowledgment only when the messaging service can supply it.

Tapping either call button opens the full-screen waiting view and starts that call immediately. Show the contact’s name and avatar, or the local camera in video mode if available. Microphone and audio output controls remain available while waiting. Request microphone access when the caller starts a call or the recipient taps **Answer**. Hanging up dismisses the call and returns the caller to the same conversation. Voice calls use audio only. A video call can receive video and carry audio on a device without a camera. Recheck mutual follow and block status before signaling. Provide calling, incoming, connected, declined, unanswered, interrupted, and ended states. Show remote video full screen when frames arrive and move the local camera into the inset. The artwork and exported icons support switching cameras, camera on/off, speaker selection, microphone mute/unmute, and ending the call. Show permission recovery on the affected control and make **End call** distinct. A call tariff is unspecified. The only low-time screen in the package belongs to AI Helper.

## 6. AI Helper

| Topic in the artwork | An example task |
| --- | --- |
| **Mood Boost** | Suggest a small break after a tiring day. |
| **Sleep Tips** | Help plan a quieter evening routine. |
| **Life Advice** | Make a busy morning easier to organize. |
| **Inspiration** | Find a creative way to reuse something at home. |

Select a card for a suggested prompt, or use the main action to start with a blank input. Keep AI chat private and separate from friend messages. Use the original full-height robot illustration as the continuous background on both the topics and chat pages. Fit the lettering and robot below the navigation area and let the surrounding blue and lilac artwork fill the screen. Chat also shows text bubbles, timestamps, a remaining-time indicator, and **Send**. Give the user a way back to topics. Show waiting, failed, and retry states. Each topic and the general chat keep a separate protected transcript and draft on this iPhone for the signed-in account. Continue conversation opens the most recently used topic. An interrupted request retains its identifier when the same message is retried.

Open the saved conversation, general chat, or selected topic directly. A short disclosure beside the composer identifies Groq and the recent chat context sent with each message. The user enables sharing by sending a message. The Privacy Policy describes retention.

Display assistant replies with formatted headings, lists, and inline emphasis. On iPhone, display table values with their original column labels grouped by row. Preserve the member’s own message as entered.

Members can exchange 50 coins for 30 minutes, 80 for 60 minutes, 100 for 90 minutes, or 200 for a 24-hour unlimited chat pass. A pass starts immediately or extends an existing pass. Metered credit is preserved while a pass is active. Show both the coin total and the time granted before confirmation. Count metered time only in an active, usable AI session. Pause on exit, backgrounding, or service interruption. Warn once when the remaining time first falls below ten minutes. **Choose a plan** opens the four offers inside the conversation. Selecting an offer shows its cost and entitlement before confirmation. The chat can present the coin packs when the balance is insufficient. **Not now** resumes with the remaining time. At zero, preserve the conversation and draft, then offer a new time purchase before accepting another paid request. Show the pass expiry in the wallet.

## 7. Wallet, safety, and settings

**Wallet.** Follow Tati’s wallet layout with Kili’s coin artwork. Show the account balance, seven selectable rows ordered by quantity, and a pinned Buy button. Each row shows the coin quantity and price. When StoreKit has yet to return a price, label the US reference price and keep checkout disabled. Confirm the selected quantity and localized storefront price before presenting Apple’s payment sheet. Credit each verified transaction once and show recent purchases and AI time exchanges in date order. Profile, Wallet and AI Helper display and spend the same hosted account balance. Verified purchases from the approved account and simulator appear in that history. The shared Debug Run scheme enables local StoreKit testing explicitly, keeping store selection outside authentication. Exchanging coins for AI time requires a separate confirmation.

**Coin terms.** The source describes coins as for in-app use, nontransferable, and unavailable for cash withdrawal. It also depicts a 180-day expiry. Purchased coins must remain available without an expiry date. [Apple App Review Guidelines, 3.1.1](https://developer.apple.com/app-store/review/guidelines/#in-app-purchase)

**Report and block.** The illustrated sheet offers **Report**, **Block**, and **Close**. Complete the report flow with a target, a reason, optional details, and receipt following service acceptance. Keep reports private, prevent duplicate sends, and provide a review destination for submitted reports. Settings → **My reports** shows the original target, reason, submission date, and withdrawal status. Confirm withdrawal to restore eligible content and keep the receipt. Members may report the target again. Reporting leaves the relationship unchanged. Once a block is saved, return from the profile or conversation to its parent, refresh the visible content, and show the block receipt there. Blocking from Discover keeps the viewer in the feed and removes the creator’s videos.

**Settings.** Include **My reports**, **Blocked accounts**, **Privacy Policy**, **Terms of Use**, **Contact Us**, **Community Guidelines**, and **Delete Account**. Unblocking names the affected person. Account deletion shows the member name and sign-in email (or the account ID for older sessions without an email), explains the consequences for posts, social access, and the wallet, obtains explicit confirmation, and reports the actual request outcome. Publish policy text, community rules, and a contact route that belong to the eventual operator.

## Artwork index

Numbers follow the order of the entries in the product archive, starting at one. The archive holds 26 phone-sized compositions at 780 x 1688 and the three special boards called out below. Each row corresponds to one image.

| No. | Artwork | Visible evidence |
| --- | --- | --- |
| 01 | Launch | Centered two-bubble mark on a pastel gradient. |
| 02 | Wallet | Balance, coin terms, stacked pink coins, twelve offer cards. |
| 03 | Following | Avatar, nickname, bio, and gray or gradient *Followed* buttons. |
| 04 | Collection | Two-column saved-video grid, playback overlay, individual trash controls. |
| 05 | Followers | Profile rows with a person-plus action. |
| 06 | Settings | Blocked users, privacy, terms, contact, community rules, account deletion. |
| 07 | Blocked users | Account rows with trash controls. |
| 08 | Edit profile | Nickname, signature, profile image upload and removal, save. |
| 09 | Friend requests | Incoming person rows, *Pass*, brush action. |
| 10 | Friends | Person rows with individual *Chat* buttons. |
| 11 | Direct chat | Name, more menu, timed text bubbles, video button, input, send. |
| 12 | Inbox | Search, requests badge, friends strip, recent chats, unread counts, swipe removal. |
| 13 | Own profile | Hero portrait, edit, counts, three shortcuts, wallet banner, historical posts. |
| 14 | Report and block sheet | A dimmed feed with Report, Block, and Close. |
| 15 | AI chat | Robot header, countdown, two-party text exchange, timestamps, input. |
| 16 | My videos | Two-column personal video grid with play and delete. |
| 17 | Video call | Remote video, inset preview, more menu, five call controls and alternate states. |
| 18 | AI consent | Server processing notice, consent and decline, separate close control over an alternate composer. |
| 19 | Public profile | Portrait cover and avatar, follower totals, bio, follow states, historical posts. |
| 20 | Share sheet | Recipient rows, individual forwarding buttons, sheet handle over the feed. |
| 21 | Low AI time | Less than ten minutes remaining, top-up, defer, and close. |
| 22 | Create post | Single upload area, description, shared forwarding/download preference, publish action. |
| 23 | Navigation board | 780 x 490. Four symbols with their selected and unselected appearances. |
| 24 | Welcome | *Inspiration Online*, portrait collage, single *Direct login* action. |
| 25 | Discover | *LiveVibe*, channels, media controls, engagement actions, creator details, inline comment field. |
| 26 | AI Helper | Robot header, four illustrated prompt cards, primary action with coin graphic. |
| 27 | Dialog board | 780 x 2686. Insufficient balance, spending confirmation, mutual-follow notice, irreversible deletion. |
| 28 | Comments sheet | Author, time, text, information action, input, and send over the feed. |
| 29 | App icon | 2048 x 2048. Glossy overlapping speech bubbles and a heart. |

## Asset and interaction notes

- The slice archive contains 627 PNGs, organized into 209 complete 1x, 2x, and 3x families. Comparing the RGBA pixels at all three scales yields 115 distinct families. Repeated exports cover rows, playback buttons, back arrows, price pills, labels, and sheet actions. There are no source video files in either archive.
- The slices confirm white and pink hearts, play and pause, audio on and off, four colored and neutral tab pairs, and active and inactive call controls. Render the state that applies at that moment. The screen compositions sometimes place multiple alternatives over the same example video.
- Retain the gradients, illustrated helper, wallet coin artwork, custom navigation icons, rounded white cards, and video-forward layout. Keep changing balances, storefront prices, names, countdowns, counters, and buttons as readable text. Some exported backgrounds already contain branding, headings, or topic text and will need clean layers or replacement artwork.
- Provide a minimum 44 x 44 pt tap area for compact icons, readable contrast above video, accessible labels and state announcements, and text that can enlarge. Keep the input visible above the keyboard and return focus to the originating control when a sheet closes.
- The archives supply screen and interface art. Prepare licensed or original lifestyle clips, covers, portraits, and an asset record before populating a release. Actual users, posts, presence, chat delivery, moderation, and payments require their respective services.

### Slice index

Count one family for each consecutive set of three files in archive order. The ranges below cover every family. The two grid ranges have shared artwork for Saved and My Posts, so their precise screen assignment is open.

| Family numbers | Visible assets |
| --- | --- |
| 001 | Launch composition. |
| 002–010, 027–035 | Back arrows, playback overlays, trash controls, and backgrounds for the two media grids. |
| 011–026 | Wallet heading, large and small coin stacks, empty price pill, eleven matching price graphics. |
| 036–039, 040–044, 045–050 | Following buttons, follower add actions, blocked-user removal buttons, backgrounds and navigation. |
| 051–057, 058–062 | Settings row symbols and profile editing assets, including upload art and remove-image control. |
| 063–073 | Own profile, wordmark, wallet banner, editing, post headings, playback overlays, and three shortcuts. |
| 074–080, 081–090, 091–098 | Friend list and Chat buttons, public profile and follow states, then request rows and acceptance controls. |
| 099–104, 105–115, 116–127 | Direct chat composer, video-call controls and alternate states, then inbox tools, unread-related navigation, and swipe removal. |
| 128–133, 134–137, 138–144, 145–148 | AI chat, AI consent, topic landing view and coin action, then low-time warning choices. |
| 149–160 | Balance, spending, mutual-follow and deletion dialog artwork, buttons, and dismiss controls. |
| 161–181 | Feed background and wordmark, search, paper plane, follow buttons, navigation, player states, and social actions. |
| 182–188, 189–193, 194–198 | Recipient forwarding controls, comment tools and send action, then media selection and publishing. |
| 199–206, 207–208, 209 | Four active and inactive tab icons, welcome composition and login button, then the standalone app icon. |

## Release scope and acceptance

| Delivery group | Scenarios to verify when implementation is authorized |
| --- | --- |
| **Content and profiles** | A viewer can select a channel, play a video, comment, save, and reopen the same post. A creator can publish once after a retry, and deleting their post makes it unavailable elsewhere. Removing a private save leaves the creator's post intact. |
| **Social contact** | Following once permits discovery. After a follow-back, both accounts can chat and call. Blocking or loss of mutual follow prevents new contact, including calls launched from existing history. A forwarded post honors both its sharing setting and current visibility. |
| **AI and wallet** | Opening a chat or editing a draft sends no text to Groq. The wallet credits a verified purchase once across repeated notifications. An explicitly confirmed exchange grants the stated time once. Interrupted service pauses the proposed timer, and a low-time warning links back to the same conversation after top-up. |
| **Account and trust** | Reports reach review, permission denials are recoverable, and account deletion has a clear confirmed outcome. A failed upload, message, purchase, or deletion stays recoverable and never displays a misleading success state. |

**Remaining release decisions** — Confirm the production signing identity, App Store product availability, AI model access, TURN relay service, media rights for release, and operator-approved policy details. Photo-and-voice journaling remains optional. See README.md for the source and deployment evidence.
