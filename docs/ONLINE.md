# Online play

`server/` is a Cloudflare Worker with three Durable Object classes: `Room` (one per table), `Person` (one per account) and `Directory` (friend codes, reports, sign-up limit). The room runs the C++ core compiled to WebAssembly (`server/core/build.sh`).

## Hidden cards

A phone never receives another seat's cards. For each seat the room clones the game, reshuffles everything that seat cannot know (`Game::conceal`), and sends that snapshot. The phone loads it with `Game::restore`, so legality checks and layout use the same engine as offline play. Hidden cards in events are `-1`. Hidden card ids inside a snapshot are random and change with every update. `core/tests/test_wire.cpp` proves that two deals a seat cannot tell apart give identical bytes.

## Accounts

`POST /v1/account {nick}` returns `{id, nick, code, secret}`. Every other request sends `Authorization: Bearer <id>.<secret>`. There is no email or password.

## `GET /v1/me` (WebSocket)

To the server: `nick {nick}`, `quiet {on}`, `push {device}`, `add {code | id}`, `accept {id}`, `refuse {id}`, `remove {id}`, `block {id}`, `unblock {id}`, `invite {id, room}`, `dismiss {room}`, `delete`.

From the server: `me {me, quiet, friends[{id,nick,code,online}], asks, blocked, invites}`, `presence {id, nick, online}`, `invite {invite{from, room, kind, at}}`, `invited {id, how: shown|sent|away}`, `error {why, on}`.

## Rooms

`POST /v1/rooms {kind, seats, options}` returns `{code}`. Then `GET /v1/rooms/CODE` (WebSocket).

To the server: `sit {seat}`, `start`, `move {seq, type, a, cards}`, `next`, `back`, `chat {text}`, `react {r: 0-11}`, `voice {on}`, `mute {id, on}`, `hide {id, on}`, `remove {id}`, `report {id, reason}`, `leave`. Binary frames are voice packets, at most 1200 bytes and 20 a second.

From the server:

- `table {code, kind, seats, options, host, stage: lobby|play|between|over, ready, players[null | {id,nick,away,here,voice}], seat, due}`. A null player is a bot.
- `steps {seq, steps[{e: events, s: base64 snapshot}], due}`, one step per move, in order.
- `sync {seq, state}` after joining a running game or when a move was refused.
- `chat {id, seat, text}`, `react {id, seat, r}`, `reported`.
- `error {why, on, seq}`. After `why: slow` the named message was dropped and should be sent again.
- Binary: one byte of seat, then the voice packet.

Events are `{t, p, a, b, c, n}`: the index of the event type in `EVENTS`, player, a, b, cards, text. Close codes: 4001 connected elsewhere, 4002 account deleted, 4003 removed by the host. Text `ping` is answered with `pong` without waking the server.

A turn lasts 60 seconds, 20 when the player has dropped. After that a bot plays for them until they move or send `back`. A table with nobody connected closes after 10 minutes.

## Push

Set `PUSH_PROJECT`, `PUSH_EMAIL` and `PUSH_KEY` from a Firebase service account with `wrangler secret put`. Without them invites are only shown inside the app.
