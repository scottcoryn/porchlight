# Porchlight

Recommended App Store listing name: **Porchlight: Teen Curfew Alerts**. The home-screen name stays **Porchlight**. The locked icon is Option B, Glow Under the Eaves.

Porchlight is a personal iOS side project for parents of teenagers. When a teen makes curfew, the arrival is logged quietly overnight. If they miss curfew, Porchlight escalates: a time-sensitive push to both parents, then an automated Twilio wake-up call that can break through Silent Mode and Sleep Focus after the parent saves the alert number with **Emergency Bypass**.

This repository is a native iOS + Supabase monorepo. It is not a web app.

## What V1 includes

1. Family pairing with Parent Mode and Teen Mode, Sign in with Apple or email, home geofence, and a 6-character invite code. A family can include multiple teens.
2. Teen background location with `CLCircularRegion` monitoring, significant location changes, and a respectful Teen Mode UI (countdown, Home/Away, streak). Demo Mode can preview each teen.
3. Per-teen weeknight and weekend curfews, plus a Tonight Only override that expires the next night.
4. A 15-minute pre-curfew nudge and a 1-tap **Request +15 min** flow for parents to approve or decline.
5. A configurable 5-to-10 minute heading-home grace buffer when the teen is within 1 mile of home and moving toward home.
6. Low-battery, location-off, and stale-heartbeat warnings to parents before bedtime.
7. A quiet Morning Sleep Report with a hero summary, plus each teen's arrival time, status, and on-time streak. Parents can optionally receive a morning report push (default on, default 7:00 AM).
8. Escalating wake-up: parent push with **I'm Awake**, Twilio call to Parent 1 with **Press 1**, then Parent 2 if needed. Includes Emergency Bypass contact-card setup and a test call.
9. StoreKit 2 family subscription: **$4.99/month** or **$39.99/year**, 14-day free trial.

A local **Demo / Preview Mode** is on by default so you can click through both roles in Simulator before wiring live credentials.

## Repository layout

```
ios/                  Native SwiftUI iOS 17+ app (XcodeGen)
  project.yml
  Porchlight/         App sources, Theme.swift tokens, StoreKit config
  PorchlightTests/    Local curfew helper tests
supabase/             Backend
  config.toml
  migrations/         Schema + RLS
  functions/          Edge Functions (Deno)
  tests/              Curfew evaluation + escalation state machine
README.md
```

## 1. Run the iOS app in Simulator (Demo Mode)

You need a Mac with Xcode 16+ and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
brew install xcodegen
cd ios
xcodegen generate
open Porchlight.xcodeproj
```

After pulling the Live Activity widget target, run `xcodegen generate` again so Xcode picks up `PorchlightWidgets`.

In Xcode:

1. Select the **Porchlight** scheme.
2. Confirm the StoreKit configuration is `Porchlight.storekit` (Edit Scheme → Run → Options).
3. Run on an iPhone simulator.
4. Leave **Demo / Preview Mode** on.
5. Enter Parent Mode or Teen Mode. Demo Mode seeds Johnny, Jayce, and Solange with different curfews. Use the simulator controls to try on-time arrival, All Home On Time, grace buffer, missed curfew, and low battery.
6. On the Morning Sleep Report, tap **Send Test Morning Notification**, wait 2 seconds, then tap the banner to jump back to that report. Parent Settings has the **Morning Report Notification** toggle and delivery time.

Demo Mode does not need Supabase, Twilio, or APNs.

## 2. Supabase setup

1. Create a project at [https://supabase.com](https://supabase.com).
2. Install the CLI: `brew install supabase/tap/supabase`.
3. From this repo:

```bash
cd supabase
supabase login
supabase link --project-ref YOUR_PROJECT_REF
supabase db push
```

   This also applies additive migrations such as `20261223150000_morning_report.sql` and `20261223180000_feature_pack.sql`.

4. In Authentication → Providers, enable **Email** and **Apple**.
5. Copy the project URL and anon key into `ios/Porchlight/Resources/Config.plist`.
6. Deploy functions:

```bash
supabase functions deploy create-family
supabase functions deploy join-family
supabase functions deploy register-device
supabase functions deploy heartbeat
supabase functions deploy request-extension
supabase functions deploy respond-extension
supabase functions deploy acknowledge-alert
supabase functions deploy sleep-report
supabase functions deploy test-wake-call
supabase functions deploy evaluate-curfews
supabase functions deploy twilio-voice
supabase functions deploy twilio-status
```

7. Set Edge Function secrets:

```bash
supabase secrets set \
  TWILIO_ACCOUNT_SID=ACxxxx \
  TWILIO_AUTH_TOKEN=xxxx \
  TWILIO_FROM_NUMBER=+15555550100 \
  TWILIO_VOICE_WEBHOOK_BASE=https://YOUR_PROJECT.functions.supabase.co \
  APNS_KEY_ID=xxxx \
  APNS_TEAM_ID=xxxx \
  APNS_BUNDLE_ID=com.scottcoryn.porchlight \
  APNS_PRIVATE_KEY="$(cat AuthKey_XXXX.p8)" \
  APNS_USE_SANDBOX=true \
  CRON_SECRET=replace-with-long-random-string
```

`SUPABASE_URL`, `SUPABASE_ANON_KEY`, and `SUPABASE_SERVICE_ROLE_KEY` are provided automatically in the hosted Edge Function environment.

8. Schedule curfew evaluation every minute. The same `evaluate-curfews` job also sends each parent's optional morning report push once per night after their chosen time. In the SQL editor:

```sql
select cron.schedule(
  'porchlight-evaluate-curfews',
  '* * * * *',
  $$
  select net.http_post(
    url := 'https://YOUR_PROJECT.functions.supabase.co/evaluate-curfews',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'x-cron-secret', 'replace-with-long-random-string'
    ),
    body := '{}'::jsonb
  );
  $$
);
```

Enable the `pg_cron` and `pg_net` extensions first if the project does not already have them.

## 3. Twilio Programmable Voice

1. Create a Twilio account and buy a voice-capable number.
2. Put the Account SID, Auth Token, and number in the secrets above.
3. `TWILIO_VOICE_WEBHOOK_BASE` is the public Functions URL. Trailing slashes are stripped before outbound `Url` / `StatusCallback`, Gather `action`, and `X-Twilio-Signature` checks.
4. The `twilio-voice` function returns TwiML that says which teen missed curfew, last known distance/time, and **Press 1 to acknowledge**. Gather callbacks use `TWILIO_VOICE_WEBHOOK_BASE` so the action URL stays HTTPS.
5. `twilio-status` records no-answer / busy / completed so Parent 2 can be called next. Real curfew calls use answering-machine detection. If the call reaches voicemail, `twilio-voice` hangs up immediately. A retry is placed only after Twilio confirms the prior `CallSid` ended, either by an authenticated `twilio-status` callback or a successful Call status lookup. A synthetic `callback_timeout` does not count as confirmation. Retries stay bound to the original called number, stop at 3 calls total, never continue after acknowledgement, and never reopen Parent 1 after that sequence is closed or Parent 2 has started. Parent 2 cannot claim a call while a Parent 1 retry or unfinished Parent 1 attempt is active. Retry claims, initial claims, and recovery serialize on the same escalations-then-nights row locks. The synthetic test call does not use answering-machine detection or voicemail retries.
6. Apply `supabase/migrations/20261224200000_voicemail_retry.sql` and redeploy `twilio-voice`, `twilio-status`, and `evaluate-curfews` before relying on voicemail retries.
7. Parents must save the Twilio number as a contact and enable Emergency Bypass. Wake-up setup opens a prefilled Porchlight contact so the parent can tap Save.

US A2P / voice compliance still applies to your Twilio account. Use a real parent phone number in E.164 format (`+1…`).

## 4. APNs push setup

1. In Apple Developer, create an App ID for `com.scottcoryn.porchlight` with Push Notifications, Sign in with Apple, and Time Sensitive Notifications. The widget extension uses `com.scottcoryn.porchlight.widgets`.
2. Create an APNs Auth Key (`.p8`) and note the Key ID and Team ID.
3. Store the key contents in `APNS_PRIVATE_KEY`. Keep `APNS_USE_SANDBOX=true` for development and TestFlight builds signed with a development/sandbox entitlement; set it to `false` for production.
4. In Xcode, set your Team ID on the Porchlight target. The entitlements file already requests push, Sign in with Apple, and time-sensitive notifications.

Time-sensitive pushes still respect Focus unless the parent allows Porchlight in Focus settings. The Twilio call plus Emergency Bypass is the guaranteed wake-up path.

## 5. StoreKit 2

Local testing uses `ios/Porchlight/Resources/Porchlight.storekit`:

| Product ID | Price | Trial |
| --- | --- | --- |
| `app.porchlight.family.monthly` | $4.99/month | 14 days |
| `app.porchlight.family.yearly` | $39.99/year | 14 days |

For TestFlight / App Store:

1. Create a subscription group **Porchlight Family**.
2. Add the two auto-renewable products with the IDs above.
3. Add a 14-day free introductory offer on both.
4. Enable Family Sharing if you want the plan shareable through Apple Family Sharing. Porchlight’s own family pairing is separate and still required for curfew features.
5. Submit the subscriptions with the first TestFlight build.

## 6. Sign in with Apple + bundle ID

1. `ios/project.yml` already sets the App ID to `com.scottcoryn.porchlight`.
2. Re-run `xcodegen generate`.
3. In Supabase Apple provider settings, set the Services ID / bundle ID and the Apple secret.
4. In Supabase Auth URL settings, set Site URL to `porchlight://auth/callback` and add `porchlight://auth/callback` to Redirect URLs. Native Sign in with Apple uses the identity token grant.

## 7. TestFlight

1. Create the app record in App Store Connect.
2. Archive from Xcode (Any iOS Device) with a Distribution certificate.
3. Upload the build.
4. Add internal testers.
5. On a real parent iPhone: install, sign in, create a family, save the Porchlight contact, enable Emergency Bypass, send a test wake-up call, and confirm it rings with Silent Mode and Sleep Focus on.
6. On a real teen iPhone: join with the invite code, grant Always location, and confirm a home arrival is logged.

Background location and phone calls cannot be fully proven in Simulator.

## 8. Backend tests

```bash
# Deno 2+
cd supabase
deno test --allow-read tests
```

The suite covers on-time quiet logging, the pre-curfew nudge, heading-home grace, missed-curfew escalation to Parent 1 then Parent 2, acknowledgement, low-battery / offline / location-off warnings, per-teen home and sleepover resolution, caregiver routing, curfew-window privacy mode, leave-after-arrival wake-ups, and voicemail hangup retries.

## What you still need to plug in

| Item | Where |
| --- | --- |
| Supabase URL + anon key | `ios/Porchlight/Resources/Config.plist` |
| Apple Developer Team ID | Xcode signing |
| Bundle ID, push, Sign in with Apple | Apple Developer + Xcode |
| APNs `.p8` key | Supabase secrets |
| Twilio SID, token, number | Supabase secrets |
| Parent phone numbers | In-app onboarding |
| StoreKit products | App Store Connect |
| Cron secret + schedule | Supabase SQL |

## Design tokens

Final Light + Dark colors live in `ios/Porchlight/Theme/PorchlightTheme.swift` as `PorchlightColor`:

| Token | Light | Dark |
| --- | --- | --- |
| `accentAmber` | `#D98218` | `#FFB84D` |
| `bgCanvas` | `#F9F7F3` | `#0E1525` |
| `bgSurface` | `#FFFFFF` | `#17223B` |
| `textPrimary` | `#162033` | `#F4F1EA` |
| `textSecondary` | `#5A657A` | `#A8B3C7` |
| `statusSafe` | `#2A8567` | `#4CD4A0` |
| `statusGrace` | `#E0A526` | `#F5C451` |
| `statusAlert` | `#D64550` | `#FF6B74` |

On Light Mode, filled amber buttons use `textPrimary` (`#162033`) on `accentAmber` (`#D98218`), not white text. Display times use SF Pro Rounded; body, labels, and buttons use SF Pro; countdowns and arrival timestamps use `.monospacedDigit()`. Parent Mode nightstand screens default to Dark. Teen Mode and the Morning Sleep Report default to Light. Colors still follow SwiftUI traits if the scheme changes.

The App Icon is `ios/Porchlight/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png`.

## Privacy stance

Teen Mode is written as a curfew check, not a live tracker. Parents see Home/Away, tonight’s status, and the morning report. Raw heartbeats exist so grace, offline warnings, and missed-curfew distance can work. Use Porchlight with the teen’s knowledge.
