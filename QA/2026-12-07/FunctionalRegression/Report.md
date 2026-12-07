# Kili functional regression

December 7, 2026. Kili QA, iPhone 17 Pro, iOS 26.3.1 (23D8133), Xcode 26.3 (17C529). Device ID `B01BDD79-1E5D-4490-88D6-4617EE9A47A6`. The original [functional test report](../FunctionalTest/Report.md) contains the initial symptoms and screenshots.

The original application identifier was used for Discover and the enrolled member's saved Sleep Tips thread. A second installation of the same source used an isolated bundle identifier for disposable accounts, profile editing, reporting, registration and deletion. The hosted Kili service handled both installations. The two database migrations applied to project `inphqoufobfzkgnhtkre` match the project migration files.

## Discover and media

| Original issue | Regression |
| --- | --- |
| Speaker tap changed playback | Passed. While the clip was playing, tapping the corner of the 44-point control toggled mute and playback time advanced. While paused, toggling sound left the clip paused. [Player evidence](MuteDuringPlayback.png) |
| Pulling from a later clip only paged backward | Passed. A short downward swipe moved to the previous clip. A long pull from the second clip refreshed to an unseen clip. A second refresh selected another unseen clip. Upward paging cycled through all five clips twice. |
| Restricted forwarding and downloads disappeared | Passed on a restricted clip. Both controls identified the restriction, and tapping each explained the creator's setting. All five community editions retained their restricted setting in the hosted catalog. [Download explanation](RestrictedDownload.png) |

## Profiles and private media

| Original issue | Regression |
| --- | --- |
| Removing a profile photo left a private JPEG behind | Passed. The member selected the existing generated QA photo in Photos, saved, reopened Edit profile, removed it, saved again and reopened the editor. The hosted profile had no avatar. Its avatar folder had zero files and the cleanup queue was empty. The post and cover in the same member's folder remained intact. |
| Older flat-path avatars could be orphaned on replacement | Verified using an ordinary QA account against the hosted service. Replacing a legacy image retired just that file, kept the current replacement and exposed no cleanup work to another member. Removing the replacement cleared its file. |

The profile update and its cleanup entry commit together. Eligible paths are deleted through the Storage API, with a retry when the member resumes the account or saves the profile. A second test deliberately stopped between committing a QA avatar removal and deleting its file. The next UI account resume removed the image and cleared the pending entry. Interrupted new uploads use a one-day reservation. No historical media sweep was performed.

## Social navigation and confirmations

| Original issue | Regression |
| --- | --- |
| Inbox had no route to the full Friends list | Passed. Messages → Friends showed the mutual QA contact. Chat opened that person's conversation with the call control visible. |
| Deletion confirmation omitted the member identity | The Settings alert showed the member identity and the affected coin balance. Cancel returned to Settings. |
| Post deletion omitted the selected caption | Passed. My Moments → Delete showed the exact selected caption. Cancel kept the post. Reopening and confirming removed the selected post and its private files. The second account's publication remained. [Confirmation screenshot](ConfirmSelectedPost.png) |
| One tap immediately unblocked another member | Passed. Blocked accounts and the member's profile both asked for confirmation with the correct name. Cancel kept the block. Confirm removed it in the UI and in the hosted service. The independent mutual friendship with another QA member remained intact. |

## Report recovery

Passed on the shareable peer video. Forward opened the recipient sheet and Download video appeared in the post menu. During the first report run, tapping the center of the Spam row missed its selection. The empty-reason alert was shown and the hosted service had zero active reports. The fix gives the full row a touch target and exposes its selected state.

The repeat run selected Spam with a center tap and received the service receipt. The video disappeared from the reporter's search. Settings → My reports displayed its original caption. Cancel kept the report active. Confirming withdrawal restored the video after a cold account resume and preserved the withdrawn receipt. Hosted readback found zero active reports, one withdrawn record and a visible peer video. [Withdrawn report](WithdrawnReport.png)

A separate rolled-back database regression exercised duplicate submission, re-reporting, repeated withdrawal, cross-account privacy, both orders of withdrawing a report and undoing a block, and retaining the original caption after the target video was deleted.

## Registration and account deletion

Both registration regressions passed. With no local-store environment flag, an unregistered email went through the signup offer and secure password confirmation, received the registration-success alert and reached Discover. No Apple Account prompt interrupted the flow. The same member opened Settings, saw their own email in the deletion confirmation, confirmed and returned to Welcome.

A separate unregistered email was used without creating an account. Cancel dismissed the offer. On a second attempt the first password field was prefilled and the confirmation field was empty. Submitting mismatched passwords and canceling the ensuing confirmation returned to Sign in with the original email and agreement selection.

The shared Debug Run scheme still selects the Xcode store explicitly. This regression exercised the authentication flow outside that scheme's store environment.

## Assistant replies and billing

The enrolled QA member reopened the exact Sleep Tips answer from the original test. The heading and emphasized list text appeared without source markers. [Original answer after formatting](FormattedSavedReply.png)

The member sent one additional instance of the original suggested question using existing assistant time. This exposed a main-thread stall when sending from a focused multiline composer below a long reply. The service had already stored the result under the original request ID. The UI now releases input focus on send, shows the pending draft as read-only, and scrolls to committed history. On the updated build, tapping the restored draft and choosing Retry collected that same stored turn, displayed the new answer and allowed normal navigation. [Received reply](FreshAssistantReply.png)

The new response included a four-column Markdown table. The phone presents the cells as labeled lines grouped by row. A final cold-reopen UI test found repeated Time, Activity, Why It Helps and Quick Tips labels in the displayed reply, with the source delimiters removed.

The local record went from one question and one answer to two of each. The new answer had 2,485 characters. The final draft was empty and there was no pending request. Hosted readbacks before and after showed 650 coins, two historical purchase deliveries and three historical time exchanges. This regression added zero purchases and zero exchanges.

## Verification summary

Thirteen distinct issue-focused UI cases passed across the final runs. The temporary-account login setup was counted separately. The three Discover cases were repeated after the QA posts were removed. An early run exposed the report-row hit target, and a separate focused-input run exposed the chat stall. Both fixes were rerun. The first reply-recovery selector expected a single-line text field and was corrected for the restored multiline draft. The single new assistant request was generated before the chat fix and collected through Retry afterward.

## Test data and scope

Both temporary publications used the generated QA clip. The app removed one through its own post-deletion flow. Ordinary account deletion removed the remaining QA media. Final scoped database and Storage reads found zero of the three fixture accounts, zero posts and zero files for those accounts. The separate signup completed through the UI was also absent from authentication after its deletion. Both the enrolled member and their test conversation were retained.

The playback retest used the simulator. Physical speaker output, two-device audio or video, Release authentication, and Apple sandbox or production billing were outside these issue-specific regressions. The initial deletion regression used a captioned post. The follow-up below covers the untitled fallback.

## Untitled post deletion follow-up

Passed on December 7, 2026, on Kili QA, iPhone 17 Pro, iOS 26.3.1 (23D8133), using the isolated build of revision `201e5e5`. An ordinary disposable account published two empty-caption videos through the hosted app service, one minute apart. XCTest operated My Posts in the installed application. Expected timestamps came from the server's creation records and were converted to the device's Asia/Shanghai time zone. Expected short IDs were the first eight characters of the respective stored UUIDs.

| Grid item | Hosted creation time (UTC) | Displayed local date and time | Short ID |
| --- | --- | --- | --- |
| Selected right tile | 2026-12-07 07:08:03.564576 | Dec 7, 2026 at 15:08 | `001FF659` |
| Control left tile | 2026-12-07 07:09:09.367065 | Dec 7, 2026 at 15:09 | `4FCE344E` |

The right tile's trash button opened the same confirmation on both attempts. Its text identified **Untitled video · Dec 7, 2026 at 15:08 · 001FF659**. Both fields matched the selected post. [Grid](UntitledDeletion/BothPosts.png) · [Confirmation](UntitledDeletion/SelectedConfirmation.png)

- **Cancel passed.** This native popover displayed a destructive button and supported dismissal by tapping outside. After dismissal, both tiles remained visible. An independent owner-scoped read found both original post IDs and all four corresponding media files. [After cancel](UntitledDeletion/AfterCancel.png)
- **Confirm passed.** Tapping **Delete post** removed the selected tile. After a cold relaunch and account resume, only the control remained in My Posts. The service returned exactly the control ID, its video and its cover. [After relaunch](UntitledDeletion/AfterDelete.png)

The control and the disposable account were then cleaned up. A final scoped read found zero accounts, posts or Storage objects for the fixture owner. The first automation attempt expected the runner's Chinese date format. The successful repeat checked the app's English presentation against the independently stored timestamp.
