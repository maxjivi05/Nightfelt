# Online play

`server/` is a Cloudflare Worker with three Durable Object classes: `Room` (one per table), `Person` (one per account) and `Directory` (friend codes, reports, sign-up limit). The room runs the C++ core compiled to WebAssembly (`server/core/build.sh`).

## Hidden cards

A phone never receives another seat's cards. For each seat the room clones the game, reshuffles everything that seat cannot know (`Game::conceal`), and sends that snapshot. The phone loads it with `Game::restore`, so legality checks and layout use the same engine as offline play. Hidden cards in events are `-1`. Hidden card ids inside a snapshot are random and change with every update. `core/tests/test_wire.cpp` proves that two deals a seat cannot tell apart give identical bytes. Somebody who is watching has no seat (`-1`), so every hand is hidden from them.

## Accounts

`POST /v1/account {nick}` returns `{id, nick, code, secret}`. Every other request sends `Authorization: Bearer <id>.<secret>`. There is no email or password.

## `GET /v1/me` (WebSocket)

To the server: `nick {nick}`, `quiet {on}`, `push {device}`, `add {code | id}`, `accept {id}`, `refuse {id}`, `remove {id}`, `block {id}`, `unblock {id}`, `invite {id, room}`, `dismiss {room}`, `delete`.

From the server: `me {me, quiet, friends[{id,nick,code,online}], asks, blocked, invites}`, `presence {id, nick, online}`, `invite {invite{from, room, kind, at}}`, `invited {id, how: shown|sent|away}`, `error {why, on}`.

## Rooms

`POST /v1/rooms {kind, seats, options, limit}` returns `{code}`. Then `GET /v1/rooms/CODE?pick=1` (WebSocket). Without `pick` the room gives out the first free seat itself and refuses once the game has started, as version 0.2.0 and older expect.

To the server: `sit {seat}`, `stand`, `stay`, `start`, `move {seq, type, a, cards}`, `next`, `back`, `chat {text}`, `react {r: 0-11}`, `voice {on}`, `mute {id, on}`, `hide {id, on}`, `remove {id}`, `report {id, reason}`, `leave`. Binary frames are voice packets, at most 1200 bytes and 20 a second.

From the server:

- `table {code, kind, seats, options, limit, host, stage: lobby|play|between|over, ready, players[null | {id,nick,away,here,voice}], watching[{id,nick}], moves{id: seat}, seen, seat, due}`. A null player is a bot, and `seat` is -1 for somebody watching.
- `denied {why: taken|full|nobody}` answers `sit`, `stand` or `start`.
- `steps {seq, steps[{e: events, s: base64 snapshot}], due}`, one step per move, in order.
- `sync {seq, state}` after joining a running game or when a move was refused.
- `chat {id, seat, text}`, `react {id, seat, r}`, `reported`.
- `error {why, on, seq}`. After `why: slow` the named message was dropped and should be sent again.
- Binary: one byte of seat, then the voice packet.

Events are `{t, p, a, b, c, n}`: the index of the event type in `EVENTS`, player, a, b, cards, text. Close codes: 4001 connected elsewhere, 4002 account deleted, 4003 removed by the host. Text `ping` is answered with `pong` without waking the server.

`limit` is the seconds allowed for a turn: 0 (off), 15, 30, 60, 90 or 120, and 60 when it is missing. Time is added for the deal and for moves the phone still has to show. The first turn a player misses is played for them. After a second in a row they are marked away and a bot plays until they move or send `back`. A player who has dropped gets 20 seconds, even with the timer off. With the timer off, the next hand starts only when everyone present is ready. A table with nobody connected closes after 10 minutes.

A turn keeps its deadline when somebody joins or drops, so reconnecting never buys time. If every person at the table is away, play stops with `due: 0` until one of them moves, sends `back` or reconnects. In the lobby and after a match, the host role passes to somebody present as soon as the host is gone, and stays there.

A person can be reported once per table by the same player, and a player can file 20 reports a day. Reports are deleted after 90 days.

## Seats

The host starts in the first seat. Everybody else stands until they pick one. Seats 0 and 2 are partners, and so are 1 and 3.

- An empty seat or a bot's seat can be taken. A person keeps theirs until they stand up, leave or are removed.
- Somebody who has held cards in the current hand cannot sit down behind other cards. Their move is kept in `moves` until the next deal, and `stay` cancels it. `seen` survives leaving and rejoining. Ten Thousand has no hidden cards, so moves there are instant.
- Up to 12 people can watch. They can chat, but not react, talk or play.
- With nobody seated the game waits.

## Voice

A packet is one byte `0x50` plus flags (1 first of a phrase, 2 last), a two-byte little-endian sequence number, then up to three Opus frames of 20 ms, each after one byte of length. Mono, 48 kHz, 20 kbps with in-band error correction. Speech makes 16.7 packets a second and silence makes none. Only the last packet of a phrase may hold fewer than three frames.

`Voice.attach(Online)` connects a table and `detach()` leaves it. Godot 4.8 records on Android with the default source and on iOS with a plain RemoteIO unit, so the platform's echo cancellation is not active. `EchoGuard` compares the microphone with the `Heard` bus, which carries the other players and the interface chimes, and holds back sound that follows the speaker. Louder, unrelated sound still gets through.

Cards, dice and ambience are not on that bus, because a guard that hears the deal also silences the person talking over it. While they are audible the microphone opens only for sound that stays voiced for 120 ms, which speech does and a card or a die does not, and closes half a second after the last such sound. Effects drop by 7 dB and ambience by 12 dB while anybody talks.

## App

The server address is the project setting `nightfelt/online/server`. While it is empty the app shows nothing about online play. Debug builds accept `server=` and `account=` after `--`. `game/net/online.gd` holds the account, both sockets and the table; every seat it hands out is counted from the local player, who is always 0. `CardEngine.load_seat` turns snapshots and events the same way.

With a local server on port 8801:

```
.tools/bin/godot --headless --path game -- server=http://127.0.0.1:8801 account=ada online=1
```

`online=1` plays a match of each game against other players and compares the screen with the engine and with another seat. `seats=1` moves between seats, `seats=hearts,rummy` watches those games, `voice=1` checks voice, `idle=1` checks timeouts, invites, removal and account deletion, and `tour=1 out=shot.png` takes a picture of every screen.

## Push

Set `PUSH_PROJECT`, `PUSH_EMAIL` and `PUSH_KEY` and add `push/google-services.json` as described in [PUSH.md](PUSH.md). Without them invites are only shown inside the app.

## Live server

The live address is `https://nightfelt.nightfelt-server.workers.dev`. Deploy with `npx wrangler deploy` in `server/`. `SERVER=<address> node --experimental-strip-types test/play.ts` runs the server checks against a deployed server; sign-ups are limited to 20 an hour per address. `test/play.ts push` runs only the push checks, and `.tools/bin/godot --headless --path game -s dev/online_check.gd` checks how the app saves the account and waiting blocks.
