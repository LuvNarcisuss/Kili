# Kili project rules

Kili is an English-language native Swift iPhone social app about everyday inspiration. Use the product boards, exported raster controls, and functional-design.md for navigation and page composition. Discover, AI Helper, Messages, and Profile are its four roots. Discovery, creation, and playback are short-video features. Keep account and service failures in native modal alerts throughout the app.

Require an authenticated session before entering the four main tabs. Use email and password with the dedicated Kili Supabase project. Offer registration from sign-in only for an unregistered email. Show one question with an OK button, then two secure fields with a Confirm button. Prefill the editable first field and leave the second empty. After successful registration, save the session, enter Discover and display a success alert. Keep other projects' accounts, identities, and credentials separate. The seven StoreKit 1 slots keep price, quantity, and product ID empty until the owner supplies them.

Keep the Xcode target and shared scheme named Kili and the destinations restricted to iPhone. The development bundle identifier is provisional. Read this file and the user's global rules before work or verification. Compilation, typechecking, launch, Preview, and runtime tests require explicit authorization. The named simulator for authorized runs is Kili QA. Preserve existing private media and account data.

