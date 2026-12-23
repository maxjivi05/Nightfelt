# Invite notifications

When a friend invites you and the app is closed, the server asks Firebase Cloud Messaging to show a notification on your phone. Tapping it opens the app at that table. Until the steps below are done, everything else works and the app shows nothing about notifications.

## 1. Create the Firebase project

1. Open https://console.firebase.google.com and sign in.
2. Click **Create a project** (or **Add project**).
3. Enter a name such as `Nightfelt` and click **Continue**.
4. If the console offers extra assistants or features, leave them off.
5. Turn **Enable Google Analytics for this project** off.
6. Click **Create project**, wait, then click **Continue**.

## 2. Add the Android app

1. On the project overview, click the **Android** icon (or **Add app**, then **Android**).
2. For **Android package name** enter exactly `com.maxjivi05.nightfelt`.
3. Leave the nickname and SHA-1 empty and click **Register app**.
4. Click **Download google-services.json**.
5. Skip the remaining steps in that dialog with **Next** and **Continue to console**. The project already contains the SDK.

## 3. Put the file in the project

Move the download to `push/google-services.json` in this repository. Git ignores that path. Then build and install:

```
tools/build_android.sh debug
```

The build stops with a message if the file belongs to another package name.

## 4. Create the server key

1. In the Firebase console click the gear next to **Project Overview**, then **Project settings**.
2. Open the **Cloud Messaging** tab and check that **Firebase Cloud Messaging API (V1)** says **Enabled**. If it does not, open its menu, choose **Manage API in Google Cloud Console** and click **Enable**.
3. Open the **Service accounts** tab.
4. Click **Generate new private key**, then **Generate key**. A JSON file is downloaded.

Keep that file private and outside this repository. Anyone who has it can send notifications as the app.

## 5. Give the key to the server

Run these in `server/`. Each command asks for a value: paste it and press Enter.

```
cd server
npx wrangler secret put PUSH_PROJECT
npx wrangler secret put PUSH_EMAIL
npx wrangler secret put PUSH_KEY
```

| Secret | Value from the JSON file |
| --- | --- |
| `PUSH_PROJECT` | `project_id` |
| `PUSH_EMAIL` | `client_email` |
| `PUSH_KEY` | `private_key`, on one line with its `\n` marks, from `-----BEGIN` to the last `\n` |

To avoid copying the key by hand, `jq` can pass it straight from the file:

```
jq -r .project_id ~/Downloads/KEY_FILE.json | npx wrangler secret put PUSH_PROJECT
jq -r .client_email ~/Downloads/KEY_FILE.json | npx wrangler secret put PUSH_EMAIL
jq -r .private_key ~/Downloads/KEY_FILE.json | npx wrangler secret put PUSH_KEY
```

Then deploy the server if its code is newer than the live version:

```
npx wrangler deploy
```

## 6. Try it

1. Install the new build on a phone with Google Play services, open **Friends** and allow notifications.
2. Close the app.
3. On another phone, create a table and invite the first player. The button should say **Invited** and the notification should arrive within seconds.

If the friend is shown as away, check in this order: notifications are on under **Friends**, the phone was opened once with the new build, the three secrets are set (`npx wrangler secret list`), and the app and the server key come from the same Firebase project.

## How it works

- `push/` is the Android library. `tools/build_android.sh` builds it to `game/addons/invite_push/bin/`, and `game/addons/invite_push/export.gd` adds it to the Android export. iOS is not affected.
- The app asks for permission after the player adds or accepts a friend, or opens **Friends** with a friend in the list. It asks once. The switch under **Friends** turns notifications on and off.
- The device token goes to the server with `push {device}`. Turning notifications off or deleting the account clears it on both sides.
- The server pushes only for friends, never for blocked players, and only if the app has not answered in the last 40 seconds. One friend can cause at most 3 pushes in 10 minutes, and all friends together 10. Repeated invites to one table replace each other.
- A room code from a notification is checked against `[A-Z0-9]{5}`. The app joins directly only if the server lists that invite. Otherwise it asks first.
- `PUSH_TEST` points the server at a fake Firebase and `FRIENDS_TEST` lowers the friends limit. Only `server/test/play.ts` sets them. Never set either on the live server.
