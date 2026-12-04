# Kili for iPhone

Kili is a native SwiftUI and AVFoundation app for discovering, publishing, and discussing short lifestyle videos. Open **Kili.xcodeproj** and select the **Kili** scheme. The minimum deployment target is iOS 17.0. The project targets iPhone with a portrait layout. The provisional bundle identifier is `app.kili.ios`. Set the owner's production identifier and signing team before device distribution.

## Screens and artwork

The original artwork inventory, including every screen and slice family, is in [functional-design.md](functional-design.md). The two original ZIP archives stay in `../UI设计图/生活灵感社交/` relative to the project root. The app bundles its imported assets. To reimport from another location, run `python3 scripts/import_art.py "/path/to/the_slices.zip"`. The implementation uses native rows, forms, sheets, navigation stacks, camera views, and AVPlayer surfaces. Rounded rectangles, gradients, avatars, balances, identities, and counts respond to the current account and data.

| Artwork numbers | Implemented destination | Swift or resource |
| --- | --- | --- |
| 01, 23, 24, 29 | Branded launch, welcome, sign-in and registration, the four tab states, and app icon | LaunchScreen.storyboard, KiliApp.swift, AccountViews.swift, Assets.xcassets |
| 14, 20, 22, 25, 28 | Discover, search, player, report and block, recipient sheet, composer, comments | Discover.swift, VideoPlayer.swift |
| 03, 04, 05, 07, 08, 09, 10, 13, 16, 19 | Following, followers, blocked accounts, friend requests, friends, profiles, profile editing, saved posts, and personal videos | People.swift, Discover.swift |
| 11, 12, 17 | Private chat, message inbox, and foreground video calls | People.swift, Calls.swift |
| 15, 18, 21, 26 | AI topics, private AI conversation, data consent, and low-time choices | AssistantWallet.swift |
| 02, 06, 27 | Seven-slot wallet, settings, community rules, legal readers, support, deletion, and contextual confirmations | AssistantWallet.swift, AccountViews.swift, NoticePresenter.swift |

Discover uses its first tab for recorded videos. The gradient paper plane opens video creation. Selecting a card in a post grid opens the video player. User uploads are capped at 100 MB and checked for a playable video track on the phone. Comments, likes, saved posts, and forwarding all refer to the same video ID. A creator controls both forwarding and downloads. A removed video cannot be opened from a conversation.

The person-plus action can follow back. Two active follows unlock messaging and calling. Reports enter a database queue for operator review. Blocking hides content and terminates eligibility for new contact. The app shows presence and delivery information only where it has supporting evidence. The private video calling flow uses WebRTC 137.0.0 with Supabase signaling. Both apps must be active to receive a call. The checked-in configuration uses STUN. TURN relay credentials and two-device acceptance are still required for coverage across restrictive networks.

## Account and service configuration

The dedicated Supabase project is **Kili** in **Thingtill Org**, region **us-east-1**, reference **inphqoufobfzkgnhtkre**. The client reads its origin and publishable key from Kili/Resources/Service.plist. SQL migration names and versions match the hosted project history. The API uses the user's JWT for private reads and writes, and the iPhone Keychain holds session credentials. The storage bucket **kili-media** is private. Signed media URLs are requested through the active account.

Email registration requires matching passwords and agreement acceptance. The underlined **Sign up** link below **Sign in** opens the registration form. **Sign in** switches back. The email is retained and both password fields are cleared when switching modes. Supabase manages password hashes. The hosted **Confirm email** switch is off by owner choice. Sign-in uses the Kili email-sign-in function. Only an unregistered email receives a registration offer after an unsuccessful password grant. Tapping **OK** opens two secure fields. The first contains the editable sign-in password, and the second starts empty. After **Confirm**, a successful signup saves the session, opens Discover, and shows **Registration successful**. Access to Discover requires an authenticated session. User-facing failures use native modal alerts, including form validation, network failures, publishing, and purchases. The app displays empty collections as ordinary empty states.

The three JWT-protected Edge Functions are **assistant**, **wallet**, and **delete-account**. Code is under supabase/functions. The AI flow requires explicit consent before sending text to OpenAI. Configure provider access server-side using `OPENAI_API_KEY` and `KILI_AI_MODEL`. The time conversion offer is unset. The English agreement PDFs are bundled with their editable sources under legal. Release still requires operator approval of the agreements and publication of the operator's public policy and support details.

## Seven charging slots

Kili/Resources/CoinPacks.json defines slots 1 through 7. Each has a null price, quantity, and product ID. The seven rows in kili_private.coin_packs have the same empty fields. The source design's repeated dollar amount and AI coin illustrations are visual references only. The UI shows the slots as unavailable. StoreKit 1 requests products only when the local and server mappings are ready. The displayed purchasable price comes from the current storefront.

When enabling payments, provide the real App Store Connect consumables, complete the local and server mappings, configure the correct bundle and Apple verification credentials on the server, and choose the matching App Store environment. The wallet verifies signed transaction information and account binding before durable credit. An unfinished purchase is retried. No sandbox or production transactions were made during implementation.

## Assets and provenance

| Source | Use and provenance |
| --- | --- |
| Product boards, SHA-256 `8ec886c9372d13ebc90667132a06ec6ff30f7449f82418736946ec0ba232c443` | Owner-supplied reference. The 26 phone compositions and three special boards define the artwork index. |
| Slice archive, SHA-256 `a673a693ebcbf7efcec36b34bfe84711a2f999ffc853b8576e342a29a7b3af23` | Owner-supplied artwork. scripts/import_art.py maps archive families to 69 named image sets and the app icon. Control states reuse the original density variants. Only the required parts of the composite welcome and AI artwork are cropped. Distribution rights for supplied third-party imagery should be confirmed by the owner. |
| Stems, Table, Palette | Original Kili Studio animated films, rendered by scripts/make_films.py. The subjects are a three-stem arrangement, a linen table setting, and a three-color palette. Each has its own poster and a stable editorial post ID. The videos and posters ship in the app bundle. |

scripts/generate_project.py is the configuration source for the checked-in Xcode project, shared scheme, Info.plist, and WebRTC package pin. Running the script only regenerates metadata. The Xcode project uses a file-system-synchronized Kili source group.

## Verification record

The Swift source passed syntax parsing. The project and plist files passed structural validation. The shared scheme resolves to the iPhone-only target, and every density variant, launch image reference, and local charging slot was checked. Representative start, middle, and end frames were inspected for each film. The two bundled PDFs were checked against the English source.

Hosted configuration readback found three editorial posts, seven entirely empty charging slots, a private media bucket, and row-level security on all 14 public application tables. The assistant, wallet, and delete-account functions reported active with JWT verification enabled. The public email-sign-in function authenticates a password grant and uses a service-only, rate-limited lookup after invalid credentials. On December 4, 2026, the Debug app built, installed, and launched on **Kili QA** (iPhone 17 Pro, iOS 26.3.1, build 23D8133). A temporary XCUITest target ran three tests against the current app sources. All three passed with zero skips. They exercised the invalid-email alert and the former separate registration form, guest playback and pause in Lifestyle, and the sign-in prompt when a guest opens Profile. The installed app bundle contained seven charging slots with empty price, quantity, and product ID fields. The [Xcode test result](QA/2026-12-04/Smoke.xcresult) records the run.

Two subsequent UI tests passed on the same simulator. The [registration run](QA/2026-12-04/Registration.xcresult) covered the single-button offer, both secure fields, mismatch recovery, editing the password, successful registration and entry to Discover. The [returning account run](QA/2026-12-04/LoginSession.xcresult) covered incorrect credentials, login with the edited password, session restoration after relaunch, and sign-out. The temporary account was removed through the account deletion API. The in-app deletion confirmation was not verified during this run.

Runtime layout comparison against every design board, two-account messaging and calls, live AI responses, and StoreKit transactions remain unverified.

