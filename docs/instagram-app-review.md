# Instagram messaging — App Review (Advanced access) checklist

Why: with Standard access Meta delivers Instagram DMs (webhooks) only for accounts that have a role on the app. Real customers need Advanced access for `instagram_manage_messages` (and `instagram_basic` / `pages_messaging` if they also show «Ready for testing»).

## What the owner does, in order
1. **Business verification** — business.facebook.com → Business settings → Security centre → Start verification (commercial register / tax card, clinic name and address must match). Skip if already «Verified».
2. **App basics** (developers.facebook.com → the app → App settings → Basic): app icon 1024×1024, category, contact email, **Privacy policy URL** (a public page that says we read and answer Instagram/Messenger messages of clinic customers and how long we keep them) and **User data deletion** instructions URL (how a customer asks us to delete their messages).
3. **Data use checkup** — the app dashboard asks for it (yearly); confirm each permission is used.
4. **Reviewer access** — we create a limited «reviewer» account on the dashboard (reception role, demo data only, no patient data) and an Instagram test account that messages the clinic account. We give Meta the login in the review form (not in chat).
5. **Screencast** (1–2 min, English captions or voice-over), shot list:
   a. Instagram test account sends a DM to the clinic account (show the account name).
   b. The dashboard inbox shows that message (Messenger/Instagram inbox page).
   c. The reply (bot or staff) is sent and the test account receives it.
   d. Show where the customer can ask to delete data (privacy link).
6. **Use-case text** for each permission, e.g. instagram_manage_messages: «The clinic answers customers' Instagram direct messages (opening hours, location, booking requests) from its own dashboard; messages are used only to reply and to register a booking request.» pages_messaging / instagram_basic: same wording, basic profile used to show the sender's username in the inbox.
7. Submit all permissions that show «Ready for testing» in ONE review. Expect 1–3 weeks and possibly one rejection round about the video — answer with a clearer video.

## Notes
- Do not put real patient data in the video or the reviewer account.
- Until approval, test only with Instagram accounts that have a role (admin / developer / tester) on the app.
